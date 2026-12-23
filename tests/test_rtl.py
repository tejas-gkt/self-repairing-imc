"""The RTL against exact integer arithmetic, with faults injected into the macro."""
import numpy as np
import pytest

import yieldmodel as ym
from cosim import DEAD_ROW, FLIP, GAIN, NOISE, OFFSET, PAIR, SA0, SA1, Script


def data(seed, n):
    r = np.random.default_rng(seed)
    return r, r.integers(-8, 8, (128, 16)), r.integers(-128, 128, (n, 128))


def check(log, w, xs):
    m = [e for e in log if e["op"] == "M"]
    assert len(m) == len(xs)
    for e, x in zip(m, xs):
        assert (e["y"] == x @ w).all() and not e["bad"]
    return m


def test_clean_array_and_extremes():
    _, w, xs = data(0, 6)
    xs[0], xs[1] = -128, 127
    s = Script().weights(w)
    for x in xs: s.multiply(x)
    log = s.status().run()
    m = check(log, w, xs)
    assert m[0]["cycles"] == 68 and log[-1]["fixed"] == log[-1]["retries"] == 0
    for v in (-8, 7):
        w2 = np.full((128, 16), v)
        check(Script().weights(w2).multiply(xs[0]).multiply(xs[1]).run(), w2, xs[:2])


@pytest.mark.parametrize("col", [0, 7, 31, 32, 63, 64, 70, 71, 77, 78, 84])
def test_any_single_bad_column_is_corrected(col):
    """No spares are used here: the code alone has to absorb the fault."""
    _, w, xs = data(col, 3)
    for kind, v in ((OFFSET, 3), (OFFSET, -9), (GAIN, 0)):
        s = Script().config(auto=0).weights(w).fault(kind, 0, col, v)
        for x in xs: s.multiply(x)
        log = s.status().run()
        check(log, w, xs)
        assert log[-1]["fixed"] > 0 and log[-1]["cols"] == 0


def test_without_the_code_the_same_fault_corrupts_results():
    _, w, xs = data(1, 1)
    e = Script().config(ecc=0, auto=0).weights(w).fault(OFFSET, 0, 3, 3).multiply(xs[0]).run()[0]
    assert (e["y"] != xs[0] @ w).any()


def test_transient_errors_are_corrected_or_retried():
    _, w, xs = data(2, 40)
    s = Script().config(auto=0).weights(w).fault(NOISE, value=2000).fault(PAIR, value=30000)
    for x in xs: s.multiply(x)
    log = s.status().run()
    check(log, w, xs)
    assert log[-1]["fixed"] > 100 and log[-1]["retries"] > 30


def test_two_bad_columns_are_flagged_not_silent():
    _, w, xs = data(3, 4)
    s = Script().config(auto=0).weights(w).fault(OFFSET, 0, 5, 2).fault(OFFSET, 0, 40, 2)
    for x in xs: s.multiply(x)
    assert all(e["bad"] for e in s.run() if e["op"] == "M")


@pytest.mark.parametrize("seed", range(6))
def test_bist_repairs_random_defects(seed):
    r, w, xs = data(seed, 3)
    s = Script()
    cols = r.choice(85, 4, replace=False)
    s.fault(DEAD_ROW, int(r.integers(128)), 0, 1).fault(DEAD_ROW, int(r.integers(128)), 0, 1)
    s.fault(OFFSET, 0, cols[0], int(r.choice([-2, 1, 5]))).fault(GAIN, 0, cols[1], 12)
    for c in cols[2:]:
        for _ in range(r.integers(1, 5)): s.fault(int(r.choice([SA0, SA1])), int(r.integers(128)), c)
    s.bist().config(ecc=0, auto=0).weights(w)            # code off: the repair has to be complete by itself
    for x in xs: s.multiply(x)
    log = s.run()
    check(log, w, xs)
    assert log[0]["cols"] == 4 and 1 <= log[0]["rows"] <= 2 and log[0]["bist_left"] == 0


def test_bist_replaces_a_bad_spare():
    _, w, xs = data(9, 2)
    s = Script().fault(OFFSET, 0, 10, 4).fault(OFFSET, 0, 85, 4).fault(DEAD_ROW, 20, 0, 1).fault(DEAD_ROW, 128, 0, 1)
    s.bist().config(ecc=0, auto=0).weights(w)
    for x in xs: s.multiply(x)
    log = s.run()
    check(log, w, xs)
    assert (log[0]["cols"], log[0]["rows"], log[0]["bist_left"]) == (2, 2, 0)


def test_bist_keeps_spares_and_reports_the_rest():
    s = Script().config(keep=2)
    for c in (3, 14, 15, 60, 80):
        for row in range(20, 30): s.fault(SA1, row, c)
    e = s.bist().run()[0]
    assert (e["cols"], e["rows"], e["bist_left"]) == (2, 4, 3)


@pytest.mark.parametrize("seed", range(40))
def test_yield_model_matches_the_bist_controller(seed):
    """results/yield.csv rests on a Python copy of the repair algorithm. Compare the two on random defect maps."""
    r = np.random.default_rng(seed)
    cells, cols, rows = ym.sample(r, [2e-4, 6e-4, 1.5e-3][seed % 3], .01, .01)
    one = r.random(cells.shape) < .5
    left, s = ym.repair(cells, cols, rows, one), Script()
    for i, c in zip(*np.nonzero(cells)): s.fault(SA1 if one[i, c] else SA0, i, c)
    for c in np.flatnonzero(cols): s.fault(OFFSET, 0, c, 1)
    for i in np.flatnonzero(rows): s.fault(DEAD_ROW, i, 0, 1)
    e = s.bist().run()[0]
    assert e["bist_left"] == left[left.sum(1) < 8].any(0).sum()


def test_scrub_removes_bit_flips():
    r, w, xs = data(4, 3)
    s = Script().weights(w)
    for row in r.choice(128, 30, replace=False): s.fault(FLIP, int(row), int(r.integers(85)))
    s.scrub().scrub()
    for x in xs: s.multiply(x)
    log = s.status().run()
    check(log, w, xs)
    assert log[0]["soft"] == 30 and log[1]["soft"] == 30 and log[-1]["fixed"] == 0 and log[-1]["cols"] == 0


@pytest.mark.parametrize("noise", [0, 500])
def test_wear_out_is_repaired_in_the_field(noise):
    """Columns fail one after another while the array is in use. Weights are never reloaded."""
    r, w, xs = data(5, 125)
    s = Script().weights(w).fault(NOISE, value=noise)
    cols = r.choice(85, 5, replace=False)
    for k, x in enumerate(xs):
        if k % 25 == 5:
            c = cols[k // 25]
            for row in r.choice(128, 6, replace=False): s.fault(int(r.choice([SA0, SA1])), int(row), c)
        s.multiply(x)
    log = s.status().run()
    check(log, w, xs)
    end = log[-1]
    assert end["cols"] == 4 and end["hard"] == 4 and end["lost"] == 0        # the fifth is left to the code


def test_code_alone_would_have_failed_there():
    r, w, xs = data(5, 125)
    s = Script().config(auto=0).weights(w)
    cols = r.choice(85, 5, replace=False)
    for k, x in enumerate(xs):
        if k % 25 == 5:
            for row in r.choice(128, 6, replace=False): s.fault(int(r.choice([SA0, SA1])), int(row), cols[k // 25])
        s.multiply(x)
    assert any(e["bad"] for e in s.run() if e["op"] == "M")

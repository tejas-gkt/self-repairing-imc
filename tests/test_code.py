import numpy as np
import pytest

import code67 as code
from code67 import COLS, FAIL, FIXED, G, K, N, OK, P, decode, encode

rng = np.random.default_rng(0)


def evaluation(n):
    """Random rows switched on: counts, true data sums, number of active rows."""
    cells = encode(rng.integers(0, 2, (n, 16, K)))
    on = rng.integers(0, 2, (n, 16, 1))
    c = (cells * on).sum(1)
    return c, c[:, :K], on.sum((1, 2))


def test_every_row_is_a_codeword_and_so_is_every_sum():
    c, d, act = evaluation(5000)
    out, status, _ = decode(c, act)
    assert (status == OK).all() and (out == d).all()


def test_any_three_symbols_are_independent():
    """All 47905 triples of parity-check columns have a non-zero determinant, so the distance is 4."""
    from itertools import combinations
    i, j, k = np.array(list(combinations(range(N), 3))).T
    det = (G[j] - G[i]) * (G[k] - G[i]) * (G[k] - G[j]) % P
    assert (det != 0).all()


@pytest.mark.parametrize("col", range(COLS))
def test_every_error_size_in_every_column(col):
    c, d, act = evaluation(17)
    for new in range(17):
        bad = c.copy()
        bad[:, col] = new
        out, status, _ = decode(bad, act)
        assert (out == d).all() and (status == np.where(bad[:, col] == c[:, col], OK, FIXED)).all()


def test_two_wrong_columns_never_pass():
    """Two different symbols: always reported. Two columns of one check symbol count as one."""
    n = 200000
    c, d, act = [np.repeat(v, 100, 0) for v in evaluation(n // 100)]
    a = rng.integers(0, COLS, n)
    b = (a + rng.integers(1, COLS, n)) % COLS
    i = np.arange(n)
    for q in (a, b):
        c[i, q] = (c[i, q] + rng.integers(1, 17, n)) % 17
    out, status, _ = decode(c, act)
    sym = lambda q: np.where(q < K, q, K + (q - K) // 7)
    same = sym(a) == sym(b)
    assert (status[~same] == FAIL).all()
    assert (out[same] == d[same]).all()


def test_rtl_tables_are_up_to_date():
    import pathlib
    assert (pathlib.Path(code.__file__).parents[1] / "rtl/ecc_tables.svh").read_text() == code.tables()

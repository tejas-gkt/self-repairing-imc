#!/usr/bin/env python3
"""Regenerate results/.   python3 experiments.py [yield_study] [noise_study] [wear_out]"""
import csv
import multiprocessing as mp
import sys

import numpy as np

import yieldmodel as ym
from code67 import FAIL, K, decode, encode
from cosim import NOISE, ROOT, SA0, SA1, Script
from plotstyle import AQUA, BLUE, INK, MUTED, ORANGE, plt

OUT = ROOT / "results"


def write(name, rows):
    with open(OUT / name, "w", newline="") as f:
        w = csv.DictWriter(f, rows[0]); w.writeheader(); w.writerows(rows)
    print(f"--- {name}")
    for r in rows: print("  ".join(f"{k}={v}" for k, v in r.items()))


# -------------------------------------------------------------------- manufacturing defects
SCHEMES = [("neither", False, False), ("spares only", True, False), ("code only", False, True), ("both", True, True)]
COL_RATE, ROW_RATE = 0.002, 0.001            # assumed: broken ADC or bitline, broken wordline


def _yield(job):
    rate, n = job
    rng, ok = np.random.default_rng(int(rate * 1e7)), np.zeros(4)
    for _ in range(n):
        d = ym.sample(rng, rate, COL_RATE, ROW_RATE)
        one = rng.random(d[0].shape) < .5
        for i, (_, spares, code) in enumerate(SCHEMES): ok[i] += ym.usable(ym.repair(*d, one, spares), code)
    return ok / n


def yield_study(n=3000):
    rates = [0, 1e-5, 3e-5, 1e-4, 2e-4, 4e-4, 6e-4, 1e-3, 2e-3, 4e-3]
    with mp.Pool(4) as pool: res = pool.map(_yield, [(r, n) for r in rates], chunksize=1)
    write("yield.csv", [dict(cell_defect_rate=r, arrays=n) | {s[0]: round(float(v), 4) for s, v in zip(SCHEMES, y)} for r, y in zip(rates, res)])
    fig, ax = plt.subplots(figsize=(5.8, 3.3))
    res = 100 * np.array(res)
    for i, (col, at, dx, dy) in enumerate([("#999999", 3, -6, -12), (ORANGE, 6, -8, -10), (AQUA, 4, -8, -14), (BLUE, 6, 8, 4)]):
        ax.semilogx(rates[1:], res[1:, i], "o-", color=col, ms=4)
        ax.annotate(SCHEMES[i][0], (rates[at], res[at, i]), xytext=(dx, dy), textcoords="offset points", color=INK, ha="left" if dx > 0 else "right")
    ax.set(xlabel="share of defective cells", ylabel="usable arrays, %", ylim=(0, 104), title="Arrays that compute exactly")
    fig.tight_layout(); fig.savefig(OUT / "yield.png"); plt.close(fig)


# -------------------------------------------------------------------- transient errors
def noisy_mvm(rng, w, x, q, mode):
    """x (n, 64) unsigned, w (64, up to 16). Every conversion is off by one with probability q."""
    lanes = np.zeros((64, 16), np.int64); lanes[:, :w.shape[1]] = w
    cells = encode((lanes[:, :, None] >> np.arange(4) & 1).reshape(64, 64))
    out = np.zeros((len(x), 16), np.int64)
    for g in range(4):
        for b in range(7):
            on = x[:, 16 * g:16 * g + 16] >> b & 1
            exact = on @ cells[16 * g:16 * g + 16]
            todo, got = np.arange(len(x)), exact[:, :K].copy()
            for attempt in range(4 if mode == "code and retry" else 1):
                c = exact[todo] + rng.choice([-1, 1], (len(todo), 85)) * (rng.random((len(todo), 85)) < q)
                c = np.clip(c, 0, 31)
                if mode == "unprotected":
                    got = c[:, :K]; break
                d, st, _ = decode(c, on[todo].sum(1))
                got[todo] = d
                todo = todo[st == FAIL]
                if not len(todo): break
            out += (got.reshape(-1, 16, 4) @ np.array([1, 2, 4, -8])) << b
    return out[:, :w.shape[1]]


def _noise(job):
    q, mode = job
    z, rng = np.load(ROOT / "data/digits.npz"), np.random.default_rng(3)
    x, w1, w2 = z["x"].astype(np.int64), z["w1"].astype(np.int64), z["w2"].astype(np.int64)
    ps = np.concatenate([noisy_mvm(rng, w1[:, i:i + 16], x, q, mode) for i in range(0, 64, 16)], 1)
    h = np.clip(ps * z["m1"] >> 16, 0, 127)
    s = noisy_mvm(rng, w2, h, q, mode)
    return float(((s * z["m2"]).argmax(1) == z["y"]).mean()), float((ps != x @ w1).mean())


def noise_study():
    qs, modes = [0, 1e-4, 3e-4, 1e-3, 3e-3, 1e-2, 2e-2, 3e-2, 5e-2, 1e-1], ["unprotected", "code", "code and retry"]
    jobs = [(q, m) for m in modes for q in qs]
    with mp.Pool(4) as pool: res = dict(zip(jobs, pool.map(_noise, jobs, chunksize=1)))
    write("noise.csv", [dict(error_rate=q) | {f"{k} {m}": round(res[q, m][i], 6) for i, k in enumerate(("accuracy", "wrong outputs")) for m in modes} for q in qs])
    fig, axs = plt.subplots(1, 2, figsize=(8.2, 3))
    for m, col in zip(modes, ("#999999", ORANGE, BLUE)):
        axs[0].semilogx(qs[1:], [100 * res[q, m][0] for q in qs[1:]], "o-", color=col, ms=4, label=m)
        axs[1].loglog(qs[1:], [res[q, m][1] or np.nan for q in qs[1:]], "o-", color=col, ms=4)
    axs[0].set(ylabel="accuracy, %", ylim=(85, 100), title="Digit classification"); axs[0].legend(loc="lower left")
    axs[1].set(ylabel="share of wrong outputs", title="First-layer outputs that are not exact")
    for a in axs: a.set_xlabel("chance that a conversion is off by one")
    fig.tight_layout(); fig.savefig(OUT / "noise.png"); plt.close(fig)


# -------------------------------------------------------------------- wear-out, on the RTL
def wear_out(n=240, every=40):
    r = np.random.default_rng(11)
    w, xs, cols = r.integers(-8, 8, (128, 16)), r.integers(-128, 128, (n, 128)), r.choice(85, 5, replace=False)
    hits = [[(int(r.choice([SA0, SA1])), int(row), int(c)) for row in r.choice(128, 8, replace=False)] for c in cols]
    runs = {}
    for name, ecc, auto in (("unprotected", 0, 0), ("code only", 1, 0), ("code and self-repair", 1, 1)):
        s = Script().config(ecc=ecc, auto=auto).weights(w).fault(NOISE, value=300)
        for i, x in enumerate(xs):
            if i % every == every // 2 and i // every < 5:
                for f in hits[i // every]: s.fault(*f)
            s.multiply(x).status()
        log = s.run()
        m, t = log[::2], log[1::2]
        runs[name] = dict(wrong=np.array([(e["y"] != x @ w).any() for e, x in zip(m, xs)]), fixed=np.diff([0] + [e["fixed"] for e in t]),
                          cols=[e["cols"] for e in t], end=t[-1], cycles=sum(e["cycles"] for e in m),
                          flagged=np.array([e["bad"] for e in m]))
    write("wear_out.csv", [dict(scheme=k, multiplications=n, wrong=int(v["wrong"].sum()), wrong_and_not_flagged=int((v["wrong"] & ~v["flagged"]).sum()),
                                corrections=v["end"]["fixed"], retries=v["end"]["retries"], scrubs=v["end"]["scrubs"], spare_columns=v["end"]["cols"],
                                cycles_per_multiplication=round(v["cycles"] / n, 2)) for k, v in runs.items()])
    fig, (a, b) = plt.subplots(2, 1, figsize=(7.6, 3.9), sharex=True, height_ratios=[1, 1.5])
    for i, (k, v) in enumerate(runs.items()):
        a.eventplot(np.flatnonzero(v["wrong"]), lineoffsets=2 - i, linelengths=.7, colors=["#999999", ORANGE, BLUE][i], linewidths=1.6)
    a.set(yticks=[2, 1, 0], yticklabels=list(runs), title="Wrong results (one mark each)", ylim=(-.6, 2.6)); a.grid(False)
    b.plot(runs["code only"]["fixed"], color=ORANGE, lw=1.4); b.plot(runs["code and self-repair"]["fixed"], color=BLUE, lw=1.4)
    b.set(ylabel="corrections", xlabel="multiplication", xlim=(0, n - 1), title="Corrected evaluations per multiplication (of 64)", ylim=(0, 66))
    for k in range(5):
        x = every // 2 + k * every
        for ax in (a, b): ax.axvline(x, color=MUTED, lw=.8, ls=":")
        b.text(x + 1.5, 57, f"column\n{cols[k]} fails", color=MUTED, fontsize=8, va="center")
    fig.tight_layout(); fig.savefig(OUT / "wear_out.png"); plt.close(fig)


if __name__ == "__main__":
    for f in sys.argv[1:] or ["yield_study", "noise_study", "wear_out"]: globals()[f]()

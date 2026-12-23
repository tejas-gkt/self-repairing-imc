#!/usr/bin/env python3
"""Break an array step by step on the RTL and watch it recover."""
import sys

import numpy as np

from cosim import DEAD_ROW, FLIP, NOISE, OFFSET, ROOT, SA1, Script

r = np.random.default_rng(0)
w, x = r.integers(-8, 8, (128, 16)), r.integers(-128, 128, 128)
s, story = Script(), []


def step(text, *commands):
    for c in commands: c()
    s.multiply(x).status()
    story.append(text)


s.fault(OFFSET, 0, 12, 2).fault(DEAD_ROW, 40, 0, 1).bist()
step("factory: ADC of column 12 broken, row 40 dead; BIST runs, then weights are loaded", lambda: s.weights(w))
step("a cosmic ray flips a cell in column 30", lambda: s.fault(FLIP, 9, 30))
step("scrub", s.scrub)
step("conversion noise: 1 in 1000 is off by one", lambda: s.fault(NOISE, value=1000))
step("ten cells of column 50 wear out", lambda: [s.fault(SA1, 11 * i, 50) for i in range(10)])
step("next multiplication", lambda: None)
step("next multiplication", lambda: None)
log = s.run(workdir=ROOT / "build", plusargs=["+vcd"] if "--vcd" in sys.argv else [])[1:]
log = [e for e in log if e["op"] in "MT"]
last = dict(fixed=0, retries=0)
print(f"{'result':8}{'corrected':>10}{'retried':>9}{'spare cols':>12}{'spare rows':>12}   event")
for text, m, t in zip(story, log[::2], log[1::2]):
    ok = "exact" if (m["y"] == x @ w).all() else "WRONG"
    print(f"{ok:8}{t['fixed'] - last['fixed']:>10}{t['retries'] - last['retries']:>9}{t['cols']:>12}{t['rows']:>12}   {text}")
    last = t

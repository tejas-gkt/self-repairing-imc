#!/usr/bin/env python3
"""Train a 64-64-10 ReLU network on the scikit-learn digits and quantise it to
4-bit weights. Only needed to regenerate data/digits.npz (needs scikit-learn)."""
import pathlib

import numpy as np
from sklearn.datasets import load_digits
from sklearn.model_selection import train_test_split

rng = np.random.default_rng(0)
d = load_digits()
xtr, xte, ytr, yte = train_test_split(d.data * 7, d.target, test_size=.3, random_state=0, stratify=d.target)


def quant(a):
    s = np.abs(a).max(0) / 7                                    # one scale per output
    return np.clip(np.rint(a / s), -7, 7), s


p = [rng.normal(0, .15, (64, 64)), rng.normal(0, .15, (64, 10))]
m, v, t, EPOCHS = [0, 0], [0, 0], 0, 80
for e in range(EPOCHS):
    for idx in np.array_split(rng.permutation(len(xtr)), 20):
        t += 1
        w = [q * s for q, s in map(quant, p)] if e > 40 else p   # quantised forward pass, straight-through gradient
        xb = xtr[idx] / 112
        z = xb @ w[0]; h = np.maximum(z, 0); o = h @ w[1]
        q = np.exp(o - o.max(1, keepdims=True)); q /= q.sum(1, keepdims=True)
        go = (q - np.eye(10)[ytr[idx]]) / len(idx)
        for i, g in enumerate((xb.T @ ((go @ w[1].T) * (z > 0)), h.T @ go)):
            m[i] = .9 * m[i] + .1 * g; v[i] = .999 * v[i] + .001 * g ** 2
            p[i] = p[i] - 5e-3 * (1 - e / EPOCHS) * (m[i] / (1 - .9 ** t)) / (np.sqrt(v[i] / (1 - .999 ** t)) + 1e-8)
(w1, s1), (w2, s2) = map(quant, p)
top = np.quantile(np.maximum(xtr @ w1 * s1, 0), .999)
m1 = np.rint(s1 * 127 / top * 65536).astype(int)                 # hidden = clip(ps * m1 >> 16, 0, 127)
m2 = np.rint(s2 / s2.max() * 255).astype(int)                    # scores = ps * m2
h = np.clip(xte.astype(int) @ w1.astype(int) * m1 >> 16, 0, 127)
print("accuracy", ((h @ w2.astype(int) * m2).argmax(1) == yte).mean())
np.savez_compressed(pathlib.Path(__file__).resolve().parents[1] / "data/digits.npz", x=xte.astype(np.uint8), y=yte,
                    w1=w1.astype(np.int8), w2=w2.astype(np.int8), m1=m1, m2=m2)

"""Which defect maps can the array live with?

A defect map marks bad logical cells, rows and columns. repair() follows the
BIST controller: dead rows first, then one spare for the column with most faults,
repeated. When the spare columns are gone, spare rows replace the first rows that
still have a fault. usable() then asks whether every evaluation is guaranteed exact:
without the code no fault may remain; with it, one bad symbol per group of 16
rows is allowed."""
import numpy as np

ROWS, COLS, SPARE_ROWS, SPARE_COLS = 128, 85, 4, 4


def sample(rng, cell, col=0.0, row=0.0):
    """Physical defects, 132 x 89: (bad cells, bad columns, bad rows)"""
    shape = (ROWS + SPARE_ROWS, COLS + SPARE_COLS)
    return rng.random(shape) < cell, rng.random(shape[1]) < col, rng.random(shape[0]) < row


def failures(stuck_at_1):
    """How often BIST sees each stuck cell fail in one pass: 3 reads of 0, or 2 reads
    of 1 plus, in the first 16 rows, every compute step that includes the row."""
    extra = np.maximum(16 - np.arange(len(stuck_at_1)), 0)[:, None]
    return np.where(stuck_at_1, 3, 2 + extra)


def repair(cells, cols, rows, stuck_at_1, spares=True):
    """Returns the 128 x 85 map of logical cells that still fail."""
    weight = np.where(cols[None], 1000, failures(stuck_at_1))
    early = cols[None] | (cells & stuck_at_1)       # already fails the first read, which expects 0
    rmap, cmap, nr, nc = np.arange(ROWS), np.arange(COLS), 0, 0
    while True:
        bad = (cells | cols[None] | rows[:, None])[np.ix_(rmap, cmap)]
        if not spares:
            return bad
        dead = np.flatnonzero((bad & ~cols[cmap][None]).sum(1) >= 8)
        if len(dead) and nr < SPARE_ROWS:
            rmap[dead[0]] = ROWS + nr
            nr += 1
            continue
        count = (bad * weight[np.ix_(rmap, cmap)])[(bad & ~cols[cmap][None]).sum(1) < 8].sum(0)
        if nc == SPARE_COLS:                       # out of columns: spare rows take single bad cells
            rest = np.flatnonzero(bad.any(1))
            if len(rest) and nr < SPARE_ROWS:
                first = np.flatnonzero(early[np.ix_(rmap, cmap)].any(1))
                rmap[first[0] if len(first) else rest[0]] = ROWS + nr
                nr += 1
                continue
            return bad
        if not count.any():
            return bad
        cmap[count.argmax()] = COLS + nc
        nc += 1


def usable(bad, code):
    if not code:
        return not bad[:, :64].any()               # check columns do not matter without the code
    sym = np.concatenate([bad[:, :64], bad[:, 64:].reshape(ROWS, 3, 7).any(2)], 1)
    return (sym.reshape(8, 16, 67).any(1).sum(1) <= 1).all()

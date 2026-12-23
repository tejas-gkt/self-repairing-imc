"""Drive the RTL with a script of commands and read the log back."""
import atexit
import functools
import pathlib
import shutil
import subprocess
import tempfile

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[1]
STATUS = ["cycles", "fixed", "retries", "soft", "scrubs", "hard", "lost", "bist_left", "cols", "rows"]
SA0, SA1, FLIP, DEAD_ROW, OFFSET, GAIN, NOISE, PAIR = range(8)


@functools.lru_cache(None)
def simulator():
    d = pathlib.Path(tempfile.mkdtemp(prefix="sr_imc_"))
    atexit.register(shutil.rmtree, d, ignore_errors=True)
    r = subprocess.run(["verilator", "--binary", "--timing", "--trace", "--timescale", "1ns/1ps", "-O3", "-CFLAGS", "-O2", "-j", "2",
                        "-Wno-fatal", "-Wno-lint", "-Wno-style", f"-I{ROOT / 'rtl'}", "--top", "tb_sr_imc", "--Mdir", str(d),
                        *map(str, sorted((ROOT / "rtl").glob("*.sv"))), str(ROOT / "tb/imc_macro_faulty.sv"),
                        str(ROOT / "tb/tb_sr_imc.sv")], capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError("\n".join(l for l in r.stderr.splitlines() if "%Error" in l))
    return d / "Vtb_sr_imc"


class Script:
    """Collects commands; run() returns one dict per logged command, in order."""

    def __init__(self):
        self.lines = []

    def cmd(self, *a):
        self.lines.append(" ".join(map(str, a)))
        return self

    def config(self, ecc=1, auto=1, keep=0, limit=24): return self.cmd("C", ecc, auto, keep, limit)
    def fault(self, kind, row=0, col=0, value=0): return self.cmd("F", kind, row, col, value)
    def bist(self): return self.cmd("B")
    def scrub(self): return self.cmd("S")
    def status(self): return self.cmd("T")

    def weights(self, w):
        """(128, 16) integers in -8..7"""
        for r, row in enumerate(np.asarray(w)):
            self.cmd("W", r, f"{sum((int(v) & 15) << 4 * i for i, v in enumerate(row)):016x}")
        return self

    def multiply(self, x):
        """128 signed 8-bit inputs"""
        b = np.asarray(x).astype(np.int64) & 255
        for k in range(16):
            self.cmd("X", k, f"{sum(int(v) << 8 * i for i, v in enumerate(b[8 * k:8 * k + 8])):016x}")
        return self.cmd("M")

    def run(self, seed=1, workdir=None, plusargs=()):
        with tempfile.TemporaryDirectory() as tmp:
            d = pathlib.Path(workdir or tmp)
            d.mkdir(parents=True, exist_ok=True)
            (d / "script.txt").write_text("\n".join(self.lines) + "\n")
            r = subprocess.run([str(simulator()), f"+dir={d}", f"+verilator+seed+{seed}", *plusargs], capture_output=True, text=True)
            if r.returncode or "TIMEOUT" in r.stdout:
                raise RuntimeError(r.stdout[-2000:] + r.stderr[-2000:])
            out = []
            for line in (d / "log.txt").read_text().splitlines():
                tag, *v = line.split()
                v = list(map(int, v))
                out.append(dict(op=tag, cycles=v[0], bad=bool(v[1]), y=np.array(v[2:])) if tag == "M"
                           else dict(op=tag) | dict(zip(STATUS, v)))
            return out

# self-repairing-imc

An in-memory-computing array that corrects its own arithmetic and repairs itself
while it is in use. Ordinary memory error correction fails here, because the array
never reads a row: it adds many rows at once. This design uses a code that
survives the addition.

- **SystemVerilog RTL:** code, retry, self-test, scrubbing, spare rows and columns
- **128 inputs x 16 signed 4-bit weights,** 8-bit inputs, 68 cycles per multiplication
- **Fault-injecting array model:** stuck cells, bit flips, dead rows, bad converters, noise
- **A bad column is rebuilt in a spare from corrected data.** The host never reloads the weights

> The array itself is a behavioural model with injected faults.
> [docs/modeling.md](docs/modeling.md) says which rates are assumed and what
> transistor-level work is missing.

## Wearing out

Five columns fail one after another while the array keeps multiplying, with a
little conversion noise on top. Recorded from the RTL:

![Wear-out](results/wear_out.png)

| 240 multiplications | Wrong | Wrong and not flagged | Cycles each |
|---|---|---|---|
| Unprotected | 231 | 231 | 68.0 |
| Code only | 180 | 0 | 117.7 |
| Code and self-repair | 0 | 0 | 68.1 |

The code alone holds until the second column fails. Repair keeps clearing the way
for it. The fifth failure finds no spare left, and the code absorbs that one.

## How it works

1. **The code.** Each row carries three check values, computed modulo the prime 67.
   The checks are linear, so they also hold for the sum of any set of rows. One wrong
   column is located and corrected whatever the size of the error. Two wrong
   columns are always detected.
2. **Retry.** A detected but uncorrectable evaluation is repeated, up to three
   times. That removes most transient errors.
3. **Scrub.** When one column keeps being corrected, the controller reads all rows,
   writes corrected data back and reads again. If a cell stays wrong, its column
   moves to a spare, which is filled from corrected reads.
4. **Self-test at power-up.** March C- plus sums of 0 to 16 ones, repeated after
   every repair, so a bad spare is noticed and replaced too.

[docs/architecture.md](docs/architecture.md) derives the code and describes the controller.

## Defects and noise

![Yield](results/yield.png)

At 4 defective cells in 10,000, 3 % of the arrays are usable without protection,
95 % with spares, 32 % with the code and 99 % with both. This includes assumed rates
for broken columns (0.2 %) and rows (0.1 %).

![Noise](results/noise.png)

If 1 % of conversions are off by one, 63 % of the outputs are wrong without
protection, 41 % with the code, and 0.5 % with code and retry. The small digit
classifier barely notices such noise, though. For a network this tolerant the
code pays off through permanent faults, not through noise.

## Cost

| | |
|---|---|
| Cells | 132 x 89 instead of 128 x 64: 43 % more, and 25 more converters |
| Time | 4 cycles of latency per multiplication, plus one per retry |
| Logic | about 89,000 generic cells, of which decoder 23,000, encoder 14,000, spare steering 22,000 |
| Self-test | 3,661 cycles per pass, one more pass per repair |
| Scrub | 641 cycles, or 1,299 with one column repaired |

The logic is heavy for an array of this size. The encoder and decoder depend only on
the number of columns, so taller arrays would share the cost better.

## Quick start

```sh
sudo apt install verilator yosys g++
pip install -r requirements.txt

make test          # 156 tests
make run           # break an array step by step and watch it recover
make wave          # the same, writes build/wave.vcd
make experiments   # regenerate results/
make synth         # Yosys cell counts
```

## Verification

- **The code:** all 47,905 triples of check-matrix columns are independent, which
  proves that two errors are always detected. Every column with every wrong value,
  and 200,000 random double errors, are decoded as well.
- **RTL against exact arithmetic** with bad columns, noise, dead rows, bit flips and
  wear-out. Results have to be exact, and flagged when they cannot be.
- **Repairs without a safety net:** after self-test the code is switched off, so a
  wrong repair cannot hide behind it.
- **The yield model** repeats the controller's repair algorithm in Python. It agrees
  with the RTL on 40 random defect maps.

## Layout

| Path | Contents |
|---|---|
| `rtl/` | encoder, decoder, spare steering, controller |
| `tb/` | array model with fault injection, script-driven testbench |
| `model/` | code and yield models, co-simulation, demo, experiments |
| `data/` | small trained digit classifier |
| `tests/`, `docs/` | pytest suite, documentation |

## Background

- K. H. Huang and J. A. Abraham, "Algorithm-based fault tolerance for matrix operations", IEEE Trans. Computers, 1984: checksums that survive matrix arithmetic
- I. S. Reed and G. Solomon, "Polynomial codes over certain finite fields", 1960: the code family used here, over a prime field

## Licence

MIT, see [LICENSE](LICENSE).

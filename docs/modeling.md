# Modelling notes: what is simulated, what is assumed

| Block | Representation |
|---|---|
| Encoder, decoder, spare steering, controller | synthesisable RTL |
| Array, converters and all faults | behavioural (`tb/imc_macro_faulty.sv`), integer counts |
| Yield | Monte Carlo in Python, 3,000 arrays per point, same repair algorithm as the RTL |
| Noise study | Python, count by count, same decoder as the RTL |
| Wear-out | RTL |

## Faults that can be injected

Cells stuck at 0 or 1, flipped cells, dead read wordlines, converters with an
offset or a wrong gain, conversions that are off by one at random, and errors in two
neighbouring columns at once.

## Assumed numbers

None of the rates is measured. They are inputs of the study.

| Parameter | Value | Note |
|---|---|---|
| Cell defect rate | swept, 0 to 0.4 % | half stuck at 0, half at 1 |
| Broken column | 0.2 % each | converter or bitline |
| Broken row | 0.1 % each | wordline |
| Conversion error | swept, up to 10 % | off by one, independent |
| Wear-out | 8 cells in one column every 40 multiplications | far faster than reality, to be visible |

Defects are spread evenly. Real defects cluster, which favours spares over the code.

"Usable" means that every result is exact for any input. That is strict: many
networks would tolerate a bad cell in a low-order bit.

## Not modelled

- Analog behaviour: bitline discharge, converter noise, mismatch, temperature.
- Energy. More columns and converters cost roughly 39 % more conversion energy.
  A real figure needs a designed converter and is not claimed.
- Timing. The spare steering sits in the path from converter to decoder.

## What silicon would need

- An array macro with 89 columns and 132 rows, column converters and a
  single-row read with enough margin.
- SPICE of the converter over process, voltage and temperature, to replace the
  assumed error rates.
- Radiation or ageing data for the cell to choose `cfg_limit` and the number of spares.

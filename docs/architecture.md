# Architecture

```
 weights --> encoder --> spare steering --> array 132 x 89, one 5-bit converter per column
                 ^            |                          |
                 |            +--------- counts ---------+
                 |                         |
           corrected bits <-- decoder (2 stages) --> shift-add --> y
                 |                 |
                 +-- controller: multiply, retry, self-test, scrub, rebuild
```

## The code

A row holds 64 data bits s0 to s63 and three check symbols s64, s65, s66 of 7 bits.
The check symbols are chosen so that, modulo 67,

    sum s_i = 0      sum g_i s_i = 0      sum g_i^2 s_i = 0

with g_i = 2^i for i = 0 to 65 and g_66 = 0. The powers of 2 run through all 66
non-zero values, so all g_i differ. This is a Reed-Solomon code over the integers
modulo 67, with data symbols restricted to 0 and 1.

**Why it survives computing.** Switching on a set of rows adds them. The three sums
are linear, so they stay 0. A check symbol is stored as 7 columns, and its sum is
rebuilt from their counts with weights 1 to 64.

**Correction.** If symbol i is off by e, the three sums become e, g_i e and g_i^2 e.
With logarithms to base 2, the position is the difference of the first two logs. The
third sum has to give the same position. The size is e itself, which is unambiguous
because counts lie between 0 and 16.

**Detection.** Any three columns of the check matrix are independent, since the
determinant is a product of differences of distinct g_i. The code distance is 4:
one wrong symbol is corrected and two are detected. The decoder also rejects a
corrected count that exceeds the number of active rows. With three or more wrong
symbols a wrong correction is possible, and the noise figure shows where that begins.

## Multiplying

Inputs are applied bit by bit to 16 rows at a time: 64 evaluations. Counts are
checked, corrected and then added up with their weights. Evaluations are
independent, so a failed one is simply issued again while others continue. After
three failed retries the raw counts are used and the result is flagged (`y_bad`).

## Repair in the field

1. Each correction increments a counter for its symbol. Counters halve every 16
   multiplications, so noise fades and permanent faults accumulate.
2. At `cfg_limit` (24) the controller starts a scrub after the current result.
3. For each row: read, correct, write back, read up to three times. A difference that
   persists in all three reads is a hard fault.
4. The column gets a spare. The spare is first only written. All rows are read
   through the decoder and written back, which fills it. Then reads switch over.

Without a free spare, automatic scrubs stop and the code carries on alone.

## Self-test

Destructive, so weights are loaded afterwards. Each pass runs March C- (6 elements) and
then activates 0 to 16 rows of ones to test the converters. A row that fails in 8 or
more columns gets a spare row at once. After a pass, the column with most failures
gets a spare column. Then the test starts over. When the columns run out, remaining
spare rows take over rows with single bad cells. `cfg_keep` reserves spare
columns for later.

## Limits

- A row that dies in the field damages every column at once. It is flagged, not repaired.
- Converter faults that appear only at high counts escape a scrub, which reads
  one row at a time. The code still corrects them and the next self-test finds them.
- Faults in the digital logic are not covered.

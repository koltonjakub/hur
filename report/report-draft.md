# Software model

BLAKE-256 (salt = 0) in Python, in `sw/model/`.

- `blake256.py`: the algorithm in the order of `blake.pdf` §2.1: constants, compression function, padding and iteration. The compression code is shared by the single-message version and the numpy batch version (equal-length messages).
- `timing.py`: `perf_counter_ns` stopwatch for per-stage times; keeps the fastest of several runs and subtracts its own overhead.
- `profile_stages.py`: measures padding, parsing, initialization, rounds, finalization and output, for several message sizes and batch sizes.
- `test_model.py`: checks digests against `blake.pdf` Appendix C.1 and `PLAN.md` §2.4, and batch against scalar for lengths 0–300.
- `gen_vectors.py`: writes deterministic testbench vectors (`.mem`) to `rtl/tb/data/`.

## Profiling execution time on PS for Software Model Algorithm:

Below are results from run profile_stages.py on PS RealDigital AUP-ZU3 Board on c84250e4946166e371343c5f9cac5d32d6d3499b73ab6851a9961de45a57acdf

**Scalar, one message**

| Message | Blocks | Total | MB/s | padding | parsing | initialization | rounds | finalization | output |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 64 B | 2 | 5.045 ms | 0.01 | 13.5 us (0.3 %) | 87.6 us (1.7 %) | 41.4 us (0.8 %) | 4839.2 us (95.9 %) | 42.5 us (0.8 %) | 21.0 us (0.4 %) |
| 1024 B | 17 | 41.277 ms | 0.02 | 18.6 us (0.0 %) | 675.7 us (1.6 %) | 245.8 us (0.6 %) | 39991.2 us (96.9 %) | 324.3 us (0.8 %) | 21.8 us (0.1 %) |
| 16384 B | 257 | 616.841 ms | 0.03 | 36.3 us (0.0 %) | 9702.7 us (1.6 %) | 3366.1 us (0.5 %) | 598960.3 us (97.1 %) | 4729.2 us (0.8 %) | 46.4 us (0.0 %) |
| 32768 B | 513 | 1248.370 ms | 0.03 | 87.4 us (0.0 %) | 19431.4 us (1.6 %) | 6959.0 us (0.6 %) | 1212111.9 us (97.1 %) | 9711.4 us (0.8 %) | 68.5 us (0.0 %) |
| 65536 B | 1025 | 2492.900 ms | 0.03 | 241.4 us (0.0 %) | 40541.4 us (1.6 %) | 13932.9 us (0.6 %) | 2418752.6 us (97.0 %) | 19315.6 us (0.8 %) | 116.3 us (0.0 %) |

**Numpy batch, messages of 1024 B**

| Messages | Total | MB/s | padding | parsing | initialization | rounds | finalization | output |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 597.254 ms | 0.00 | 103.7 us (0.0 %) | 32.1 us (0.0 %) | 665.5 us (0.1 %) | 594326.9 us (99.5 %) | 1984.8 us (0.3 %) | 140.6 us (0.0 %) |
| 16 | 599.732 ms | 0.03 | 105.6 us (0.0 %) | 82.5 us (0.0 %) | 671.3 us (0.1 %) | 596719.3 us (99.5 %) | 2004.3 us (0.3 %) | 149.2 us (0.0 %) |
| 256 | 679.116 ms | 0.39 | 611.2 us (0.1 %) | 1407.1 us (0.2 %) | 932.4 us (0.1 %) | 673472.9 us (99.2 %) | 2415.1 us (0.4 %) | 277.1 us (0.0 %) |
| 4096 | 1378.476 ms | 3.04 | 11390.2 us (0.8 %) | 31072.5 us (2.3 %) | 1445.2 us (0.1 %) | 1327093.5 us (96.3 %) | 6821.2 us (0.5 %) | 653.1 us (0.0 %) |
| 8192 | 2085.340 ms | 4.02 | 23513.0 us (1.1 %) | 59837.0 us (2.9 %) | 1672.5 us (0.1 %) | 1986878.9 us (95.3 %) | 12319.9 us (0.6 %) | 1118.5 us (0.1 %) |
| 16384 | 3536.194 ms | 4.74 | 46718.3 us (1.3 %) | 171298.1 us (4.8 %) | 2070.2 us (0.1 %) | 3287709.7 us (93.0 %) | 25750.5 us (0.7 %) | 2647.1 us (0.1 %) |
| 32768 | 7321.788 ms | 4.58 | 94566.9 us (1.3 %) | 651729.5 us (8.9 %) | 2302.8 us (0.0 %) | 6513937.5 us (89.0 %) | 52439.3 us (0.7 %) | 6811.8 us (0.1 %) |
| 65536 | 17390.032 ms | 3.86 | 189060.7 us (1.1 %) | 1267001.6 us (7.3 %) | 2937.5 us (0.0 %) | 15783500.2 us (90.8 %) | 123816.8 us (0.7 %) | 23715.7 us (0.1 %) |

Conclusion: Initial testing confirms that almost all calculation is done in rounds, therefore moving it into PL is justified.

## Using the test vectors in Verilog testbenches

Regenerate with `python3 gen_vectors.py` in `sw/model/`. The files are not to be edited by hand. Add them to the simulation fileset so `$readmemh` finds them by name.

**Word files** hold one 32-bit word per line. Multiword fields list word 0 first and map to `[32*i +: 32]` of a flat vector.

| File | Testbench | One record (words, in order) | Records |
|---|---|---|---|
| `g.mem` | `blake256_g_tb` | `a b c d x y`, expected `a b c d` (10) | 1002 |
| `msg_sched.mem` | `blake256_msg_sched_tb` | `m[16]`, then `mc[8]` for steps 0–27 (240) | 3 |
| `round_step.mem` | `blake256_round_step_tb` | `diag v[16] mc[8] v_next[16]` (41) | 128 |
| `compress.mem` | `blake256_compress_tb` | `h[8] m[16] t_lo t_hi h_next[8]` (34) | 23 |
| `counter_gen.mem` | `blake256_counter_gen_tb` | `len_lo len_hi n` (length in bits), then `t_lo t_hi` for each of `n` blocks (3 + 2n) | 12 |
| `stream_blocks.mem` | assembler, lane | `m[16]` per block, all messages in order | 36 |

The last `counter_gen.mem` record is longer than 2^32 bits and lists only its first 4 blocks.

**Stream files** hold one 128-bit beat per line, memory byte 0 in the lowest bits, so a line drives `tdata` directly.

- `stream_in.mem` (155 beats): 11 messages, each a header beat followed by 4 beats per padded block. For assembler, lane, distributor and wrapper testbenches.
- `stream_out.mem` (22 beats): 2 beats per digest, in message order. Expected wrapper output.

`tlast` is not stored: assert or expect it on the final beat of the batch. Digest words on the stream are byte-swapped, so for the 256-bit `digest` port of a lane or collector, swap the bytes of each 32-bit word.

`axis_sync_fifo_tb` needs no file.

Example:

```systemverilog
logic [31:0] mem [0:1002*10-1];
initial $readmemh("g.mem", mem);
// case k: a = mem[10*k], b = mem[10*k+1], ..., expected a = mem[10*k+6]

logic [127:0] beats [0:154];
initial $readmemh("stream_in.mem", beats);
```

# HW Implementation

## Status

| Module | Testbench result (xsim) | Synthesis |
| --- | --- | --- |
| `blake256_g` | passed | in the lane |
| `blake256_round_step` | passed | in the lane |
| `blake256_msg_sched` | passed | in the lane |
| `blake256_compress` | passed, 31 clocks per block | in the lane |
| `blake256_counter_gen` | passed | in the lane |
| `blake256_block_assembler` | passed | in the lane |
| `axis_sync_fifo` | passed | own run and in the lane |
| `blake256_lane` | passed | own run |
| `axis_msg_distributor` | passed for 1, 3 and 4 lanes | own run |
| `axis_digest_collector` | passed for 1, 3 and 4 lanes | own run |
| `blake256_stream_wrapper` | passed for 1, 2 and 8 lanes | own run, 8 lanes |

The synthesis figures in the module sections below are from out-of-context runs. The full design has since been placed, routed and run on the board (see the last sections). `blake256_pkg` is a package and is tested through the modules that use it.

## G function: `blake256_g`

`rtl/blake256_g.sv` implements the G function of BLAKE-256 (`blake.pdf` §2.1.2, `PLAN.md` §2.2). It is the smallest unit of the compression core: the round step uses four instances in parallel.

**Ports** (all 32 bits): inputs `a b c d x y`, outputs `a_o b_o c_o d_o`. `x` and `y` are a message word already XORed with its constant, so the module needs no constants or permutation table.

**Structure.** The module is purely combinational, with no clock or reset. The two halves of G follow each other in one path:

| Half | Steps |
| --- | --- |
| first, uses `x` | `a = a+b+x`, `d = (d^a)>>>16`, `c = c+d`, `b = (b^c)>>>12` |
| second, uses `y` | `a = a+b+y`, `d = (d^a)>>>8`, `c = c+d`, `b = (b^c)>>>7` |

- Additions are modulo 2^32: results are 32 bits wide and the carry is dropped.
- Rotations have fixed distances, so they are only a rewiring of bits and use no logic.
- Each three-operand sum is one expression, so that synthesis can use a ternary adder.

**Verification.** `rtl/tb/blake256_g_tb.sv` applies the 1002 cases of `g.mem` (all zeros, all ones and 1000 random) and checks all four outputs, 4008 checks in total. A vector file that fails to load and a hung simulation both end in `TEST FAILED`. Run it from the repository root:

```
vivado -mode batch -source scripts/test_blake256_g.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. With the `>>>7` rotation deliberately broken, the test reported mismatches on `b` and failed.

The script uses `run_tb` from `scripts/sim_common.tcl`, shared by the test scripts of later modules. In batch mode it closes the simulation before reading the log, because xsim had not yet flushed the `TEST PASSED` line while the simulation was open.

This module has not been synthesized on its own; it is included in the lane synthesis (see `blake256_lane`).

## Half-round: `blake256_round_step`

`rtl/blake256_round_step.sv` computes one half-round: four `blake256_g` units work in parallel on the 4×4 state `v` (`PLAN.md` §6.3). A full round is two half-rounds, the column step and the diagonal step, so the same four units serve G0–G3 and G4–G7.

**Ports:** inputs `v[511:0]` (state), `mc[255:0]` (message words XORed with constants) and `diag` (0: column step, 1: diagonal step); output `v_next[511:0]`. Word `i` of each bus is at `[32*i +: 32]`.

**Structure.** The module is combinational. A `generate` loop creates the four units side by side. `diag` only selects which state words feed each unit and where its results go.

![Half-round structure](diagrams/blake256_round_step.svg)

### Words used by each unit

| Unit `i` | `diag` | G function | `a` | `b` | `c` | `d` | `x`, `y` (`mc` words) |
| ---: | --- | --- | ---: | ---: | ---: | ---: | --- |
| 0 | 0 (column) | G0 | 0 | 4 | 8 | 12 | 0, 1 |
| 1 | 0 (column) | G1 | 1 | 5 | 9 | 13 | 2, 3 |
| 2 | 0 (column) | G2 | 2 | 6 | 10 | 14 | 4, 5 |
| 3 | 0 (column) | G3 | 3 | 7 | 11 | 15 | 6, 7 |
| 0 | 1 (diagonal) | G4 | 0 | 5 | 10 | 15 | 0, 1 |
| 1 | 1 (diagonal) | G5 | 1 | 6 | 11 | 12 | 2, 3 |
| 2 | 1 (diagonal) | G6 | 2 | 7 | 8 | 13 | 4, 5 |
| 3 | 1 (diagonal) | G7 | 3 | 4 | 9 | 14 | 6, 7 |

The columns `a` to `d` are indices into `v`. The `mc` words of a unit are the same in both steps: `2i` is `x` and `2i+1` is `y`.

### Index formulas of the diagonal step

| Unit `i` | `a = i` | `b = 4+(i+1)%4` | `c = 8+(i+2)%4` | `d = 12+(i+3)%4` |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 0 | 5 | 10 | 15 |
| 1 | 1 | 6 | 11 | 12 |
| 2 | 2 | 7 | 8 | 13 |
| 3 | 3 | 4 | 9 | 14 |

Reading down a column gives one input across the four units; reading across a row gives the four inputs of one unit. In the 4×4 state, the words of a unit lie on a diagonal:

```
 0   1   2   3     <- a
 4   5   6   7     <- b
 8   9  10  11     <- c
12  13  14  15     <- d
```

Unit 0 takes `0, 5, 10, 15`: one row down and one column right each time. The other units start in the next columns and wrap around, which is what `% 4` does.

### Writing the results back

Every unit writes its results to the positions it read. Seen from the output, in the diagonal step column `i` of `v_next` is driven by these units:

| Row of `v_next` | column 0 | column 1 | column 2 | column 3 | Unit for column `i` |
| --- | --- | --- | --- | --- | --- |
| `a`: words 0–3 | unit 0 | unit 1 | unit 2 | unit 3 | `i` |
| `b`: words 4–7 | unit 3 | unit 0 | unit 1 | unit 2 | `(i+3)%4` |
| `c`: words 8–11 | unit 2 | unit 3 | unit 0 | unit 1 | `(i+2)%4` |
| `d`: words 12–15 | unit 1 | unit 2 | unit 3 | unit 0 | `(i+1)%4` |

The inputs are selected with offsets +1, +2, +3 and the outputs with +3, +2, +1, because one undoes the other. In the column step every word of column `i` comes from unit `i`.

### Verification

`rtl/tb/blake256_round_step_tb.sv` applies the 128 records of `round_step.mem` (the 28 half-rounds of the one-zero-byte message and 100 random states) and checks all 16 output words. It also compares the state after round 1 with `blake.pdf` Appendix C.1, independently of the Python model. Run it from the repository root:

```
vivado -mode batch -source scripts/test_blake256_round_step.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. With the unit index of the diagonal `b` results deliberately changed, the test reported wrong words `v_next[4..7]` and failed.

This module has not been synthesized on its own; it is included in the lane synthesis (see `blake256_lane`).

## Shared package: `blake256_pkg`

`rtl/blake256_pkg.sv` holds what several modules share (`PLAN.md` §6.1). It is not a module and creates no hardware by itself.

| Item | Content |
| --- | --- |
| `IV` | initial chain value, a flat 256-bit vector with word `i` at `[32*i +: 32]` |
| `C` | 16 round constants, a table indexed `C[i]` |
| `SIGMA` | 10 message permutations, indexed `SIGMA[round % 10][i]` |
| `bswap32` | reverses the byte order of a 32-bit word |

`C` and `SIGMA` are unpacked arrays, so they are written in the same order as in `blake.pdf`. `IV` is used as a bus, so its concatenation lists word 7 first.

The package has no testbench of its own: it is tested through the modules that use it. Its values were also compared once with the Python model, using a temporary testbench that is not in the repository.

## Message schedule: `blake256_msg_sched`

`rtl/blake256_msg_sched.sv` selects the message words of one half-round and XORs them with constants (`blake.pdf` §2.1.2, `PLAN.md` §6.3). Its output `mc` is the input of the same name of `blake256_round_step`.

**Ports:** inputs `clk`, `m[511:0]` (16 message words) and `step[4:0]` (half-round 0–27); output `mc[255:0]`, where words `2i` and `2i+1` are `x` and `y` of G unit `i`.

**Operation.**

1. The round is `step/2`. The permutation is `s = SIGMA[round mod 10]`, with `mod 10` done as a compare and subtract, so rounds 10–13 reuse permutations 0–3.
2. Even steps (column step) use `s[0..7]`, odd steps (diagonal step) use `s[8..15]`.
3. For unit `i`, with `p = 2i` (plus 8 on odd steps): `x = m[s[p]] ^ C[s[p+1]]` and `y = m[s[p+1]] ^ C[s[p]]`. Each message word takes the constant of the other index.

**Timing.** `mc` is registered and appears one clock after `step`. The register keeps the wide multiplexers that pick the message words out of the path through the G functions. The compression module therefore has to request each step one clock ahead. The register holds data only, so it has no reset.

**A bug found later.** `rnd` and `perm` were first computed in separate `assign` statements. Between two blocks `step` goes from 30 to 0, which changes `perm` but not `step[0]`. If the block `m` was also unchanged, xsim did not run the `always_comb` again and `mc` kept the words of step 30, so the second of two identical blocks got a wrong result. The wrapper testbench found this with 2 lanes; the earlier testbenches never sent identical blocks in a row. Both values are now computed inside the `always_comb`. The `assign` form should have been re-evaluated too, so this looks like a simulator problem, and whether synthesized logic was affected was not checked.

**Verification.** `rtl/tb/blake256_msg_sched_tb.sv` applies the three records of `msg_sched.mem` (two random messages and one with `m[i] = i`) for all 28 steps. It checks that:

- `mc` does not change before the clock edge and has the expected value after it,
- steps 20–27 give the same words as steps 0–7,
- step 0 is selected again after step 30 with an unchanged `m`.

Run it from the repository root:

```
vivado -mode batch -source scripts/test_blake256_msg_sched.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. The test failed, as it should, with the constants deliberately not crossed, and with the output register replaced by combinational logic.

This module has not been synthesized on its own; it is included in the lane synthesis (see `blake256_lane`).

## Block compression: `blake256_compress`

`rtl/blake256_compress.sv` compresses one 512-bit block (`blake.pdf` §2.1.2, `PLAN.md` §2.2 and §6.3). It connects `blake256_msg_sched` and `blake256_round_step` to registers for the message block, the incoming chain value and the state `v`, and runs 28 half-rounds. The salt is 0.

**Ports.**

| Signal | Direction | Width | Meaning |
| --- | --- | ---: | --- |
| `clk` | in | 1 | clock |
| `resetn` | in | 1 | synchronous reset, active low; clears the control registers only |
| `start_valid` | in | 1 | the caller offers a block on `h`, `m` and `t` |
| `start_ready` | out | 1 | the core is idle; a block is accepted when both are high |
| `h` | in | 256 | incoming chain value |
| `m` | in | 512 | message block, 16 big-endian words, already padded |
| `t` | in | 64 | counter of message bits including this block, 0 for a block of padding only |
| `done` | out | 1 | high for one clock when a new result is ready |
| `h_next` | out | 256 | outgoing chain value, stable until the next block finishes |

The result side has no handshake: the caller has to use `h_next` before the next `done`.

**Timing**, in clock edges from the accept:

| Edge | Action |
| --- | --- |
| 0 | latch `m` and `h`, load the initial state `v` |
| 1 | the message schedule registers the words of step 0 |
| 2–29 | 28 half-rounds, one per clock |
| 30 | `h_next = h ^ v[0..7] ^ v[8..15]`, `done` goes high |
| 31 | the next block can be accepted |

A 5-bit counter controls the whole sequence. It drives `step` of the scheduler directly, and `diag` of the round step is its inverted lowest bit, because the round step works one step behind the scheduler.

**Throughput** (calculated): 64 bytes per 31 clocks, which is 206 MB/s for one core at 100 MHz.

**Verification.** `rtl/tb/blake256_compress_tb.sv` applies the 23 blocks of `compress.mem` in three passes: back to back, then each after a random pause of 0–40 clocks with random values on the inputs, then each block twice in a row (a regression test for the scheduler bug described above). It checks:

- `h_next` against the Python model, and both digests of `blake.pdf` Appendix C.1 independently of it,
- 31 clocks from accept to `done`, and between back-to-back accepts,
- that `done` lasts one clock, `h_next` holds between blocks and nothing is accepted while the core is busy.

Run it from the repository root:

```
vivado -mode batch -source scripts/test_blake256_compress.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. The test failed, as it should, with the compression made one clock longer, and with the wrong half of `t` in one state word.

This module has not been synthesized on its own. It is part of the synthesized lane (see `blake256_lane`), which met the 100 MHz constraint after synthesis, with the longest path inside the core.

## Block counter: `blake256_counter_gen`

`rtl/blake256_counter_gen.sv` produces the counter `t` of each block of a message (`blake.pdf` §2.1.3, `PLAN.md` §2.3 and §6.3). `t` is the number of message bits hashed up to and including the block, and 0 for a block that holds only padding. It is computed in the PL from the message length, so the input stream needs no metadata per block.

**Ports.**

| Signal | Direction | Width | Meaning |
| --- | --- | ---: | --- |
| `clk` | in | 1 | clock |
| `msg_start` | in | 1 | a new message begins, load `len_bits` |
| `len_bits` | in | 64 | message length in bits |
| `advance` | in | 1 | the current block has been used, move to the next |
| `t` | out | 64 | counter of the current block, valid from the clock after `msg_start` or `advance` |

**Operation.** Two registers are kept: `remaining`, the message bits not covered by earlier blocks, and `base`, the bits they covered. `t` is combinational:

| `remaining` | `t` |
| --- | --- |
| 0 | 0 |
| at least 512 | `base + 512` |
| 1 to 511 | `base + remaining` |

`advance` subtracts 512 from `remaining`, stopping at 0, and adds 512 to `base`. `msg_start` has priority over `advance`. There is no reset, since both registers are data loaded by `msg_start`.

Example, a message of 119 bytes (952 bits): block 0 has `t = 512`, block 1 has `t = 952`. For 56 bytes (448 bits) the second block holds only padding: `t = 448`, then 0.

The module does not observe the compression core. The lane pulses `advance` when the core accepts a block, on the same edge at which the core takes `t`.

**Verification.** `rtl/tb/blake256_counter_gen_tb.sv` applies the 12 records of `counter_gen.mem`, including a length above 2^32 bits, and runs them a second time. It checks `t` for every block, that `t` holds between `advance` pulses, that a new `msg_start` interrupts a longer message and wins over `advance`, and the values for 56 and 119 bytes from `PLAN.md` §2.4, independently of the Python model. Run it from the repository root:

```
vivado -mode batch -source scripts/test_blake256_counter_gen.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. The test failed, as it should, with `t` not zero in a padding-only block, and with the length comparison cut to 32 bits.

This module has not been synthesized on its own; it is included in the lane synthesis (see `blake256_lane`).

## Block assembler: `blake256_block_assembler`

`rtl/blake256_block_assembler.sv` turns the 128-bit input stream of one lane into 512-bit blocks (`PLAN.md` §4 and §6.3). A transfer on the stream is one beat. Each message is one header beat followed by four data beats per padded block.

**Ports.**

| Signal | Direction | Width | Meaning |
| --- | --- | ---: | --- |
| `clk`, `resetn` | in | 1 | clock; synchronous reset, active low |
| `s_valid`, `s_ready` | in, out | 1 | handshake of the input stream |
| `s_data` | in | 128 | header or data beat |
| `s_last` | in | 1 | last beat of a batch |
| `msg_start` | out | 1 | high while the header beat is accepted |
| `len_bits` | out | 64 | message length in bits, valid with `msg_start` |
| `block_valid`, `block_ready` | out, in | 1 | handshake of the assembled block |
| `block` | out | 512 | the 16 message words |
| `block_first`, `block_final` | out | 1 | first or last block of the message |
| `batch_last` | out | 1 | last block of the batch |

**Header beat.** Bits 63:0 are the length in bits and bits 95:64 the number of padded blocks, both computed by the PS and not byte-swapped. The number of blocks tells the module which block is the last one, so the two fields must agree.

**States.**

| State | Action | Next |
| --- | --- | --- |
| `HEADER` | accept the header, load the block count, pulse `msg_start` | `COLLECT` |
| `COLLECT` | accept four data beats, swapping the bytes of each word | `OFFER` |
| `OFFER` | hold the block until it is accepted, take no input | `COLLECT`, or `HEADER` after the final block |

The block is built in a 512-bit shift register: each beat enters at the top, so after four beats the first one holds words 0–3. Without stalls a block takes 5 clocks (4 beats and 1 offer), well within the 31 clocks of the compression core, so the next block can be collected while the core works.

**Verification.** `rtl/tb/blake256_block_assembler_tb.sv` sends the batch of `stream_in.mem` (11 messages, 155 beats) four times: without stalls, with input gaps, with a slow receiver and with both. It checks all words of the 36 blocks against `stream_blocks.mem`, the three flags, one `msg_start` per message with the right length, that an offered block stays unchanged until accepted, and that the pass without stalls takes 191 clocks. Run it from the repository root:

```
vivado -mode batch -source scripts/test_blake256_block_assembler.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. The test failed, as it should, without the byte swap, and with the module not waiting for `block_ready`.

This module has not been synthesized on its own; it is included in the lane synthesis (see `blake256_lane`).

## Stream FIFO: `axis_sync_fifo`

`rtl/axis_sync_fifo.sv` is the input buffer of a lane (`PLAN.md` §6.3): a single-clock FIFO with a valid/ready handshake on both sides and first-word fall-through, so the oldest word is on the output whenever `m_valid` is high.

**Parameters:** `DATA_W = 129` (128 bits of stream data and `last`) and `DEPTH = 512`.

**Ports:** `clk`, `resetn`; write side `s_valid`, `s_ready`, `s_data`; read side `m_valid`, `m_ready`, `m_data`.

**Structure.** The memory is an array with `ram_style = "block"`, addressed by a write and a read pointer, and `count` tracks the words in it. The read register of the block RAM is the output stage, which hides the one-clock read latency. The RAM and this register have no reset, as block RAM inference requires.

- **Capacity** is `DEPTH + 1` words: `DEPTH` in the RAM and one in the output register.
- **Throughput** is one word per clock in each direction.
- **Latency:** a word written into an empty FIFO appears on the output two clock edges later.

The FIFO is an own module, as laid out in `PLAN.md` §6.2. A Xilinx XPM macro (`xpm_fifo_axis` or `xpm_fifo_sync`) would be an alternative.

**Verification.** `rtl/tb/axis_sync_fifo_tb.sv` uses `DEPTH = 5` and compares every delivered word with a queue of the accepted ones. It covers the latency, filling and draining, simultaneous read and write, random traffic and reset, and checks that `s_ready` follows the capacity and that waiting output does not change. Run it from the repository root:

```
vivado -mode batch -source scripts/test_axis_sync_fifo.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. The test failed, as it should, with waiting output overwritten, and with `s_ready` going low one word late.

**Synthesis** (out of context, default parameters, 100 MHz constraint; not placed and routed):

| Resource | Used |
| --- | ---: |
| RAMB36 | 2 |
| LUT | 37 |
| Registers | 29 |

The setup slack was 8.8 ns. Eight lanes need 16 of the 216 RAMB36 blocks for their FIFOs.

## Hashing lane: `blake256_lane`

`rtl/blake256_lane.sv` hashes a sequence of messages, one block at a time (`PLAN.md` §6.3). It connects four modules and adds the chaining control:

stream → `axis_sync_fifo` → `blake256_block_assembler` → `blake256_compress` → digest register,

with `blake256_counter_gen` supplying `t`.

**Parameter:** `FIFO_DEPTH = 512`.

**Ports.**

| Signal | Direction | Width | Meaning |
| --- | --- | ---: | --- |
| `clk`, `resetn` | in | 1 | clock; synchronous reset, active low |
| `s_valid`, `s_ready` | in, out | 1 | handshake of the input stream |
| `s_data`, `s_last` | in | 128, 1 | header and data beats; last beat of a batch |
| `digest_valid`, `digest_ready` | out, in | 1 | handshake of the result |
| `digest` | out | 256 | hash of one message, word `h_i` at `[32*i +: 32]` |
| `digest_last` | out | 1 | digest of the last message of the batch |

**Starting a block.** The core accepts a block when the assembler offers one and the lane does not hold it back. The first block of a message starts from `IV`, later blocks from the previous `h_next`. On the same edge the counter advances and the flags of the block (`final`, `batch_last`) are stored, since the assembler moves on while the core works.

**Finishing a message.** When a final block is done, `h_next` is the digest:

| Condition | Meaning |
| --- | --- |
| `finished = pending or (done and final)` | a digest is waiting in `h_next` |
| `out_free = not digest_valid or digest_ready` | the digest register can be written |
| `hold_off = finished and not out_free` | keep `h_next`, start no block |

If the register is free, the digest moves and the next block can start in the same clock. Otherwise `pending` remembers the waiting digest. `hold_off` also covers the clock of `done` itself: the core is already idle then, and a new block would overwrite the stored flags. While the lane waits, the FIFO fills and finally `s_ready` goes low.

**Verification.** `rtl/tb/blake256_lane_tb.sv` uses a 16-word FIFO and sends two batches: the 12 golden messages of `PLAN.md` §2.4, padded in the testbench, and the 11 messages of `stream_in.mem`. It does this four times: without stalls, with input gaps, with a blocked digest output and with both. It checks all digests and `digest_last`, that a waiting digest does not change, and that without stalls a block starts every 31 clocks, also across message boundaries. Run it from the repository root:

```
vivado -mode batch -source scripts/test_blake256_lane.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. The test failed, as it should, with the next block held back only after `pending` was set (wrong digests), and with one clock lost after each digest (32 clocks between blocks).

**Synthesis** (one lane, out of context, default parameters, 100 MHz constraint; not placed and routed):

| Resource | Used |
| --- | ---: |
| LUT | 3622 |
| Registers | 2775 |
| RAMB36 | 2 |
| Latches | 0 |

The setup slack was 6.5 ns, with the longest path inside the compression core. Eight lanes were estimated at about 29 000 LUTs; the synthesis of the whole wrapper confirms this.

## Message distributor: `axis_msg_distributor`

`rtl/axis_msg_distributor.sv` sends whole messages of the input stream to the lanes in round-robin order (`PLAN.md` §6.3): message `k` goes to lane `k mod N_LANES`.

**Parameter:** `N_LANES = 8`.

**Ports.**

| Signal | Direction | Width | Meaning |
| --- | --- | ---: | --- |
| `clk`, `resetn` | in | 1 | clock; synchronous reset, active low |
| `s_axis_tdata`, `s_axis_tlast` | in | 128, 1 | input stream |
| `s_axis_tvalid`, `s_axis_tready` | in, out | 1 | handshake of the input stream |
| `lane_data`, `lane_last` | out | 128, 1 | shared by all lanes |
| `lane_valid`, `lane_ready` | out, in | `N_LANES` | one bit per lane |

**Operation.** The header of a message gives its number of blocks, so the module counts `4 * n_blocks` data beats and then moves its pointer to the next lane. Only the selected lane sees `valid`, and its `ready` is passed back to the input. The data path is combinational; only the pointer and the beat count are stored. The beat count is 34 bits wide, enough for any 32-bit `n_blocks`. The pointer is not reset between batches, so the digest collector has to keep the same order.

**Verification.** `rtl/tb/axis_msg_distributor_tb.sv` tests `N_LANES` = 1, 3 and 4 with the batch of `stream_in.mem`, sent twice per pass. The passes are: without stalls, with input gaps, with random lane readiness and with one lane closed for long times. It checks that each beat reaches the expected lane unchanged, that `ready` comes from that lane, and that without stalls one beat passes per clock. Run it from the repository root:

```
vivado -mode batch -source scripts/test_axis_msg_distributor.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. The test failed, as it should, with the pointer restarted after each batch, and with one beat counted short.

**Synthesis** (out of context, `N_LANES = 8`): 91 LUTs, 37 registers, no latches. Timing was not checked for this module on its own.

## Digest collector: `axis_digest_collector`

`rtl/axis_digest_collector.sv` reads the digests of the lanes in round-robin order and sends them on the output stream (`PLAN.md` §4.2 and §6.3).

**Parameter:** `N_LANES = 8`.

**Ports.**

| Signal | Direction | Width | Meaning |
| --- | --- | ---: | --- |
| `clk`, `resetn` | in | 1 | clock; synchronous reset, active low |
| `lane_valid`, `lane_ready` | in, out | `N_LANES` | handshake, one bit per lane |
| `lane_digest` | in | `256 * N_LANES` | digest of lane `i` at `[256*i +: 256]` |
| `lane_last` | in | `N_LANES` | last digest of the batch |
| `m_axis_tdata`, `m_axis_tkeep` | out | 128, 16 | output beat; all bytes valid |
| `m_axis_tvalid`, `m_axis_tready` | out, in | 1 | handshake of the output stream |
| `m_axis_tlast` | out | 1 | last beat of the batch |

**Operation.** The module waits for the lane its pointer selects, even if other lanes have finished earlier, so digest `k` belongs to message `k`. It sends `h0..h3` and then `h4..h7`, each word byte-swapped so that memory holds the standard digest byte string. The lane is acknowledged with the second beat, and `tlast` is set on that beat if the digest is marked last. The pointer starts at the same lane as in the distributor and is not reset between batches.

No data is stored, since a lane holds its digest until it is acknowledged. As a result, `m_axis_tready` reaches combinationally into the control logic of the lanes. In the synthesis of the wrapper this path is not the longest one.

**Verification.** `rtl/tb/axis_digest_collector_tb.sv` tests `N_LANES` = 1, 3 and 4 with models of the lanes that offer the digests of `stream_out.mem`, two batches per pass. The passes are: all lanes ready at once, lanes finishing at random times, output backpressure and both. It checks every beat and `tlast`, that only the current lane is acknowledged, that a waiting beat does not change, and that without delays one beat passes per clock. Run it from the repository root:

```
vivado -mode batch -source scripts/test_axis_digest_collector.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`. The test failed, as it should, without the byte swap, and with `tlast` set on both beats.

**Synthesis** (out of context, `N_LANES = 8`): 544 LUTs, mostly the multiplexer that selects one of eight digests, 15 registers, no latches. Timing was not checked for this module on its own.

## Top level: `blake256_stream_wrapper`

`rtl/blake256_stream_wrapper.v` is the top of the accelerator (`PLAN.md` §6.3): an AXI4-Stream input for headers and padded blocks and an AXI4-Stream output for digests. It contains structure only: one `axis_msg_distributor`, `N_LANES` instances of `blake256_lane` and one `axis_digest_collector`. It is plain Verilog so that the block design can use it as a module reference.

**Parameters:** `N_LANES = 8`, `LANE_FIFO_DEPTH = 512`.

**Ports:** `clk`, `resetn`, `s_axis_*` and `m_axis_*` (`tdata` 128 bits, `tkeep`, `tvalid`, `tready`, `tlast`). `s_axis_tkeep` is not used, since every beat is full. The `X_INTERFACE` attributes tie both streams to `clk` and mark `resetn` as active low.

**Verification.** `rtl/tb/blake256_stream_wrapper_tb.sv` tests 1, 2 and 8 lanes with a 16-word lane FIFO, so that the 1 KB message is larger than the FIFO. It sends batches of 1, 7, 8, 9 and 12 golden messages and the batch of `stream_in.mem`, without stalls, with input gaps, with output backpressure and with both. It checks every output beat, `tlast` and `tkeep`. A further instance with 8 lanes and the default FIFO measures the throughput. Run it from the repository root:

```
vivado -mode batch -source scripts/test_blake256_stream_wrapper.tcl
```

Result in xsim (Vivado 2024.1): `TEST PASSED`, after the scheduler fix described above.

**Throughput in simulation** (8 lanes, 64 messages of 1 KB, no stalls, ideal source and sink):

| Measure | Value |
| --- | ---: |
| Input beats | 4416 |
| Clocks from first input to last digest | 4884 |
| Steady state: clocks for 2720 data beats | 2760 |

In steady state the input is busy in every clock and the headers take the difference, so the stream limits the rate, not the lanes. From the measured total, 64 KB of message data in 48.84 us at 100 MHz is about 1340 MB/s for this batch, including start-up and drain (calculated; DMA and software overheads are not included).

**Block design check.** As a module reference, Vivado recognised `s_axis` and `m_axis` as 16-byte AXI4-Stream interfaces, both associated with `clk`, with `resetn` active low.

**Synthesis** (out of context, 8 lanes, 100 MHz constraint; not placed and routed):

| Resource | Used | Share of device |
| --- | ---: | ---: |
| LUT | 29 588 | 42 % |
| Registers | 22 246 | 16 % |
| RAMB36 | 16 | 7 % |
| Latches | 0 | - |

The setup slack was 6.5 ns, with the longest path inside a compression core.

## Running all testbenches: `scripts/test_all.sh`

`scripts/test_all.sh [jobs]` runs every `scripts/test_*.tcl` in its own Vivado process, 3 at a time by default, with the logs in `build/test_all/<test>/`. It prints a summary and returns a non-zero code if any test failed. All 11 tests passed; with a rotation in `blake256_g` deliberately broken, the five tests that include that module failed.

## Full build: `scripts/build.tcl`

```
vivado -mode batch -source scripts/build.tcl                    # 8 lanes: blake256.bit
vivado -mode batch -source scripts/build.tcl -tclargs 1         # 1 lane:  blake256_n1.bit
```

The script creates the project and the block design of `PLAN.md` §6.4 (PS, AXI DMA with 128-bit streams, two SmartConnects, reset and the accelerator), runs synthesis, implementation and bitstream generation, and copies the bitstream, the hardware handoff and the reports to `deployment/`. It fails if a run does not finish, if timing is not met or if the PL clock is wrong. Without a board preset the default clock source gave 96.97 MHz instead of 100, so the clock is taken from the IOPLL (99.999 MHz).

**Implementation results** (placed and routed, Vivado 2024.1):

| | 8 lanes | 1 lane |
| --- | ---: | ---: |
| LUT | 33 706 (48 %) | 8 306 (12 %) |
| Registers | 29 947 | 10 475 |
| Setup slack at 100 MHz | 3.28 ns | 3.82 ns |
| Hold slack | 0.010 ns | 0.011 ns |

The 2 and 4 lane variants have not been built yet.

# PYNQ driver and demo

`sw/pynq/blake256_accel.py` pads the messages with the functions of `sw/model/`, adds the headers, starts the receive and then the send channel, and waits with a timeout. Batches that do not fit into one transfer are split at message boundaries. `frame_uniform` frames messages of equal length without a Python loop. `sw/pynq/demo.ipynb` runs the golden checks and a stress test.

## First measurements on the board

8 lanes, PL clock 99.999 MHz, messages of 1024 bytes, one DMA transfer per batch, best of 5 runs. MB/s counts message bytes. *PL only* is the DMA transfer of a prepared buffer; *whole system* also includes framing on the PS and copying the digests.

**Correctness:** the 12 golden vectors (alone and in mixed batches) and the batch of `stream_in.mem` matched; the largest batch of 60 787 messages matched the numpy model and stayed correct in 50 further repetitions (3.11 GB hashed).

| Messages | PL only, ms | MB/s | Whole system, ms | MB/s |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 0.381 | 2.7 | 0.739 | 1.4 |
| 16 | 0.405 | 40.5 | 0.753 | 21.8 |
| 256 | 0.762 | 343.8 | 1.306 | 200.7 |
| 4096 | 6.502 | 645.1 | 11.511 | 364.4 |
| 60787 | 91.091 | 683.3 | 155.287 | 400.8 |

**Observations.**

- For small batches a fixed overhead dominates: about 0.38 ms for the DMA transfer alone and 0.74 ms for the whole system.
- For the largest batch the PS part (mainly framing) takes 64 ms of 155 ms, about 41 %.
- The numpy model needed 15.9 s for the same 60 787 messages (one run, in chunks of 8192), about 100 times the whole-system time. This is **not** the required baseline: the optimized C version is still missing.

**Open point: PL-only throughput is about half of the estimate.** The input buffer of 64 MiB took 91 ms, about 737 MB/s or 2.2 clocks per 128-bit beat. The stream could carry 1600 MB/s, and the simulation with an ideal source reached one beat per clock in steady state, so the limit is probably outside the accelerator, in the path from DDR through HP0 and the DMA. This has not been investigated. Candidates to check are the DMA burst size (left at its default) and the data width of the HP0 port at run time. A run with the 1-lane bitstream has not been recorded.

## TODO

- [ ] **Keep the repository layout on the board.** `scripts/deploy.sh` copies everything into one flat folder and `sw/pynq/demo.ipynb` expects that, so the notebook does not run from `sw/pynq/` in a plain clone, and it does not load the bitstream from `deployment/` as `spec.md` §3.4 words it. Fix: `deploy.sh` keeps the folders (`sw/model/`, `sw/pynq/`, `deployment/`, `data/`), and the notebook finds the repository root and loads `deployment/blake256.bit`.

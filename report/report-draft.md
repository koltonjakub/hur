# Software model

BLAKE-256 (salt = 0) in Python, in `sw/model/`.

- `blake256.py`: the algorithm in the order of `blake.pdf` §2.1: constants, compression function, padding and iteration. The compression code is shared by the single-message version and the numpy batch version (equal-length messages).
- `timing.py`: `perf_counter_ns` stopwatch for per-stage times; keeps the fastest of several runs and subtracts its own overhead.
- `profile_stages.py`: measures padding, parsing, initialization, rounds, finalization and output, for several message sizes and batch sizes.
- `test_model.py`: checks digests against `blake.pdf` Appendix C.1 and `PLAN.md` §2.4, and batch against scalar for lengths 0–300.
- `gen_vectors.py`: writes deterministic testbench vectors (`.mem`) to `rtl/tb/data/`.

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

# BLAKE-256 batch accelerator on AUP-ZU3: implementation plan

Sources: `spec.md` (course requirements), `blake.pdf` (BLAKE v1.3; section numbers below refer to it).

Contents: 1 Decisions · 2 Algorithm contract · 3 Architecture and diagrams · 4 Data formats · 5 PS software · 6 PL modules · 7 Testbenches · 8 Scripts · 9 Measurements and analysis · 10 Work packages · 11 Pitfalls

Numbers are labelled by origin:
- **[proto]**: obtained from a throwaway prototype of the compression core (xsim and out-of-context place and route, Vivado 2024.1) or from a simple cycle model. The prototype is not in the repository.
- **[calc]**: arithmetic from the design parameters.
- **[est]**: an estimate. Replace it with a measurement in the report.

---

## 1. Decisions

### 1.1 Settle these with the instructor first

1. **Topic approval.** BLAKE is not on the topic list, and the project is titled as *image processing* acceleration ("choose a simple vision algorithm"). An own topic must be multi-stage, make the HW/SW split a real decision, and be verifiable bit-exactly. Proposed framing: **image tile fingerprinting for tamper/change detection**. An image is cut into tiles, every tile is hashed with BLAKE-256, and the digests are compared with reference digests to produce a map of changed tiles. The hardware is a general BLAKE-256 batch engine, so the framing affects only the PS demo.
2. **Tool version.** The spec asks for Vivado 2024.2; this machine has 2024.1. Get 2024.1 accepted or install 2024.2. Scripts must not hard-code the version.

### 1.2 Fixed design decisions

| Topic | Decision | Reason |
|---|---|---|
| Hash | BLAKE-256, 14 rounds, salt = 0 | "Tweaked" final version. Not BLAKE2s, not the 10-round BLAKE-32 |
| Padding | **PS** | Data is copied into the DMA buffer anyway; padding only adds a few tail bytes. In PL it would need byte-level alignment logic |
| Counter `t` | **PL**, from the message length | Otherwise every 64-byte block would need its own metadata |
| Compression | **PL** | About 1820 32-bit operations per block, no memory accesses, four G functions run in parallel |
| Endianness | **PL** | Byte swap is only wiring |
| Parallelism | `N_LANES` independent lanes, default **8**, one message per lane | Blocks of one message are chained and cannot run in parallel; messages in a batch can |
| Core | 4 G units, one half-round per clock ([4G], section 3.2.1) | 31 clocks per block; 8 lanes match one 128-bit stream |
| Transfer | AXI DMA simple mode, MM2S and S2MM, 128 bit, via HP0 | Same flow as the labs |
| Batch metadata | One 16-byte header before each message | Variable lengths per batch, no AXI-Lite register block |
| Clock | One domain, `pl_clk0` = 100 MHz | Required by the spec for measurements |
| Part | `xczu3eg-sfvc784-2-e`, no board part | Same as the existing lab projects |

---

## 2. Algorithm contract

Every implementation (Python, C, RTL) must follow this section exactly.

### 2.1 Constants (section 2.1.1)

```
IV = 6A09E667 BB67AE85 3C6EF372 A54FF53A 510E527F 9B05688C 1F83D9AB 5BE0CD19
C  = 243F6A88 85A308D3 13198A2E 03707344 A4093822 299F31D0 082EFA98 EC4E6C89
     452821E6 38D01377 BE5466CF 34E90C6C C0AC29B7 C97C50DD 3F84D5B5 B5470917

SIGMA[0] =  0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15
SIGMA[1] = 14 10  4  8  9 15 13  6  1 12  0  2 11  7  5  3
SIGMA[2] = 11  8 12  0  5  2 15 13 10 14  3  6  7  1  9  4
SIGMA[3] =  7  9  3  1 13 12 11 14  2  6  5 10  4  0 15  8
SIGMA[4] =  9  0  5  7  2  4 10 15 14  1 11 12  6  8  3 13
SIGMA[5] =  2 12  6 10  0 11  8  3  4 13  7  5 15 14  1  9
SIGMA[6] = 12  5  1 15 14 13  4 10  0  7  6  3  9  2  8 11
SIGMA[7] = 13 11  7 14 12  1  3  9  5  0 15  4  8  6  2 10
SIGMA[8] =  6 15 14  9 11  3  0  8 12  2 13  7  1  4 10  5
SIGMA[9] = 10  2  8  4  7  6  1  5 15 11  9 14  3 12 13  0
```

### 2.2 Compression `h' = compress(h, m, t)` with salt 0

- **Init:** `v0..7 = h0..7`, `v8..11 = C0..3`, `v12 = t0^C4`, `v13 = t0^C5`, `v14 = t1^C6`, `v15 = t1^C7`. `t0` is the **low** and `t1` the high 32 bits of `t`.
- **14 rounds**, round `r` using `s = SIGMA[r mod 10]`:
  - column step: `G0(v0,v4,v8,v12) G1(v1,v5,v9,v13) G2(v2,v6,v10,v14) G3(v3,v7,v11,v15)`
  - diagonal step: `G4(v0,v5,v10,v15) G5(v1,v6,v11,v12) G6(v2,v7,v8,v13) G7(v3,v4,v9,v14)`
- **`G_i(a,b,c,d)`**, additions modulo 2^32, `x = m[s[2i]] ^ C[s[2i+1]]`, `y = m[s[2i+1]] ^ C[s[2i]]`:

```
a = a+b+x;  d = (d^a)>>>16;  c = c+d;  b = (b^c)>>>12
a = a+b+y;  d = (d^a)>>>8;   c = c+d;  b = (b^c)>>>7
```

- **Finalize:** `h'[i] = h[i] ^ v[i] ^ v[i+8]`.

### 2.3 Padding and counter (section 2.1.3), byte-aligned messages of `L` bytes

- `n_blocks = (L + 8) // 64 + 1`
- Zero-fill `64*n_blocks` bytes, copy the message, then **OR** `0x80` into byte `L`, **OR** `0x01` into byte `64*n_blocks - 9`, and write `8*L` as 64-bit **big-endian** into the last 8 bytes. The two ORs hit the same byte when `L mod 64 = 55`, giving `0x81`.
- With `l = 8*L`, block `i` uses `t = min(512*(i+1), l)` if `512*i < l`, otherwise `t = 0`. A block with only padding therefore has `t = 0`.

### 2.4 Golden vectors

The two marked rows come from Appendix C.1. The others were generated by a Python model that reproduces both. `ramp(L)` means byte `i` = `i & 0xFF`.

| Message | Blocks | `t` of last two blocks | Digest |
|---|---|---|---|
| 1 zero byte (**PDF**) | 1 | 8 | `0ce8d4ef4dd7cd8d62dfded9d4edb0a774ae6a41929a74da23109e8f11139c87` |
| 72 zero bytes (**PDF**) | 2 | 512, 576 | `d419bad32d504fb7d44d460c42c5593fe544fa4c135dec31e21bd9abdcc22d41` |
| empty | 1 | 0 | `716f6e863f744b9ac22c97ec7b76ea5f5908bc5b2f67c61510bfc4751384ea7a` |
| `abc` | 1 | 24 | `1833a9fa7cf4086bd5fda73da32e5a1d75b4c3f89d5c436369f9d78bb2da5c28` |
| ramp(54) | 1 | 432 | `6df0b232d9b4e86db83389705549c7f562b0700f7832d8a45062c7a87f550b59` |
| ramp(55) | 1 | 440 | `d7ec78bc615d99e41d371cf6401449969144b5f789bde014a9aeafd8987257f2` |
| ramp(56) | 2 | 448, 0 | `26ca422697c9fabc642129b1a5669be07fb0a3c31f14f1c7859e048ad5958e44` |
| ramp(64) | 2 | 512, 0 | `4432b2c1e983b0c326583516920f3949c2acf5d85a99353601228cab40c867bc` |
| ramp(65) | 2 | 512, 520 | `106cdd00dc14e257b1130d026b9fcc2c5ecbaae08fec13af0002ad6054c7bbd5` |
| ramp(119) | 2 | 512, 952 | `7271691baf3f4ea7795006522897316eccd614816fa4fe10c546c11e882ac016` |
| ramp(120) | 3 | 960, 0 | `6b4831d9c2ab2403b17ce7063f804ce559db6951563678294acd9a0a418bab35` |
| ramp(1024) | 17 | 8192, 0 | `5b777ed91075b5af6c9e00fe8d441536d83ea44a250d3b5bc5b70294c002505e` |

Appendix C.1 also lists `v` after rounds 1, 2, 5, 10 and 14. Use those values to locate a bug.

---

## 3. Architecture

### 3.1 System component diagram (UML)

![System](report/diagrams/blake256_system.svg)

Source: `report/diagrams/blake256_system.puml`

### 3.2 Accelerator component diagram (UML)

![Accelerator](report/diagrams/blake256_accelerator.svg)

Source: `report/diagrams/blake256_accelerator.puml`

Both are PlantUML component diagrams. Arrows run from the driver of an interface to its consumer. Update the source and re-render whenever a port changes.

### 3.3 Interfaces

| From | To | Protocol | Width | Content |
|---|---|---|---|---|
| PS `M_AXI_HPM0_FPD` | `smartconnect_ctrl` → DMA `S_AXI_LITE` | AXI4 → AXI4-Lite | 32 | DMA registers |
| DMA `M_AXI_MM2S`, `M_AXI_S2MM` | `smartconnect_data` → PS `S_AXI_HP0_FPD` | AXI4 | 128 | DDR reads / writes |
| DMA `M_AXIS_MM2S` | wrapper `s_axis` | AXI4-Stream | 128 | Headers and padded blocks |
| Wrapper `m_axis` | DMA `S_AXIS_S2MM` | AXI4-Stream | 128 | Digests, TLAST at batch end |
| Distributor | lane *i* | valid/ready | 128 + last | Whole messages |
| Lane *i* | collector | valid/ready | 256 + last | One digest |

### 3.4 Data flow of one batch

1. PS writes `header, blocks, header, blocks, ...` to `in_buf`.
2. PS arms S2MM for `32*N` bytes, then starts MM2S for the whole input.
3. The distributor sends message `k` to lane `k mod N_LANES`.
4. Each lane buffers its messages, generates `t`, compresses block by block and holds the digest.
5. The collector reads lanes in the same order, so digest `k` belongs to message `k`. It asserts TLAST on the last beat of the batch, which completes S2MM.

### 3.5 Lane count and FIFO depth

- Lane rate: `64 B / 31 clk * 100 MHz = 206 MB/s`; 8 lanes give 1652 MB/s [calc, 31 clk from proto].
- Stream rate: `16 B * 100 MHz = 1600 MB/s`; with headers the block payload is `1600 * 4B/(4B+1)` for `B` blocks per message [calc].

Modelled rate in MB/s of padded blocks, 512-beat lane FIFOs, ideal DMA [proto cycle model]:

| Padded message | 1 lane | 2 lanes | 4 lanes | 8 lanes |
|---|---|---|---|---|
| 64 B | 206 | 413 | 825 | 1276 |
| 256 B | 206 | 413 | 825 | 1501 |
| 1 KB | 206 | 413 | 825 | 1570 |
| 8 KB | 206 | 413 | 822 | 1563 |
| 16 KB | 206 | 410 | 416 | 416 |
| 64 KB | 206 | 236 | 236 | 236 |

**Main limitation:** messages arrive one after another, so a lane FIFO must hold most of a message for the other lanes to be fed in time. With 512 beats (8 KB) full parallelism holds up to about 8 KB per message; beyond that throughput falls towards one lane. Tiles of 1–4 KB fit well. This belongs in the report.

**Resources:** one compression core used about 3200 LUTs and 1800 FFs and met a 5 ns clock out of context [proto], so 100 MHz has a large margin. Eight lanes with control and FIFOs: roughly 30k of 70,560 LUTs and 32 of 216 BRAM36, plus DMA and interconnect [est].

---

## 4. Data formats

### 4.1 Input buffer (MM2S)

For each message, contiguous and 16-byte aligned:

| Offset | Size | Field | Encoding |
|---|---|---|---|
| 0 | 8 | `len_bits` = 8·L | little-endian u64 |
| 8 | 4 | `n_blocks` (≥ 1) | little-endian u32 |
| 12 | 4 | `msg_id`, debug only, ignored by PL | little-endian u32 |
| 16 | 64·n_blocks | padded message | plain bytes |

In PL the header is therefore `len_bits = tdata[63:0]`, `n_blocks = tdata[95:64]`. **The header is not byte-swapped; message words are.**

### 4.2 Byte and word order

- DMA puts the lowest-address byte in `tdata[7:0]`.
- BLAKE words are big-endian. Payload beat `k` (0..3) gives `m[4k+j] = bswap32(tdata[32*j +: 32])`, `j = 0..3`.
- Digest beat 0 carries `h0..h3`, beat 1 `h4..h7`, each byte-swapped into `tdata[32*j +: 32]`. The memory then holds the standard digest byte string.
- **RTL rule:** every multiword bus is a flat vector with word `i` at `[32*i +: 32]`. Do not use ascending packed ranges such as `[0:15][31:0]` (see chapter 11).

### 4.3 Output buffer and sizes

- `32*N` bytes in message order; view it as `uint8` of shape `(N, 32)`.
- DMA length register: 26 bits, so one transfer is at most `2^26 - 1` bytes. The driver splits larger batches at message boundaries.

---

## 5. PS software

### 5.1 `sw/model/`: reference model

| File | Content |
|---|---|
| `blake256_ref.py` | Direct, readable scalar implementation of chapter 2. Defines correctness; never benchmarked as the baseline |
| `blake256_np.py` | numpy version vectorized **over the batch**: state is 16 `uint32` arrays of length N, processed block index by block index. Handle mixed lengths by grouping messages with equal `n_blocks` |
| `blake256.c`, `blake256_c.py` | C compression with `-O3`, loaded with `ctypes`, compiled on the board. This plays the role OpenCV/BLAS plays in other topics and is the **main CPU baseline** |
| `stages.py` | Separately timed stages, below |
| `gen_vectors.py` | Testbench vectors, section 7.2 |
| `test_model.py` | Checks all three implementations against section 2.4 and against each other on random lengths 0..300 |
| `profile.py` | Stage timings for section 4.1 of the spec |

Stages: `S1` load / convert image → `S2` cut into tiles → `S3` pad and add headers → `S4` hash → `S5` compare digests and draw the change map.

Requirements for `S3`:
- `frame_batch(messages)` handles a list of arbitrary byte strings.
- `frame_uniform(array2d)` handles `(N, L)` arrays without a Python loop over messages. It builds the constant header and padding once and writes data by slice assignment.
- Both can write directly into a supplied DMA buffer, avoiding an extra copy.

Only `S4` moves to PL. `S1`, `S2` and `S5` are cheap or already optimized, and `S3` coincides with the copy into the DMA buffer. Confirm this with the profile rather than assuming it.

### 5.2 `sw/pynq/`: accelerated version

`blake256_accel.py`, class `Blake256Accel`:

| Method | Behaviour |
|---|---|
| `__init__(bitfile, max_in_bytes, max_msgs)` | Load the overlay, set `Clocks.fclk0_mhz = 100`, read it back, allocate reusable CMA buffers |
| `hash_batch(messages)` | Frame, transfer, return `(N, 32)` digests; splits oversized batches |
| `hash_uniform(array2d)` | Same, using the vectorized path |
| `run_prepared(n_bytes, n_msgs)` | DMA only: arm receive, start send, wait for both. Used for PL-only timing |
| `close()` | Free the buffers |

Rules:
- Start the receive channel before the send channel.
- Pass explicit byte counts, since buffers are usually only partly used.
- Implement a timeout by polling channel state. On timeout, report the DMA status registers and reload the overlay before continuing.
- Reject an empty batch; accept an empty *message*.
- Reuse `stages.py` for everything that stays on PS.

`verify.py` (or first notebook part) compares hardware with the model bit-exactly for:
- every golden vector, both alone and in one mixed batch,
- all lengths 0..200 in one batch,
- all-zero and all-0xFF tiles,
- batch sizes 1, 7, 8, 9 and a large one (around the lane count),
- one message larger than the lane FIFO, e.g. 64 KB,
- two batches in a row without reloading,
- real images.

`demo.ipynb` hashes an image's tiles, alters a few pixels, hashes again and overlays the changed tiles. `benchmark.py` implements chapter 9.

---

## 6. PL design

### 6.1 Common rules

- SystemVerilog, except the top wrapper, which must be Verilog (`.v`) to be used as a block design module reference.
- One clock `clk`, synchronous active-low reset `resetn`. Reset control and valid bits; data registers need no reset.
- Valid/ready: transfer when both are high; once valid is high, keep valid and data stable until accepted; valid must not wait for ready.
- Shared constants and `bswap32` go in `blake256_pkg.sv`. It is a package, not a module, and is tested through its users.

### 6.2 Hierarchy

```
blake256_stream_wrapper.v
├── axis_msg_distributor.sv
├── blake256_lane.sv                 x N_LANES
│   ├── axis_sync_fifo.sv
│   ├── blake256_block_assembler.sv
│   ├── blake256_counter_gen.sv
│   └── blake256_compress.sv
│       ├── blake256_msg_sched.sv
│       └── blake256_round_step.sv
│           └── blake256_g.sv        x 4
└── axis_digest_collector.sv
```

### 6.3 Modules

**`blake256_g`**: combinational G function.
- In: `a b c d x y` (32 each). Out: `a_o b_o c_o d_o`.
- `x` and `y` already contain message XOR constant. Write `a+b+x` as one expression so synthesis can use a ternary adder.

**`blake256_round_step`**: combinational half-round.
- In: `v[511:0]`, `mc[255:0]`, `diag`. Out: `v_next[511:0]`.
- Four G units. G unit `i` takes `v[i], v[4+i], v[8+i], v[12+i]` for a column step, and `v[i], v[4+(i+1)%4], v[8+(i+2)%4], v[12+(i+3)%4]` for a diagonal step. Results return to the positions they were read from.
- `mc` word `2i` is `x` and word `2i+1` is `y` of unit `i`.

**`blake256_msg_sched`**: message selection with **registered** output.
- In: `clk`, `m[511:0]`, `step[4:0]` (0..27). Out: `mc[255:0]`, one clock later.
- `round = step/2`, `s = SIGMA[round mod 10]`, first index `p = 2i + (step odd ? 8 : 0)`; `x = m[s[p]]^C[s[p+1]]`, `y = m[s[p+1]]^C[s[p]]`.
- Compute `round mod 10` as a compare and subtract. The register keeps the wide multiplexer out of the G path.

**`blake256_compress`**: one block compression.
- In: `start_valid`, `h[255:0]`, `m[511:0]`, `t[63:0]`. Out: `start_ready`, `done` (one-clock pulse), `h_next[255:0]`, stable until the next block finishes.
- FSM and timing, counted in clock edges:

| Edge | Action |
|---|---|
| 0 | Accept: latch `m`, `h`; load the initial `v` |
| 1 | Schedule register captures step 0 |
| 2–29 | 28 half-rounds: `v <= v_next`; scheduler prefetches the next step |
| 30 | `h_next <= h ^ v[0..7] ^ v[8..15]`, `done <= 1` |
| 31 | Next block may be accepted |

- Required period: **31 clocks**, confirmed in the prototype. At 33 or more, 8 lanes no longer keep up with the stream.

**`blake256_counter_gen`**: counter `t`.
- In: `msg_start`, `len_bits[63:0]`, `advance`. Out: `t[63:0]`, valid for the current block.
- Keep `remaining` and `base`. If `remaining = 0`, `t = 0`; if `remaining >= 512`, `t = base + 512`; otherwise `t = base + remaining`. On `advance` subtract/add 512, with `remaining` clamped at 0.

**`axis_sync_fifo`**: single-clock FIFO.
- Parameters `DATA_W = 129`, `DEPTH = 512`. Valid/ready on both sides, first-word fall-through, full throughput.
- Infer BRAM (`ram_style = "block"`) and add an output register stage to hide the read latency.

**`blake256_block_assembler`**: stream to blocks.
- In: 128-bit stream plus `last`. Out: `msg_start`, `len_bits`; `block_valid/ready`, `block[511:0]`, `block_first`, `block_final`, `batch_last`.
- States: `HEADER` (consume one beat, latch `n_blocks`, pulse `msg_start`) → `COLLECT` (four byte-swapped beats) → `OFFER` (hold until accepted) → `COLLECT` or, after the final block, `HEADER`.
- Collecting runs while the core compresses the previous block. This overlap is required to reach the 31-clock period.

**`blake256_lane`**: complete hashing of a sequence of messages.
- In: 128-bit stream plus `last`. Out: `digest_valid/ready`, `digest[255:0]`, `digest_last`.
- Instantiates the four units above and holds the chaining control: core input `h` is `IV` when `block_first`, otherwise `h_next`.
- When a final block finishes, move `h_next` to the digest register. If that register is still occupied, set `pending` and start no new block until it moves. A free register must cost no extra clock.
- Latch `block_final` and `batch_last` when a block starts; use the latched copies at `done`.

**`axis_msg_distributor`**: parameter `N_LANES`.
- In: `s_axis`. Out: shared data/last, plus `lane_valid[N_LANES]`, `lane_ready[N_LANES]`.
- On a header, forward it and load `beats_left = 4*n_blocks`. After the last payload beat, advance the lane pointer modulo `N_LANES`. The pointer is not reset between batches.
- `s_axis_tready` is the ready of the selected lane.

**`axis_digest_collector`**: parameter `N_LANES`.
- In: per-lane digest valid/data/last. Out: `m_axis` with `tkeep = 16'hFFFF`.
- Wait for the pointed-to lane, send beats 0 and 1 byte-swapped, acknowledge the lane, advance. TLAST only on beat 1 of a digest marked `last`. Uses the same starting lane and order as the distributor, also not reset between batches.

**`blake256_stream_wrapper`**: Verilog top.
- Parameters `N_LANES` (1, 2, 4, 8), `LANE_FIFO_DEPTH`. Ports: `clk`, `resetn`, `s_axis_*`, `m_axis_*` (tdata, tkeep, tvalid, tready, tlast).
- Structure only: distributor, `generate` loop of lanes, collector.
- Use standard AXI-Stream port names and the `X_INTERFACE_INFO` / `X_INTERFACE_PARAMETER` attributes (`ASSOCIATED_BUSIF`, `ASSOCIATED_RESET`), following `mvu_stream_wrapper.v` from the labs.

### 6.4 Block design

| Cell | Key settings |
|---|---|
| `zynq_ultra_ps_e_0` | `M_AXI_GP0` on, GP1/GP2 off, `S_AXI_GP2` (= HP0) on at 128 bit, PL0 100 MHz |
| `axi_dma_0` | No scatter-gather, length width 26, all data widths 128, no unaligned transfer support |
| `smartconnect_data` | 2 slaves, 1 master |
| `smartconnect_ctrl` | 1 slave, 1 master |
| `proc_sys_reset_0` | From `pl_resetn0`; peripheral reset to DMA and wrapper, interconnect reset to SmartConnects |
| `blake256_stream_wrapper_0` | `N_LANES`, `LANE_FIFO_DEPTH` |

All clock pins connect to `pl_clk0`, including the PS `maxihpm0_fpd_aclk` and `saxihp0_fpd_aclk`. DMA interrupts stay unconnected; the driver polls.

---

## 7. Testbenches

### 7.1 Common rules

- One `rtl/tb/<module>_tb.sv` per module, self-checking.
- Count errors and checks. Print exactly one final line, `TEST PASSED` or `TEST FAILED (<errors>)`. Zero executed checks is a failure.
- Watchdog: a hang must end in `TEST FAILED`.
- On mismatch print index, expected and actual value.
- Drive inputs away from the active clock edge (or through a clocking block).
- Streaming tests run three ways: no stalls, random input gaps, random output backpressure. Use a fixed, printed seed.
- Check protocol stability on outputs: data unchanged while valid and not ready.

### 7.2 Vectors from `gen_vectors.py`

- Fixed seed, deterministic output in `rtl/tb/data/`, small enough to commit.
- Word files hold one 32-bit word per line, word 0 first. Stream files hold one 128-bit beat per line as a 32-digit hex number with memory byte 0 in the **lowest** digits.
- Expected values always come from `blake256_ref.py`, never from RTL output.

### 7.3 Testbench per module

| Testbench | Stimulus | Checks |
|---|---|---|
| `blake256_g_tb` | ~1000 random vectors; all zeros; all ones (carry wrap) | Four outputs against vectors |
| `blake256_msg_sched_tb` | Two random messages, steps 0..27; one message with `m[i] = i` | `mc` exactly one clock later; steps 20–27 repeat permutations 0–3 |
| `blake256_round_step_tb` | Every half-round of a real compression, plus random states with both `diag` values | Full `v_next`. Include the PDF state after round 1 |
| `blake256_compress_tb` | Both PDF messages, random `h/m/t`, `t` above 2^32; back-to-back starts | `h_next`; **period of 31 clocks**; `h_next` stable; no start accepted while busy |
| `blake256_counter_gen_tb` | Lengths in bytes 0, 1, 55, 56, 63, 64, 65, 119, 120, 128, 1024; one length above 2^32 bits | `t` per block, including zero for padding-only blocks |
| `axis_sync_fifo_tb` | Fill, drain, simultaneous read/write, random traffic, small `DEPTH` | Order against a queue; full/empty behaviour; one beat per clock; exactly `DEPTH` or documented capacity |
| `blake256_block_assembler_tb` | Messages of 1, 2, 3 blocks with stalls | Byte order, `len_bits`, `first`/`final`/`batch_last`, one `msg_start` per message |
| `blake256_lane_tb` | All golden vectors in sequence; blocked digest output | Digests, order, `digest_last`; nothing lost while output is blocked; 31-clock period inside a long message |
| `axis_msg_distributor_tb` | `N_LANES` = 1, 3, 4; mixed lengths; one lane stalled | Each lane gets whole messages in round-robin order; pointer continues across batches |
| `axis_digest_collector_tb` | Digests becoming ready out of order; backpressure | Output in lane order, two beats each, byte order, TLAST only at batch end |
| `blake256_stream_wrapper_tb` | Full batches as DMA would send them, `N_LANES` = 1, 2, 8: golden batch; message counts 1, 7, 8, 9; two batches in a row; one message larger than a reduced FIFO | Output stream and TLAST position; stall runs; prints clocks per batch for comparison with 3.5 |

For throughput, run the wrapper with `N_LANES = 8`, 64 messages of 1 KB and no stalls. Expect about 98% of stream rate in steady state; allow for start-up and drain in the threshold.

---

## 8. Scripts

General rules for all Tcl scripts:
- Derive the repository root from `[info script]`; must work from any current directory.
- Write only to `build/` and, for `build.tcl`, `deployment/`.
- Safe to run repeatedly.
- In batch mode, exit with a non-zero code on failure.

### 8.1 `scripts/sim_common.tcl`

Shared procedures so the test scripts stay a few lines long. `run_tb <tb_name> <rtl_files> <data_files>` should:
1. Create a temporary project in `build/sim/<tb_name>` for the part.
2. Add the RTL files, package first; add the testbench and `.mem` files to `sim_1` (as memory files, so `$readmemh` finds them by plain name).
3. Set the testbench as simulation top, launch the simulation, `run all`.
4. Read the simulation log. Pass only if it contains `TEST PASSED` and not `TEST FAILED`. A compile error or missing log is a failure.
5. In batch mode, close and exit with the result. In GUI mode, leave the simulation open.

### 8.2 `scripts/test_<module>.tcl`

One per module (11 files), each sourcing `sim_common.tcl` and listing only the files its module needs. Names match the modules exactly: `test_blake256_g.tcl`, `test_blake256_msg_sched.tcl`, and so on.

### 8.3 `scripts/test_all.sh`

Convenience runner: starts the `test_*.tcl` scripts as separate Vivado processes, at most a few at a time (memory), each with its own log directory. Prints a summary and returns non-zero if any failed. Projects are separate, so runs do not interfere.

### 8.4 `scripts/build.tcl`

Optional arguments through `-tclargs`: lane count (default 8). Structure it as procedures:
1. Print the Vivado version; warn, but do not stop, if it differs from the expected one.
2. Create `build/blake256` for the part.
3. Add `rtl/*.sv` and `rtl/*.v`, not `rtl/tb/`; update compile order. If `rtl/ip/` contains IP, register it as a repository. This design needs none.
4. Create the block design from 6.4. Reuse the PS, SmartConnect, reset and clock sections of the lab script `create_stream_bd.tcl`.
5. Assign addresses, validate, save.
6. Generate the HDL wrapper and set it as top.
7. Run synthesis and implementation through `write_bitstream`, `wait_on_run`, and check that both runs reached 100%.
8. Open the implemented design; write timing and utilization reports (also hierarchical). **Fail if WNS or WHS is negative.**
9. Copy to `deployment/` as `blake256.bit` and `blake256.hwh` (identical base names, required by PYNQ), plus the reports. For other lane counts use a suffix such as `blake256_n4`.

Locate the `.hwh` by searching under the project's generated sources, as its path varies between versions.

### 8.5 Other scripts

| Script | Purpose |
|---|---|
| `scripts/lint.sh` (optional) | `xvlog -sv` over all RTL as a quick syntax check |
| `scripts/deploy.sh` (optional) | Copy `deployment/`, `sw/` and `data/` to the board; address passed as an argument, no stored password |
| `sw/model/build_c.sh` | Compile the C baseline on the board |

### 8.6 Git

Add `deployment/` and `*.so` to `.gitignore` while working. For the final version remove the `deployment/` entry and commit the files that were actually measured, then tag `final`.

---

## 9. Measurements and analysis

### 9.1 What to measure

| Measurement | Method |
|---|---|
| Profile S1–S5 on PS | Best of several runs, several tile and image sizes |
| CPU baselines | C on one core (main), numpy batch; optionally C on four cores, reported separately |
| PL only | `run_prepared` on a prepared buffer |
| Whole system | Image in memory → S2, S3, transfer, S5 result |

Sweeps:
- batch size N = 1, 2, 4, … until the CMA or DMA limit, at 1 KB tiles,
- message size 64 B to 64 KB at a fixed total size, to show the FIFO effect from 3.5,
- lane count 1, 2, 4, 8, as separate bitstreams, with LUT/FF/BRAM use for each.

Report time, messages/s, MB/s of original data, images/s, and speed-up over the C baseline. State whether MB/s counts message bytes or padded bytes.

### 9.2 Theoretical limits at 100 MHz [calc]

| Element | Limit |
|---|---|
| One lane | 206 MB/s |
| 8 lanes | 1652 MB/s |
| MM2S stream | 1600 MB/s including headers |
| HP0 | 128 bit/clock per direction, 1600 MB/s each |
| S2MM | 32 B per message, far from its limit |

Worked example, 1024×768 grayscale image, 32×32 tiles: 768 messages of 17 blocks.
- Input: `768 * (1 + 68)` = 52,992 beats = **0.53 ms**.
- Lanes: `768/8 * 17 * 31` = 50,592 clocks = 0.51 ms.
- The stream is the narrower of the two, so PL time should be slightly above 0.53 ms plus DMA overhead.

### 9.3 Questions the report must answer

- Which element is the bottleneck for PL only, and which for the whole system? The likely answer for the whole system is S2/S3 on the PS. Verify it.
- Fit `time = overhead + N * time_per_message`. The overhead (Python, cache maintenance, DMA start) explains why PL loses for small N. Give the break-even N.
- Why does throughput fall for long messages?
- Can lanes be removed without loss? If the whole system is PS-bound, 4 lanes or fewer may give the same result.
- What would help: a higher clock (the core has timing margin), a second DMA on HP1 with more lanes, or tiling and padding in PL? Is it worth the resources?

---

## 10. Work packages

Each package can be given to a separate session together with this file. Finish a package only when its acceptance check passes, and commit after each one. In a two-person team, WP1, WP5 and WP7 suit one person and WP2–WP4 and WP6 the other.

| WP | Work | Depends on | Acceptance |
|---|---|---|---|
| 0 | Topic and tool approval; git identity; `.gitignore`; README skeleton | – | Instructor's written approval |
| 1 | `blake256_ref.py`, numpy, C, `test_model.py`, `gen_vectors.py` | 0 | All section 2.4 digests match in all three; vectors reproducible |
| 2 | `sim_common.tcl`, `blake256_pkg`, `blake256_g`, `msg_sched`, `round_step`, `compress` with tests | 1 | 4 testbenches pass; 31-clock period |
| 3 | `counter_gen`, `axis_sync_fifo`, `block_assembler`, `lane` with tests | 2 | Lane reproduces all golden vectors under stalls |
| 4 | Distributor, collector, wrapper with tests; `test_all.sh` | 3 | All 11 testbenches pass |
| 5 | `stages.py`, `profile.py`; profiling on the board | 1 | Stage table and HW/SW decision written |
| 6 | `build.tcl` | 4 | Fresh clone → `.bit`, `.hwh`, reports; no negative slack |
| 7 | PYNQ driver, `verify.py`, demo | 5, 6 | Every case in 5.2 bit-exact on the board |
| 8 | Benchmarks, lane variants, report | 7 | All of chapter 9 answered with measured data |
| 9 | README, division of work, AI use, final `deployment/`, tag | 8 | Spec checklist complete from a fresh clone |

Start with `N_LANES = 1` when bringing up the board, then move to 8.

Instructions for an implementing model:
- Implement only the assigned package. Do not change port names or formats from chapters 4 and 6; if one is wrong, report it and update this plan first.
- Never change an expected value to make a test pass.
- Keep RTL short and commented. The authors must be able to explain every line at the defense.

---

## 11. Pitfalls

| Pitfall | Consequence / prevention |
|---|---|
| `hashlib.blake2s` or a "BLAKE-32" implementation used as reference | Different algorithms. Only chapter 2 and the PDF vectors count |
| Concatenating ascending packed arrays `[0:N]` in SystemVerilog | In the prototype, xsim built a wrong initial state this way while the constants themselves were right. Use flat vectors and assign word by word |
| `t` not zero in a padding-only block | Fails only for lengths such as 56–64 bytes; keep these vectors |
| Swapping `x` and `y`, or the constants paired with them | Wrong from the first G; test `msg_sched` on its own |
| Header byte-swapped like the payload | Huge `n_blocks`, the design hangs |
| Missing TLAST, or receive length too short | S2MM never completes or reports an error |
| Sending before arming receive | The pipeline stalls until receive starts and timing is distorted |
| SystemVerilog file as block design module top | Vivado rejects it; keep the wrapper in Verilog |
| Different base names for `.bit` and `.hwh` | PYNQ cannot load the overlay |
| PS configured without a board preset | Fine under PYNQ, where Linux has already set up DDR. A bare-metal variant would need the real board preset |
| Pure Python loop as CPU baseline | Invalid comparison and forbidden by the spec |
| Clock not set before measuring | The measured rate cannot be compared with theory |

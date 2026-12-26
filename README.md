# BLAKE-256 batch hashing accelerator on Zynq UltraScale+

Course project: hardware acceleration on Zynq UltraScale+ (PS + PL). Board: AUP-ZU3 (PYNQ).

**Topic (own proposal):** BLAKE-256 (14 rounds, null salt, `blake.pdf`) of many messages at once. The blocks of one message are chained and cannot be hashed in parallel, but different messages can: the PL holds `N_LANES` hashing lanes (8 by default), each working on its own message.

**Author:** Jakub Kolton (single-person project)

## Introduction: BLAKE-256

BLAKE-256 is a hash function: it turns a message of any length into a 256-bit digest. The message is padded and split into 512-bit blocks. An 8-word chaining value `h` starts as a fixed constant `IV`, and each block updates it through the **compression function**. The value after the last block is the digest.

```mermaid
flowchart TB
    msg["Message, any length"] --> pad["Padding + message length"]
    pad --> split["512-bit blocks m0 ... mN-1"]
    split -- "block m, counter t" --> init
    iv["IV (8 words)"] -- "first block" --> h["Chaining value h (8 words)"]

    subgraph comp["Compression function, once per block"]
        direction TB
        init["Initialization: 16-word state v from h, constants and t"]
        rounds["14 rounds: G on the 4 columns, then on the 4 diagonals"]
        final["Finalization: h'[i] = h[i] ^ v[i] ^ v[i+8]"]
        init --> rounds --> final
    end

    h --> init
    h --> final
    final -- "new h, for the next block" --> h
    final -- "after the last block" --> digest["Digest, 256 bits"]
```

- **State:** 16 words of 32 bits, seen as a 4×4 matrix.
- **G function:** mixes four words of the state with two words of the block, using only additions modulo 2^32, XORs and rotations by 16, 12, 8 and 7 bits.
- **Round:** eight G calls. The four on the columns are independent of each other, and so are the four on the diagonals, so each group can run in parallel in hardware.
- **Counter `t`:** the number of message bits hashed up to and including the block.
- **Salt:** the specification allows one; here it is zero.

In this project the padding runs on the PS, and everything from the blocks to the digest runs in the PL. The full definition is in `blake.pdf`, section 2.1.

## HW/SW partition

| Part | Where |
|---|---|
| Padding, message headers, DMA control | PS (Python) |
| Block counter, 14-round compression, output byte order | PL |

On the PS the rounds take 89–99 % of the software model's run time (see the report), so they are what moved to the PL.

```
DDR -- HP0 --> AXI DMA --128 bit--> distributor --> lane 0..N-1 --> collector --128 bit--> AXI DMA --> DDR
```

One clock of 100 MHz. System and accelerator diagrams are in `report/diagrams/`.

**Input stream** of one DMA transfer: for each message a 16-byte header (`len_bits` 8 bytes, `n_blocks` 4, `msg_id` 4, little-endian), then its padded 64-byte blocks. **Output:** 32 bytes per message, in message order. `TLAST` marks the last beat of the batch.

## Repository

| Path | Contents |
|---|---|
| `rtl/` | HDL modules; `rtl/tb/` one testbench per module, `rtl/tb/data/` their vectors |
| `scripts/` | simulation, build and deployment scripts |
| `sw/model/` | software model, profiling, test-vector generator |
| `sw/pynq/` | PYNQ driver `blake256_accel.py` and notebook `demo.ipynb` |
| `data/` | small test files used on the board |
| `deployment/` | output of the build: bitstreams, `.hwh`, reports (not committed yet) |
| `report/` | measurements and analysis (`report-draft.md`) |
| `spec.md`, `PLAN.md` | assignment and design plan |

## Requirements

- Vivado 2024.1 with `vivado` in `PATH` (for example `source /tools/Xilinx/Vivado/2024.1/settings64.sh`). The assignment names 2024.2; `build.tcl` warns about another version and continues.
- Python 3 with numpy, for the software model.
- AUP-ZU3 with the PYNQ image, for the hardware.

All commands below are run from the repository root.

## Software model

```
python3 sw/model/test_model.py        # golden digests; batch against scalar
python3 sw/model/gen_vectors.py       # rewrites rtl/tb/data/*.mem (deterministic)
python3 sw/model/profile_stages.py    # time of each stage (run on the board)
```

## Simulation

```
vivado -mode batch -source scripts/test_blake256_g.tcl    # one module
scripts/test_all.sh                                       # all, 3 at a time
scripts/test_all.sh 1                                     # all, one by one
```

There is a `scripts/test_<module>.tcl` for each of the 11 modules. Every testbench checks itself and prints `TEST PASSED` or `TEST FAILED`; a failure gives a non-zero exit code. Logs of `test_all.sh` are in `build/test_all/`. Without `-mode batch` the simulation stays open in the GUI.

| Testbench of | Checks |
|---|---|
| `blake256_g`, `blake256_round_step`, `blake256_msg_sched`, `blake256_compress`, `blake256_counter_gen` | results against vectors of the software model |
| `blake256_block_assembler`, `blake256_lane` | stream input, block formation, digests, stalls |
| `axis_sync_fifo`, `axis_msg_distributor`, `axis_digest_collector` | handshakes, ordering, back-pressure |
| `blake256_stream_wrapper` | the whole accelerator, stream in to stream out |

`blake256_pkg.sv` is a package and is tested through the modules that use it.

## Build

```
vivado -mode batch -source scripts/build.tcl                  # 8 lanes, about 10 min
vivado -mode batch -source scripts/build.tcl -tclargs 1       # 1, 2, 4 or 8 lanes
```

Creates the project in `build/`, the block design, runs synthesis and implementation, and writes to `deployment/`:

- `blake256.bit`, `blake256.hwh` (other lane counts: `blake256_n<k>`)
- `blake256_timing.rpt`, `blake256_utilization.rpt`, `blake256_utilization_hier.rpt`

The script fails if a run does not finish, if timing is not met or if the PL clock is wrong.

## Running on the board

1. Build first (above), so that `deployment/` holds a bitstream.
2. Connect the board and copy the files. The password is asked for once:
   ```
   scripts/deploy.sh                        # xilinx@192.168.3.1
   scripts/deploy.sh xilinx@<address>       # another address
   ```
   The files go to `/home/xilinx/jupyter_notebooks/blake256`.
3. Open `http://<address>:9090`, then `blake256/demo.ipynb`, and run all cells.

The notebook loads `blake256.bit`; for another build change `BITFILE` in the first code cell and restart the kernel. It runs from the copied folder, not from `sw/pynq/` of a clone.

It contains the golden checks (the vectors of the testbenches and `data/stream_in.mem`) and a stress test: batches of 1 KB messages up to the largest DMA transfer, checked against the software model.

Use of the driver:

```python
from blake256_accel import Blake256Accel

accel = Blake256Accel("blake256.bit")
digests = accel.hash_batch([b"abc", b"", bytes(1000)])   # (3, 32) uint8 array
accel.close()
```

**If loading the overlay fails** with `Unable to parse metadata` after a folder was moved or deleted, PYNQ still refers to the old bitstream. Run in a notebook cell and restart the kernel:

```
!rm -f /usr/local/share/pynq-venv/lib/python3.10/site-packages/pynq/pl_server/global_pl_state_*.json
```

## Results

8 lanes, 100 MHz, messages of 1024 bytes. MB/s counts message bytes.

| 60 787 messages (62 MB) | MB/s | Speed-up over numpy |
|---|---:|---:|
| Software model, numpy batch on the PS (one run) | 3.9 | 1 |
| Accelerator, DMA transfer only | 683 | 175 |
| Accelerator, whole system | 401 | 103 |

- The fastest numpy batch in the profiling was 4.74 MB/s (16 384 messages), which makes the whole-system speed-up about 85.
- The optimized C baseline of `PLAN.md` is not written yet.
- All golden vectors and all digests of the largest batch matched the software model.
- The DMA-only rate is below the 1600 MB/s of the 128-bit stream and the 1652 MB/s limit of 8 lanes. The cause has not been investigated yet.

| Implementation | 8 lanes | 1 lane |
|---|---:|---:|
| LUT | 33 706 (48 %) | 8 306 (12 %) |
| Registers | 29 947 | 10 475 |
| Setup slack at 100 MHz | 3.28 ns | 3.82 ns |

The 1-lane design has been built but not measured on the board.

## Division of work

One author; all parts of the project.

## Use of AI tools

Claude Code (Anthropic) was used for:

- the design plan `PLAN.md`,
- the RTL modules, their testbenches and the Tcl and shell scripts,
- the PYNQ driver and the demo notebook,
- diagrams, the report draft, this README and explanations of the code.

The author directed the work module by module and made the commits.

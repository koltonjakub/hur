"""Testbench vectors (PLAN.md section 7.2) written to rtl/tb/data/.

Word files: one 32-bit word per line. Stream files: one 128-bit beat per line,
memory byte 0 in the lowest digits.
"""
import random
from pathlib import Path

from blake256 import (COLUMNS, DIAGONALS, G, IV, MASK, ROUNDS, blake256, block_count,
                      compress, counters, half_round, initialize, message_words, pad, parse)

OUT = Path(__file__).resolve().parents[2] / "rtl" / "tb" / "data"
LENGTHS = (0, 1, 55, 56, 63, 64, 65, 119, 120, 128, 1024)
rng = random.Random(2026)


def words(n):
    return [rng.getrandbits(32) for _ in range(n)]


def split64(value):
    return [value & MASK, value >> 32]


def write_words(name, values):
    (OUT / name).write_text("".join(f"{v:08x}\n" for v in values))


def write_beats(name, data):
    (OUT / name).write_text("".join(f"{data[i:i + 16][::-1].hex()}\n"
                                    for i in range(0, len(data), 16)))


def g_vectors():
    """a b c d x y -> a b c d"""
    cases = [[0] * 6, [MASK] * 6] + [words(6) for _ in range(1000)]
    return [w for case in cases for w in (*case, *G(*case))]


def msg_sched_vectors():
    """m[16], then 8 words for each of the 28 steps."""
    out = []
    for m in (words(16), words(16), list(range(16))):
        out += m
        for r in range(ROUNDS):
            out += message_words(m, r)
    return out


def round_step_vectors():
    """diag v[16] mc[8] v_next[16]; the first 28 cases are the one-zero-byte message."""
    out = []
    v, m = initialize(IV, 8), parse(pad(bytes(1)))[0]
    for r in range(ROUNDS):
        mc = message_words(m, r)
        for diag, lines in enumerate((COLUMNS, DIAGONALS)):
            step = mc[8 * diag:8 * diag + 8]
            v_next = half_round(v, step, lines)
            out += [diag, *v, *step, *v_next]
            v = v_next
    for i in range(100):
        v, mc, diag = words(16), words(8), i % 2
        out += [diag, *v, *mc, *half_round(v, mc, DIAGONALS if diag else COLUMNS)]
    return out


def compress_vectors():
    """h[8] m[16] t_lo t_hi h_next[8]"""
    cases = []
    for message in (bytes(1), bytes(72)):
        h = IV
        for m, t in zip(parse(pad(message)), counters(len(message))):
            cases.append((h, m, t))
            h = compress(h, m, t)
    cases += [(words(8), words(16), rng.getrandbits(64)) for _ in range(20)]
    return [w for h, m, t in cases for w in (*h, *m, *split64(t), *compress(h, m, t))]


def counter_vectors():
    """len_bits_lo len_bits_hi n, then t_lo t_hi of the first n blocks."""
    out = []
    for length in LENGTHS:
        ts = counters(length)
        out += [*split64(8 * length), len(ts), *(w for t in ts for w in split64(t))]
    huge_bits = (1 << 32) + 8
    out += [*split64(huge_bits), 4, *(w for i in range(4) for w in split64(512 * (i + 1)))]
    return out


def stream_vectors():
    """One batch as the DMA sends it, the expected output, and the parsed message blocks."""
    stream_in, stream_out, blocks = bytearray(), bytearray(), []
    for msg_id, length in enumerate(LENGTHS):
        message = rng.randbytes(length)
        header = ((8 * length).to_bytes(8, "little")
                  + block_count(length).to_bytes(4, "little")
                  + msg_id.to_bytes(4, "little"))
        stream_in += header + pad(message)
        stream_out += blake256(message)
        blocks += [w for block in parse(pad(message)) for w in block]
    return stream_in, stream_out, blocks


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    write_words("g.mem", g_vectors())
    write_words("msg_sched.mem", msg_sched_vectors())
    write_words("round_step.mem", round_step_vectors())
    write_words("compress.mem", compress_vectors())
    write_words("counter_gen.mem", counter_vectors())
    stream_in, stream_out, blocks = stream_vectors()
    write_beats("stream_in.mem", stream_in)
    write_beats("stream_out.mem", stream_out)
    write_words("stream_blocks.mem", blocks)
    print(f"vectors written to {OUT}")


if __name__ == "__main__":
    main()

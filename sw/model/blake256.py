"""BLAKE-256 with a null salt, following section 2.1 of blake.pdf.

The compression function works on Python ints (one message) and, unchanged,
on numpy uint32 arrays (one element per message, see blake256_batch).
"""
import numpy as np

from timing import NoStopwatch

# 2.1.1 Constants

IV = (
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
)

C = (
    0x243F6A88, 0x85A308D3, 0x13198A2E, 0x03707344,
    0xA4093822, 0x299F31D0, 0x082EFA98, 0xEC4E6C89,
    0x452821E6, 0x38D01377, 0xBE5466CF, 0x34E90C6C,
    0xC0AC29B7, 0xC97C50DD, 0x3F84D5B5, 0xB5470917,
)

SIGMA = (
    (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15),
    (14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3),
    (11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4),
    (7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8),
    (9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13),
    (2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9),
    (12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11),
    (13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10),
    (6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5),
    (10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0),
)

ROUNDS = 14
MASK = 0xFFFFFFFF

# 2.1.2 Compression function

COLUMNS = ((0, 4, 8, 12), (1, 5, 9, 13), (2, 6, 10, 14), (3, 7, 11, 15))
DIAGONALS = ((0, 5, 10, 15), (1, 6, 11, 12), (2, 7, 8, 13), (3, 4, 9, 14))


def initialize(h, t):
    t0, t1 = t & MASK, t >> 32
    return [*h, *C[:4], t0 ^ C[4], t0 ^ C[5], t1 ^ C[6], t1 ^ C[7]]


def rotr(word, n):
    return ((word >> n) | (word << (32 - n))) & MASK


def G(a, b, c, d, x, y):
    a = (a + b + x) & MASK
    d = rotr(d ^ a, 16)
    c = (c + d) & MASK
    b = rotr(b ^ c, 12)
    a = (a + b + y) & MASK
    d = rotr(d ^ a, 8)
    c = (c + d) & MASK
    b = rotr(b ^ c, 7)
    return a, b, c, d


def message_words(m, r):
    """The 16 words m[sigma(i)] ^ c[sigma(i^1)] used by G0..G7 in round r."""
    s = SIGMA[r % 10]
    return [m[s[i]] ^ C[s[i ^ 1]] for i in range(16)]


def half_round(v, words, lines):
    """Column step (lines=COLUMNS) or diagonal step (lines=DIAGONALS)."""
    v = list(v)
    for (a, b, c, d), x, y in zip(lines, words[0::2], words[1::2]):
        v[a], v[b], v[c], v[d] = G(v[a], v[b], v[c], v[d], x, y)
    return v


def round_function(v, m, r):
    words = message_words(m, r)
    v = half_round(v, words[:8], COLUMNS)
    return half_round(v, words[8:], DIAGONALS)


def finalize(h, v):
    return [h[i] ^ v[i] ^ v[i + 8] for i in range(8)]


def compress(h, m, t, watch=NoStopwatch()):
    v = initialize(h, t)
    watch.lap("initialization")
    for r in range(ROUNDS):
        v = round_function(v, m, r)
    watch.lap("rounds")
    h = finalize(h, v)
    watch.lap("finalization")
    return h


# 2.1.3 Hashing a message

def block_count(length):
    return (length + 8) // 64 + 1


def pad(message):
    length = len(message)
    padded = bytearray(64 * block_count(length))
    padded[:length] = message
    padded[length] |= 0x80
    padded[-9] |= 0x01
    padded[-8:] = (8 * length).to_bytes(8, "big")
    return bytes(padded)


def parse(padded):
    """Split into blocks of 16 big-endian words."""
    return [
        [int.from_bytes(padded[i:i + 4], "big") for i in range(start, start + 64, 4)]
        for start in range(0, len(padded), 64)
    ]


def counters(length):
    """Message bits hashed up to and including each block, 0 for a padding-only block."""
    bits = 8 * length
    return [min(512 * (i + 1), bits) if 512 * i < bits else 0
            for i in range(block_count(length))]


def iterate(h, blocks, length, watch):
    for m, t in zip(blocks, counters(length)):
        h = compress(h, m, t, watch)
    return h


def blake256(message, watch=NoStopwatch()):
    padded = pad(message)
    watch.lap("padding")
    blocks = parse(padded)
    watch.lap("parsing")
    h = iterate(IV, blocks, len(message), watch)
    digest = b"".join(word.to_bytes(4, "big") for word in h)
    watch.lap("output")
    return digest


# Batch of equal-length messages, vectorized over the batch

def pad_batch(messages):
    count, length = messages.shape
    padded = np.zeros((count, 64 * block_count(length)), np.uint8)
    padded[:, :length] = messages
    padded[:, length] |= 0x80
    padded[:, -9] |= 0x01
    padded[:, -8:] = np.frombuffer((8 * length).to_bytes(8, "big"), np.uint8)
    return padded


def parse_batch(padded):
    """(count, bytes) -> (blocks, 16, count), so that blocks[i][j] is word j of every message."""
    words = padded.view(">u4").astype(np.uint32)
    return np.ascontiguousarray(words.reshape(len(padded), -1, 16).transpose(1, 2, 0))


def blake256_batch(messages, watch=NoStopwatch()):
    """(count, length) uint8 -> (count, 32) uint8 digests."""
    count, length = messages.shape
    padded = pad_batch(messages)
    watch.lap("padding")
    blocks = parse_batch(padded)
    watch.lap("parsing")
    h = [np.full(count, word, np.uint32) for word in IV]
    h = iterate(h, blocks, length, watch)
    digests = np.stack(h, axis=1).astype(">u4").view(np.uint8)
    watch.lap("output")
    return digests

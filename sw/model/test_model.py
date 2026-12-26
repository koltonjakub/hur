import random
import unittest

import numpy as np

from blake256 import IV, blake256, blake256_batch, initialize, round_function, parse, pad


def ramp(length):
    return bytes(i & 0xFF for i in range(length))


GOLDEN = [
    # Appendix C.1 of blake.pdf
    (bytes(1), "0ce8d4ef4dd7cd8d62dfded9d4edb0a774ae6a41929a74da23109e8f11139c87"),
    (bytes(72), "d419bad32d504fb7d44d460c42c5593fe544fa4c135dec31e21bd9abdcc22d41"),
    # PLAN.md section 2.4
    (b"", "716f6e863f744b9ac22c97ec7b76ea5f5908bc5b2f67c61510bfc4751384ea7a"),
    (b"abc", "1833a9fa7cf4086bd5fda73da32e5a1d75b4c3f89d5c436369f9d78bb2da5c28"),
    (ramp(54), "6df0b232d9b4e86db83389705549c7f562b0700f7832d8a45062c7a87f550b59"),
    (ramp(55), "d7ec78bc615d99e41d371cf6401449969144b5f789bde014a9aeafd8987257f2"),
    (ramp(56), "26ca422697c9fabc642129b1a5669be07fb0a3c31f14f1c7859e048ad5958e44"),
    (ramp(64), "4432b2c1e983b0c326583516920f3949c2acf5d85a99353601228cab40c867bc"),
    (ramp(65), "106cdd00dc14e257b1130d026b9fcc2c5ecbaae08fec13af0002ad6054c7bbd5"),
    (ramp(119), "7271691baf3f4ea7795006522897316eccd614816fa4fe10c546c11e882ac016"),
    (ramp(120), "6b4831d9c2ab2403b17ce7063f804ce559db6951563678294acd9a0a418bab35"),
    (ramp(1024), "5b777ed91075b5af6c9e00fe8d441536d83ea44a250d3b5bc5b70294c002505e"),
]


def as_row(message):
    return np.frombuffer(message, np.uint8).reshape(1, -1)


class TestBlake256(unittest.TestCase):
    def test_golden_vectors(self):
        for message, digest in GOLDEN:
            with self.subTest(length=len(message)):
                self.assertEqual(blake256(message).hex(), digest)
                self.assertEqual(blake256_batch(as_row(message)).tobytes().hex(), digest)

    def test_state_after_first_round(self):
        v = round_function(initialize(IV, 8), parse(pad(bytes(1)))[0], 0)
        self.assertEqual(v[:4], [0xE78B8DFE, 0x150054E7, 0xCABC8992, 0xD15E8984])

    def test_batch_matches_scalar(self):
        rng = random.Random(1)
        for length in range(301):
            messages = [rng.randbytes(length) for _ in range(5)]
            batch = blake256_batch(np.stack([np.frombuffer(m, np.uint8) for m in messages]))
            with self.subTest(length=length):
                self.assertEqual([row.tobytes() for row in batch],
                                 [blake256(m) for m in messages])


if __name__ == "__main__":
    unittest.main()

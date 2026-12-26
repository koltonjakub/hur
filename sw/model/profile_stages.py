import numpy as np

from blake256 import blake256, blake256_batch, block_count
from timing import profile

REPEAT = 7


def report(title, stages, message_bytes):
    total = sum(stages.values())
    print(f"\n{title}: {total / 1e6:.3f} ms, {message_bytes * 1e3 / total:.2f} MB/s")
    for stage, ns in stages.items():
        print(f"  {stage:<15}{ns / 1e3:>12.1f} us {100 * ns / total:6.1f} %")


def main():
    rng = np.random.default_rng(1)

    for length in (64, 1024, 16384, 32768, 65536):
        message = rng.bytes(length)
        report(f"scalar, 1 message of {length} B ({block_count(length)} blocks)",
               profile(lambda watch: blake256(message, watch), REPEAT), length)

    for count in (1, 16, 256, 4096, 8192, 16384, 32768, 65536):
        messages = rng.integers(0, 256, (count, 1024), np.uint8)
        report(f"numpy batch, {count} x 1024 B",
               profile(lambda watch: blake256_batch(messages, watch), REPEAT), messages.size)


if __name__ == "__main__":
    main()

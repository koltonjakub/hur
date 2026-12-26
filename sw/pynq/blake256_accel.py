"""PYNQ driver of the BLAKE-256 accelerator (PLAN.md 4 and 5.2).

The PS pads each message and puts a 16-byte header before it; the PL does the rest.
Input of one DMA transfer:  header, padded blocks, header, padded blocks, ...
Output:                     32 bytes per message, in message order.
"""
import struct
import sys
import time
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "model"))
from blake256 import block_count, pad  # noqa: E402  (padding stays on the PS)

HEADER = struct.Struct("<QII")      # len_bits, n_blocks, msg_id (little-endian)
DIGEST_BYTES = 32
MAX_DMA_BYTES = (1 << 26) - 1       # 26-bit length register of the DMA


def framed_size(length):
    """Bytes that one message of `length` bytes takes in the input buffer."""
    return HEADER.size + 64 * block_count(length)


def frame_batch(messages, out):
    """Write a list of byte strings into the uint8 array `out`, return the bytes used."""
    pos = 0
    for msg_id, message in enumerate(messages):
        frame = HEADER.pack(8 * len(message), block_count(len(message)), msg_id) + pad(message)
        out[pos:pos + len(frame)] = np.frombuffer(frame, np.uint8)
        pos += len(frame)
    return pos


def frame_uniform(messages, out):
    """Same for an (N, L) uint8 array, without a Python loop over the messages."""
    count, length = messages.shape
    # Header and padding are equal for all messages: build one frame of zeros, then
    # overwrite its data bytes. The 0x80 byte and the length follow the data.
    template = HEADER.pack(8 * length, block_count(length), 0) + pad(bytes(length))
    size = len(template)
    rows = out[:count * size].reshape(count, size)
    rows[:] = np.frombuffer(template, np.uint8)
    rows[:, HEADER.size:HEADER.size + length] = messages
    return count * size


class Blake256Accel:
    def __init__(self, bitfile, max_in_bytes=1 << 22, max_msgs=1 << 14, timeout=10.0):
        from pynq import Clocks, Overlay, allocate

        if not 0 < max_in_bytes <= MAX_DMA_BYTES:
            raise ValueError(f"max_in_bytes must be 1..{MAX_DMA_BYTES}")
        self.bitfile = str(bitfile)
        self.timeout = timeout
        self.max_msgs = max_msgs
        self._overlay_class = Overlay
        self._load()
        Clocks.fclk0_mhz = 100
        self.clock_mhz = Clocks.fclk0_mhz
        # pynq reports a failed allocation as RuntimeError, like many other failures
        try:
            self.in_buf = allocate(max_in_bytes, dtype=np.uint8)
        except RuntimeError as error:
            raise MemoryError(error) from error
        try:
            self.out_buf = allocate(max_msgs * DIGEST_BYTES, dtype=np.uint8)
        except RuntimeError as error:
            self.in_buf.freebuffer()
            raise MemoryError(error) from error

    def _load(self):
        self.overlay = self._overlay_class(self.bitfile)
        self.dma = self.overlay.axi_dma_0

    def close(self):
        self.in_buf.freebuffer()
        self.out_buf.freebuffer()

    def run_prepared(self, n_bytes, n_msgs):
        """DMA only: the input buffer is already framed. Used for PL-only timing."""
        send, recv = self.dma.sendchannel, self.dma.recvchannel
        recv.transfer(self.out_buf, nbytes=n_msgs * DIGEST_BYTES)  # receive first
        send.transfer(self.in_buf, nbytes=n_bytes)
        deadline = time.monotonic() + self.timeout
        while not (send.idle and recv.idle):
            failed = send.error or recv.error
            if failed or time.monotonic() > deadline:
                # DMA status registers: MM2S at 0x04, S2MM at 0x34
                status = (f"MM2S_DMASR=0x{self.dma.mmio.read(0x04):08x} "
                          f"S2MM_DMASR=0x{self.dma.mmio.read(0x34):08x}")
                self._load()        # reset the hardware before the next transfer
                raise RuntimeError(f"DMA {'error' if failed else 'timeout'}: {status}")
        send.wait()
        recv.wait()                 # also invalidates the cache of the output buffer
        if recv.transferred != n_msgs * DIGEST_BYTES:
            raise RuntimeError(f"received {recv.transferred} bytes, "
                               f"expected {n_msgs * DIGEST_BYTES}")

    def digests(self, n_msgs):
        """Copy of the first n_msgs digests of the output buffer, shape (N, 32)."""
        return np.array(self.out_buf[:n_msgs * DIGEST_BYTES]).reshape(n_msgs, DIGEST_BYTES)

    def hash_batch(self, messages):
        """List of byte strings of any lengths -> (N, 32) digests."""
        if len(messages) == 0:
            raise ValueError("empty batch")
        results, first, used = [], 0, 0
        # Split at message boundaries so that every transfer fits into the buffers.
        for i, message in enumerate(messages):
            size = framed_size(len(message))
            if size > len(self.in_buf):
                raise ValueError(f"message {i} does not fit into the input buffer")
            if used + size > len(self.in_buf) or i - first == self.max_msgs:
                results.append(self._hash_part(messages[first:i]))
                first, used = i, 0
            used += size
        results.append(self._hash_part(messages[first:]))
        return np.concatenate(results)

    def _hash_part(self, messages):
        self.run_prepared(frame_batch(messages, self.in_buf), len(messages))
        return self.digests(len(messages))

    def max_uniform(self, length):
        """Largest number of messages of `length` bytes in one transfer."""
        return min(len(self.in_buf) // framed_size(length), self.max_msgs)

    def hash_uniform(self, messages):
        """(N, L) uint8 array -> (N, 32) digests, vectorized framing."""
        count, length = messages.shape
        step = self.max_uniform(length)
        if count == 0 or step == 0:
            raise ValueError("empty batch, or a message does not fit into the input buffer")
        results = []
        for first in range(0, count, step):
            part = messages[first:first + step]
            self.run_prepared(frame_uniform(part, self.in_buf), len(part))
            results.append(self.digests(len(part)))
        return np.concatenate(results)

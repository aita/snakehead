# expect: nothing lost
# SPDX-License-Identifier: MIT
"""A file that one thread closes while another uses it: what a write() took is in the file, and the write
or the read after the close raises ValueError. CPython's may lose the last bytes."""
import io
import os
import sys
import tempfile
import threading
import time

ROUNDS = 40


class Uses(threading.Thread):
    def __init__(self, file: io.BufferedIOBase, reads: bool) -> None:
        super().__init__()
        self.file = file
        self.reads = reads
        self.done = 0
        self.error = ""

    def run(self) -> None:
        try:
            while True:
                if self.reads:
                    self.file.seek(0)
                    self.done += len(self.file.read(200_000))
                else:
                    self.done += self.file.write(b"0123456789")
        except ValueError as e:
            self.error = str(e)


def closed_after(user: Uses) -> None:
    user.start()
    time.sleep(0.002)
    user.file.close()
    user.join()
    if not user.error.endswith("closed file"):
        print("the error:", user.error)
        sys.exit(1)


def main() -> None:
    fd, path = tempfile.mkstemp()
    os.close(fd)
    for k in range(ROUNDS):
        raw = io.FileIO(path, "w+b")
        writer = Uses(io.BufferedWriter(raw) if k % 2 == 0 else io.BufferedRandom(raw), False)
        closed_after(writer)
        if os.path.getsize(path) != writer.done:
            print(writer.done, "bytes written,", os.path.getsize(path), "there")
            sys.exit(1)
    for k in range(ROUNDS):
        with open(path, "wb") as f:
            f.write(bytes(300_000))
        raw = io.FileIO(path, "r+b")
        reader = Uses(io.BufferedReader(raw) if k % 2 == 0 else io.BufferedRandom(raw), True)
        closed_after(reader)
        if reader.done % 200_000 != 0:
            print("a read cut short:", reader.done)
            sys.exit(1)
    os.remove(path)
    sys.exit("nothing lost")


main()

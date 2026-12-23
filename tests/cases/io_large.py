"""A file read whole into its own bytes (io.FileIO._whole), and bytes(n)."""

import os

os.makedirs("build", exist_ok=True)
path = "build/io_large.tmp"

with open(path, "wb") as w:
    w.write(b"0123456789abcdef" * 40000)
with open(path, "rb") as f:
    f.read(5)
    d = f.read()
    print(len(d), d[:4], d[-3:], f.read())
with open(path, "rb") as f:
    d = f.read()
    print(len(d), d == b"0123456789abcdef" * 40000, hash(d) == hash(bytes(bytearray(d))))
with open(path) as t:
    print(len(t.read()), t.read() == "")
print(bytes(3), bytes(0), len(bytes(300000)), any(bytes(300000)))
os.remove(path)

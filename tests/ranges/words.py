# SPDX-License-Identifier: MIT
# The range of bytes read as an int (docs/design/integers.md): of a slice of a known length, where all are there
# (else a call reads them, which has no range where signed).


def words(b: bytes, i: int) -> int:
    n = int.from_bytes(b[i:i + 2], "big") + int.from_bytes(b[:1], "little")  # [0, 65535] and [0, 255]
    n += int.from_bytes(b[i:i + 2], "little", signed=True)  # the read: [-32768, 32767]
    return n


def main() -> None:
    print(words(bytes(range(200, 212)), 1), words(b"\xff\xff\xff", 1), words(b"\x80", 0))


main()

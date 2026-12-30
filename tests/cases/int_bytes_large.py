"""int.to_bytes(), int.from_bytes(), random.getrandbits() and randbytes() of many bytes: in time by their number."""

import random


def pattern(n: int, seed: int) -> bytes:
    out = bytearray()
    x = seed
    for _ in range(n):
        x = (x * 1103515245 + 12345) % 2147483648
        out.append(x >> 16 & 255)
    return bytes(out)


def there_and_back(data: bytes) -> bool:
    little = int.from_bytes(data, "little")
    big = int.from_bytes(data, "big")
    low = int.from_bytes(data, "little", signed=True)
    high = int.from_bytes(data, "big", signed=True)
    size = len(data)
    return (
        little == int.from_bytes(data[::-1], "big")
        and little.to_bytes(size, "little") == data
        and big.to_bytes(size, "big") == data
        and low.to_bytes(size, "little", signed=True) == data
        and high.to_bytes(size, "big", signed=True) == data
        and (low - little) % (1 << 8 * size) == 0
        and (high - big) % (1 << 8 * size) == 0
        and big.to_bytes(size + 9, "big") == bytes(9) + data
        and high.to_bytes(size + 9, "big", signed=True) == (b"\xff" if high < 0 else b"\0") * 9 + data
    )


def edges() -> None:
    for bits in [7, 8, 29, 30, 31, 59, 60, 61, 62, 63, 64, 89, 90, 91, 240]:
        for n in [(1 << bits) - 1, 1 << bits, (1 << bits) + 1]:
            for v in [n, -n]:
                size = (v.bit_length() + 8) // 8
                little = v.to_bytes(size, "little", signed=True)
                if int.from_bytes(little, "little", signed=True) != v or little[::-1] != v.to_bytes(size, "big", signed=True):
                    print("wrong", bits, v)
                print(little.hex(), end=" ")
        print()


def main() -> None:
    edges()
    print(all(there_and_back(pattern(n, n + 1)) for n in range(60)))
    print(there_and_back(pattern(1000, 1)), there_and_back(pattern(100000, 2)), there_and_back(b"\xff" * 1000))
    print(there_and_back(b"\x80" + bytes(100)), there_and_back(bytes(100) + b"\x80"))
    random.seed(12)
    data = random.randbytes(200000)
    print(len(data), data[:8].hex(), data[-8:].hex(), sum(list(data)))
    print(hash(random.getrandbits(1000001)), random.randbytes(5).hex(), random.getrandbits(70))
    own = random.Random(12)
    print(own.randbytes(200000) == data)


main()

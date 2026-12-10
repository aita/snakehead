"""Pixel data in a bytearray: a small RGB image drawn, encoded as a binary PPM (P6) and
checked by an Adler-32 of its bytes, as an image writer would."""

import sys


def adler32(data: bytes) -> int:
    a = 1
    b = 0
    for x in data:
        a = (a + x) % 65521
        b = (b + a) % 65521
    return (b << 16) | a


def put(pixels: bytearray, width: int, x: int, y: int, r: int, g: int, b: int) -> None:
    i = (y * width + x) * 3
    pixels[i] = r
    pixels[i + 1] = g
    pixels[i + 2] = b


def draw(width: int, height: int) -> bytearray:
    pixels = bytearray(width * height * 3)
    for y in range(height):
        for x in range(width):
            # a gradient, with a disc in the middle
            dx = x - width // 2
            dy = y - height // 2
            if dx * dx + dy * dy < (width // 4) * (width // 4):
                put(pixels, width, x, y, 255, (x * 7) % 256, 64)
            else:
                put(
                    pixels,
                    width,
                    x,
                    y,
                    x * 255 // max(width - 1, 1),
                    y * 255 // max(height - 1, 1),
                    128,
                )
    # a frame of one colour
    for x in range(width):
        put(pixels, width, x, 0, 0, 0, 0)
        put(pixels, width, x, height - 1, 0, 0, 0)
    return pixels


def ppm(width: int, height: int, pixels: bytearray) -> bytes:
    header = f"P6\n{width} {height}\n255\n".encode("ascii")
    return header + bytes(pixels)


def main() -> None:
    width = int(sys.argv[1]) if len(sys.argv) > 1 else 64
    height = int(sys.argv[2]) if len(sys.argv) > 2 else 48
    pixels = draw(width, height)
    image = ppm(width, height, pixels)
    print(len(image), image[:16])
    print(hex(adler32(image)))
    # how many pixels are black, and the centre pixel
    black = 0
    for i in range(0, len(pixels), 3):
        if pixels[i : i + 3] == b"\x00\x00\x00":
            black += 1
    print(black, pixels[(width * (height // 2) + width // 2) * 3 :][:3].hex())
    # the header read back
    lines = image.split(b"\n", 3)
    print(lines[0].decode(), lines[1].split(), int(lines[2].decode()))


if __name__ == "__main__":
    main()

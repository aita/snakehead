# SPDX-License-Identifier: MIT
# int-size: 64
"""The standard modules on ints up to 2**63 - 1, whose products and shifts on the way take more bits."""
import base64
import binascii
import math
import random
from datetime import date, datetime, timedelta, timezone


def main() -> None:
    r = random.Random(9)
    tops = [9, 1000, 2**31 - 1, 2**40, 2**62, 2**63 - 1]
    for top in tops:
        for _ in range(40):
            a, b = r.randint(0, top), r.randint(1, top)
            print("isqrt", math.isqrt(a), math.gcd(a, b), math.gcd(-a, b))
            print("hash", hash(a / 7), hash(float(a)), hash(-a), hash((a, b)), hash(1.0 / b))
            print("pow", pow(a, b, 1000003), pow(a, 3, b), a.bit_length(), (a / b), a // b, a % b, divmod(-a, b))
            print("text", f"{a:,}", f"{a:e}", float(a), int(str(a)), a.to_bytes(8, "little").hex())
    data = bytes([255, 254, 0, 1, 128] * 9)
    print(base64.b64encode(data), base64.b32encode(data), base64.b85encode(data), base64.b32decode(base64.b32encode(data)) == data,
          base64.b85decode(base64.b85encode(data)) == data, base64.b16encode(data))
    print(binascii.crc32(data), binascii.crc32(data, 4000000000))
    for t in (0, 253402300799, 253402300800, 10**11, 9 * 10**16, -62135596800, -62135596801, -9 * 10**16):
        for k in range(3):
            try:
                if k == 0:
                    print(datetime.fromtimestamp(t, timezone.utc))
                elif k == 1:
                    print(datetime.fromtimestamp(float(t), timezone.utc).timestamp())
                else:
                    print(datetime(1970, 1, 1) + timedelta(seconds=t))
            except (OverflowError, ValueError, OSError) as e:
                print(k, "past")
    for n in (1, 3652059, 3652060, 2**62, -5):
        try:
            print(date.fromordinal(n), date(2000, 1, 1) + timedelta(days=n % 10**8))
        except (OverflowError, ValueError, OSError):
            print("past")
    print(random.Random(5).sample(list(range(10**5)), 7), [random.Random(k).getrandbits(40) for k in range(4)], random.Random(2**62).random())


main()

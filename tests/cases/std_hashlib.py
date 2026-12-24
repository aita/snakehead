# hashlib: the digests, updates in pieces, copies and pbkdf2_hmac, against CPython.
import hashlib

SIZES = [0, 1, 3, 55, 56, 57, 63, 64, 65, 111, 112, 113, 127, 128, 129, 1000]


def data(n: int) -> bytes:
    return bytes([(i * 37 + n) % 256 for i in range(n)])


for n in SIZES:
    d = data(n)
    print(n, hashlib.md5(d).hexdigest(), hashlib.sha1(d).hexdigest())
    print(hashlib.sha224(d).hexdigest(), hashlib.sha256(d).hexdigest())
    print(hashlib.sha384(d).hexdigest())
    print(hashlib.sha512(d).hexdigest())
    for name in ["md5", "sha1", "sha256", "SHA512"]:
        h = hashlib.new(name)
        for i in range(0, n, 7):
            h.update(d[i:i + 7])
        print(h.name, h.digest_size, h.block_size, h.hexdigest() == hashlib.new(name, d).hexdigest())

h = hashlib.sha256(b"abc")
c = h.copy()
h.update(bytearray(b"def"))
print(h.hexdigest(), c.hexdigest(), h.hexdigest(), len(h.digest()))
for name in ["sha1", "sha256", "sha512"]:
    print(hashlib.pbkdf2_hmac(name, b"password", b"salt", 3).hex())
    print(hashlib.pbkdf2_hmac(name, bytes(200), b"NaCl", 1, 77).hex())
try:
    hashlib.new("nope")
except ValueError as e:
    print(e)
print(sorted(hashlib.algorithms_guaranteed & {"md5", "sha1", "sha256"}))

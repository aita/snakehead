# hashlib against CPython: each hash over data of many sizes, in pieces and copied; blake2's parameters;
# pbkdf2_hmac; the errors.
import hashlib
import random


def main() -> None:
    rng = random.Random(3)
    names = ["md5", "sha1", "sha224", "sha256", "sha384", "sha512", "sha3_224", "sha3_256", "sha3_384", "sha3_512", "blake2b", "blake2s"]
    texts = [bytes([rng.randrange(256) for _ in range(size)]) for size in (0, 1, 55, 56, 63, 64, 65, 111, 112, 127, 128, 129, 1000, 5000)]
    for name in names:
        whole = hashlib.new(name)
        print(name, whole.name, whole.digest_size, whole.block_size)
        for text in texts:
            print(hashlib.new(name, text).hexdigest())
            whole.update(text)
            before = whole.copy()
            whole.update(b"more")
            print(before.hexdigest()[:20], whole.hexdigest()[:20], before.digest() == whole.digest())
    print(hashlib.new("SHA256", b"abc").digest() == hashlib.sha256(b"abc").digest(), hashlib.sha256(usedforsecurity=False).name)
    for shake in (hashlib.shake_128(b"abc"), hashlib.shake_256(b"abc")):
        print(shake.name, shake.digest_size, shake.block_size, shake.digest(0), shake.hexdigest(10), len(shake.digest(5000)), shake.hexdigest(400)[-20:])
    print(hashlib.md5(b"a").hexdigest(), hashlib.sha1(b"a").hexdigest(), hashlib.sha224(b"a").hexdigest()[:9], hashlib.sha384(b"a").hexdigest()[:9])
    print(hashlib.sha512(b"a").hexdigest()[:9], hashlib.sha3_224(b"a").hexdigest()[:9], hashlib.sha3_256(b"a").hexdigest()[:9])
    print(hashlib.sha3_384(b"a").hexdigest()[:9], hashlib.sha3_512(b"a").hexdigest()[:9])
    print(sorted(hashlib.algorithms_guaranteed), all([n in hashlib.algorithms_available for n in names]))
    big = b"0123456789abcdef" * 70000
    print(hashlib.sha256(big).hexdigest(), hashlib.blake2b(big).hexdigest()[:16])

    b = hashlib.blake2b(b"text", digest_size=20, key=b"a key", salt=b"salt", person=b"person", fanout=2, depth=3, leaf_size=2**32 - 1,
                        node_offset=2**63 + 5, node_depth=4, inner_size=64, last_node=True)
    print(b.name, b.digest_size, b.hexdigest(), b.copy().digest_size)
    s = hashlib.blake2s(b"text", digest_size=7, key=b"k" * 32, salt=b"8 octets", person=b"p", fanout=0, depth=255, leaf_size=1,
                        node_offset=2**48 - 1, node_depth=255, inner_size=32)
    print(s.name, s.digest_size, s.hexdigest())
    for size in (1, 32, 64):
        print(hashlib.blake2b(digest_size=size).hexdigest())

    for name in names[:10]:
        for rounds in (1, 2, 50):
            print(hashlib.pbkdf2_hmac(name, b"password", b"salt" * rounds, rounds).hex()[:32], hashlib.pbkdf2_hmac(name, b"p" * 200, b"", rounds, 150).hex()[-16:])


def errors() -> None:
    for turn in range(21):
        try:
            if turn == 0:
                hashlib.new("nope")
            elif turn == 1:
                hashlib.new("Sha3_256")
            elif turn == 2:
                hashlib.blake2b(digest_size=0)
            elif turn == 3:
                hashlib.blake2s(digest_size=33)
            elif turn == 4:
                hashlib.blake2b(key=b"x" * 65)
            elif turn == 5:
                hashlib.blake2b(salt=b"x" * 17)
            elif turn == 6:
                hashlib.blake2s(person=b"x" * 9)
            elif turn == 7:
                hashlib.blake2b(fanout=256)
            elif turn == 8:
                hashlib.blake2b(depth=0)
            elif turn == 9:
                hashlib.blake2b(leaf_size=2**32)
            elif turn == 10:
                hashlib.blake2s(node_offset=2**48)
            elif turn == 11:
                hashlib.blake2b(node_depth=256)
            elif turn == 12:
                hashlib.blake2b(inner_size=65)
            elif turn == 13:
                hashlib.blake2b(node_offset=-1)
            elif turn == 14:
                hashlib.pbkdf2_hmac("sha1", b"", b"", 0)
            elif turn == 15:
                hashlib.pbkdf2_hmac("sha1", b"", b"", 1, 0)
            elif turn == 16:
                hashlib.pbkdf2_hmac("sha1", b"", b"", 1, 2**31)
            elif turn == 17:
                hashlib.pbkdf2_hmac("sha1", b"", b"", 2**63)
            elif turn == 18:
                hashlib.blake2b(leaf_size=-1)
            elif turn == 19:
                hashlib.blake2s(key=b"x" * 33)
            else:
                hashlib.blake2s(inner_size=-1)
            print(turn, "no error")
        except (ValueError, OverflowError) as e:
            # (the text of an OverflowError is by the size of the platform's C long)
            print(turn, type(e).__name__, "" if isinstance(e, OverflowError) else str(e))


main()
errors()

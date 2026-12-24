# hmac against CPython: each hash, by name and by its function; keys shorter and longer than a block;
# copies, compare_digest, the errors.
import hashlib
import hmac


def main() -> None:
    keys = [b"", b"key", b"k" * 64, b"k" * 65, b"k" * 128, b"k" * 129, b"k" * 300]
    for name in ("md5", "sha1", "sha224", "sha256", "sha384", "sha512", "sha3_224", "sha3_256", "sha3_384", "sha3_512"):
        for key in keys:
            h = hmac.new(key, b"what is said", name)
            print(h.name, h.digest_size, h.block_size, h.hexdigest())
            other = h.copy()
            h.update(b", and more")
            print(h.hexdigest() == hmac.digest(key, b"what is said, and more", name).hex(), other.digest() == hmac.new(key, b"what is said", digestmod=name).digest(),
                  other.name)
    print(hmac.new(b"key", digestmod=hashlib.sha256).hexdigest(), hmac.new(b"key", b"m", hashlib.sha256).digest() == hmac.digest(b"key", b"m", "sha256"))
    print(hmac.new(b"key", b"m", hashlib.sha3_256).name, hmac.HMAC(b"key", None, "md5").hexdigest())
    print(hmac.compare_digest(b"abc", b"abc"), hmac.compare_digest(b"abc", b"abd"), hmac.compare_digest(b"abc", b"ab"), hmac.compare_digest(b"", b""))
    print(hmac.compare_digest("abc", "abc"), hmac.compare_digest("abc", "Abc"), hmac.compare_digest("", "a"), hmac.compare_digest(b"a", bytearray(b"a")))
    for turn in range(4):
        try:
            if turn == 0:
                hmac.new(b"k", b"m", "nope")
            elif turn == 1:
                hmac.new(b"k", b"m", "")
            elif turn == 2:
                hmac.compare_digest("\u00e9", "\u00e9")
            else:
                print(hmac.digest(b"k", b"m", "MD5").hex())
            print("no error")
        except (ValueError, TypeError) as e:
            print(type(e).__name__, e)


main()

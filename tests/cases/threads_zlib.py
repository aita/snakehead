# zlib under threads: long calls beside threads that allocate and share, which may stop the world
# meanwhile; and one stream that several threads use, a call at a time.
import threading
import zlib

results: list[bytes] = []
kept: list[list[str]] = []
lock = threading.Lock()


def pack(seed: int) -> None:
    for turn in range(4):
        data = bytes([(i * i * seed + turn) % 251 for i in range(3000)]) * 40
        packed = zlib.compress(data, 1 + turn * 2)
        d = zlib.decompressobj()
        out = d.decompress(packed, 50000)
        while not d.eof:
            out += d.decompress(d.unconsumed_tail, 50000)
        with lock:
            results.append(packed if out == data and zlib.crc32(data) == zlib.crc32(out) else b"")


def churn(rounds: int) -> None:
    for n in range(rounds):
        kept.append([str(n), str(n + 1)])
        if len(kept) > 50:
            kept.clear()


shared = zlib.compressobj()
pieces: list[bytes] = []


def feed(n: int) -> None:
    for _ in range(200):
        # (which thread's text comes first is chance, and so is where the pieces go: only that each call is
        # whole, and the stream alive, is asked)
        part = shared.compress(b"%")
        shared.copy()
        with lock:
            pieces.append(part)


threads = [threading.Thread(target=pack, args=(s,)) for s in (3, 5, 7)] + [threading.Thread(target=churn, args=(20000,))]
threads += [threading.Thread(target=feed, args=(n,)) for n in range(3)]
for t in threads:
    t.start()
for t in threads:
    t.join()
print(len(results), all(len(zlib.decompress(r)) == 120000 for r in results))
last = shared.flush()
print(len(pieces), zlib.decompress(b"".join(pieces) + last) == b"%" * 600)

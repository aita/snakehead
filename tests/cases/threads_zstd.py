# compression.zstd from several threads: a dictionary they share, whose digested forms are made once for each level,
# and a compressor they share, whose blocks each thread's own data goes into whole.
import threading

from compression import zstd

DATA = [f"shared words and more shared words, number {i}; ".encode() * 40 for i in range(4)]
found: list[bool] = [False] * 4
lock = threading.Lock()


def work(i: int, dictionary: zstd.ZstdDict, shared: zstd.ZstdCompressor, frames: list[bytes]) -> None:
    good = True
    for turn in range(12):
        packed = zstd.compress(DATA[i], 1 + turn % 4, zstd_dict=dictionary.as_digested_dict)
        good = good and zstd.decompress(packed, dictionary) == DATA[i]
        frame = shared.compress(DATA[i], zstd.ZstdCompressor.FLUSH_FRAME)
        with lock:
            frames.append(frame)
    found[i] = good


def main() -> None:
    dictionary = zstd.ZstdDict(b"shared words and more shared words, number", is_raw=True)
    shared = zstd.ZstdCompressor(3)
    frames: list[bytes] = []
    threads = [threading.Thread(target=work, args=(i, dictionary, shared, frames)) for i in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    whole = [zstd.decompress(frame) for frame in frames]
    print(found, len(whole), [whole.count(data) for data in DATA])


main()

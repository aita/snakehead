"""Views that threads read while another releases them, and closes the mapping or resizes the bytearray."""
import mmap
import threading


def items(v: memoryview, out: list[str], at: int) -> None:
    n = 0
    try:
        while True:
            if v[n & 1023] != 7:
                out[at] = "wrong"
                return
            n += 1
    except ValueError as e:
        out[at] = str(e)


def words(v: memoryview, w: memoryview, out: list[str], at: int) -> None:
    try:
        while True:
            for i in range(len(w)):
                if w[i] != 0x07070707:
                    out[at] = "wrong"
                    return
            with v[4:8] as part:
                if v.tobytes()[:4] != b"\7\7\7\7" or part.tolist() != [7, 7, 7, 7]:
                    out[at] = "wrong"
                    return
    except ValueError as e:
        out[at] = str(e)


def mapped(rounds: int) -> None:
    seen: set[str] = set()
    for k in range(rounds):
        m = mmap.mmap(-1, 4096)
        m[:] = b"\7" * 4096
        v = memoryview(m)
        w = v.cast("I")
        out = [""] * 3
        threads = [threading.Thread(target=items, args=(v, out, 0)), threading.Thread(target=items, args=(v, out, 1)),
                   threading.Thread(target=words, args=(v, w, out, 2))]
        for t in threads:
            t.start()
        for _ in range(k * 50):
            pass
        v.release()
        w.release()
        while True:
            try:
                m.close()   # (the memory is gone, whoever was reading)
                break
            except BufferError:
                pass        # (a part that the third thread has)
        for t in threads:
            t.join()
        seen |= set(out)
    print(sorted(seen))


def of_bytes(rounds: int) -> None:
    seen: set[str] = set()
    data = bytearray(b"\7" * 1025)
    for whole in (memoryview(bytes(data)), memoryview(data)):
        for k in range(rounds):
            w = whole[1:]
            out = ["", ""]
            threads = [threading.Thread(target=items, args=(w, out, i)) for i in range(2)]
            for t in threads:
                t.start()
            for _ in range(k * 50):
                pass
            w.release()
            for t in threads:
                t.join()
            seen |= set(out)
    print(sorted(seen))


mapped(60)
of_bytes(30)

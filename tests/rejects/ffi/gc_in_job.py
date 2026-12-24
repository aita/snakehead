# error: 8:9: work, which runs as a job (submit() at line 14), calls ffi.gc, whose destructor is a host function: a job runs on another thread and reaches nothing of the caller's
from concurrent.futures import InterpreterPoolExecutor

from _mod import ffi, lib


def work(n: int) -> int:
    p = ffi.gc(ffi.new("char[]", n), lib.length)
    return len(p)


def main() -> None:
    with InterpreterPoolExecutor() as ex:
        print(ex.submit(work, 3).result())


if __name__ == "__main__":
    main()

# error: 11:9: job, which runs as a job (submit() at line 18), makes a Thread (a job starts no threads)
from concurrent.futures import InterpreterPoolExecutor
from threading import Thread


def idle() -> None:
    pass


def job(n: int) -> int:
    t = Thread(target=idle)
    t.start()
    t.join()
    return n + 1


with InterpreterPoolExecutor(1) as pool:
    print(pool.submit(job, 1).result())

# decimal: each thread has its own context, made from DefaultContext.
from decimal import Decimal, getcontext
from threading import Lock, Thread

lines: list[str] = []
lock = Lock()


def work(prec: int) -> None:
    before = getcontext().prec
    getcontext().prec = prec
    total = Decimal(0)
    for _ in range(200):
        total += Decimal(1) / Decimal(3)
    with lock:
        lines.append(f"{prec} {before} {getcontext().prec} {total}")


def main() -> None:
    getcontext().prec = 40
    threads = [Thread(target=lambda: work(5)), Thread(target=lambda: work(9)), Thread(target=lambda: work(13))]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    for line in sorted(lines):
        print(line)
    print(getcontext().prec, Decimal(1) / Decimal(3))


main()

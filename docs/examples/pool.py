from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor


def chunks(limit: int, size: int) -> Iterator[tuple[int, int]]:
    for start in range(0, limit, size):
        yield start, min(start + size, limit)


def total(part: tuple[int, int]) -> int:
    start, end = part
    return sum(range(start, end))


def main() -> None:
    with ThreadPoolExecutor(max_workers=4) as pool:
        print(sum(pool.map(total, chunks(1_000_000, 100_000))))


if __name__ == "__main__":
    main()

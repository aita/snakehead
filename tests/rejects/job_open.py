# error: 6:5: job, which runs as a job (submit() at line 12), uses io.
from concurrent.futures import InterpreterPoolExecutor


def job(p: str) -> int:
    with open(p) as f:
        return len(f.read())


def main() -> None:
    with InterpreterPoolExecutor() as ex:
        print(ex.submit(job, "x").result())


if __name__ == "__main__":
    main()

"""The program's driver under CPython (entries_run.cpp is the compiled one): each task
under a host entry, then after()."""
from entries import after, tasks


def main() -> None:
    for t in tasks():
        try:
            t.run()
            print("entry: returned")
        except Exception as e:
            print("entry:", type(e).__name__)
    after()


if __name__ == "__main__":
    main()

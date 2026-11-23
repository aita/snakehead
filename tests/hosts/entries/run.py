"""The program's driver under CPython (entries_run.cpp is the compiled one): each task,
then raise_boom(), under a host entry each, then after()."""
from entries import after, raise_boom, tasks


def main() -> None:
    for t in tasks():
        try:
            t.run()
            print("entry: returned")
        except Exception as e:
            print("entry:", type(e).__name__)
    try:
        raise_boom()
        print("entry: returned")
    except Exception as e:
        print("entry:", type(e).__name__)
    after()


if __name__ == "__main__":
    main()

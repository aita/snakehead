# error: 6:5: import of threading: snakehead does not support the module threading (use the engine's coroutine and job APIs)
"""from threading import Thread inside a function."""


def main() -> None:
    from threading import Thread

    print(Thread)


if __name__ == "__main__":
    main()

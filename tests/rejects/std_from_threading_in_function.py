# error: 6:27: threading.Timer is not supported by Snakehead yet (SPEC.md 5.3): a Thread that waits on an Event with a timeout (event.wait(interval)) and then calls the function
"""from threading import Timer inside a function."""


def main() -> None:
    from threading import Timer

    print(Timer)


if __name__ == "__main__":
    main()

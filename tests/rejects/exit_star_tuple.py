# error: 9:15: exc, the arguments of an __exit__ as one tuple, is only read as exc[0], exc[1] and exc[2] or passed on as *exc here: write __exit__(self, exc_type, exc, tb)


class Manager:
    def __enter__(self) -> None:
        pass

    def __exit__(self, *exc: object) -> None:
        print(exc)


def main() -> None:
    with Manager():
        pass


main()

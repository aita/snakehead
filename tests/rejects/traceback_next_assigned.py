# error: 8:13: a traceback's tb_next cannot be assigned
def main() -> None:
    try:
        raise ValueError("x")
    except ValueError as e:
        tb = e.__traceback__
        if tb is not None:
            tb.tb_next = None


if __name__ == "__main__":
    main()

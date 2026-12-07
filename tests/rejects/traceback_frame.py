# error: 9:19: a traceback's tb_frame is not supported: frames and bytecode cannot be inspected
def main() -> None:
    try:
        raise ValueError("x")
    except ValueError as e:
        tb = e.__traceback__
        if tb is not None:
            print(tb.tb_lineno)
            print(tb.tb_frame.f_code.co_name)


if __name__ == "__main__":
    main()

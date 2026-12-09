# error: 5:14: format spec "9223372036854775808d": Too many decimal digits in format string
def main() -> None:
    # a width above sys.maxsize: CPython raises ValueError when the f-string runs; a
    # literal spec is checked when compiling
    print(f"{7:9223372036854775808d}")


main()

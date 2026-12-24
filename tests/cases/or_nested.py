# `or` and `and` inside each other, 40 deep: the compiler's walks meet each once (they took 2**n steps).
def pick(s: str) -> str:
    return s


def main() -> None:
    print(
        pick("x39" and pick("" or pick("x37" and pick("" or pick("x35" and pick("" or pick("x33" and pick("" or pick("x31" and pick("" or pick("x29" and pick("" or pick("x27" and pick("" or pick("x25" and pick("" or pick("x23" and pick("" or pick("x21" and pick("" or pick("x19" and pick("" or pick("x17" and pick("" or pick("x15" and pick("" or pick("x13" and pick("" or pick("x11" and pick("" or pick("x9" and pick("" or pick("x7" and pick("" or pick("x5" and pick("" or pick("x3" and pick("" or pick("x1" and pick("" or "z"))))))))))))))))))))))))))))))))))))))))
    )


main()

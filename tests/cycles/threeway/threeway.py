"""A three-module cycle (PR 4c): tw_a's top calls tw_b.f(), which reads tw_a.y, while tw_b
is finished and tw_c has not started; CPython's AttributeError, checked at run time and caught.
Once tw_a has bound y, the read finds it."""
import tw_a


def main() -> None:
    print("main", tw_a.y)


if __name__ == "__main__":
    main()

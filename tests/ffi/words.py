"""snakehead.ffi: intptr_t, uintptr_t, intmax_t and uintmax_t and no other type, compiled and under
CPython's cffi (tests/ffi_test.py compares the output)."""
from _tiny_words import lib


def main() -> None:
    print(lib.word_minus(5), lib.word_not(lib.word_not(7)), lib.word_low(), lib.word_high())


if __name__ == "__main__":
    main()

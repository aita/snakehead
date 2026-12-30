# error: 8:9: 'return' in a 'finally' block (a SyntaxWarning in CPython)
# cpython: SyntaxWarning (PEP 765)
# in a function that nothing calls too, which is not checked otherwise
def quiet(x):
    try:
        print(x)
    finally:
        return 1


def main() -> None:
    print(2)


if __name__ == "__main__":
    main()

# error: 7:13: 'break' in a 'finally' block (a SyntaxWarning in CPython)
def f(xs: list[int]) -> None:
    for x in xs:
        try:
            print(x)
        finally:
            break
# cpython: SyntaxWarning (PEP 765)

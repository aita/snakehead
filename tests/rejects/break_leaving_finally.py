# error: 7:13: break/continue that leaves a finally clause is not allowed
def f(xs: list[int]) -> None:
    for x in xs:
        try:
            print(x)
        finally:
            break
# cpython: SyntaxWarning (PEP 765)

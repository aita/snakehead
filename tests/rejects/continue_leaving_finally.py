# error: 10:13: 'continue' in a 'finally' block (a SyntaxWarning in CPython)
def f(xs: list[int]) -> None:
    for x in xs:
        try:
            print(x)
        finally:
            for y in xs:
                if y > 0:
                    break
            continue
# cpython: SyntaxWarning (PEP 765)

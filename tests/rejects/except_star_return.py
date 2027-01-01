# error: 6:9: 'break', 'continue' and 'return' cannot appear in an except* block
def f() -> int:
    try:
        pass
    except* ValueError:
        return 1
    return 2

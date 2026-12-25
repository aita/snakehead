# snakehead: dynamic
"""What through.py gives plugins/both.py."""


def boom(x):
    return 1 // (x - x)


def on(f, n):
    return f(n)


def own(n):
    return 0 if n == 0 else 1 + own(n - 1)


def catch(f, n):
    try:
        return f(n)
    except RecursionError as e:
        return str(e)

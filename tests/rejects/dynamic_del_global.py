# error: 8:9: del rows: only a function's local can be unbound yet
# snakehead: dynamic
rows = [1, 2]


def f():
    global rows
    del rows


f()

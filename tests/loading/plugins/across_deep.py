import across as api
def deep(n, kind):
    x = []
    for _ in range(n):
        x = [x] if kind == 0 else {"a": x} if kind == 1 else (x,)
    return x
for kind in range(3):
    x = deep(50000 if kind < 2 else 30000, kind)   # (a tuple goes over by recursion: some 40,000 fill the 8 MB stack on Windows)
    try:
        y = api.ret(x)
        n = 0
        while y:
            y = y["a"] if kind == 1 else y[0]
            n += 1
        print(kind, n)
    except RecursionError as e:
        print(kind, "RecursionError")
    x = None

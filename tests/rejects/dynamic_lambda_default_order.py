# error: 8:15: a lambda with only plain parameters is supported
# snakehead: mode=python
i = 0
def inc():
    global i
    i += 1
    return i
print(inc(), (lambda *a, k=inc(): k)(), inc())

# error: 6:12: a lambda with only plain parameters is supported
# snakehead: mode=python
n = 0
def f():
    global n
    while (lambda *a, m=str(n): m != "3")(): n += 1
    return n
print(f())

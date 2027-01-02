# snakehead: mode=python
class X(Exception):
    def __str__(self):
        return "X!"


def f(n):
    xs = [1]
    b = ValueError(xs) if n == 1 else ValueError(xs, 2)
    xs.append(b)
    xs.append(b)
    print(repr(b))
    print(str(b))
    print(b, [b], xs)
    d = {"a": 1}
    d["d"] = d
    print(d, ValueError(d))
    t = (1, xs)
    xs.append(t)
    print(t)
    print(xs)
    print(repr(ValueError(t)))
    print(str(ValueError(X("a"))))
    return b


f(1)
e = f(2)
c = ValueError("in")
for i in range(150):
    c = ValueError(c)
print(repr(c), str(c))

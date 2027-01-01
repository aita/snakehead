# snakehead: mode=python
"""`del name` of a function's local: unbound from there on, as the name an except clause binds is at its end."""


def plain(xs):
    total = sum(xs)
    del xs
    del total
    total = "again"
    return total


def read_after():
    value = [1, 2]
    del value
    try:
        print(value)
    except UnboundLocalError as e:
        print(type(e).__name__, e)
    try:
        del value
    except UnboundLocalError as e:
        print(type(e).__name__, e)


def on_one_path(flag):
    n = 5
    if flag:
        del n
    try:
        return n
    except UnboundLocalError as e:
        return str(e)


def in_a_loop():
    out = []
    for i in range(3):
        try:
            out.append(last)
        except UnboundLocalError:
            out.append("unbound")
        last = i
        if i != 1:
            del last
    return out


def targets(pairs):
    seen = []
    for a, b in pairs:
        seen.append(a + b)
        del a, b
    try:
        a
    except UnboundLocalError as e:
        seen.append(str(e))
    return seen


def parameter(a, b=2):
    del a
    a = b
    del (b)
    return a


def closed_over():
    x = 1

    def read():
        return x

    print(read())
    del x
    try:
        print(read())
    except NameError as e:
        print(type(e).__name__, e)
    x = 3
    print(read())


def never_bound():
    try:
        del nothing
    except UnboundLocalError as e:
        print(e)


def items():
    d = {"a": 1, "b": 2}
    xs = [1, 2, 3]
    k = "a"
    del d[k], xs[0], k
    try:
        return d, xs, k
    except UnboundLocalError as e:
        return d, xs, str(e)


def numbers(n):
    x = n
    del x
    while n > 0:
        x = n
        yield x
        del x
        n -= 1
    try:
        yield x
    except UnboundLocalError as e:
        yield str(e)


class Holder:
    def take(self, thing):
        self.thing = thing
        del thing
        try:
            return thing
        except UnboundLocalError:
            return self.thing


def in_finally():
    x = 1
    try:
        del x
        raise ValueError("no")
    except ValueError:
        try:
            print(x)
        except UnboundLocalError as e:
            print("handler:", e)
    finally:
        try:
            print(x)
        except UnboundLocalError as e:
            print("finally:", e)


print(plain([1, 2, 3]))
read_after()
print(on_one_path(True), on_one_path(False))
print(in_a_loop())
print(targets([(1, 2), (3, 4)]), targets([("a", "b")]))
print(parameter(1), parameter("x", "y"))
closed_over()
never_bound()
print(items())
print(list(numbers(2)))
print(Holder().take([1]))
in_finally()

# snakehead: mode=python
# a caught exception as a value: returned, printed, as str, repr and an f-string, in containers


class Own(Exception):
    pass


class Told(ValueError):
    def __str__(self):
        return "told"


class Below(Told):
    pass


class More(ValueError):
    def __str__(self):
        return "more " + str(self.args[0])


def caught(f):
    try:
        f()
    except Exception as e:
        return e
    return None


def no_arguments():
    raise ValueError()


def one():
    raise ValueError("bad value")


def several():
    raise TypeError("a", 1, 2.5, None)


def number():
    raise RuntimeError(42)


def empty_text():
    raise ValueError("")


def missing_key():
    return {"a": 1}["b"]


def key_and_more():
    raise KeyError("a", 2)


def index():
    return [1][5]


def parse():
    return int("x")


def divide():
    return 1 // 0


def own():
    raise Own("mine", 3)


def own_empty():
    raise Own()


def told():
    raise Told("x")


def below():
    raise Below("y")


def more():
    raise More("z")


def a_list():
    xs = [1, "two"]
    raise ValueError(xs)


es = []
es.append(caught(no_arguments))
es.append(caught(one))
es.append(caught(several))
es.append(caught(number))
es.append(caught(empty_text))
es.append(caught(missing_key))
es.append(caught(key_and_more))
es.append(caught(index))
es.append(caught(parse))
es.append(caught(divide))
es.append(caught(own))
es.append(caught(own_empty))
es.append(caught(told))
es.append(caught(below))
es.append(caught(more))
es.append(caught(a_list))
for e in es:
    print(e)
    print("got", e, "end")
    print(str(e), repr(e), f"{e}|{e!s}|{e!r}")
    print([e], (e, 1), {"k": e})
    print("%s %r" % (e, e), "{}".format(e))
    print(type(e).__name__, isinstance(e, ValueError), bool(e), e == e, e is None)
print(es)
print(len(es), es[0] == es[1], es[1] in es, caught(one) in es, es[1] != es[4], es[13] == es[12])

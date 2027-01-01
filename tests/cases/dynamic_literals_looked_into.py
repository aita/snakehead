# snakehead: mode=python
# Containers of constants looked into by dynamic code: no container for a str, an int or None; the container CPython makes for
# any other value, whose __hash__ and __eq__ run, and whose TypeError it is.


class Loud:
    def __init__(self, h, equal):
        self.h = h
        self.equal = equal

    def __hash__(self):
        print("hash", end=" ")
        return hash(self.h)

    def __eq__(self, other):
        print("eq", repr(other), end=" ")
        return self.equal


class NoHash:  # (an __eq__ takes the __hash__ away)
    def __eq__(self, other):
        return True


class Broken:
    def __hash__(self):
        raise ValueError("no hash today")


def in_set(x):
    return x in {"if", "for", 3}


def in_list(x):
    return x in ["if", "for", 3]


def not_in_list(x):
    return x not in ["IF", 3, -4]


def in_dict(x):
    return x in {"n": 1, "e": "x", 7: None}


def item(x):
    return {"n": 1, "e": "x", 7: None, "f": 2.5, "t": True}[x]


def get(x):
    return {"n": 1, "e": "x", 7: None}.get(x)


def get_or(x, y):
    return {"n": 1, "e": "x", 7: None}.get(x, y)


def attempt(f, *args):
    try:
        return repr(f(*args))
    except Exception as e:
        return type(e).__name__ + ": " + str(e)


values = ["if", "n", "e", 3, 7, 3.0, 7.0, True, None, "", "for", 10**30, (1, 2), b"if", float("nan"), -4]
for f in (in_set, in_list, not_in_list, in_dict, item, get):
    print(f.__name__, [attempt(f, v) for v in values])
print([attempt(get_or, v, v) for v in values])
for bad in ([1], {}, NoHash(), Broken()):
    print([attempt(f, bad).replace("__main__.", "") for f in (in_set, in_dict, item, get)])
print(attempt(in_list, [1]), attempt(in_list, Broken()))
for loud in (Loud(3, True), Loud(3, False), Loud("n", True), Loud("other", True)):
    for f in (in_set, in_list, in_dict, get):
        print(f.__name__, attempt(f, loud))
print(get_or("missing", [1, 2]), get_or("missing", y=None), get_or("e", [1]))


def order(log):
    def note(x):
        log.append(x)
        return x

    a = note("n") in {"n", "m"}
    b = {"n": 1}.get(note("q"), note("other"))
    c = {"n": 1, "z": "end"}[note("z")]
    return a, b, c, log


print(order([]))

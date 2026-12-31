# Lists, sets and dicts of constants written where they are looked into: none is made (docs/design/hir-opt.md, literals),
# and what comes out is what CPython's gives.


def in_set(k: int) -> bool:
    return k in {1, 3, 6}


def in_list(k: int) -> bool:
    return k not in [1, 3, 6]


def word(w: str) -> bool:
    return w in {"if", "for", "a longer word than sixty-four characters, which is no short literal of the runtime's"}


def in_dict(w: str) -> bool:
    return w in {"a": 1, "b": 2}


def item(w: str) -> int:
    return {"n": 1, "e": 2, "s": 3, "w": 4}[w]


def name(k: int) -> str:
    return {1: "one", 2: "two", -3: "minus three"}[k]


def ratio(k: int) -> float:
    return {1: 0.5, 2: 0.25}.get(k, -1.0)


def maybe(w: str) -> str | None:
    return {"x": "found", "": "empty"}.get(w)


def flag(w: str) -> bool:
    return {"yes": True, "no": False}[w]


def near(x: float) -> bool:
    return x in {0.5, 1.5, 0.0}


def twice(w: str) -> int:
    return {"a": 1, "a": 2, "b": 3}[w]  # a key written twice: the last value


calls = 0
level = 3


def called(k: int) -> int:
    global calls
    calls += 1
    return k


def char_kinds(text: str) -> list[int]:
    kinds = [0, 0, 0]
    for i in range(len(text)):
        if text[i] in {"(", ")", "["}:
            kinds[0] += 1
        elif text[i] in ["+", "-"]:
            kinds[1] += 1
        elif text[i] not in {" ", "\t"}:
            kinds[2] += 1
    return kinds


def caught(w: str) -> str:
    try:
        return "value " + str({"a": 10, "b": 20}[w])
    except KeyError as e:
        return "KeyError " + str(e)


print([in_set(k) for k in range(8)], [in_list(k) for k in range(8)], in_set(10**20), in_set(-(10**30)))
print(word("if"), word("fo"), word("for"), word(""), word("a longer word than sixty-four characters, which is no short literal of the runtime's"))
print(in_dict("a"), in_dict("c"), item("s"), item("n"), name(1), name(-3), ratio(1), ratio(5), maybe("x"), maybe("y"), maybe(""))
print(flag("yes"), flag("no"), near(0.5), near(-0.0), near(float("nan")), near(float("inf")), twice("a"), twice("b"))
print(called(3) in {1, 2, 3}, called(4) in [1, 2, 3], {1: "x", 5: "y"}.get(called(5)), calls)
print(level in {1, 2, 3}, level in [4, 5], {3: "three"}[level])
print(char_kinds("(a + b) - [c]\t"))
print(caught("a"), caught("zz"), caught(""))
for w in ("one", "two"):
    if w in {"one"}:
        print("just one")
    elif w not in {"three": 3, "four": 4}:
        print("neither")
try:
    print(item("missing"))
except KeyError as e:
    print("KeyError", e)
try:
    print(name(7))
except KeyError as e:
    print("KeyError", e)
print("a" in {"a", "b"}, "c" in ["a", "b"], {"a": 1}.get("a"), {"a": 1}.get("b"), 3 in {3, 4}, {1: "x"}[1])
try:
    print({"a": 1, "it's": 2}["missing"])
except KeyError as e:
    print("KeyError", e, repr(e))

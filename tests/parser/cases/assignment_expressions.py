# Assignment expressions: the parentheses each place needs
def f(xs: list[int], g: object) -> None:
    a = (y := 1)
    b = (y := 1, 2)
    b = (1, (y := 2), 3)
    c = xs[y := 0]
    c = xs[(y := 0)]
    c = xs[(y := 0) : 2]
    c = xs[(y := 0), 1]
    d = [y := 1, (z := 2)]
    e = {y := 1, 2}
    h = {(y := 1): (z := 2)}
    print(y := 1, (z := 2), sep=(w := ","))
    if (y := 1) and (z := 2):
        pass
    if y := 1:
        pass
    if (y := 1):
        pass
    while (y := y - 1):
        pass
    assert (y := 1)
    assert (y := 1), (z := 2)
    q = [y := x for x in xs]
    q = [(y := x) for x in xs if (z := x)]
    k = lambda: (y := 1)
    s = f"{(y := 1)}{y:=5}"
    r = (y := 1) if (z := 2) else (w := 3)
    n = not (y := 1)
    n = -(y := 1) + (z := 2)
    print(*(y := xs), (y := 1) + 1)
    y = (z := lambda: 1)
    (y := 1)
    (y := (z := 1))
    xs[y := 1] = (z := 2)
    xs[(y := 1)] += (z := 2)
    for i in (y := xs):
        pass
    with (y := g):
        pass
    with (y := g) as t:
        pass
    raise (y := g)


def h(xs: list[int]) -> object:
    for i in range(2):
        yield (y := i)
    x += (y := 1)
    x: int = (y := 1)
    match (y := 1):
        case 1 if (z := 2):
            pass
    return [y := 1, (y := 2)][(z := 0)]

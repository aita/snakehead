def g():
    f = lambda: (yield)
    h = lambda x: (yield x)
    k = lambda: (yield from g())
    x = yield
    y: int = yield 1
    y += yield 2
    yield (yield)
    for i in (yield):
        pass
    if (yield):
        pass
    while (yield from g()):
        pass
    assert (yield)
    with (yield) as q:
        pass
    print((yield), (yield from g()))
    return (yield)

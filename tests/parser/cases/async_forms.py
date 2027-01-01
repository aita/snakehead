# SPDX-License-Identifier: MIT
async def f():
    async for x in y:
        pass
    else:
        pass
    async with a as b, c:
        pass
    async with a as b, c as d:
        pass
    z = [x async for x in y if x]
    with (
        open("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") as f,
        open("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb") as g,
    ):
        pass
    with a, b:
        pass
    with a:
        pass
    with a as b:
        pass
    with (
        yy.zz() as q,
    ):
        pass
    with (
        aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbb() as f,
        ccccccccccccccccccccccccccc() as g,
    ):
        pass
    with (
        # c1
        a as b,  # c2
        c,
        # c3
    ):
        pass
    with (a + b) as c, d:
        pass
    with (a, b) as c:
        pass
    with (yield):
        pass
    with (a, b)[0] as d, e:
        pass
    g = (x async for x in y async for z in x)

# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""`await f(...)`: a function known by its name, and the ones whose name may be something else by then."""


class Wait:
    def __init__(self, what):
        self.what = what

    def __await__(self):
        got = yield self.what
        return got


async def ask(what):
    return await Wait(what)


async def plain(a, b):
    return a, b


async def given(a, b=2, *more, key=3):
    return a, b, more, key


async def later(a, b=5):
    return a - b


async def replaced(n):
    return "first", n


async def tells(n):
    return "tells", n


async def calls():
    out = [await plain(1, 2), await plain(b=1, a=2), await given(1), await given(1, 2, 3, key=4)]
    out += [await later(9), await later(9, 1), await plain(*[3, 4])]
    return out


async def order(log):
    def say(x):
        log.append(x)
        return x

    first = await plain(say(1), say(2))
    return first, await plain(await ask("x"), say(3)), log


async def parameter(tells):
    return await tells(1)


async def looped():
    out = []
    for i in range(3):
        out.append(await tells(i))
    return out


async def raises(n):
    if n == 0:
        raise ValueError("at the bottom")
    try:
        return await raises(n - 1)
    finally:
        print("left", n)


async def thrown():
    try:
        return await ask("a")
    except KeyError as e:
        return "caught", e.args, await ask("b")


def drive(coro, answers=()):
    asked, value, answers = [], None, list(answers)
    while True:
        try:
            asked.append(coro.send(value))
        except StopIteration as e:
            return e.value, asked
        except (ValueError, TypeError) as e:
            return type(e).__name__, str(e)
        value = answers.pop(0)


print(drive(calls()))
print(drive(order([]), ["sent"]))
print(drive(parameter(replaced)))
print(drive(looped()))
print(drive(raises(2)))
c = thrown()
print(c.send(None), c.throw(KeyError("k")))
print(c.close())
c = thrown()
print(c.send(None))
c.close()
kept = plain(1, 2)
print(type(kept).__name__, drive(kept))

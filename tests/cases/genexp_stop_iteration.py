"""A StopIteration raised inside a generator expression is a RuntimeError, inside a comprehension itself."""

from snakehead.pragma import noraise


def fail(x: int) -> int:
    if x == 2:
        raise StopIteration
    return x


def fail_list(n: int) -> list[int]:
    if n:
        raise StopIteration
    return [1, 2, 3]


def runs(k: int) -> str:
    xs = [1, 2, 3]
    ss = ["a", "b"]
    match k:
        case 0:
            return str(sum(fail(x) for x in xs))
        case 1:
            return str(min(fail(x) for x in xs))
        case 2:
            return str(any(fail(x) > 5 for x in xs))
        case 3:
            return str(all(fail(x) > 0 for x in xs))
        case 4:
            return str(sorted(fail(x) for x in xs))
        case 5:
            return str(list(fail(x) for x in xs))
        case 6:
            return str(set(fail(x) for x in xs))
        case 7:
            return ",".join(str(fail(x)) for x in xs)
        case 8:
            return str([0, *(fail(x) for x in xs)])
        case 9:
            return str([fail(x) for x in xs])
        case 10:
            return str(sum(x for x in fail_list(1)))
        case 11:
            return str(sum(x + y for x in xs for y in fail_list(1)))
        case 13:
            return str(max(fail(x) for x in xs if x != 2))
        case 15:
            return str(sum(fail(x) for x in xs if x == 3) + len(list(x for x in xs)))
        case _:
            return "end"


@noraise
def big(x: int) -> bool:
    return x > 3


@noraise
def none_raised(xs: list[int]) -> int:
    return next((x for x in xs if big(x)), 0)


def half(xs: list[float], n: int) -> float:
    return next((x for x in xs if x > 1), n)


print(none_raised([1, 4, 5]), none_raised([]), half([0.5], 5) / 2)
for k in range(17):
    try:
        print(k, runs(k))
    except StopIteration:
        print(k, "stop")
    except RuntimeError as e:
        print(k, "runtime", e, type(e.__cause__).__name__)

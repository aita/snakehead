"""When a dict's entries move (CPython drops the dead ones as its table fills), seen by a loop that
changes the dict and keeps its size."""


def churn(d: dict[int, int], n: int) -> None:
    seen: list[int] = []
    try:
        for k in d:
            seen.append(k)
            if len(seen) > 40:
                break
            del d[k]
            d[k + n] = k
    except RuntimeError as e:
        print(e)
    print(seen, d)


def again(d: dict[str, int], times: int) -> None:
    n = 0
    try:
        for k, v in d.items():
            n += 1
            print(n, k, v)
            if n > 12:
                break
            for _ in range(times):
                d[k] = d.pop(k) + 1
    except RuntimeError as e:
        print(n, e)
    print(d)


for size in [1, 2, 4, 5, 6, 10, 11]:
    churn({i: i for i in range(size)}, 100)
churn({1: 1, 2: 2, 3: 3, 4: 4, 5: 5, 1: 6}, 10)
churn({1: 1, 2: 2, 3: 3, 4: 4, 5: 5}, 10)
for times in range(1, 7):
    again({"a": 1, "b": 2}, times)
    again({"a": 1, "b": 2, "c": 3, "a": 4, "b": 5, "d": 6}, times)
base = {i: i for i in range(7)}
churn(base.copy(), 50)
churn(base | {3: 1, 9: 2}, 50)
churn({**base, 8: 1}, 50)
for i in range(3):
    del base[i]
churn(base.copy(), 50)
one = {1: 1}
for _ in range(9):
    for k in one:
        a, b = one.popitem()
        one[a] = b
print(one)

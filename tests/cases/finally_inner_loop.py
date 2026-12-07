"""A break or continue of a loop inside a finally clause stays in the clause, and a return of a
function defined in it leaves only that function: both accepted (C6, SPEC.md 4.2)."""


def cleanup(items: list[int]) -> int:
    total = 0
    try:
        total = sum(items)
    finally:
        for i in items:
            if i < 0:
                continue
            if i > 10:
                break
            total += i
        while True:
            break

        def first(xs: list[int]) -> int:
            for x in xs:
                return x
            return -1

        total += first(items)
    return total


def nested() -> None:
    for round in range(2):
        try:
            if round == 1:
                raise ValueError("boom")
        except ValueError as e:
            print("caught", e)
        finally:
            for j in range(5):
                if j == 2:
                    break
                print(round, j)


print(cleanup([1, -2, 3, 20, 4]))
print(cleanup([]))
nested()

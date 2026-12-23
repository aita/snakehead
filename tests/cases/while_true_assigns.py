# `while True` ends only at a break: what every break's path assigned is assigned after it.


def halve(n: int) -> int:
    while True:
        x = n
        if n < 5:
            break
        n //= 2
    return x


def first_big(xs: list[int]) -> int | None:
    while True:
        if not xs:
            return None
        x = xs.pop()
        if x > 5:
            word = "big"
            break
        if x == 5:
            word = "five"
            break
    print(word)
    return x


def nested(n: int) -> str:
    while True:
        for i in range(n):
            if i == 3:
                break
        text = f"{n} rounds"
        while n > 0:
            n -= 2
            if n == 4:
                break
        if n <= 0:
            break
    return text


def guarded(xs: list[int]) -> str:
    i = 0
    while True:
        try:
            v = 10 // xs[i]
            break
        except ZeroDivisionError as e:
            print(e)
            i += 1
        except IndexError:
            v = -1
            break
        finally:
            print("tried", i)
    return str(v)


while True:
    top = halve(40)
    if top < 5:
        break

print(top, first_big([7, 5, 1]), first_big([9, 1]), first_big([1]))
print(nested(9), "/", nested(1))
print(guarded([0, 0, 5]), guarded([0]))

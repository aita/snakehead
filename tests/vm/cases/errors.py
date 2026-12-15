# SPDX-License-Identifier: MIT
class AppError(Exception):
    pass


class NotFound(AppError):
    pass


def find(xs: list[int], x: int) -> int:
    for i in range(len(xs)):
        if xs[i] == x:
            return i
    raise NotFound(f"{x} not found")


def safe_div(a: int, b: int) -> float:
    try:
        return a / b
    except ZeroDivisionError:
        return -1.0
    finally:
        print("div done")


def main() -> None:
    xs = [4, 8, 15]
    print(find(xs, 8))
    try:
        find(xs, 16)
    except NotFound as e:
        print("caught", e)
    try:
        find(xs, 23)
    except AppError as e:
        print("as app error", str(e))
    print(safe_div(1, 2), safe_div(1, 0))
    try:
        print(xs[10])
    except IndexError as e:
        print("index error:", e)
    d = {"a": 1}
    try:
        print(d["b"])
    except KeyError:
        print("key error")
    try:
        int("abc")
    except ValueError as e:
        print("value error:", e)
    for i in range(3):
        try:
            if i == 1:
                continue
            print("body", i)
        finally:
            print("finally", i)
    n = 0
    while True:
        n += 1
        if n > 3:
            break
    print("n", n)
    raise AppError("the end")


main()

# SPDX-License-Identifier: MIT
import derive_api as api


class Lost(api.AppError):
    def __init__(self, what):
        super().__init__(404)
        self.what = what

    def text(self):
        return super().text() + " " + self.what


class Odd(api.PlainError):
    def __str__(self):
        return "odd " + super().__str__()


class Deep(Odd):
    def __init__(self, a, b):
        self.b = b


def main():
    print(api.fail(Lost("page")))
    print(api.fail(Odd("x")), api.fail(Odd("x", 2)))
    print(api.fail(Deep(1, 2)))
    try:
        raise Lost("it")
    except Odd:
        print("no")
    except Lost as e:
        print(type(e).__name__, e, e.what, e.code, e.args, repr(e))
    try:
        raise Odd("in") from Lost("cause")
    except api.PlainError as e:
        print(repr(e), e, repr(e.__cause__), isinstance(e, Exception))
    try:
        try:
            raise Deep("p", "q")
        except (Lost, KeyError):
            print("no")
    except Exception as e:
        print(e.args, e.b)

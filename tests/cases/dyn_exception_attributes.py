# SPDX-License-Identifier: MIT
# snakehead: dynamic
# An object of a program's exception class takes attributes after __init__, by a name written or made as it runs


class Plain(OSError):
    pass


class WithInit(ValueError):
    def __init__(self, code):
        super().__init__(f"code {code}")
        self.code = code


class Below(WithInit):
    pass


def mark(e, name, v):
    setattr(e, name, v)
    return e


def main():
    for e in [Plain(2, "no"), WithInit(3), Below(4)]:
        e.note = "n"
        mark(e, "_che" + "ck", [1])
        print(type(e).__name__, e, e.args, e.note, e._check, getattr(e, "_ch" + "eck"), hasattr(e, "zz"), vars(e))
    try:
        try:
            raise mark(Below(5), "where", "here")
        except ValueError as x:
            x.where += "!"
            raise
    except WithInit as y:
        print(y.where, y.code, y)
        y.code = 6
        print(vars(y), y.__dict__ == vars(y))


main()

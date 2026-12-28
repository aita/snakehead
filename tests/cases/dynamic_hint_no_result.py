# snakehead: dynamic
"""`-> T` of a function that never gives a value: CPython reads no hint, and the call gives None."""


class Parser:
    def __init__(self, prefix):
        self.prefix = prefix

    def parse(self, args):
        return [a for a in args if a.startswith(self.prefix)]


def parsed(args) -> Parser:
    parser = Parser("--")
    print(parser.parse(args))


class Counter:
    def __init__(self):
        self.count = 0

    def bump(self, by) -> int:
        if by:
            self.count += by


print(parsed(["--n", "3"]), parsed([]))
c = Counter()
print(c.bump(2), c.bump(0), c.count)

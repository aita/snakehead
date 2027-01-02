# snakehead: mode=python
"""A method's default that is a constant of its class, assigned again later in the body and from outside."""


class Search:
    FIRST, LAST = "first", "last"
    how = None
    n = 1

    def go(self, xs, how=FIRST, n=n):
        return xs[0] if how == Search.FIRST else xs[-1], how, n

    n = 2

    def again(self, n=n, how=how):
        return n, how

    @staticmethod
    def plain(n=n, *, how=LAST):
        return n, how


s = Search()
print(s.go([1, 2, 3]), s.go([1, 2, 3], Search.LAST), s.go("ab", n=5))
print(s.again(), s.again("x"), Search.plain(), Search.n)
Search.n = 9
print(s.again(), Search.plain(), s.n)

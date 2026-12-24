class A:
    def go(self, n):
        return n + 1


def run(a: A) -> int:
    return a.go(2)

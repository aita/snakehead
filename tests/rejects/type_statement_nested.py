# error: 3:5: a type statement is supported only at the top of a module yet, outside functions, classes and blocks
def f(x: int) -> int:
    type Loc = list[int]
    y: Loc = [x]
    return len(y)


class K:
    type In = int

    def g(self, x: int) -> int:
        return x


if f(1):
    type Late = int
print(f(1), K().g(2))

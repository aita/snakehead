"""Comprehensions in a loop at the module's top read the loop's variable."""


class C:
    def __str__(self) -> str:
        return "c"


for c in [C(), C()]:
    print(c, str(c), [str(c) for _ in range(2)])
for i in range(2):
    for j in (3, 4):
        print([i + j + k for k in range(2)], sum(i * j for _ in range(3)))

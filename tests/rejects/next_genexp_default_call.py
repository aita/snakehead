# error: 7:38: next() of a generator expression with a default that is not a name or a constant is not supported yet: assign it to a variable first
def f() -> int:
    return 1


xs = [1, 2]
print(next((x for x in xs if x > 2), f()))

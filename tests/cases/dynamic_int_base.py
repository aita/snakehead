# snakehead: mode=python
# int(x, base) of values whose types only the run knows
def number(s, b):
    return int(s, b)


print(number("ff", 16), number("0b11", 0), int(number("7", 8)), number(b"12", 5), number(" -1_0 ", 10))
print(number("z" * 30, 36))
for a in ((5, 10), ("z", 10), ("1", 99), ("1", "a"), ("1", 1), (None, 10), ("", 10)):
    try:
        number(*a)
    except (TypeError, ValueError) as e:
        print(type(e).__name__, e)


class Two:
    def __index__(self):
        return 2


print(number("101", Two()))

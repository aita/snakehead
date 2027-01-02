# snakehead: mode=python
"""The text of an f-string's piece is made before the next piece runs, whatever its type; `in` on a str."""


n = 10 ** 5000
def boom(): raise KeyError('boom')
def g(m):
    for k in range(4):
        try:
            if k == 0: print(f'{m} {boom()}')
            elif k == 1: print(f'{m!r}{m!s}{boom()}')
            elif k == 2: print(f'{[m]} {boom()}')
            else: print(str(m) + str(boom()))
        except (KeyError, ValueError) as e:
            print(k, type(e).__name__)
g(n); g(1.5)


def f(x, s="a red ball"):
    print(x in "a red ball", x not in s, x in str(s))
f("red")
f("")
try: f(3)
except TypeError as e: print(e)

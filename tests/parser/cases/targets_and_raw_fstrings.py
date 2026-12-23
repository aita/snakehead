"""Targets the parser must take as CPython does, raw f-strings with a backslash before a brace,\nleading zeros CPython allows, a starred subscript and a bare * before keyword-only parameters."""
import sys

a = b = [1, 2, 3]
a[0], (b[1], *c) = 4, (5, 6, 7)
x: int = 1
(y): int = 2
a[0] += 1
for i, (j, *k) in [(1, (2, 3))]:
    pass
with open(__file__) as (f):
    pass
print([v for v, w in [(1, 2)]])
del (a), [b[0]]
del ()
tag = "3.14"
key = rf"Software\Python\PythonCore\{tag}\InstallPath"
pipe = rf"\\.\pipe\LOCAL\{sys.platform}"
zero = 00
under = 0_0
octal = 0o17
fl = 01.5
imag = 09j
starred_index = {(1, 2): 0}[*(1, 2)]
pair = {(1, 2): 0}[*(1,), 2]


def kwonly(a: int, *, b: int = 0) -> int:
    return a + b

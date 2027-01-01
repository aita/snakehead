# snakehead: mode=python
# expect: unsupported operand type(s) for +: 'int' and 'str'
# expect-line: 13
# expect-cpython: TypeError
"""A function of a standard module, held as a value, faults at its call: the traceback names that line, not the one
that names the function."""
import operator

add = operator.add
print(add(1, 2))


print(add(1, "a"))

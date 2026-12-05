# expect: NameError: name 'SCALE' is not defined
# expect-file: nmlt_b.py
# expect-line: 6
# expect-cpython: NameError
"""A function reading its own module's name, called back while that module is still
initialising, before the name is bound (PR 4c): CPython's NameError."""
import nmlt_b

print(nmlt_b.SCALE)

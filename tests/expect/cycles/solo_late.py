# expect: AttributeError: module 'sllt_a' has no attribute 'x' (consider renaming 'sllt_a.py' if it has the same name as a library you intended to import)
# expect-file: sllt_b.py
# expect-line: 6
# expect-cpython: AttributeError
"""Another module's function reading a module's variable while only that module is still
initialising, before the variable is bound (PR 4c): CPython's AttributeError, at run
time."""
import sllt_a

print(sllt_a.x)

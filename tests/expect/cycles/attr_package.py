# expect: AttributeError: partially initialized module 'atpk.a' from 'atpk/a.py' has no attribute 'NAME' (most likely due to a circular import)
# expect-file: b.py
# expect-line: 4
# expect-cpython: AttributeError
"""`m.x` at the top of a submodule, while the sibling it reads is still initialising (PR 4c):
CPython 3.14's AttributeError for a submodule."""
import atpk.a

print(atpk.a.NAME)

# expect: AttributeError: module 'glst_a' has no attribute 'x' (consider renaming 'glst_a.py' if it has the same name as a library you intended to import)
# expect-file: glst_b.py
# expect-line: 4
# expect-cpython: AttributeError
"""A variable some function sets through `global`, read by another module before that function
ran and before its module's top assigns it (PR 4c): the flag set at every store says it is
not bound yet, CPython's AttributeError."""
import glst_a

print(glst_a.x)

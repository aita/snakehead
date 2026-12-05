# expect: AttributeError: module 'flgl_a' has no attribute 'total' (consider renaming 'flgl_a.py' if it has the same name as a library you intended to import)
# expect-file: flgl_b.py
# expect-line: 7
# expect-cpython: AttributeError
"""A variable a module's top assigns only inside an if after its import of the other module of the
cycle, read through a function that module's top calls (PR 4c): not bound yet, so
CPython's AttributeError. The variable has a flag, set where the if assigns it."""
import flgl_a

print(flgl_a.total)

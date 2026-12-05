# expect: AttributeError: module 'atsh_a' has no attribute 'SIZE' (consider renaming 'atsh_a.py' if it has the same name as a library you intended to import)
# expect-file: atsh_b.py
# expect-line: 7
# expect-cpython: AttributeError
"""`m.x` through a function a top calls, while m, a module beside the program, is still
initialising (PR 4c): CPython 3.14's AttributeError, with the shadowing hint."""
import atsh_a

print(atsh_a.SIZE)

# expect: ImportError: cannot import name 'late' from 'imsh_a' (consider renaming 'imsh_a.py' if it has the same name as a library you intended to import)
# expect-file: imsh_b.py
# expect-line: 6
# expect-cpython: ImportError
"""`from m import x` while m, a module beside the program, is still initialising and has not
bound x yet (PR 4c): CPython 3.14's ImportError, with the shadowing hint, and the path as
tracebacks name it (D3)."""
import imsh_a

print(imsh_a.late())

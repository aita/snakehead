# expect: ImportError: cannot import name 'LIMIT' from partially initialized module 'impk.a' (most likely due to a circular import) (impk/a.py)
# expect-file: b.py
# expect-line: 5
# expect-cpython: ImportError
"""`from pkg.m import x` inside a function, run while pkg.m is still initialising (PR 4c):
CPython 3.14's ImportError for a submodule, with the path as tracebacks name it (D3)."""
import impk.a

print(impk.a.LIMIT)

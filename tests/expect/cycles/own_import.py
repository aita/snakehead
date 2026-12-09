# expect: AttributeError: module 'owim_a' has no attribute 'X' (consider renaming 'owim_a.py' if it has the same name as a library you intended to import)
# expect-file: owim_b.py
# expect-line: 7
"""A function reads `m.x` while its own module's `import m` has not finished (an import cycle):
CPython raises NameError for m, not bound there yet; Snakehead raises AttributeError for m.x with
CPython's text, as for any read of a module still initialising (SPEC.md
3.4)."""
import owim_b

print(owim_b.f())

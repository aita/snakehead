# expect: AttributeError: module 'owfr_a' has no attribute 'X' (consider renaming 'owfr_a.py' if it has the same name as a library you intended to import)
# expect-file: owfr_b.py
# expect-line: 7
"""A function reads a name bound by its module's `from m import x`, while that import has not
run yet (an import cycle): CPython raises NameError for x; Snakehead reads m.x, and raises
AttributeError with CPython's text (SPEC.md 3.4)."""
import owfr_b

print(owfr_b.f())

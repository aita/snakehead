# expect: AttributeError: module 'bslt_a' has no attribute 'Shape' (consider renaming 'bslt_a.py' if it has the same name as a library you intended to import)
# expect-file: bslt_b.py
# expect-line: 6
# expect-cpython: AttributeError
"""A class statement whose base is a class of a module still initialising, not defined yet
(PR 4c): CPython raises AttributeError at the class line, where the bases are read."""
import bslt_a

print(bslt_a.Shape().sides())

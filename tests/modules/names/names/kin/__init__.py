"""A subpackage whose __init__.py imports a submodule that imports its sibling while the
package is still loading (from . import b, import names.kin.b): CPython imports the sibling
without the package's rest, and so does the loader."""
from . import a as a

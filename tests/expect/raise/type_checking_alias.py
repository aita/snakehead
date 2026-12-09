# expect: NameError: name 'Template' is not defined
# expect-line: 12
# expect-cpython: NameError
"""An old-style alias of a name only an `if TYPE_CHECKING:` block imports: the
assignment is run, so it raises NameError there, as in CPython, with an always-raises warning."""
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from string import Template

print("top")
Templates = list[Template]
print("not reached")

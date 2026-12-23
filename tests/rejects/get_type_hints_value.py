# error: 11:5: get_type_hints() takes a class of the program, by name (not a generic class, a protocol or a host class)
"""get_type_hints() takes a class by name."""
from typing import get_type_hints


class C:
    pass


c = C()
h = get_type_hints(c)

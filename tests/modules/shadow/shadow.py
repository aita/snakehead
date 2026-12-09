"""A module beside the program shadows the standard one of the same name, as CPython's
sys.path[0] does. The program's random.py and typing.py are beside it; the standard
modules' own imports still find theirs (string imports typing's Final). The sys.py beside it is
ignored: CPython's sys is built in, found before sys.path."""

import random
import string
import sys
from typing import X

print(random.X, X, string.digits)
print("sys", file=sys.stderr)

"""A module beside the program shadows the standard one of the same name, as CPython's
sys.path[0] does. The program's random.py and typing.py are beside it."""

import random
from typing import X

print(random.X, X)

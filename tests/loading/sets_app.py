"""A module that the program loads gives its variables other values, which the program's own code finds."""
import importlib
import sys

import sets_api

sys.path.insert(0, sys.argv[1])
sets_api.bump()
sets_api.show()
importlib.import_module("sets")
sets_api.bump()
sets_api.show()
print(sets_api.LIMIT, sets_api.TITLE + "!", [n for n in range(5) if sets_api.within(n)])

# SPDX-License-Identifier: MIT
"""What loaded modules give to the program's typed functions, and get of them: a module of plugins/given_*.py, by name."""
import importlib
import sys

import given_api
import given_calls
import given_dicts

sys.path.insert(0, sys.argv[1])
importlib.import_module("given_" + sys.argv[2]).main()

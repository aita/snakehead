# SPDX-License-Identifier: MIT
"""A program whose loaded modules put things of other types into its containers, whatever their hints say (open_all.build)."""
import importlib
import sys

import open_api

sys.path.insert(0, sys.argv[1])
for name in sys.argv[2:]:
    importlib.import_module(name).main()
print(len(open_api.names))

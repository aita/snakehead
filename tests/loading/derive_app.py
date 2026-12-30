# SPDX-License-Identifier: MIT
"""A program whose loaded modules derive from its classes, and from the standard library's."""
import importlib
import sys

import derive_api
import derive_data_api  # noqa: F401  (for the modules)
import derive_level_api  # noqa: F401

sys.path.insert(0, sys.argv[1])

for name in sys.argv[2:] or ["derive_shapes", "derive_plugins", "derive_errors", "derive_more", "derive_std", "derive_star", "derive_data", "derive_level", "derive_base", "derive_line"]:
    print("--", name)
    importlib.import_module(name).main()

for s in derive_api.shapes:
    print(derive_api.show(s), type(s).__name__, isinstance(s, derive_api.Square))
print(derive_api.largest().name)
print(repr(importlib.import_module("derive_shapes")).split(" from ")[0], str(derive_api.shapes[-1]))

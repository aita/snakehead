# SPDX-License-Identifier: MIT
"""A program that keeps the types in its containers, as every one without open in [exports]."""
import importlib
import sys

import strict_api

sys.path.insert(0, sys.argv[1])
importlib.import_module("strict_plug").main()
print(strict_api.show())

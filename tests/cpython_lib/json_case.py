# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What Lib/test/test_json/__init__.py gives its tests: loads and dumps as methods."""
import json
import unittest


class PyTest(unittest.TestCase):
    def loads(self, *args, **kwargs):
        return json.loads(*args, **kwargs)

    def dumps(self, *args, **kwargs):
        return json.dumps(*args, **kwargs)

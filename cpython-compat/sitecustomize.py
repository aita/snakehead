# SPDX-License-Identifier: MIT
"""Run at startup when this directory is on PYTHONPATH: runs snakehead/_startup.py, by its path.

For a checkout of Snakehead alone: an installed support package is the directory snakehead/ and
nothing beside it, since an environment has one sitecustomize, which may be someone else's.
"""
import os
from importlib.machinery import SourceFileLoader
from types import ModuleType

_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "snakehead", "_startup.py")
_startup = ModuleType("snakehead._startup")
_startup.__file__ = _path
SourceFileLoader("snakehead._startup", _path).exec_module(_startup)

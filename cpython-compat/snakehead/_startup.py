# SPDX-License-Identifier: MIT
"""Run when the interpreter starts (cpython-compat/sitecustomize.py, when that directory is on
PYTHONPATH): a Snakehead program's ``concurrent.futures.InterpreterPoolExecutor`` behaves as
compiled (_futures.py, the support package's snakehead.futures), on CPython 3.14 and before it.

What starts it runs this file by its path (``runpy`` and ``import`` of the package would load more
than the hook needs, and might find a program's own ``snakehead``).

The program keeps CPython's spelling (``from concurrent.futures import InterpreterPoolExecutor``),
so the class is put in place where CPython's module is loaded:

- Nothing is imported here but what the interpreter has already loaded at startup (os, sys and
  importlib's machinery), so that a module beside the program still shadows a standard one
  (typing.py, say) as it would without the support package (tests/modules/shadow).
- A finder stays first on sys.meta_path for the whole run. Each time the standard
  concurrent.futures is found (the first import, an import again after it left sys.modules, or
  importlib.util.find_spec, which throws the spec away), the loader of the spec it gives installs
  the class once the module has run. A concurrent.futures that is not the standard library's (a
  program's own concurrent/ package) is left to the other finders, untouched.
- A concurrent.futures loaded before this file runs (a .pth file of site-packages imports it) gets
  the class here, lazily: its first ``InterpreterPoolExecutor`` attribute read loads it.
- The implementation is loaded by its path, under the name snakehead._futures, never by
  ``import snakehead.futures``: a program's own snakehead.py or snakehead/ would stand for it.

``python -S`` and ``python -I`` run no sitecustomize (and -I reads no PYTHONPATH), so there the
class is CPython's own (3.14) or missing (before 3.14), as without the support package.
"""
from __future__ import annotations

import os
import sys
from importlib.machinery import ModuleSpec, PathFinder, SourceFileLoader
from types import ModuleType

_HERE = os.path.dirname(os.path.abspath(__file__))
_IMPL = "snakehead._futures"
# the standard library's directory (os.py is in it, and so is concurrent/)
_STDLIB = os.path.normcase(os.path.dirname(os.path.abspath(os.__file__)))


def _support() -> ModuleType:
    """The support package's executor module, loaded once, by its path."""
    module = sys.modules.get(_IMPL)
    if module is not None:
        return module
    path = os.path.join(_HERE, "_futures.py")
    loader = SourceFileLoader(_IMPL, path)
    spec = ModuleSpec(_IMPL, loader, origin=path)
    module = ModuleType(_IMPL)
    module.__spec__ = spec
    module.__loader__ = loader
    module.__file__ = path
    sys.modules[_IMPL] = module
    try:
        loader.exec_module(module)
    except BaseException:
        del sys.modules[_IMPL]
        raise
    return module


def _standard(origin: str | None) -> bool:
    """Whether a concurrent.futures found at [origin] is the standard library's."""
    if origin is None:
        return False
    # <stdlib>/concurrent/futures/__init__.py
    stdlib = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(origin))))
    return os.path.normcase(stdlib) == _STDLIB


class _PatchFutures:
    """Finds the standard concurrent.futures as the path finder does, with a loader that installs
    the support package's executor in it once it has run. Stays on sys.meta_path."""

    def find_spec(self, name: str, path: object = None, target: object = None) -> ModuleSpec | None:
        if name != "concurrent.futures":
            return None
        spec = PathFinder.find_spec(name, path, target)  # type: ignore[arg-type]
        if spec is None or spec.loader is None or not _standard(spec.origin):
            return None   # (not found here, or a program's own: the other finders' as before)
        loader = spec.loader
        run = loader.exec_module

        def exec_module(module: ModuleType) -> None:
            run(module)
            # (the module, not concurrent.futures: the package's attribute is set once this returns)
            setattr(module, "InterpreterPoolExecutor", _support().InterpreterPoolExecutor)

        # (the path finder makes a loader for each spec it gives: this one is the spec's alone)
        loader.exec_module = exec_module  # type: ignore[method-assign]
        return spec


def _patch_loaded(module: ModuleType) -> None:
    """concurrent.futures loaded before this file ran: the class put in place at its first read
    (a module __getattr__, as CPython 3.14's own lazy names), so nothing more is imported now."""
    if not _standard(getattr(module, "__file__", None)):
        return
    module.__dict__.pop("InterpreterPoolExecutor", None)
    before = module.__dict__.get("__getattr__")

    def __getattr__(name: str) -> object:
        if name == "InterpreterPoolExecutor":
            cls = _support().InterpreterPoolExecutor
            setattr(module, name, cls)
            return cls
        if before is not None:
            return before(name)
        raise AttributeError(f"module {module.__name__!r} has no attribute {name!r}")

    setattr(module, "__getattr__", __getattr__)


sys.meta_path.insert(0, _PatchFutures())
if "concurrent.futures" in sys.modules:
    _patch_loaded(sys.modules["concurrent.futures"])

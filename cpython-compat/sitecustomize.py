"""Run at startup when the support package (cpython-compat/) is on PYTHONPATH: a Snakehead
program's ``concurrent.futures.InterpreterPoolExecutor`` behaves as compiled (snakehead/futures.py),
on CPython 3.14 and before it.

Nothing is imported here but what the interpreter has already loaded: the class is put in place
when the program first imports concurrent.futures (an import hook on that one name), so that a
module beside the program still shadows a standard one (typing.py, say) as it would without the
support package (tests/modules/shadow)."""
from __future__ import annotations

import importlib
import sys
from importlib.machinery import ModuleSpec, PathFinder
from types import ModuleType


class _PatchFutures:
    """Finds concurrent.futures as the path finder does and, once it has run, installs the support
    package's executor in it; then leaves sys.meta_path."""

    def find_spec(self, name: str, path: object = None, target: object = None) -> ModuleSpec | None:
        if name != "concurrent.futures":
            return None
        sys.meta_path.remove(self)
        spec = PathFinder.find_spec(name, path, target)  # type: ignore[arg-type]
        loader = None if spec is None else spec.loader
        if spec is None or loader is None:
            return spec
        run = loader.exec_module

        def exec_module(module: ModuleType) -> None:
            run(module)
            # (the module, not concurrent.futures: the package's attribute is set once this returns)
            setattr(module, "InterpreterPoolExecutor", importlib.import_module("snakehead.futures").InterpreterPoolExecutor)

        loader.exec_module = exec_module  # type: ignore[method-assign]
        return spec


sys.meta_path.insert(0, _PatchFutures())

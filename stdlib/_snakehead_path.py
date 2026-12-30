# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""sys.path, which the compiler reads as _sys_path here (Syntax.Implicit_import): where importlib.import_module
looks for a module that is not the program's. It is empty until the program adds to it, and one list for the
program and the modules it loads. The register VM's alone (docs/design/loading.md)."""
from __future__ import annotations

from snakehead.pragma import cpp

__all__ = ["_sys_path"]


@cpp("snakehead::loading::search_path", raises=False, allocates="allocates the list, once")
def _search_path() -> list[str]: ...


_sys_path: list[str] = _search_path()

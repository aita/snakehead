# SPDX-License-Identifier: MIT
"""snakehead.stubs: what the file that describes a C++ host's API says (docs/hosts.md, "The stub").

    # arena.stubgen.py
    from snakehead.stubs import function, stubgen

    stubgen(
        header="arena.hpp",
        namespace="arena",
        output="arena.pyi",
        module="arena",
        functions={"arena::Node::pos": function(property=True)},
    )

`snakehead stubgen arena.stubgen.py` reads the calls and does not run the file, so their arguments are literals. `python arena.stubgen.py`
runs that command, with the arguments it was given (--check). Its name is that of no module, so that no import takes it for the host's.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from typing import final

__all__ = ["Function", "function", "stubgen"]


@final
@dataclass(frozen=True, kw_only=True)
class Function:
    """What the C++ of a function or a method does not say: function()."""
    reenters: bool = False
    allocates: bool = False
    name: str | None = None
    args: str | None = None
    keyword_only: str | None = None
    optional: bool = False
    property: bool = False
    setter: str | None = None
    no_override: str | None = None
    noraise: bool = False


def function(*, reenters: bool = False, allocates: bool = False, name: str | None = None, args: str | None = None, keyword_only: str | None = None,
             optional: bool = False, property: bool = False, setter: str | None = None, no_override: str | None = None, noraise: bool = False) -> Function:
    """A value of stubgen()'s functions."""
    return Function(reenters=reenters, allocates=allocates, name=name, args=args, keyword_only=keyword_only, optional=optional,
                    property=property, setter=setter, no_override=no_override, noraise=noraise)


def stubgen(*, output: str, module: str, header: str | None = None, module_interface: str | None = None, trace_output: str | None = None,
            descriptors: bool = False, attributes: bool = False, namespace: str | None = None, clang_args: Sequence[str] = (),
            exclude: Sequence[str] = (), functions: Mapping[str, Function] | None = None) -> None:
    """The stub of one Python module: where the calling file is the program, `snakehead stubgen` of that file."""
    caller = sys._getframe(1).f_globals
    if caller.get("__name__") != "__main__":
        return
    exe = os.environ.get("SNAKEHEAD") or shutil.which("snakehead")
    if exe is None:
        sys.exit("snakehead.stubs: the command snakehead is not on PATH: SNAKEHEAD names it")
    code = subprocess.run([exe, "stubgen", str(caller["__file__"]), *sys.argv[1:]]).returncode
    if code != 0:
        sys.exit(code)

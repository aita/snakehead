# SPDX-License-Identifier: MIT
"""CPython as the oracle of the escape analysis: which objects outlive the function that makes them.

    python tests/escape_oracle.py PROGRAM < SITES

SITES is what `snakehead check --report=escapes` says of the program. It is run under CPython, and each object
made at a site said to be in its function's frame is watched through a weak reference: after that
function has returned (and a collection, for objects in a cycle) nothing may hold it; and in a loop
nothing may hold the one before the last, whose storage the loop reuses. Each that is held is
printed on the real stdout, `LINE:COLUMN CLASS: why`, then `watched: N objects at M sites`; the program's own output is
dropped. A program is stopped after BUDGET seconds, with what was seen by then. A class with no __init__ of its own or generated, or that no weak reference can be made to, is not seen.
"""
import gc
import importlib
import io
import os
import re
import runpy
import sys
import time
import types
import weakref


BUDGET = 20.0


class Enough(BaseException):
    """The budget is spent."""


def called_at(frame: types.FrameType) -> tuple[int, int] | None:
    """Where the call that `frame` is making starts: its line and column, from 1 as the report's."""
    for k, p in enumerate(frame.f_code.co_positions()):
        if k == frame.f_lasti // 2:
            return None if p[0] is None or p[2] is None else (p[0], p[2] + 1)
    return None


class Watch:
    def __init__(self, path: str, sites: dict[tuple[int, int], str]) -> None:
        self.path, self.sites = path, sites
        self.live: dict[int, list[tuple[tuple[int, int], weakref.ref[object]]]] = {}   # by the maker's frame
        self.left: list[tuple[tuple[int, int], weakref.ref[object]]] = []   # of functions that have returned
        self.held: dict[tuple[int, int], str] = {}
        self.seen: dict[tuple[int, int], int] = {}
        self.end = time.monotonic() + BUDGET

    def holds(self, ref: "weakref.ref[object]") -> bool:
        """Whether anything holds it but a frame (a traceback's, of a function left by an exception)
        and an AttributeError's `obj`, which Snakehead's has not."""
        if ref() is None:
            return False
        gc.collect()
        o = ref()
        return o is not None and any(not isinstance(r, (types.FrameType, AttributeError)) for r in gc.get_referrers(o))

    def settle(self) -> None:
        left, self.left = self.left, []
        for at, ref in left:
            if at not in self.held and self.holds(ref):
                self.held[at] = "held after the function that made it returned"

    def __call__(self, frame: types.FrameType, event: str, arg: object) -> None:
        sys.setprofile(None)
        if time.monotonic() > self.end:
            raise Enough
        try:
            if self.left:
                self.settle()
            if event == "call" and frame.f_code.co_name == "__init__" and frame.f_back is not None:
                maker = frame.f_back
                if os.path.abspath(maker.f_code.co_filename) == self.path and frame.f_code.co_argcount:
                    at = called_at(maker)
                    if at in self.sites:
                        try:
                            ref = weakref.ref(frame.f_locals[frame.f_code.co_varnames[0]])
                        except TypeError:   # __slots__
                            return
                        mine = self.live.setdefault(id(maker), [])
                        before = [r for a, r in mine if a == at]
                        if len(before) > 1 and at not in self.held and self.holds(before[-2]):
                            self.held[at] = "held when the loop reuses its storage"
                        mine.append((at, ref))
                        self.seen[at] = self.seen.get(at, 0) + 1
            elif event == "return":
                mine = self.live.pop(id(frame), [])
                for at, ref in mine:
                    if arg is not None and ref() is arg:
                        self.held.setdefault(at, "returned by the function that made it")
                self.left += mine
        finally:
            sys.setprofile(self)


def main() -> int:
    path = os.path.abspath(sys.argv[1])
    name = os.path.basename(path)
    sites = {(int(m[1]), int(m[2])): m[3] for m in re.finditer(rf"^{re.escape(name)}:(\d+):(\d+) (.+?): frame\b", sys.stdin.read(), re.M)}
    out, sys.stdout = sys.stdout, io.TextIOWrapper(io.BytesIO(), encoding="utf-8")
    sys.stderr = io.StringIO()
    sys.argv = [path]
    sys.path[0] = os.path.dirname(path)
    w = Watch(path, sites)
    if sites:
        # (the standard library's modules before the watch, which only looks at the program's own functions: watched, their import takes a second)
        for m in re.findall(r"^(?:import|from)[ ]+([\w.]+)", open(path, encoding="utf-8").read(), re.M):
            if m.split(".")[0] in sys.stdlib_module_names and m != "__future__":
                try:
                    importlib.import_module(m)
                except ImportError:   # the program's own error, or a module beside it
                    pass
        gc.disable()
        sys.setprofile(w)
        try:
            runpy.run_path(path, run_name="__main__")
        except BaseException:   # the program's own end, or Enough
            pass
        sys.setprofile(None)
        w.settle()
    for (line, col), why in sorted(w.held.items()):
        print(f"{line}:{col} {sites[line, col]}: {why}", file=out)
    print(f"watched: {sum(w.seen.values())} objects at {len(w.seen)} of {len(sites)} sites", file=out)
    out.flush()
    os._exit(1 if w.held else 0)


if __name__ == "__main__":
    main()

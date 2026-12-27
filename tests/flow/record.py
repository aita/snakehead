# SPDX-License-Identifier: MIT
"""The types that names hold while a program runs under CPython, a line each, as `SNAKEHEAD_FLOW_SHOW=1` tells the sets (tests/flow_test.py).

    python record.py OUT PROGRAM [ARGS...]

Every call and return of a function of the program's directory is looked at for its first 200 calls, then one in 97:
the parameters at the call; the result, the locals and the fields of `self` at the return. At the end the variables of
the program's modules.
"""
import array
import dis
import os
import sys
import types

out, program = sys.argv[1], os.path.realpath(sys.argv[2])
root = os.path.dirname(program) + os.sep
seen = {}
count = {}
CO_OPTIMIZED, CO_GENERATOR = 0x1, 0x20 | 0x80 | 0x200
RETURN = dis.opmap["RETURN_VALUE"]


def own(c):
    module = sys.modules.get(c.__module__)
    path = getattr(module, "__file__", None)
    return c.__module__ == "__main__" or path is not None and os.path.realpath(path).startswith(root)


BUILT_IN = (array.array, int, float, bool, str, bytes, type(None), list, dict, set, frozenset, tuple, range, types.FunctionType, types.MethodType, types.BuiltinFunctionType)


def note(key, value):
    t = type(value)
    if isinstance(value, type):
        name = "type"
    elif own(t) or t in BUILT_IN or t.__name__.endswith("iterator") or t.__module__ == "builtins":
        name = t.__name__
    else:
        name = "~" + t.__name__   # (a library's class, which has another name here)
    seen.setdefault(key, set()).add(name)


def profile(frame, event, arg):
    code = frame.f_code
    if event not in ("call", "return") or not code.co_filename.startswith(root) or not code.co_flags & CO_OPTIMIZED:
        return
    if code.co_name.startswith("<") and code.co_name != "<lambda>" or code.co_name == "__annotate__":
        return   # (a generator expression, the scope of type parameters)
    n = count.get(code, 0) + 1
    count[code] = n
    if n > 400 and n % 97:
        return
    where = (os.path.basename(code.co_filename), code.co_firstlineno, code.co_name)
    values = frame.f_locals
    if event == "call":
        for name in code.co_varnames[: code.co_argcount + code.co_kwonlyargcount]:
            if name in values:
                note(("v", *where, name), values[name])
        return
    # (a return, not the way out of a raise, which a profile function is told as a return of None)
    if not code.co_flags & CO_GENERATOR and code.co_code[frame.f_lasti] == RETURN:
        note(("r", *where), arg)
    for name in code.co_varnames:
        if name in values:
            note(("v", *where, name), values[name])
    this = values.get(code.co_varnames[0]) if code.co_argcount else None
    # (the fields of an object whose classes are all the program's: a library's class has others here than under CPython)
    if this is not None and hasattr(this, "__dict__") and not isinstance(this, (type, types.FunctionType, types.MethodType, types.ModuleType)) \
            and all(own(c) for c in type(this).__mro__[:-1]):
        for name, value in vars(this).items():
            note(("f", type(this).__name__, name), value)


sys.argv = sys.argv[2:]
sys.path.insert(0, root)
source = open(program, encoding="utf-8").read()
names = {"__name__": "__main__", "__file__": program}
sys.setprofile(profile)
try:
    exec(compile(source, program, "exec"), names)
except SystemExit:
    pass
finally:
    sys.setprofile(None)
modules = [(os.path.basename(program), names)]
for module in list(sys.modules.values()):
    path = getattr(module, "__file__", None)
    if path and os.path.realpath(path).startswith(root):
        modules.append((os.path.basename(path), vars(module)))
for file, variables in modules:
    for name, value in variables.items():
        if not name.startswith("__"):
            note(("g", file, name), value)
with open(out, "w", encoding="utf-8") as f:
    for key, types in sorted(seen.items(), key=repr):
        f.write(" ".join(map(str, key)) + "\t" + ",".join(sorted(types)) + "\n")

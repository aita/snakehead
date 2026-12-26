# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""What a test file has as `pytest` in `snakehead test`, and the runner of the tests (docs/design/test-pytest.md).

It is compiled to bytecode as the test files are, and runs on the register VM. Its names, their arguments and what they
do are pytest's as its documentation says them; nothing of its code is here. What is not here is a refusal that is noted
(runtime/vm/loading.inc, no_module_attribute), not an AttributeError. The runner's part, below, is called by the module that Driver.Tests writes.
"""
from enum import Enum

# -- outcomes -----------------------------------------------------------------------------------------------------


class OutcomeException(BaseException):
    """What skip(), fail() and xfail() raise: no Exception, so that a test's `except Exception` leaves it alone"""

    def __init__(self, msg="", pytrace=True):
        super().__init__(msg)
        self.msg = msg
        self.pytrace = pytrace


class Skipped(OutcomeException):
    def __init__(self, msg="", allow_module_level=False):
        super().__init__(msg)
        self.allow_module_level = allow_module_level


class Failed(OutcomeException):
    pass


class XFailed(OutcomeException):
    pass


class UsageError(Exception):
    """Wrong use of a mark, which stops the collection of its file"""


class _Skip:
    """skip(), and the exception that it raises as skip.Exception"""

    Exception = Skipped

    def __call__(self, reason="", *, allow_module_level=False):
        raise Skipped(reason, allow_module_level)


class _Fail:
    Exception = Failed

    def __call__(self, reason="", pytrace=True):
        raise Failed(reason, pytrace)


class _XFailCall:
    Exception = XFailed

    def __call__(self, reason=""):
        raise XFailed(reason)


skip = _Skip()
fail = _Fail()
xfail = _XFailCall()


# -- raises -------------------------------------------------------------------------------------------------------


class ExceptionInfo:
    def __init__(self):
        self._snk_value = None

    @property
    def value(self):
        assert self._snk_value is not None, ".value can only be used after the context manager exits"
        return self._snk_value

    @property
    def type(self):
        return type(self.value)

    @property
    def typename(self):
        return type(self.value).__name__

    def match(self, regexp):
        __tracebackhide__ = True
        if not _tools["search"](regexp, str(self.value)):
            raise AssertionError(f"Regex pattern did not match.\n  Expected regex: {regexp!r}\n  Actual message: {str(self.value)!r}")
        return True

    def errisinstance(self, exc):
        return isinstance(self.value, exc)

    def __repr__(self):
        return "<ExceptionInfo for raises contextmanager>" if self._snk_value is None else f"<ExceptionInfo {self._snk_value!r}>"


class _Raises:
    def __init__(self, expected, match):
        self.expected = expected
        self.regexp = match
        self.info = ExceptionInfo()

    def __enter__(self):
        return self.info

    def __exit__(self, kind, value, traceback):
        if value is None:
            raise Failed(f"DID NOT RAISE {self.expected!r}")
        if not isinstance(value, self.expected):
            return False
        self.info._snk_value = value
        if self.regexp is not None:
            self.info.match(self.regexp)
        return True


def _exceptions(expected):
    kinds = expected if isinstance(expected, tuple) else (expected,)
    if not kinds:
        raise ValueError("Expected an exception type or a tuple of exception types, but got `()`. Raising exceptions is already understood as failing the test, so you don't need any special code to say 'this should never raise an exception'.")
    for kind in kinds:
        if not isinstance(kind, type):
            raise TypeError(f"expected exception must be a BaseException type, not '{type(kind).__name__}'")
    return expected


def raises(expected_exception=None, *args, match=None, **kwargs):
    if expected_exception is None:
        if match is None:
            raise ValueError("You must specify at least one parameter to match on.")
        expected_exception = BaseException
    _exceptions(expected_exception)
    if not args:
        if kwargs:
            raise TypeError("Unexpected keyword arguments passed to pytest.raises: " + ", ".join(sorted(kwargs)) + "\nUse context-manager form instead?")
        return _Raises(expected_exception, match)
    func = args[0]
    if not callable(func):
        raise TypeError(f"{func!r} object (type: {type(func)}) must be callable")
    with _Raises(expected_exception, match) as info:
        func(*args[1:], **kwargs)
    return info


# -- approx -------------------------------------------------------------------------------------------------------


def _number(x):
    return isinstance(x, (int, float)) and not isinstance(x, bool)


def _refuse_unknown_number(x):
    kind = type(x).__name__
    if kind in ("Decimal", "Fraction", "complex"):
        _refuse(f"pytest.approx() with a {kind}")


class ApproxBase:
    def __ne__(self, actual):
        return not (self == actual)

    def __bool__(self):
        raise AssertionError("approx() is not supported in a boolean context.\nDid you mean: `assert a == approx(b)`?")


class ApproxScalar(ApproxBase):
    def __init__(self, expected, rel, abs, nan_ok):
        for which, tolerance in (("relative", rel), ("absolute", abs)):
            if tolerance is not None:
                _refuse_unknown_number(tolerance)
                if not isinstance(tolerance, (int, float)):
                    raise TypeError(f"{which} tolerance for a scalar value must be an int, float or Decimal, got {type(tolerance).__name__}")
                if which == "relative" and not _number(expected) and not isinstance(expected, bool):
                    raise TypeError(f"expected value must support abs(...) when relative tolerance is used, got {type(expected).__name__}")
        self.expected = expected
        self.rel = rel
        self.abs = abs
        self.nan_ok = nan_ok

    @property
    def tolerance(self):
        absolute = 1e-12 if self.abs is None else self.abs
        if absolute < 0:
            raise ValueError(f"absolute tolerance can't be negative: {absolute}")
        if absolute != absolute:
            raise ValueError("absolute tolerance can't be NaN.")
        if self.rel is None and self.abs is not None:
            return absolute
        relative = (1e-6 if self.rel is None else self.rel) * _abs(self.expected)
        if relative < 0:
            raise ValueError(f"relative tolerance can't be negative: {relative}")
        if relative != relative:
            raise ValueError("relative tolerance can't be NaN.")
        return max(relative, absolute)

    def __eq__(self, actual):
        expected = self.expected
        _refuse_unknown_number(actual)
        if isinstance(expected, bool) and not isinstance(actual, bool):
            return False
        if actual == expected:
            return True
        if not _number(expected) or not (_number(actual) or isinstance(actual, bool)):
            return False
        if expected != expected:
            return self.nan_ok and actual != actual
        if _abs(expected) == float("inf"):
            return False
        return _abs(expected - actual) <= self.tolerance

    def __repr__(self):
        if not _number(self.expected) or _abs(self.expected) == float("inf"):
            return str(self.expected)
        try:
            tolerance = self.tolerance
            shown = f"{tolerance:n}" if 1e-3 <= tolerance < 1e3 else f"{tolerance:.1e}"
        except ValueError:
            shown = "???"
        return f"{self.expected} \u00b1 {shown}"


_abs = abs


class ApproxSequence(ApproxBase):
    def __init__(self, expected, rel, abs, nan_ok):
        self.expected = expected
        self.items = [_approx_item(x, expected, rel, abs, nan_ok) for x in expected]

    def __eq__(self, actual):
        if not isinstance(actual, (list, tuple)) or len(actual) != len(self.items):
            return False
        for i in range(len(self.items)):
            if not (self.items[i] == actual[i]):
                return False
        return True

    def __repr__(self):
        shown = [repr(x) for x in self.items]
        if isinstance(self.expected, tuple):
            return "approx((" + ", ".join(shown) + ("," if len(shown) == 1 else "") + "))"
        return "approx([" + ", ".join(shown) + "])"


class ApproxMapping(ApproxBase):
    def __init__(self, expected, rel, abs, nan_ok):
        self.items = {k: _approx_item(v, expected, rel, abs, nan_ok) for k, v in expected.items()}

    def __eq__(self, actual):
        if not isinstance(actual, dict) or len(actual) != len(self.items):
            return False
        for k, x in self.items.items():
            if k not in actual or not (x == actual[k]):
                return False
        return True

    def __repr__(self):
        return "approx({" + ", ".join([f"{k!r}: {x!r}" for k, x in self.items.items()]) + "})"


def _approx_item(x, whole, rel, abs, nan_ok):
    _refuse_unknown_number(x)
    if isinstance(x, (list, tuple, dict)):
        raise TypeError(f"pytest.approx() does not support nested data structures: {x!r}\n  full {'mapping' if isinstance(whole, dict) else 'sequence'}={whole!r}")
    return ApproxScalar(x, rel, abs, nan_ok)


def approx(expected, rel=None, abs=None, nan_ok=False):
    _refuse_unknown_number(expected)
    if isinstance(expected, dict):
        return ApproxMapping(expected, rel, abs, nan_ok)
    if isinstance(expected, (list, tuple)):
        return ApproxSequence(expected, rel, abs, nan_ok)
    if isinstance(expected, (set, frozenset)):
        raise TypeError(f"pytest.approx() only supports ordered sequences, but got: {expected!r}")
    return ApproxScalar(expected, rel, abs, nan_ok)


# -- marks --------------------------------------------------------------------------------------------------------


class Mark:
    """A mark, also as a decorator: called with a function or a class alone, it is put on that; else it has the arguments"""

    def __init__(self, name, args, kwargs):
        self.name = name
        self.args = args
        self.kwargs = kwargs

    def __call__(self, *args, **kwargs):
        if len(args) == 1 and not kwargs and _markable(args[0]):
            _marks.append((args[0], "", self))
            return args[0]
        return self.with_args(*args, **kwargs)

    def with_args(self, *args, **kwargs):
        return Mark(self.name, self.args + args, {**self.kwargs, **kwargs})

    def __repr__(self):
        return f"Mark(name={self.name!r}, args={self.args!r}, kwargs={self.kwargs!r})"


def _markable(x):
    kind = type(x).__name__
    return isinstance(x, type) or kind in ("function", "method", "builtin_function_or_method")


class MarkGenerator:
    def _snk_getattr(self, name):
        """__getattr__, which dynamic code does not have: the VM calls this one (dynamic.inc, dyn_getattr)"""
        if name[:1] == "_":
            raise AttributeError("Marker name must NOT start with underscore")
        if name in ("usefixtures", "filterwarnings"):
            _refuse(f"pytest.mark.{name}")
        return Mark(name, (), {})


mark = MarkGenerator()
_marks = []  # (what it is on, "" or the method's name, the mark), in the order of the decorators, the nearest first


def _on(cls, name, *decorators):
    """The decorators of the method `name` of cls, the nearest first (Driver.Tests.rewrite takes them off it)"""
    for d in decorators:
        if not isinstance(d, Mark):
            _refuse(f"a decorator of the method {name} that is no mark")
        _marks.append((cls, name, d))


class ParameterSet:
    def __init__(self, values, marks, id):
        self.values = values
        self.marks = marks
        self.id = id


def param(*values, marks=(), id=None):
    if isinstance(marks, Mark):
        marks = (marks,)
    if id is not None and not isinstance(id, str):
        raise TypeError(f"Expected id to be a string, got {type(id)}: {id!r}")
    return ParameterSet(values, tuple(marks), id)


# -- the tools that the runner's module gives, which a module that is loaded cannot have ---------------------------------


_tools = {}  # "refused": what was refused since the last call, "" for nothing; "search": whether a regexp is in a text


def _refuse(what):
    """(the word Snakehead in it: the runtime notes what is raised so, errors.cpp)"""
    raise NotImplementedError(what + " is not supported by Snakehead's pytest yet")


# -- the runner ---------------------------------------------------------------------------------------------------


class _File:
    def __init__(self, path):
        self.path = path
        self.dir = ""
        self.name = ""
        self.lines = []  # its tests, as the plan has them
        self.module = None
        self.error = None
        self.why = ""
        self.skipped = None
        self.items = []


class _Item:
    """One test: a function, or a method, with one set of parameters"""

    def __init__(self, file, classes, name, id, params, marks, refused):
        self.file = file
        self.classes = classes  # the names of the classes that it is in
        self.name = name
        self.shown = "::".join([*classes, name + id])
        self.params = params
        self.marks = marks
        self.refused = refused


def _call(f, *args, **kwargs):
    """What f gives, what it raised, and what was refused meanwhile"""
    _tools["refused"]()
    value = None
    error = None
    try:
        value = f(*args, **kwargs)
    except KeyboardInterrupt:
        raise
    except BaseException as e:
        error = e
    return value, error, _tools["refused"]()


def _words(text):
    return text.split(",") if text else []


# (names)


def _escaped(text):
    out = []
    for c in text:
        n = ord(c)
        if c == "\\":
            out.append("\\\\")
        elif c in "\n\r\t":
            out.append({"\n": "\\n", "\r": "\\r", "\t": "\\t"}[c])
        elif 32 <= n < 127:
            out.append(c)
        else:
            out.append(f"\\x{n:02x}" if n < 256 else f"\\u{n:04x}" if n < 65536 else f"\\U{n:08x}")
    return "".join(out)


def _value_id(value):
    """A parameter's part of a test's name by its value; None: its name and place say it"""
    if isinstance(value, str):
        return _escaped(value)
    if isinstance(value, bytes):
        return "".join([chr(b) if 32 <= b < 127 else f"\\x{b:02x}" for b in value])
    if value is None or isinstance(value, (bool, int, float)) or type(value).__name__ == "complex":
        return str(value)
    if isinstance(value, Enum) or (hasattr(value, "_value_") and hasattr(value, "_name_")):  # (a program's, too)
        return str(value)
    if _markable(value) and isinstance(getattr(value, "__name__", None), str):
        return value.__name__
    return None


def _set_ids(names, sets, ids, where):
    if ids is not None and not callable(ids):
        ids = list(ids)
        if len(ids) != len(sets) and len(ids) != 0:
            raise UsageError(f"In {where}: {len(sets)} parameter sets specified, with different number of ids: {len(ids)}")
    out = []
    for i, s in enumerate(sets):
        if s.id is not None:
            out.append(_escaped(s.id))
            continue
        given = ids[i] if isinstance(ids, list) and i < len(ids) else None
        if given is not None:
            if isinstance(given, str):
                out.append(_escaped(given))
            elif isinstance(given, (bool, int, float)):
                out.append(str(given))
            else:
                raise UsageError(f"In {where}: ids contains unsupported value {given!r} (type: {type(given)!r}) at index {i}. Supported types are: str, bytes, int, float, complex, bool, enum, regex or anything with a __name__.")
            continue
        parts = []
        for name, value in zip(names, s.values):
            shown = ids(value) if callable(ids) else None
            part = _value_id(shown) if shown is not None else None
            if part is None:
                part = _value_id(value)
            parts.append(name + str(i) if part is None else part)
        out.append("-".join(parts))
    if len(set(out)) != len(out):  # (each name once: those that are there twice get a number)
        next_of = {}
        taken = set(out)
        for i, name in enumerate(list(out)):
            if out.count(name) > 1 or name in next_of:
                sep = "_" if name[-1:].isdigit() else ""
                n = next_of.get(name, 0)
                while name + sep + str(n) in taken:
                    n += 1
                next_of[name] = n + 1
                taken.add(name + sep + str(n))
                out[i] = name + sep + str(n)
    return out


def _parametrized(marks, required, takes, where):
    """The sets of parameters of a test by its marks: (its id, name to value, the sets' own marks)"""
    calls = [([], {}, [])]
    for m in marks:
        if m.name != "parametrize":
            continue
        names, sets, ids = _parameters(m, where)
        for name in names:
            if name not in takes:
                raise UsageError(f"In {where}: function uses no argument '{name}'")
            if name not in required:
                raise UsageError(f"In {where}: function already takes an argument '{name}' with a default value")
            if name in calls[0][1]:
                raise UsageError(f"In {where}: duplicate parametrization of '{name}'")
        shown = _set_ids(names, sets, ids, where)
        calls = [([*id, part], {**params, **dict(zip(names, s.values))}, [*own, *s.marks]) for id, params, own in calls for part, s in zip(shown, sets)]
    return calls


def _parameters(m, where):
    def read(argnames, argvalues, indirect=False, ids=None, scope=None):
        return argnames, argvalues, indirect, ids

    argnames, argvalues, indirect, ids = read(*m.args, **m.kwargs)
    if indirect:
        _refuse("parametrize(indirect=...)")
    one = False
    if isinstance(argnames, str):
        names = [n.strip() for n in argnames.split(",") if n.strip()]
        one = "," not in argnames
    else:
        names = list(argnames)
    sets = []
    for v in argvalues:
        s = v if isinstance(v, ParameterSet) else ParameterSet((v,) if one else tuple(v), (), None)
        if len(s.values) != len(names):
            raise UsageError(f'{where}: in "parametrize" the number of names ({len(names)}):\n  {names}\nmust be equal to the number of values ({len(s.values)}):\n  {s.values}')
        sets.append(s)
    if not sets:
        empty = Mark("skip", (), {"reason": f"got empty parameter set for ({', '.join(names)})"})
        return names, [ParameterSet(tuple([None] * len(names)), (empty,), "NOTSET")], None
    return names, sets, ids


def _marks_of(x, name):
    return [m for of, n, m in _marks if of is x and n == name]


def _own_marks(module, holder, name, found, chain):
    """The marks of a test, the nearest first: its own, its class's and that one's bases', the module's"""
    out = _marks_of(holder, name) if holder is not None else _marks_of(found, "")
    for bases in reversed(chain):
        out += _listed(getattr(bases[-1], "pytestmark", []))
        for cls in bases:
            out += _marks_of(cls, "")
    return out + _listed(getattr(module, "pytestmark", []))


def _listed(marks):
    return list(marks) if isinstance(marks, (list, tuple)) else [marks]


def _collect(file):
    """The tests of a file that was imported, by the lines of the plan and the marks that are there now"""
    items = []
    without = []
    for line in file.lines:
        word, *rest = line.split("\t")
        if word == "refused":
            path = rest[0].split("::")
            items.append(_Item(file, path[:-1], path[-1], "", {}, [], rest[1]))
        elif word == "bound":
            if callable(getattr(file.module, rest[0], None)):
                items.append(_Item(file, [], rest[0], "", {}, [], "it is not a function or a class that the file defines"))
        elif word == "yields":
            path = rest[0].split("::")
            error = Failed(f"'yield' keyword is allowed in fixtures, but not in tests ({path[-1]})")
            if len(path) == 1:
                raise error
            without.append(path[:-1])
            file.error = file.error or error  # (the tests of the class are not found, those of the file are)
        elif word == "test":
            items += _tests(file, rest[0].split("::"), _words(rest[1]), _words(rest[2]), rest[3])
    return [i for i in items if not any([i.classes[: len(c)] == c for c in without])]


def _tests(file, path, required, takes, owner):
    """The items of one function or method. owner: the class that defines it, where that is a base of the last of path"""
    at = file.module
    chain = []
    for name in path[:-1]:
        at = getattr(at, name, None)
        if at is None:
            return []
        chain.append([*[getattr(file.module, b) for b in file.bases.get("::".join(path[: len(chain) + 1]), [])], at])
    name = path[-1]
    found = getattr(at, name, None)
    if found is None:
        return []
    holder = None if at is file.module else getattr(file.module, owner) if owner else at
    marks = _own_marks(file.module, holder, name, found, chain)
    where = f"{file.path}::{'::'.join(path)}"
    items = []
    for ids, params, own in _parametrized(marks, required, takes, where):
        missing = [a for a in required if a not in params]
        why = f"it takes arguments ({', '.join(missing)}), and there are no fixtures yet" if missing else ""
        items.append(_Item(file, path[:-1], name, "[" + "-".join(ids) + "]" if ids else "", params, [*own, *marks], why))
    return items


# (-k)


def _tokens(text):
    """Its words and signs, each with its column"""
    out = []
    i = 0
    while i < len(text):
        c = text[i]
        n = i + 1
        if c in "()=,":
            out.append((c, i + 1))
        elif c.isalnum() or c in "_:+-.[]\\/":
            while n < len(text) and (text[n].isalnum() or text[n] in "_:+-.[]\\/"):
                n += 1
            out.append((text[i:n], i + 1))
        elif c not in " \t":
            raise _wrong(text, i + 1, f'unexpected character "{c}"')
        i = n
    return [*out, ("", len(text) + 1)]


def _wrong(text, column, why):
    return UsageError(f"Wrong expression passed to '-k': {text}: at column {column}: {why}")


class _Expression:
    """and, or, not and brackets around parts of names; one that is none raises before any test"""

    def __init__(self, text):
        self.text = text
        self.tokens = _tokens(text)
        self.matches([])

    def matches(self, names):
        self.at = 0
        self.names = [n.lower() for n in names]
        if len(self.tokens) == 1:
            return True
        r = self.either()
        if self.next():
            self.wrong("end of input")
        return r

    def next(self):
        return self.tokens[self.at][0]

    def wrong(self, what):
        word, column = self.tokens[self.at]
        got = {"": "end of input", "(": "left parenthesis", ")": "right parenthesis"}.get(word, word if word in ("and", "or", "not", "=", ",") else "identifier")
        raise _wrong(self.text, column, f"expected {what}; got {got}")

    def either(self):
        r = self.both()
        while self.next() == "or":
            self.at += 1
            r = self.both() or r
        return r

    def both(self):
        r = self.one()
        while self.next() == "and":
            self.at += 1
            r = self.one() and r
        return r

    def one(self):
        t = self.next()
        if t in ("", ")", "and", "or", "=", ","):
            self.wrong("not OR left parenthesis OR identifier")
        self.at += 1
        if t == "not":
            return not self.one()
        if t == "(":
            r = self.either()
            if self.next() != ")":
                self.wrong("right parenthesis")
            self.at += 1
            return r
        return any([t.lower() in n for n in self.names])


def _keywords(item):
    path = item.file.path.replace("\\", "/").split("/")
    return [*path, *item.classes, item.shown.split("::")[-1], *[m.name for m in item.marks]]


def _chosen(items, node):
    """The items that an argument FILE::CLASS::TEST names, "" all: a test with parameters by its name with or without them"""
    return [i for i in items if not node or i.shown == node or i.shown.startswith(node + "::") or i.shown.startswith(node + "[")]


# (one test)


def _conditions(m):
    """Whether a skipif or an xfail holds, and its reason"""

    def read(*conditions, reason=None, **kwargs):
        return [*conditions, *([kwargs["condition"]] if "condition" in kwargs else [])], reason

    conditions, reason = read(*m.args, **{k: v for k, v in m.kwargs.items() if k not in ("raises", "strict", "run")})
    if not conditions:
        return True, reason or ""
    for c in conditions:
        if isinstance(c, str):
            _refuse(f"the condition of {m.name} as a text")
        if c:
            if reason is None:
                raise Failed(f"Error evaluating '{m.name}': you need to specify reason=STRING when using booleans as conditions.")
            return True, reason
    return False, ""


def _skip_reason(marks):
    for m in marks:
        if m.name == "skipif":
            holds, reason = _conditions(m)
            if holds:
                return reason
    for m in marks:
        if m.name == "skip":

            def read(reason="unconditional skip"):
                return reason

            return read(*m.args, **m.kwargs)
    return None


class _XFail:
    def __init__(self, reason, raises, strict, run):
        self.reason = reason
        self.raises = raises
        self.strict = strict
        self.run = run


def _xfail_of(marks):
    for m in marks:
        if m.name == "xfail":
            holds, reason = _conditions(m)
            if holds:
                return _XFail(reason, m.kwargs.get("raises"), m.kwargs.get("strict", False), m.kwargs.get("run", True))
    return None


class _Scope:
    """What is set up around the tests of a module or a class: its teardown is called after the last of them"""

    def __init__(self, path):
        self.path = path
        self.error = None
        self.why = ""
        self.teardown = None


class _Runner:
    def __init__(self, report, now, stop_at_first):
        self.report = report
        self.now = now
        self.stop_at_first = stop_at_first
        self.count = {}
        self.file = ""
        self.expected = None  # the xfail of the test that runs
        self.left = []  # what its own teardown raised, as leave() gives it
        self.refused = {}  # of a file the first test of it that was refused
        self.scopes = []  # the module's, then those of the classes that the last test was in

    def say(self, how, name, why=""):
        self.count[how] = self.count.get(how, 0) + 1
        why = why.split("\n")[0] if how != "refused" else why
        if how in ("FAILED", "ERROR") and self.file in self.refused:  # (what that one would have set is not there)
            why += (", " if why else "") + "after a refused test, " + self.refused[self.file]
        elif how == "refused" and self.file not in self.refused:
            self.refused[self.file] = name
        print(f"{how:8}", name + (": " + why if why else ""), flush=True)

    def bad(self):
        return sum([self.count.get(how, 0) for how in ("FAILED", "ERROR", "refused")])

    def around(self, item, name):
        """A function around tests, setup_module or its like: the plan's word on it, "": it is not there, "0" or "1": its arguments"""
        return item.file.around.get(name, "")

    def enter(self, item):
        """The scopes of the item: those that it is not in are left, those that are new are set up"""
        want = [item.file.path] + ["::".join(item.classes[: i + 1]) for i in range(len(item.classes))]
        have = [s.path for s in self.scopes]
        n = 0
        while n < len(want) and n < len(have) and want[n] == have[n]:
            n += 1
        errors = self.leave(n)
        for i in range(n, len(want)):
            s = _Scope(want[i])
            self.scopes.append(s)
            if any([x.error is not None or x.why for x in self.scopes[:-1]]):
                continue
            of = item.file.module
            for c in item.classes[:i]:
                of = getattr(of, c)
            before, after = ("setup_module", "teardown_module") if i == 0 else ("setup_class", "teardown_class")
            prefix = "" if i == 0 else want[i] + "::"
            takes = self.around(item, prefix + before)
            if takes:
                _, s.error, s.why = _call(getattr(of, before), *([of] if takes == "1" and i == 0 else []))
            if s.error is None and not s.why:
                takes = self.around(item, prefix + after)
                if takes:
                    s.teardown = (getattr(of, after), [of] if takes == "1" and i == 0 else [])
        return errors

    def leave(self, n):
        """The scopes after the first n are left, the innermost first: what their teardowns raised"""
        errors = []
        while len(self.scopes) > n:
            s = self.scopes.pop()
            if s.teardown is not None:
                _, error, why = _call(s.teardown[0], *s.teardown[1])
                if error is not None or why:
                    errors.append((error, why))
        return errors

    def run(self, item, last):
        """item, and what its teardown leaves; last: the next one, or None"""
        self.now(item.shown)
        self.file = item.file.path
        self.expected = None
        self.left = []
        if item.refused:
            self.say("refused", item.shown, item.refused)
        else:
            _, error, why = _call(self.phases, item)
            if why or error is not None:
                self.say("refused", item.shown, why or repr(error))
        # (the teardown of a module or a class belongs to the last test in it)
        keep = 0
        if last is not None:
            want = [last.file.path] + ["::".join(last.classes[: i + 1]) for i in range(len(last.classes))]
            while keep < len(want) and keep < len(self.scopes) and want[keep] == self.scopes[keep].path:
                keep += 1
        self.after(item, self.left + self.leave(keep))

    def after(self, item, errors):
        """What the teardowns after the item raised, its own and those of its class and its module: one outcome, by the
        test's marks as what the test raises"""
        for why in [w for _, w in errors if w]:
            return self.say("refused", item.shown, why)
        raised = [e for e, _ in errors]
        if not raised:
            return None
        if len(raised) == 1 and isinstance(raised[0], XFailed):
            return self.say("xfailed", item.shown, raised[0].msg)
        if len(raised) == 1 and isinstance(raised[0], Skipped):
            return self.say("skipped", item.shown, raised[0].msg)
        expected = self.expected
        if expected is not None and (expected.raises is None or (len(raised) == 1 and isinstance(raised[0], expected.raises))):  # (more than one: a group of pytest's)
            return self.say("xfailed", item.shown, expected.reason)
        self.say("ERROR", item.shown, "in a teardown" if len(raised) == 1 else f"in {len(raised)} teardowns")
        for error in raised:
            self.report(error)
        return None

    def phases(self, item):
        refused = []

        def step(f, *args, **kwargs):
            value, error, why = _call(f, *args, **kwargs)
            if why:
                refused.append(why)
            return value, error

        reason, error = step(_skip_reason, item.marks)
        expected = None
        if error is None:
            expected, error = step(_xfail_of, item.marks)
        if refused:
            return self.say("refused", item.shown, refused[0])
        if error is None and reason is not None:
            return self.say("skipped", item.shown, reason)
        self.expected = expected
        if error is None and expected is not None and not expected.run:
            return self.say("xfailed", item.shown, "[NOTRUN] " + expected.reason)
        teardown = None
        setup = True
        value = None
        if error is None:
            value, error, teardown, setup = self.body(item, step, refused)
        if teardown is not None:
            _, late = step(teardown[0], *teardown[1])
            if late is not None:
                self.left.append((late, ""))
        if refused:
            self.left = []
            return self.say("refused", item.shown, refused[0])
        return self.verdict(item, value, error, expected, setup)

    def body(self, item, step, refused):
        """The setup and the test: its value, what was raised, the teardown to call, whether it was the setup that raised"""
        self.enter(item)
        for s in self.scopes:
            if s.why:
                refused.append(s.why)
                return None, None, None, True
            if s.error is not None:
                return None, s.error, None, True
        of = item.file.module
        before, after, prefix = "setup_function", "teardown_function", ""
        for c in item.classes:
            of = getattr(of, c)
            before, after, prefix = "setup_method", "teardown_method", "::".join(item.classes) + "::"
        if item.classes:
            of, error = step(of)
            if error is not None:
                return None, error, None, True
        test = getattr(of, item.name)
        teardown = None
        takes = self.around(item, prefix + before)
        if takes:
            _, error = step(getattr(of, before), *([test] if takes == "1" else []))
            if error is not None:
                return None, error, None, True
        takes = self.around(item, prefix + after)
        if takes:
            teardown = (getattr(of, after), [test] if takes == "1" else [])
        value, error = step(test, **item.params)
        return value, error, teardown, False

    def verdict(self, item, value, error, expected, setup):
        if isinstance(error, XFailed):
            return self.say("xfailed", item.shown, error.msg)
        if isinstance(error, Skipped):
            return self.say("skipped", item.shown, error.msg)
        if error is not None:
            if expected is not None and (expected.raises is None or isinstance(error, expected.raises)):
                return self.say("xfailed", item.shown, expected.reason)
            self.say("ERROR" if setup else "FAILED", item.shown, "in its setup" if setup else "")
            return self.report(error)
        if expected is not None:
            if expected.strict:
                return self.say("FAILED", item.shown, "[XPASS(strict)] " + expected.reason)
            return self.say("xpassed", item.shown, expected.reason)
        return self.say("ok", item.shown)


# (the run)


class _Plan:
    def __init__(self, text):
        self.files = []
        self.runs = []  # what is asked for, in its order: a file, and a test or a class of it or ""
        self.expression = ""
        self.stop_at_first = False
        self.go_on = False
        for line in text.split("\n"):
            word, _, rest = line.partition("\t")
            if word == "file":
                file = _File(rest)
                file.around = {}
                file.bases = {}
                self.files.append(file)
            elif word == "dir":
                self.files[-1].dir = rest
            elif word == "module":
                self.files[-1].name = rest
            elif word == "whole":
                self.files[-1].why = rest
            elif word == "syntax":
                self.files[-1].error = SyntaxError(rest)
            elif word == "around":
                name, takes = rest.split("\t")
                self.files[-1].around[name] = takes
            elif word == "bases":
                name, bases = rest.split("\t")
                self.files[-1].bases[name] = _words(bases)
            elif word == "run":
                path, node = rest.split("\t")
                self.runs.append(([f for f in self.files if f.path == path][0], node))
            elif word == "-k":
                self.expression = rest
            elif word == "-x":
                self.stop_at_first = True
            elif word == "go on":
                self.go_on = True
            elif word:
                self.files[-1].lines.append(line)


def _import(plan, now, import_from):
    for file in plan.files:
        if not file.dir:
            continue
        now("the import of " + file.path)
        file.module, file.error, file.why = _call(import_from, file.dir, file.name)
        if isinstance(file.error, Skipped) and not file.why:
            if file.error.allow_module_level:
                file.skipped = file.error.msg
            else:
                file.error = Failed("Using pytest.skip outside of a test will skip the entire module. If that's your intention, pass `allow_module_level=True`. If you want to skip a specific test or an entire class, use the @pytest.mark.skip or @pytest.mark.skipif decorators.")
        elif file.error is None and not file.why:
            items, error, file.why = _call(_collect, file)
            file.error = error or file.error
            file.items = items or []


def _main(text, now, report, refused, regexp, import_from):
    """The run that the plan says (Tests.plan). now(what): what is under way, for the one who asks why the process ended. The status"""
    _tools["refused"] = refused
    _tools["search"] = regexp
    plan = _Plan(text)
    expression = None
    if plan.expression:
        try:
            expression = _Expression(plan.expression)
        except UsageError as e:
            now("done")
            print(f"ERROR: {e}")
            return 4
    _import(plan, now, import_from)
    # (a file that raises when it is imported: pytest runs no test then)
    errors = len([f for f in plan.files if f.error is not None and f.skipped is None and not f.why])
    stop = errors > 0 and not plan.go_on
    runner = _Runner(report, now, plan.stop_at_first)
    missing = []
    deselected = 0
    items = []
    runs = []  # each file with the tests of it that run then: more than once where another's are asked for between them
    for file, node in plan.runs:
        chosen = _chosen(file.items, node)
        if node and not chosen and file.module is not None and not file.why and file.error is None and file.skipped is None:
            missing.append(f"{file.path}::{node}")
        if expression is not None:
            kept = [i for i in chosen if expression.matches(_keywords(i))]
            deselected += len(chosen) - len(kept)
            chosen = kept
        items += chosen
        if runs and runs[-1][0] is file:
            runs[-1][1].extend(chosen)
        else:
            runs.append((file, [*chosen]))
    if missing:
        now("done")
        for name in missing:
            print(f"ERROR: not found: {name}")
        return 4
    at = 0
    told = []
    for file, chosen in runs:
        if stop and not file.why and (file.error is None or file.skipped is not None):
            continue
        print(file.path, flush=True)
        runner.file = file.path
        if file.path in told:
            pass
        elif file.why:
            runner.say("refused", file.name + " (the file)", file.why)
        elif file.skipped is not None:
            runner.say("skipped", file.name + " (the file)", file.skipped)
        elif file.error is not None:
            runner.say("ERROR", file.name + " (the file)")
            report(file.error)
        told.append(file.path)
        for item in chosen if not stop else []:
            if plan.stop_at_first and runner.bad():
                break
            at += 1
            runner.run(item, items[at] if at < len(items) else None)
        if plan.stop_at_first and runner.bad():
            break
    now("done")
    if stop:
        others = [f.path for f in plan.files if f.error is None and not f.why]
        which = "no test of " + ", ".join(others) + " ran" if others else "no test ran"
        print(f"Interrupted: {errors} error{'s' if errors > 1 else ''} during collection, so {which} (--continue-on-collection-errors: the other files' tests do)")
    if plan.stop_at_first and runner.bad() and at < len(items):
        print(f"Stopped at the first failure or refusal: {len(items) - at} tests did not run")
    count = runner.count
    summary = f"{count.get('ok', 0)} passed, {count.get('FAILED', 0)} failed, {count.get('refused', 0)} refused"
    for how, name in (("ERROR", "errors"), ("skipped", "skipped"), ("xfailed", "xfailed"), ("xpassed", "xpassed")):
        if how in count:
            summary += f", {count[how]} {name}"
    if deselected:
        summary += f", {deselected} deselected"
    print(summary, flush=True)
    if stop:
        return 2
    if runner.bad():
        return 1
    return 0 if items else 5

# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""What a test file has as `pytest` in `snakehead test`, and the runner of the tests (docs/design/test-pytest.md).

It is compiled to bytecode as the test files are, and runs on the register VM. Its names, their arguments and what they
do are pytest's as its documentation says them; nothing of its code is here. What is not here is a refusal that is noted
(runtime/vm/loading.inc, no_module_attribute), not an AttributeError. The runner's part, below, is called by the module that Driver.Tests writes.
"""
import sys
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
        self._value = None

    @property
    def value(self):
        assert self._value is not None, ".value can only be used after the context manager exits"
        return self._value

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
        return "<ExceptionInfo for raises contextmanager>" if self._value is None else f"<ExceptionInfo {self._value!r}>"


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
        self.info._value = value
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
        if name == "filterwarnings":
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


# -- fixtures -----------------------------------------------------------------------------------------------------


class FixtureLookupError(LookupError):
    """There is no fixture of a name that a test or a fixture takes"""


class _Signed:
    """A fixture's function and what the compiler read of it: what it takes, whether it is a generator, why it cannot be a fixture here"""

    def __init__(self, function, name, required, yields, why):
        self.function = function
        self.name = name
        self.required = _words(required)
        self.yields = yields
        self.why = why


class _Takes:
    def __init__(self, required, yields, why):
        self.parts = (required, yields, why)

    def __call__(self, function):
        return _Signed(function, function.__name__, *self.parts)


def _takes(required, yields, why):
    """The first decorator of a fixture's function, which Driver.Tests.rewrite writes"""
    return _Takes(required, yields, why)


class _Fixture:
    """What the name of a fixture's function is bound to"""

    def __init__(self, signed, marker):
        self.signed = signed
        self.marker = marker
        self.__name__ = marker.name or signed.name

    def __call__(self, *args, **kwargs):
        raise Failed(f'Fixture "{self.__name__}" called directly. Fixtures are not meant to be called directly,\nbut are created automatically when test functions request them as parameters.')


class FixtureFunctionMarker:
    def __init__(self, scope, params, autouse, ids, name):
        self.scope = scope
        self.params = params
        self.autouse = autouse
        self.ids = ids
        self.name = name

    def __call__(self, function):
        if isinstance(function, type):
            raise ValueError("class fixtures not supported (maybe in the future)")
        if isinstance(function, _Fixture):
            raise ValueError(f"@pytest.fixture is being applied more than once to the same function {function.__name__!r}")
        if not isinstance(function, _Signed):  # (made without a def that the compiler saw)
            function = _Signed(function, getattr(function, "__name__", "?"), "", False, "it is not a def with the decorator pytest.fixture at the top of a file or of a class")
        if (self.name or function.name) == "request":
            raise Failed("'request' is a reserved word for fixtures, use another name")
        return _Fixture(function, self)


def fixture(fixture_function=None, *, scope="function", params=None, autouse=False, ids=None, name=None):
    marker = FixtureFunctionMarker(scope, params, autouse, ids, name)
    return marker(fixture_function) if fixture_function is not None else marker


_methods = []  # (a class, the name of its method, the fixture that this is)


def _method(cls, name, required, yields, why, decorator):
    """The method `name` of cls is a fixture (Driver.Tests.rewrite)"""
    signed = _Signed(None, name, required, yields, why)
    _methods.append((cls, name, decorator(signed)))


_SCOPES = ("session", "package", "module", "class", "function")


class _Definition:
    """A fixture where it was found: in a conftest.py, a file or a class, or one that is always there (own: its function is a
    generator that takes the _Request)"""

    def __init__(self, name, function, scope="function", required=(), yields=True, why="", autouse=False, own=False, holder=None):
        if scope not in _SCOPES:
            raise Failed(f"Fixture '{name}' got an unexpected scope value '{scope}'")
        self.name = name
        self.function = function
        self.scope = scope
        self.required = required
        self.yields = yields
        self.why = why
        self.autouse = autouse
        self.own = own
        self.holder = holder  # the _Holder of its class, whose method it is: function is that one's name
        self.set = None  # (its value, what it raised, what was refused) while it is set up
        self.after = []  # what is called when it is left, the last first: a generator to go on with, or a _Definition that took this one


class _Holder:
    """A class of tests, with the object that its fixtures of wider scopes are methods of"""

    def __init__(self, cls):
        self.cls = cls
        self.made = None

    def object(self):
        if self.made is None:
            self.made = self.cls()
        return self.made


def _definition(name, found, holder=None):
    """A fixture that was found under a name"""
    signed = found.signed
    marker = found.marker
    why = signed.why
    scope = marker.scope
    if callable(scope) and not isinstance(scope, str):
        why = "its scope is a function"
        scope = "function"
    elif scope == "package":
        why = "its scope is a package"
    elif marker.params is not None:
        why = "it has params="
    if why:
        why = f"the fixture {name} is not supported by Snakehead's pytest yet: {why}"
    return _Definition(marker.name or name, signed.name if holder is not None else signed.function, scope, signed.required, signed.yields, why, marker.autouse, holder=holder)


def _found(module, names):
    """The fixtures among a module's names, in their order: by name"""
    out = []
    for name in names:
        value = getattr(module, name, None)
        if isinstance(value, _Fixture):
            out.append(_definition(name, value))
    return out


# (those that are always there)


def _tmp_path(request):
    name = "".join([c if c.isalnum() or c == "_" else "_" for c in request.item.shown.split("::")[-1]])[:30]
    n = _directories.get(name, 0)
    _directories[name] = n + 1
    yield _tools["directory"](name + str(n))


_directories = {}  # how many of each name there are


class CaptureResult:
    """What was printed: .out and .err, and a pair of them"""

    def __init__(self, out, err):
        self.out = out
        self.err = err

    def __iter__(self):
        return iter((self.out, self.err))

    def __len__(self):
        return 2

    def __getitem__(self, i):
        return (self.out, self.err)[i]

    def __eq__(self, other):
        return (self.out, self.err) == ((other.out, other.err) if isinstance(other, CaptureResult) else other)

    def __hash__(self):
        return hash((self.out, self.err))

    def __repr__(self):
        return f"CaptureResult(out={self.out!r}, err={self.err!r})"


class _Disabled:
    def __init__(self, capture):
        self.capture = capture

    def __enter__(self):
        self.capture._keep(False)

    def __exit__(self, kind, value, traceback):
        self.capture._keep(True)
        return False


class CaptureFixture:
    def __init__(self):
        self.open = True

    def _keep(self, on):
        if self.open:
            _tools["capture"](on)

    def _take(self, err):
        text, aside = _tools["written"](err)
        if aside:
            _refuse("capsys with what logging or a report of the runtime's writes")
        return text.decode("utf-8")

    def readouterr(self):
        if not self.open:
            return CaptureResult("", "")
        out = self._take(False)
        return CaptureResult(out, self._take(True))

    def disabled(self):
        return _Disabled(self)


def _capsys(request):
    capture = CaptureFixture()
    _tools["capture"](True)
    yield capture
    _tools["capture"](False)
    capture.open = False
    # (what the test did not read is shown, as what other tests print)
    for err in (False, True):
        text, _ = _tools["written"](err)
        shown = text.decode("utf-8", "replace")
        if err:
            print(shown, end="", file=sys.stderr, flush=True)
        else:
            print(shown, end="", flush=True)


_ALWAYS = [_Definition("capsys", _capsys, own=True), _Definition("tmp_path", _tmp_path, own=True)]
_ALWAYS += [
    _Definition(name, None, scope, why=f"the fixture {name} is not supported by Snakehead's pytest yet")
    for name, scope in (
        *[(n, "session") for n in ("doctest_namespace", "pytestconfig", "record_testsuite_property", "tmp_path_factory", "tmpdir_factory")],
        *[(n, "function") for n in ("cache", "capfd", "capfdbinary", "caplog", "capsysbinary", "capteesys", "monkeypatch", "pytester", "record_property", "record_xml_attribute", "recwarn", "request", "subtests", "testdir", "tmpdir")],
    )
]


# (the functions around tests are fixtures too, as pytest has them: setup_module, setup_class and their like)


def _around_module(file):
    def around(request):
        takes = file.around.get("setup_module", "")
        if takes:
            file.module.setup_module(*([file.module] if takes == "1" else []))
        yield None
        takes = file.around.get("teardown_module", "")
        if takes:
            file.module.teardown_module(*([file.module] if takes == "1" else []))

    return around


def _around_function(file):
    def around(request):
        test = None if request.item.classes else getattr(file.module, request.item.name)
        takes = "" if test is None else file.around.get("setup_function", "")
        if takes:
            file.module.setup_function(*([test] if takes == "1" else []))
        yield None
        takes = "" if test is None else file.around.get("teardown_function", "")
        if takes:
            file.module.teardown_function(*([test] if takes == "1" else []))

    return around


def _around_class(file, path, cls):
    """(a class in this one has it called for itself, with that class, where no test of this one ran before)"""

    def call(request, name):
        takes = file.around.get(path + "::" + name, "")
        if takes == "cls" and "::".join(request.item.classes) != path:
            _refuse(f"{path}.{name}() for the tests of a class in it, which gives that class to it,")
        if takes:
            getattr(cls, name)()

    def around(request):
        call(request, "setup_class")
        yield None
        call(request, "teardown_class")

    return around


def _around_method(file, path):
    """(the method of that name of the test's own object, whichever class has the test)"""

    def call(request, name):
        if file.around.get(path + "::" + name, ""):
            f = getattr(request.object, name)
            own = file.around.get("::".join(request.item.classes) + "::" + name, "")
            f(*([getattr(request.object, request.item.name)] if own == "1" else []))

    def around(request):
        call(request, "setup_method")
        yield None
        call(request, "teardown_method")

    return around


def _file_fixtures(file):
    """The fixtures of a test file, in pytest's order; those of its classes are in file.held"""
    file.found = []
    has = file.around
    if "setup_module" in has or "teardown_module" in has:
        file.found.append(_Definition("_around_module", _around_module(file), "module", autouse=True, own=True))
    if "setup_function" in has or "teardown_function" in has:
        file.found.append(_Definition("_around_function", _around_function(file), autouse=True, own=True))
    file.found += _found(file.module, file.names)


def _class_fixtures(file, path, cls):
    """Those of one of its classes, by its path"""
    if path not in file.held:
        out = []
        has = file.around
        if path + "::setup_class" in has or path + "::teardown_class" in has:
            out.append(_Definition("_around_class " + path, _around_class(file, path, cls), "class", autouse=True, own=True))
        if path + "::setup_method" in has or path + "::teardown_method" in has:
            out.append(_Definition("_around_method " + path, _around_method(file, path), autouse=True, own=True))
        holder = _Holder(cls)
        for pair in sorted(file.methods.get(path, [])):
            name, owner = pair.split("=")
            of = getattr(file.module, owner) if owner else cls
            out += [_definition(n, f, holder) for c, n, f in _methods if c is of and n == name]
        file.held[path] = out
    return file.held[path]


class _Visible:
    """The fixtures that a test can take, those of a wider place first"""

    def __init__(self, places, marks):
        self.places = places  # of each conftest.py, of the file and of each class around the test
        self.marks = marks

    def named(self, name):
        return [d for d in _ALWAYS if d.name == name] + [d for place in self.places for d in place if d.name == name]

    def closure(self, required, params):
        """The names that are set up for a test that takes `required`, in their order: wider scopes first"""
        start = [d.name for place in self.places for d in place if d.autouse]
        for m in self.marks:
            if m.name == "usefixtures":
                start += m.args
        out = []
        at = {}  # of a name how many of its fixtures, the nearest first, are under way

        def visit(name):
            index = at.get(name)
            if index == 0:
                return
            if index is None:
                out.append(name)
                index = at[name] = 0
            found = [] if name in params else self.named(name)
            if index >= len(found):
                return
            at[name] = index + 1
            for needed in found[-1 - index].required:
                visit(needed)
            at[name] = index

        for name in [*start, *required]:
            visit(name)
        ranks = {}
        for name in out:
            found = [] if name in params else self.named(name)
            ranks[name] = _SCOPES.index(found[-1].scope) if found else len(_SCOPES) - 1
        return sorted(out, key=lambda name: ranks[name])


class _Refusal(Exception):
    """Something that a fixture does was refused: the test that takes it is"""

    def __init__(self, why):
        super().__init__()  # (what it says is noted already)
        self.why = why


class _Request:
    """The fixtures of one test while it is set up"""

    def __init__(self, item, nodes):
        self.item = item
        self.nodes = nodes  # what the test is in, and itself last
        self.object = None  # of a method, what it is called on
        self.done = {}

    def node(self, scope):
        if scope == "session":
            return self.nodes[0]
        if scope == "module":
            return self.nodes[1]
        if scope == "class" and len(self.nodes) > 3:
            return self.nodes[-2]
        return self.nodes[-1]

    def value(self, name):
        return self.done[name].set[0]

    def take(self, name, chain):
        """The fixture of a name, set up; chain: those that are under way, the one that takes this one last"""
        d = self.done.get(name)
        if d is None:
            if name in self.item.params:
                d = _Definition(name, None)
                d.set = (self.item.params[name], None, "")
            else:
                found = self.item.visible.named(name)
                index = len([c for c in chain if c.name == name]) + 1
                if index > len(found):
                    raise FixtureLookupError(f"recursive dependency involving fixture '{name}' detected" if found else f"fixture '{name}' not found")
                d = found[-index]
            self.check(d, chain)
            if name not in self.item.params:
                self.set_up(d, [*chain, d])
            self.done[name] = d
            return d
        self.check(d, chain)
        return d

    def check(self, d, chain):
        if chain and _SCOPES.index(chain[-1].scope) < _SCOPES.index(d.scope):
            raise Failed(f"ScopeMismatch: You tried to access the {d.scope} scoped fixture {d.name} with a {chain[-1].scope} scoped request object ({chain[-1].name}).")

    def set_up(self, d, chain):
        if d.why:
            raise _Refusal(d.why)
        taken = [self.take(name, chain) for name in d.required]
        if d.set is None:
            for t in taken:
                t.after.append(d)
            d.set = self.call(d)
            self.node(d.scope).after.append(d)
        _, error, why = d.set
        if why:
            raise _Refusal(why)
        if error is not None:
            raise error

    def call(self, d):
        f = d.function
        if d.holder is not None:
            own = d.scope == "function" and isinstance(self.object, d.holder.cls)
            f = getattr(self.object if own else d.holder.object(), f)
        args = [self] if d.own else []
        value, error, why = _call(f, *args, **{name: self.value(name) for name in d.required})
        if error is None and not why and d.yields:
            going = value
            value, error, why = _call(_go_on, going)
            if isinstance(error, StopIteration):
                error = ValueError(f"{d.name} did not yield a value")
            elif error is None and not why:
                d.after.append(going)
        return value, error, why


def _go_on(generator):
    return next(generator)


def _leave(d):
    """A fixture is left, those that took it before it: what was raised or refused"""
    out = []
    if d.set is not None:
        _leave_all(d, out)
        d.set = None
    return out


def _leave_all(of, out):
    while of.after:
        last = of.after.pop()
        if isinstance(last, _Definition):
            out += _leave(last)
            continue
        _, error, why = _call(_go_on, last)
        if why:
            out.append((error, why))
        elif error is None:
            out.append((Failed("fixture function has more than one 'yield'"), ""))
        elif not isinstance(error, StopIteration):
            out.append((error, ""))


# -- the tools that the runner's module gives, which a module that is loaded cannot have ---------------------------------


_tools = {}  # "refused": what was refused since the last call, "" for nothing; "search": whether a regexp is in a text; "report": an
# exception is shown; "directory": a new one for tmp_path; "capture": the output is kept or not; "written": what was kept


def _refuse(what):
    """(the word Snakehead in it: the runtime notes what is raised so, errors.cpp)"""
    raise NotImplementedError(what + " is not supported by Snakehead's pytest yet")


# -- the runner ---------------------------------------------------------------------------------------------------


class _File:
    """A test file, or a conftest.py"""

    def __init__(self, path):
        self.path = path
        self.dir = ""
        self.name = ""
        self.lines = []  # its tests, as the plan has them
        self.names = []  # those that its top binds
        self.above = []  # the conftest.py files that pytest reads for it, the outermost first
        self.first = False  # of a conftest.py: pytest imports it before it looks for tests
        self.around = {}
        self.bases = {}
        self.methods = {}  # of a class those that are fixtures, as NAME=OWNER
        self.found = []  # its fixtures, and of each class
        self.held = {}
        self.module = None
        self.error = None
        self.why = ""
        self.skipped = None
        self.items = []


class _Item:
    """One test: a function, or a method, with one set of parameters"""

    def __init__(self, file, classes, name, id="", params=None, marks=(), refused="", required=(), visible=None):
        self.file = file
        self.classes = classes  # the names of the classes that it is in
        self.name = name
        self.shown = "::".join([*classes, name + id])
        self.params = {} if params is None else params
        self.marks = marks
        self.refused = refused
        self.required = required  # what it takes
        self.visible = visible  # the fixtures for it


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


def _parametrized(marks, needed, takes, where):
    """The sets of parameters of a test by its marks: (its id, name to value, the sets' own marks)"""
    calls = [([], {}, [])]
    for m in marks:
        if m.name != "parametrize":
            continue
        names, sets, ids = _parameters(m, where)
        for name in names:
            if name not in needed:
                raise UsageError(f"In {where}: function " + (f"already takes an argument '{name}' with a default value" if name in takes else f"uses no argument '{name}'"))
            if name in calls[0][1]:
                raise UsageError(f"In {where}: duplicate parametrization of '{name}'")
        shown = _set_ids(names, sets, ids, where)
        calls = [([*id, part], {**params, **dict(zip(names, s.values))}, [*own, *s.marks]) for id, params, own in calls for part, s in zip(shown, sets)]
    return calls


def _parameters(m, where):
    def read(argnames, argvalues, indirect=False, ids=None, scope=None):
        return argnames, argvalues, indirect, ids, scope

    argnames, argvalues, indirect, ids, scope = read(*m.args, **m.kwargs)
    if indirect:
        _refuse("parametrize(indirect=...)")
    if scope is not None and scope != "function":
        _refuse("parametrize(scope=...)")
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
    _file_fixtures(file)
    for line in file.lines:
        word, *rest = line.split("\t")
        if word == "refused":
            path = rest[0].split("::")
            items.append(_Item(file, path[:-1], path[-1], refused=rest[1]))
        elif word == "bound":
            if callable(getattr(file.module, rest[0], None)):
                items.append(_Item(file, [], rest[0], refused="it is not a function or a class that the file defines"))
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
    places = [c.found for c in file.above] + [file.found]
    for i in range(len(chain)):
        places.append(_class_fixtures(file, "::".join(path[: i + 1]), chain[i][-1]))
    visible = _Visible(places, marks)
    where = f"{file.path}::{'::'.join(path)}"
    items = []
    for ids, params, own in _parametrized(marks, visible.closure(required, []), takes, where):
        items.append(_Item(file, path[:-1], name, "[" + "-".join(ids) + "]" if ids else "", params, [*own, *marks], required=required, visible=visible))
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


class _Node:
    """What tests are in, the run, a file or a class, or a test: the fixtures to leave after the last of them"""

    def __init__(self, path):
        self.path = path
        self.after = []


class _Runner:
    def __init__(self, now, stop_at_first):
        self.report = _tools["report"]
        self.now = now
        self.stop_at_first = stop_at_first
        self.count = {}
        self.file = ""
        self.expected = None  # the xfail of the test that runs
        self.left = []  # what its own teardown raised, as leave() gives it
        self.refused = {}  # of a file the first test of it that was refused
        self.nodes = []  # the run's, the file's, then those of the classes that the last test was in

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

    def places(self, item):
        return ["", item.file.path] + ["::".join(item.classes[: i + 1]) for i in range(len(item.classes))]

    def shared(self, item):
        """How many of the nodes the item is in"""
        want = self.places(item)
        n = 0
        while n < len(want) and n < len(self.nodes) and want[n] == self.nodes[n].path:
            n += 1
        return n

    def leave(self, n):
        """The nodes after the first n are left, the innermost first: what their fixtures raised"""
        errors = []
        while len(self.nodes) > n:
            _leave_all(self.nodes.pop(), errors)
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
        self.after(item, self.left + self.leave(0 if last is None else self.shared(last)))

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
        setup = True
        value = None
        if error is None:
            self.leave(self.shared(item))  # (nothing, but after a stop)
            for path in self.places(item)[len(self.nodes) :]:
                self.nodes.append(_Node(path))
            self.nodes.append(_Node(None))
            value, error, setup = self.body(item, step, refused)
            for late, why in self.leave(len(self.nodes) - 1):
                if why:
                    refused.append(why)
                else:
                    self.left.append((late, ""))
        if refused:
            self.left = []
            return self.say("refused", item.shown, refused[0])
        return self.verdict(item, value, error, expected, setup)

    def body(self, item, step, refused):
        """The setup and the test: its value, what was raised, whether it was the setup that raised"""
        request = _Request(item, self.nodes)
        of = item.file.module
        for c in item.classes:
            of = getattr(of, c)
        if item.classes:
            of, error = step(of)
            if error is not None or refused:
                return None, error, True
            request.object = of
        try:
            for name in item.visible.closure(item.required, item.params):
                request.take(name, [])
        except _Refusal as e:
            refused.append(e.why)
            return None, None, True
        except KeyboardInterrupt:
            raise
        except BaseException as e:
            return None, e, True
        value, error = step(getattr(of, item.name), **{name: request.value(name) for name in item.required})
        return value, error, False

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
        self.conftests = []
        self.runs = []  # what is asked for, in its order: a file, and a test or a class of it or ""
        self.expression = ""
        self.stop_at_first = False
        self.go_on = False
        file = _File("")
        for line in text.split("\n"):
            word, _, rest = line.partition("\t")
            if word in ("file", "conftest"):
                file = _File(rest)
                (self.files if word == "file" else self.conftests).append(file)
            elif word == "dir":
                file.dir = rest
            elif word == "module":
                file.name = rest
            elif word == "whole":
                file.why = rest
            elif word == "syntax":
                file.error = SyntaxError(rest)
            elif word == "first":
                file.first = True
            elif word == "names":
                file.names = _words(rest)
            elif word == "under":
                file.above += [c for c in self.conftests if c.path == rest]
            elif word == "around":
                name, takes = rest.split("\t")
                file.around[name] = takes
            elif word == "fixtures":
                name, methods = rest.split("\t")
                file.methods[name] = _words(methods)
            elif word == "bases":
                name, bases = rest.split("\t")
                file.bases[name] = _words(bases)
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
                file.lines.append(line)


def _import_conftest(file, now, import_from):
    """A conftest.py, once: whether it is there now"""
    if file.module is None and file.error is None and not file.why:
        now("the import of " + file.path)
        file.module, file.error, file.why = _call(import_from, file.dir, file.name)
        if file.error is None and not file.why:
            found, file.error, file.why = _call(_found, file.module, file.names)
            file.found = found or []
        if file.error is not None:
            print(f"ERROR: {file.path} raised when it was imported", flush=True)
            _tools["report"](file.error)
    return file.error is None and not file.why


def _import(plan, now, import_from):
    for file in plan.files:
        if not file.dir:
            continue
        bad = [c for c in file.above if not _import_conftest(c, now, import_from)][:1]
        if bad:
            file.why = f"{bad[0].path}: {bad[0].why}" if bad[0].why else ""
            file.error = None if bad[0].why else ImportError(f"{bad[0].path} raised {bad[0].error!r}")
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


def _main(text, now, import_from, tools):
    """The run that the plan says (Tests.plan). now(what): what is under way, for the one who asks why the process ended. The status"""
    _tools.update(tools)
    report = _tools["report"]
    plan = _Plan(text)
    expression = None
    if plan.expression:
        try:
            expression = _Expression(plan.expression)
        except UsageError as e:
            now("done")
            print(f"ERROR: {e}")
            return 4
    # (one that pytest reads before it looks for tests)
    if [c for c in plan.conftests if c.first and not _import_conftest(c, now, import_from) and not c.why]:
        now("done")
        return 4
    _import(plan, now, import_from)
    # (a file that raises when it is imported: pytest runs no test then)
    errors = len([f for f in plan.files if f.error is not None and f.skipped is None and not f.why])
    stop = errors > 0 and not plan.go_on
    runner = _Runner(now, plan.stop_at_first)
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
    for error, why in runner.leave(0):  # (after a stop)
        print("ERROR    in a teardown at the end of the run" + (": " + why if why else ""), flush=True)
        if not why:
            report(error)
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

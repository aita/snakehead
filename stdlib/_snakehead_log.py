# SPDX-License-Identifier: MIT
# mypy: disable-error-code="empty-body"
"""snakehead.log (docs/design/log.md): `from snakehead import log`, which the compiler reads as an import of this
module (cpython-compat/snakehead/log.py is the CPython side).

The functions that take `**values` (info(), Logger.info(), bind(), ...) are the compiler's own: it checks their
keywords and writes the call (Semantic.Log_calls); their definitions here say which names there are. The runtime
(runtime/include/snakehead/log.hpp) converts the values, writes the records only built-in sinks want, and gives the
others back, which _deliver() hands to the program's functions."""
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from typing import Any, Final, Protocol, final

from snakehead import cpp

__all__ = ["CRITICAL", "Capture", "DEBUG", "ERROR", "File", "INFO", "Json", "Logger", "Record", "Sink", "SupportsWrite", "Text",
           "WARNING", "bind", "capture", "configure", "debug", "enabled", "error", "info", "log", "logger", "pipe", "stderr",
           "tee", "to", "warning", "_Capturing", "_Std", "_To", "_deliver", "_logger"]

DEBUG: Final = 10
INFO: Final = 20
WARNING: Final = 30
ERROR: Final = 40
CRITICAL: Final = 50

# above every level: no record goes to a sink of the program's
_NEVER: Final = 9223372036854775807


def _level(n: int) -> int:
    """n as the runtime compares levels: of 64 bits, below _NEVER."""
    return max(1 - _NEVER, min(n, _NEVER - 1))



@cpp("snakehead::log::clean", allocates="allocates a dict", raises=False)
def _clean(values: dict[str, Any]) -> dict[str, Any]: ...


@cpp("snakehead::log::set_level", allocates=None, raises=False)
def _set_level(level: int) -> None: ...


@cpp("snakehead::log::set_levels", allocates=None, raises=False)
def _set_levels(spec: str) -> None: ...


@cpp("snakehead::log::set_redact", allocates=None, raises=False)
def _set_redact(keys: str) -> None: ...


@cpp("snakehead::log::set_values", allocates="converts values, which allocates", raises=False)
def _set_values(values: dict[str, Any]) -> None: ...


@cpp("snakehead::log::plan", allocates=None, raises=False)
def _plan(kind: int, stream: int, color: bool, time: bool) -> int: ...


@cpp("snakehead::log::file_plan", allocates=None, raises=False)
def _file_plan(path: str, text: bool, max_bytes: int, keep: int) -> int: ...


@cpp("snakehead::log::error_text", allocates="allocates a str", raises=False)
def _error_text(code: int) -> str: ...


@cpp("snakehead::log::tee_plan", allocates=None, raises=False)
def _tee_plan(parts: str) -> int: ...


@cpp("snakehead::log::set_route", allocates=None, raises=False)
def _set_route(plan: int, low: int) -> None: ...


@cpp("snakehead::log::set_deliver", allocates=None, raises=False)
def _set_deliver(f: Callable[[dict[str, Any], str, int, str, str, int, str], None]) -> None: ...


@cpp("snakehead::log::push_route", allocates=None, raises=False)
def _push_route(plan: int, low: int) -> None: ...


@cpp("snakehead::log::pop_route", allocates=None, raises=False)
def _pop_route() -> None: ...


@cpp("snakehead::log::enter_sink", allocates=None, raises=False)
def _enter_sink() -> bool: ...


@cpp("snakehead::log::leave_sink", allocates=None, raises=False)
def _leave_sink() -> None: ...


@cpp("snakehead::log::complain", allocates=None, raises=False)
def _complain(kind: int, text: str) -> None: ...


@cpp("snakehead::log::wanted", allocates=None, raises=False)
def _wanted(name: str, level: int) -> bool: ...


@cpp("snakehead::log::now", allocates=None, raises=False)
def _now() -> int: ...


@cpp("snakehead::log::thread", allocates=None, raises=False)
def _thread() -> int: ...


@cpp("snakehead::log::write", allocates=None, raises=False)
def _write(plan: int, time_ns: int, level: int, logger: str, msg: str, values: dict[str, Any], file: str, line: int, func: str,
           thread: int, span: str, trace_id: str, span_id: str) -> None: ...


@cpp("snakehead::log::format", allocates="allocates a str", raises=False)
def _format(kind: int, color: bool, time: bool, time_ns: int, level: int, logger: str, msg: str, values: dict[str, Any], file: str,
            line: int, func: str, thread: int, span: str, trace_id: str, span_id: str) -> str: ...


@cpp("snakehead::exception_report_str", raises=False, allocates="allocates a str")
def _safe_str(exc: BaseException, /) -> str: ...


@dataclass(frozen=True)
class Record:
    """One record, as a sink of the program's gets it: data only, nothing of the program's objects."""

    time_ns: int  # since 1970, UTC
    level: int
    logger: str
    msg: str
    values: dict[str, Any]  # None, bool, int, float, str, list[Any], dict[str, Any] only
    file: str
    line: int
    func: str
    thread: int
    span: str
    trace_id: str
    span_id: str

    def with_values(self) -> Record:
        """r.with_values(key=value, ...): a copy with these values, which win over the ones it has."""
        return self._with_values({})

    def _with_values(self, values: dict[str, Any]) -> Record:
        merged: dict[str, Any] = {}
        for k, v in values.items():
            merged[k] = v
        for k, v in self.values.items():
            if k not in merged:
                merged[k] = v
        return self._holding(merged)

    def _holding(self, values: dict[str, Any]) -> Record:
        return Record(self.time_ns, self.level, self.logger, self.msg, values, self.file, self.line, self.func, self.thread, self.span,
                      self.trace_id, self.span_id)


Sink = Callable[[Record], None]


class SupportsWrite(Protocol):
    def write(self, s: str, /) -> int: ...


# -- the built-in sinks ---------------------------------------------------------------------------


class _BuiltIn:
    """What stands behind a sink made here. Records below `low` can be written by the runtime alone, by `plan`."""

    def __init__(self, sink: Sink, plan: int, low: int) -> None:
        self.sink = sink
        self.plan = plan
        self.low = low


# The latest sinks made here, by which configure() and to() know one: a function value says nothing of
# itself. One that has left the list (an old tee()) is called with a Record like the program's own, and
# writes the same.
_made: Final[list[_BuiltIn]] = []
_KEPT: Final = 32


@cpp("snakehead::log::same_function", allocates=None, raises=False)
def _same(a: Sink, b: Sink) -> bool: ...


def _known(sink: Sink) -> _BuiltIn:
    for b in _made:
        if _same(b.sink, sink):
            return b
    return _BuiltIn(sink, 0, -_NEVER)


def _remember(sink: Sink, plan: int, low: int) -> Sink:
    if len(_made) >= _KEPT:
        del _made[0]
    _made.append(_BuiltIn(sink, plan, low))
    return sink


class _Planned:
    def __init__(self, plan: int) -> None:
        self.plan = plan

    def write(self, r: Record) -> None:
        _write(self.plan, r.time_ns, r.level, r.logger, r.msg, r.values, r.file, r.line, r.func, r.thread, r.span, r.trace_id, r.span_id)


def _planned(kind: int, stream: int, color: bool, time: bool) -> Sink:
    return _sink_of(_plan(kind, stream, color, time))


def _sink_of(plan: int) -> Sink:
    for b in _made:
        if b.plan == plan and b.low == _NEVER:
            return b.sink
    return _remember(_Planned(plan).write, plan, _NEVER)


class _Streamed:
    def __init__(self, stream: SupportsWrite, kind: int, color: bool, time: bool) -> None:
        self.stream = stream
        self.kind = kind
        self.color = color
        self.time = time

    def write(self, r: Record) -> None:
        self.stream.write(_format(self.kind, self.color, self.time, r.time_ns, r.level, r.logger, r.msg, r.values, r.file, r.line, r.func,
                                  r.thread, r.span, r.trace_id, r.span_id))


class _Std:
    """sys.stdout (1) or sys.stderr (2) as a stream: the compiler gives Text() and Json() one of these for it."""

    def __init__(self, number: int) -> None:
        self.number = number

    def write(self, s: str, /) -> int:
        return 0


def stderr() -> Sink:
    """What a program has before any configure(): text where stderr is a terminal, JSON lines elsewhere."""
    return _planned(1, 2, False, True)


def Text(stream: SupportsWrite, /, *, color: bool = False, time: bool = True) -> Sink:
    """Lines for a person, each given to stream.write() whole."""
    if isinstance(stream, _Std):
        return _planned(2, stream.number, color, time)
    return _Streamed(stream, 2, color, time).write


def Json(stream: SupportsWrite, /) -> Sink:
    """JSON lines, each given to stream.write() whole."""
    if isinstance(stream, _Std):
        return _planned(3, stream.number, False, True)
    return _Streamed(stream, 3, False, True).write


def File(path: str, /, *, text: bool = False, max_bytes: int = 0, keep: int = 3) -> Sink:
    """Lines at the end of a file, JSON or text, each one write. A line that would make it larger than max_bytes (0: no
    limit) starts it anew: what it held is in path.1 then, what was there in path.2, up to path.keep."""
    if "\0" in path:
        raise ValueError("embedded null byte")
    if max_bytes < 0 or keep < 1:
        raise ValueError("log.File: max_bytes is 0 or more, keep 1 or more")
    plan = _file_plan(path, text, max_bytes, keep)
    if plan < 0:
        raise OSError(-plan, _error_text(-plan), path)
    return _sink_of(plan)


def _said(e: Exception) -> str:
    name, text = type(e).__name__, _safe_str(e)
    return f"{name}: {text}" if text else name


def _sink_raised(e: Exception) -> None:
    _complain(0, f"a sink raised {_said(e)}; later errors of sinks are not shown")


class _Tee:
    def __init__(self, sinks: tuple[tuple[int, Sink], ...]) -> None:
        self.sinks = sinks

    def write(self, r: Record) -> None:
        for level, sink in self.sinks:
            if _level(r.level) >= _level(level):
                try:
                    sink(r)
                except Exception as e:
                    _sink_raised(e)


def tee(*sinks: tuple[int, Sink]) -> Sink:
    """Several sinks, each with the level from which it gets the records."""
    sink = _Tee(sinks).write
    parts = ""
    low = _NEVER
    for level, s in sinks:
        b = _known(s)
        if b.plan != 0:
            parts += f"{_level(level)}:{b.plan} "
        if b.low != _NEVER:
            low = min(low, max(_level(level), b.low))
    return _remember(sink, _tee_plan(parts), low)


class _Pipe:
    def __init__(self, sink: Sink, fs: tuple[Callable[[Record], Record | None], ...]) -> None:
        self.sink = sink
        self.fs = fs

    def write(self, r: Record) -> None:
        for f in self.fs:
            try:
                changed = f(r)
            except Exception as e:
                _complain(3, f"a function of log.pipe() raised {_said(e)}; the record is not written, and later errors of such functions are not shown")
                return
            if changed is None:
                return
            r = changed._holding(_clean(changed.values))
        self.sink(r)


def pipe(sink: Sink, /, *fs: Callable[[Record], Record | None]) -> Sink:
    """A sink whose records go through each of `fs` first: one gives the record, another one, or None, which drops it."""
    return _Pipe(sink, fs).write


# -- where records go -----------------------------------------------------------------------------


class _State:
    def __init__(self) -> None:
        self.sink: Sink = stderr()
        self.stacks: dict[int, list[Sink]] = {}  # of each thread in a `with log.to(...)`


_state: Final = _State()
_OWN_KEYS: Final = ("time", "level", "logger", "msg", "file", "line", "func", "thread", "span", "trace_id", "span_id", "duration_ms")


def configure(*, level: int | None = None, levels: dict[str, int] | None = None, sink: Sink | None = None, redact: list[str] | None = None,
              values: dict[str, Any] | None = None) -> None:
    """Changes the settings of the process; what is left out stays as it is."""
    if values is not None:
        for k in values:
            if k in _OWN_KEYS:
                raise ValueError(f"log.configure(values=): {k} is a key of every record's own; name the value otherwise")
    if redact is not None:
        _set_redact("".join([k.lower() + "\n" for k in redact]))
    if values is not None:
        _set_values(values)
    if level is not None:
        _set_level(level)
    if levels is not None:
        _set_levels("".join([f"{_level(n)}={name}\0" for name, n in levels.items()]))
    if sink is not None:
        b = _known(sink)
        _state.sink = sink
        _set_deliver(_deliver)
        _set_route(b.plan, b.low)


def _deliver(values: dict[str, Any], logger: str, level: int, msg: str, file: str, line: int, func: str) -> None:
    if _enter_sink():
        try:
            thread = _thread()
            stack = _state.stacks.get(thread)
            sink = stack[-1] if stack is not None else _state.sink
            sink(Record(_now(), level, logger, msg, values, file, line, func, thread, "", "", ""))
        except Exception as e:
            _sink_raised(e)
        finally:
            _leave_sink()


def _push(sink: Sink) -> None:
    b = _known(sink)
    thread = _thread()
    stack = _state.stacks.get(thread)
    if stack is None:
        _state.stacks[thread] = [sink]
    else:
        stack.append(sink)
    _set_deliver(_deliver)
    _push_route(b.plan, b.low)


def _pop() -> None:
    _pop_route()
    thread = _thread()
    stack = _state.stacks.get(thread)
    if stack is not None:
        stack.pop()
        if not stack:
            del _state.stacks[thread]


@final
class _To:
    def __init__(self, sink: Sink) -> None:
        self.sink = sink

    def __enter__(self) -> None:
        _push(self.sink)

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: object) -> None:
        _pop()


def to(sink: Sink, /) -> _To:
    """with log.to(sink): this thread's records go to `sink` in the block, and to nothing else."""
    return _To(sink)


@final
class Capture:
    """The records of a `with log.capture() as cap:` block."""

    def __init__(self) -> None:
        self.records: list[Record] = []

    def messages(self) -> list[str]:
        return [r.msg for r in self.records]

    def _keep(self, r: Record) -> None:
        self.records.append(r)


@final
class _Capturing:
    def __init__(self) -> None:
        self.capture = Capture()

    def __enter__(self) -> Capture:
        _push(self.capture._keep)
        return self.capture

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: object) -> None:
        _pop()


def capture() -> _Capturing:
    """with log.capture() as cap: this thread's records are kept in cap.records."""
    return _Capturing()


# -- the calls --------------------------------------------------------------------------------------
#
# The compiler writes a call of these itself (Log_calls); what a body names is what such a call needs of
# this module, and no program runs one.


def _untyped() -> None:
    raise TypeError("snakehead.log: a call that logs is made where the program is compiled, which needs the Logger's type: annotate it (x: log.Logger)")


@final
class Logger:
    """A logger's name with values of its own; never changed, so threads may share one."""

    def __init__(self, name: str, values: dict[str, Any]) -> None:
        self._name = name
        self._values = values

    @property
    def name(self) -> str:
        return self._name

    def debug(self, msg: str, /) -> None:
        _untyped()
        _deliver({}, self._name, DEBUG, msg, "", 0, "")

    def info(self, msg: str, /) -> None:
        _untyped()
        _deliver({}, self._name, INFO, msg, "", 0, "")

    def warning(self, msg: str, /) -> None:
        _untyped()
        _deliver({}, self._name, WARNING, msg, "", 0, "")

    def error(self, msg: str, /) -> None:
        _untyped()
        _deliver({}, self._name, ERROR, msg, "", 0, "")

    def log(self, level: int, msg: str, /) -> None:
        _untyped()
        _deliver({}, self._name, level, msg, "", 0, "")

    def enabled(self, level: int, /) -> bool:
        return _wanted(self._name, level)

    def bind(self) -> Logger:
        """log.bind(key=value, ...): a logger with these values too."""
        return self._bind({})

    def _bind(self, values: dict[str, Any]) -> Logger:
        # (the call's own dict, which nothing else has)
        for k, v in self._values.items():
            if k not in values:
                values[k] = v
        return Logger(self._name, values)


def _logger(name: str, values: dict[str, Any]) -> Logger:
    return Logger(name, values)


def debug(msg: str, /) -> None:
    _untyped()
    _deliver({}, "", DEBUG, msg, "", 0, "")


def info(msg: str, /) -> None:
    _untyped()
    _deliver({}, "", INFO, msg, "", 0, "")


def warning(msg: str, /) -> None:
    _untyped()
    _deliver({}, "", WARNING, msg, "", 0, "")


def error(msg: str, /) -> None:
    _untyped()
    _deliver({}, "", ERROR, msg, "", 0, "")


def log(level: int, msg: str, /) -> None:
    _untyped()
    _deliver({}, "", level, msg, "", 0, "")


def enabled(level: int, /) -> bool:
    return _wanted("", level)


def bind() -> Logger:
    return _logger("", {})


def logger(name: str, /) -> Logger:
    return _logger(name, {})

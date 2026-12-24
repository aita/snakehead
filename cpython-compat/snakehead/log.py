# SPDX-License-Identifier: MIT
"""snakehead.log under CPython (docs/design/log.md): a message and typed values, to stderr without any
setup, as text for a person and as JSON lines for a machine. The compiled side (stdlib/_snakehead_log.py,
runtime/src/log.cpp) writes the same bytes, but for what no two runs share: times and thread numbers.

    from snakehead import log

    log.info("loaded", path=path, items=n)
    log.configure(level=log.DEBUG, sink=log.tee((log.INFO, log.stderr()), (log.ERROR, alert)))

A sink is any function of a Record. stderr(), Text(), Json(), tee() and pipe() make one.
"""
from __future__ import annotations

import enum
import math
import os
import sys
import threading
import time
from collections.abc import Callable, Mapping
from contextlib import AbstractContextManager
from dataclasses import dataclass
from types import CodeType, FrameType, TracebackType
from typing import Any, Final, Protocol, final

__all__ = ["CRITICAL", "Capture", "DEBUG", "ERROR", "File", "INFO", "Json", "Logger", "Record", "Sink", "SupportsWrite", "Text",
           "WARNING", "bind", "capture", "configure", "debug", "enabled", "error", "info", "log", "logger", "pipe", "stderr",
           "tee", "to", "warning"]

DEBUG: Final = 10
INFO: Final = 20
WARNING: Final = 30
ERROR: Final = 40
CRITICAL: Final = 50

_OWN_KEYS = frozenset(("time", "level", "logger", "msg", "file", "line", "func", "thread", "span", "trace_id", "span_id", "duration_ms"))


@dataclass(frozen=True)
class Record:
    """One record, as a sink gets it: data only, nothing of the program's objects."""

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

    def with_values(self, **values: object) -> Record:
        """A copy with these values, which win over the ones it has."""
        _check_keys("with_values", values)
        return self._holding(_merged(_converted(values), self.values))

    def _holding(self, values: dict[str, Any]) -> Record:
        return Record(self.time_ns, self.level, self.logger, self.msg, values, self.file, self.line, self.func, self.thread, self.span,
                      self.trace_id, self.span_id)


Sink = Callable[[Record], None]


class SupportsWrite(Protocol):
    def write(self, s: str, /) -> int: ...


# -- values (section 3) ---------------------------------------------------------------------------

_DEEPEST: Final = 64  # the lists, tuples, dicts and exceptions a value may be inside of: one deeper is "<more>"


def _check_keys(what: str, values: Mapping[str, object]) -> None:
    for k in values:
        if k in _OWN_KEYS:
            raise ValueError(f"log.{what}({k}=...): {k} is a key of every record's own; name the value otherwise")


def _failed(e: Exception) -> str:
    text = _message(e)
    return f"<repr failed: {type(e).__name__}: {text}>" if text else f"<repr failed: {type(e).__name__}>"


def _complaint(text: str) -> None:
    """One line on stderr, where there is one that takes it."""
    try:
        if sys.stderr is not None:
            sys.stderr.write(f"snakehead.log: {text}\n")
    except (OSError, ValueError):  # (full, or closed)
        pass


def _number(n: int) -> int:
    """n as the runtime keeps it: of 64 bits."""
    return max(-(1 << 63), min(n, (1 << 63) - 1))


def _limited(level: int) -> int:
    """A level as the runtime compares it: of 64 bits, but for the last, which stands for none at all."""
    return max(2 - (1 << 63), min(level, (1 << 63) - 2))


def _message(e: BaseException) -> str:
    try:
        return str(e)
    except Exception:
        return "<exception str() failed>"


def _int(x: int) -> int | str:
    x = int(x)
    if x.bit_length() > 14280:
        try:
            str(x)
        except ValueError:
            return f"<int of {x.bit_length()} bits>"
    return x


def _member(x: enum.Enum) -> str:
    name = type(x).__name__
    return f"{name}({x.value!r})" if x._name_ is None else f"{name}.{x._name_}"


# The standard library's classes with a text everyone means, and it. Found where a program has loaded their
# modules, which are not imported here: a file of the program's named like one of theirs would be found first.
_SHOWN: Final[tuple[tuple[str, str, Callable[[Any], Any]], ...]] = (
    ("datetime", "timedelta", lambda x: x.total_seconds()), ("datetime", "date", lambda x: x.isoformat()),
    ("datetime", "time", lambda x: x.isoformat()), ("pathlib", "PurePath", str), ("uuid", "UUID", str), ("decimal", "Decimal", str))


def _value(x: object, path: tuple[int, ...] = ()) -> Any:
    if x is None or x is True or x is False:
        return x
    if isinstance(x, enum.Enum):
        return _member(x)
    if isinstance(x, int):
        return _int(x)
    if isinstance(x, float):
        return float(x)
    if isinstance(x, str):
        return str.__str__(x)
    if type(x) is list or type(x) is tuple:
        if id(x) in path:
            return "<cycle>"
        if len(path) >= _DEEPEST:
            return "<more>"
        return [_value(item, (*path, id(x))) for item in x]
    if type(x) is dict:
        if id(x) in path:
            return "<cycle>"
        if len(path) >= _DEEPEST:
            return "<more>"
        out: dict[str, Any] = {}
        for k, v in x.items():
            if not isinstance(k, str):
                raise TypeError(f"log: a dict's keys must be strs, not {type(k).__name__}")
            out[str.__str__(k)] = _value(v, (*path, id(x)))
        return out
    if isinstance(x, (set, frozenset)):
        raise TypeError("log: a set has no order; pass sorted(s)")
    if isinstance(x, BaseException):
        return _exception(x, path)
    try:
        for module, name, shown in _SHOWN:
            known = getattr(sys.modules.get(module), name, None)
            if isinstance(known, type) and isinstance(x, known):
                return shown(x)
        return repr(x)
    except Exception as e:
        return _failed(e)


def _exception(e: BaseException, path: tuple[int, ...], depth: int = 0) -> Any:
    if id(e) in path:
        return "<cycle>"
    if depth > 8 or len(path) >= _DEEPEST:
        return "<more>"
    path = (*path, id(e))
    frames: list[Any] = []
    tb: TracebackType | None = e.__traceback__
    while tb is not None:
        code = tb.tb_frame.f_code
        if not _library(code.co_filename):
            frames.append({"file": _file(code), "line": tb.tb_lineno, "func": code.co_name})
        tb = tb.tb_next
    out: dict[str, Any] = {"type": type(e).__name__, "message": _message(e), "frames": frames}
    notes = getattr(e, "__notes__", None)
    if notes:
        out["notes"] = [str(n) for n in notes]
    if e.__cause__ is not None:
        out["cause"] = _exception(e.__cause__, path, depth + 1)
    elif e.__context__ is not None and not e.__suppress_context__:
        out["context"] = _exception(e.__context__, path, depth + 1)
    return out


def _converted(values: Mapping[str, object]) -> dict[str, Any]:
    return {k: _value(v) for k, v in values.items()}


def _merged(first: dict[str, Any], *others: dict[str, Any]) -> dict[str, Any]:
    out = dict(first)
    for values in others:
        for k, v in values.items():
            out.setdefault(k, v)
    return out


def _redacted(x: Any, redact: frozenset[str]) -> Any:
    if isinstance(x, dict):
        return {k: "***" if k.lower() in redact else _redacted(v, redact) for k, v in x.items()}
    if isinstance(x, list):
        return [_redacted(v, redact) for v in x]
    return x


def _clean(values: dict[str, Any], redact: frozenset[str]) -> dict[str, Any]:
    out: dict[str, Any] = _redacted(values, redact) if redact else values
    return out


# -- the settings (section 5) -----------------------------------------------------------------------

_LEVELS = {"debug": DEBUG, "info": INFO, "warning": WARNING, "error": ERROR, "critical": CRITICAL}


def _under(name: str, prefix: str) -> bool:
    return name == prefix or name.startswith(prefix + ".")


class _Settings:
    """What configure() was told, with SNAKEHEAD_LOG's over it."""

    def __init__(self) -> None:
        self.level = INFO
        self.levels: dict[str, int] = {}
        self.redact = frozenset(("password", "passwd", "secret", "authorization", "cookie", "api_key", "access_token", "refresh_token",
                                 "private_key"))
        self.values: dict[str, Any] = {}
        self.sink: Sink = _stderr
        # the environment's, read once
        self.format = ""
        self.env_level: int | None = None
        self.env_levels: dict[str, int] = {}
        self._read(os.environ.get("SNAKEHEAD_LOG", ""))
        self.merge()

    def _read(self, spec: str) -> None:
        for word in spec.split(","):
            word = word.strip(" \t")
            if not word:
                continue
            name, eq, value = word.partition("=")
            level = _LEVELS.get((value if eq else name).strip(" \t").lower())
            if eq and level is not None:
                self.env_levels.pop(name.strip(" \t"), None)
                self.env_levels[name.strip(" \t")] = level
            elif not eq and word in ("json", "text"):
                self.format = word
            elif not eq and level is not None:
                self.env_level = level
            else:
                _complaint(f"SNAKEHEAD_LOG: unknown level '{_escaped((value if eq else name).strip(' \t'))}'")

    def merge(self) -> None:
        self.base = self.level if self.env_level is None else self.env_level
        self.names: dict[str, int] = {}
        if self.env_level is None:
            self.names.update({n: v for n, v in self.levels.items() if not any(_under(n, e) for e in self.env_levels)})
        self.names.update(self.env_levels)
        self.known: dict[str, int] = {}  # each logger's name asked for, and its level

    def level_of(self, name: str) -> int:
        level = self.known.get(name)
        if level is None:
            under = [n for n in self.names if _under(name, n)]
            level = self.names[max(under, key=len)] if under else self.base
            self.known[name] = level
        return level


class _Thread(threading.local):
    def __init__(self) -> None:
        self.stack: list[Sink] = []  # the `with log.to(...)` blocks this thread is in
        self.in_sink = False


_thread = _Thread()
_lock = threading.Lock()
_current: _Settings | None = None
_complained: set[int] = set()


def _settings() -> _Settings:
    global _current
    if _current is None:
        with _lock:
            if _current is None:
                _current = _Settings()
    return _current


def _complain(kind: int, text: str) -> None:
    with _lock:
        if kind in _complained:
            return
        _complained.add(kind)
    _complaint(_escaped(text))


def _said(e: Exception) -> str:
    text = _message(e)
    return f"{type(e).__name__}: {text}" if text else type(e).__name__


def _sink_raised(e: Exception) -> None:
    _complain(0, f"a sink raised {_said(e)}; later errors of sinks are not shown")


def configure(*, level: int | None = None, levels: dict[str, int] | None = None, sink: Sink | None = None, redact: list[str] | None = None,
              values: dict[str, Any] | None = None) -> None:
    """Changes the settings of the process; what is left out stays as it is."""
    for k in values or ():
        if k in _OWN_KEYS:
            raise ValueError(f"log.configure(values=): {k} is a key of every record's own; name the value otherwise")
    s = _settings()
    if redact is not None:
        s.redact = frozenset(k.lower() for k in redact)
    if values is not None:
        s.values = _converted(values)
    if level is not None:
        s.level = _limited(level)
    if levels is not None:
        s.levels = {name: _limited(n) for name, n in levels.items()}
    if sink is not None:
        s.sink = sink
    s.merge()


# -- lines (section 6) ------------------------------------------------------------------------------


def _escaped(s: str) -> str:
    """s in a line of text: what str.isprintable() refuses is written as repr() writes it."""
    if s.isprintable():
        return s
    return "".join([c if c.isprintable() else repr(c)[1:-1] for c in s])


def _word(s: str) -> str:
    if s and s.isprintable() and not any(c in s for c in " ='\""):
        return s
    return repr(s)


def _level(level: int) -> str:
    base = min(max(level // 10 * 10, DEBUG), CRITICAL)
    name = ("DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL")[base // 10 - 1]
    return name if level == base else f"{name}{level - base:+d}"


def _is_exception(v: Any) -> bool:
    if not isinstance(v, dict) or list(v)[:3] != ["type", "message", "frames"]:
        return False
    return isinstance(v["type"], str) and isinstance(v["message"], str) and isinstance(v["frames"], list)


class _TextLine:
    def __init__(self, color: bool) -> None:
        self.color = color
        self.out = ""
        self.below = ""  # the tracebacks' lines

    def paint(self, code: str, text: str) -> str:
        return f"\x1b[{code}m{text}\x1b[0m" if self.color else text

    def headline(self, e: dict[str, Any]) -> str:
        head = self.paint("31", _escaped(e["type"]))
        return f"{head}: {_escaped(e['message'])}" if e["message"] else head

    def line_below(self, text: str) -> None:
        self.below += "\n" + self.paint("2", "  " + text)

    def traceback(self, e: dict[str, Any]) -> None:
        if e["frames"]:
            self.line_below("Traceback (most recent call last):")
        for f in e["frames"]:
            if isinstance(f, dict):
                file, func = f.get("file"), f.get("func")
                self.line_below(f'  File "{_escaped(file) if isinstance(file, str) else ""}", line {f.get("line", "")!r}, '
                                f'in {_escaped(func) if isinstance(func, str) else ""}')
        notes = e.get("notes")
        if isinstance(notes, list):
            for n in notes:
                if isinstance(n, str):
                    self.line_below(f"note: {_escaped(n)}")
        for key, why in (("cause", "caused by "), ("context", "while handling ")):
            if key in e:
                after = e[key]
                self.below += "\n  " + why
                if _is_exception(after):
                    self.below += self.headline(after)
                    self.traceback(after)
                else:
                    self.below += _escaped(after) if isinstance(after, str) else repr(after)

    def pair(self, key: str, v: Any) -> None:
        exception = _is_exception(v)
        if isinstance(v, dict) and v and not exception:
            for k, x in v.items():
                self.pair(f"{key}.{_word(k)}", x)
            return
        self.out += " " + self.paint("2", key + "=")
        if exception:
            self.out += self.headline(v)
            self.traceback(v)
        else:
            self.out += _word(v) if isinstance(v, str) else repr(v)


def _text_line(r: Record, color: bool, with_time: bool) -> str:
    line = _TextLine(color)
    if with_time:
        second, ns = divmod(_number(r.time_ns), 1_000_000_000)
        t = time.localtime(second)
        line.out = line.paint("2", f"{t.tm_hour:02}:{t.tm_min:02}:{t.tm_sec:02}.{ns // 1_000_000:03}") + " "
    level = _level(_limited(r.level))
    line.out += line.paint("1;31" if r.level >= ERROR else "33" if r.level >= WARNING else "32" if r.level >= INFO else "90", level)
    line.out += " " * max(8 - len(level), 1)
    span = f"[{_escaped(r.span)}]" if r.span else ""
    line.out += line.paint("2", f"{_escaped(r.logger)}{span}:") + " " + _escaped(r.msg)
    for k, v in r.values.items():
        line.pair(_word(k), v)
    return line.out + line.below + "\n"


_JSON_ESCAPES = {'"': '\\"', "\\": "\\\\", "\n": "\\n", "\t": "\\t", "\r": "\\r", "\b": "\\b", "\f": "\\f",
                 **{chr(c): f"\\u{c:04x}" for c in range(0x20) if chr(c) not in "\n\t\r\b\f"}}


def _json(v: Any) -> str:
    if v is None:
        return "null"
    if v is True:
        return "true"
    if v is False:
        return "false"
    if isinstance(v, int):
        return repr(v)
    if isinstance(v, float):
        return repr(v) if math.isfinite(v) else f'"{v!r}"'
    if isinstance(v, str):
        return '"' + "".join([_JSON_ESCAPES.get(c) or (f"\\u{ord(c):04x}" if "\ud800" <= c <= "\udfff" else c) for c in v]) + '"'
    if isinstance(v, list):
        return "[" + ",".join([_json(x) for x in v]) + "]"
    return "{" + ",".join([f"{_json(k)}:{_json(x)}" for k, x in v.items()]) + "}"


def _json_line(r: Record) -> str:
    second, ns = divmod(_number(r.time_ns), 1_000_000_000)
    t = time.gmtime(second)
    stamp = f"{t.tm_year:04}-{t.tm_mon:02}-{t.tm_mday:02}T{t.tm_hour:02}:{t.tm_min:02}:{t.tm_sec:02}.{ns // 1000:06}Z"
    pairs: list[tuple[str, Any]] = [("time", stamp), ("level", _level(_limited(r.level))), ("logger", r.logger), ("msg", r.msg), *r.values.items()]
    if r.span:
        pairs += [("span", r.span), ("trace_id", r.trace_id), ("span_id", r.span_id)]
    if r.thread != threading.main_thread().ident:
        pairs.append(("thread", _number(r.thread)))
    pairs += [("file", r.file), ("line", _number(r.line)), ("func", r.func)]
    return "{" + ",".join([f"{_json(k)}:{_json(v)}" for k, v in pairs]) + "}\n"


# -- sinks -----------------------------------------------------------------------------------------


def _color_wanted() -> bool:
    if os.environ.get("NO_COLOR"):
        return False
    if sys.platform == "win32":
        # the escape sequences are the console's only in its VT mode
        import ctypes

        kernel32 = ctypes.windll.kernel32
        console, mode = kernel32.GetStdHandle(-12), ctypes.c_ulong()
        return bool(kernel32.GetConsoleMode(console, ctypes.byref(mode))) and bool(kernel32.SetConsoleMode(console, mode.value | 4))
    return True


def _stderr(r: Record) -> None:
    terminal = sys.stderr.isatty()
    as_text = _settings().format == "text" or (_settings().format == "" and terminal)
    sys.stderr.write(_text_line(r, terminal and _color_wanted(), True) if as_text else _json_line(r))


def _cleaned(r: Record) -> Record:
    """r as a sink made here writes it: a program may have put any value in, and under any key."""
    values = _converted(r.values)
    if not _OWN_KEYS.isdisjoint(values):
        values = {_other_name(k, values) if k in _OWN_KEYS else k: v for k, v in values.items()}
    return r._holding(_clean(values, _settings().redact))


def _other_name(key: str, values: dict[str, Any]) -> str:
    """A key that every line has already, with underscores after it."""
    while key in _OWN_KEYS or key in values:
        key += "_"
    return key


def stderr() -> Sink:
    """What a program has before any configure(): text where stderr is a terminal, JSON lines elsewhere."""
    return lambda r: _stderr(_cleaned(r))


def Text(stream: SupportsWrite, /, *, color: bool = False, time: bool = True) -> Sink:
    """Lines for a person, each given to stream.write() whole."""
    def write(r: Record) -> None:
        stream.write(_text_line(_cleaned(r), color, time))
    return write


def Json(stream: SupportsWrite, /) -> Sink:
    """JSON lines, each given to stream.write() whole."""
    def write(r: Record) -> None:
        stream.write(_json_line(_cleaned(r)))
    return write


class _LogFile:
    """A file that File() opened: one for a path, whose directory is the one it was opened from."""

    def __init__(self, path: str) -> None:
        self.path = path
        self.shown = path
        self.lock = threading.Lock()
        self.fd = -1
        self.size = self.most = self.keep = 0

    def open(self) -> None:
        flags = os.O_WRONLY | os.O_CREAT | os.O_APPEND | getattr(os, "O_BINARY", 0)
        self.fd = os.open(self.path, flags, 0o666)
        try:
            self.size = os.lseek(self.fd, 0, os.SEEK_END)
        except OSError:  # (a pipe or a device has no size)
            self.size = 0

    def complain(self, kind: int, what: str, e: OSError, then: str) -> None:
        _complain(kind, f"log.File could not {what} '{self.shown}': {os.strerror(e.errno or 0)}; {then}, and later errors of files are not shown")

    def rotate(self) -> None:
        os.close(self.fd)
        self.fd = -1
        for i in range(self.keep - 1, -1, -1):
            try:
                os.replace(f"{self.path}.{i}" if i else self.path, f"{self.path}.{i + 1}")
            except FileNotFoundError:
                pass
            except OSError as e:
                self.complain(4, "rename", e, "it is written on")
                break

    def write(self, line: str) -> None:
        data = line.encode("utf-8", "surrogatepass")
        with self.lock:
            if self.fd >= 0 and self.most > 0 and self.size > 0 and self.size + len(data) > self.most:
                self.rotate()
            try:
                if self.fd < 0:
                    self.open()
                while data:
                    n = os.write(self.fd, data)
                    self.size += n
                    data = data[n:]
            except OSError as e:
                self.complain(5, "write", e, "the record is lost")


_log_files: dict[str, _LogFile] = {}


def File(path: str, /, *, text: bool = False, max_bytes: int = 0, keep: int = 3) -> Sink:
    """Lines at the end of a file, JSON or text, each one write. A line that would make it larger than max_bytes (0: no
    limit) starts it anew: what it held is in path.1 then, what was there in path.2, up to path.keep."""
    if "\0" in path:
        raise ValueError("embedded null byte")
    if max_bytes < 0 or keep < 1:
        raise ValueError("log.File: max_bytes is 0 or more, keep 1 or more")
    full = os.path.join(os.getcwd(), path)
    with _lock:
        file = _log_files.get(full) or _LogFile(full)
        with file.lock:
            before = file.fd
            try:
                file.open()  # (again where it was open: it may have been moved or deleted since)
            except OSError as e:
                raise OSError(e.errno, os.strerror(e.errno or 0), path) from None
            if before >= 0:
                os.close(before)
            file.shown, file.most, file.keep = path, max_bytes, keep
        _log_files[full] = file
    if text:
        return lambda r: file.write(_text_line(_cleaned(r), False, True))
    return lambda r: file.write(_json_line(_cleaned(r)))


def tee(*sinks: tuple[int, Sink]) -> Sink:
    """Several sinks, each with the level from which it gets the records."""
    def write(r: Record) -> None:
        for level, sink in sinks:
            if _limited(r.level) >= _limited(level):
                try:
                    sink(r)
                except Exception as e:
                    _sink_raised(e)
    return write


def pipe(sink: Sink, /, *fs: Callable[[Record], Record | None]) -> Sink:
    """A sink whose records go through each of `fs` first: one gives the record, another one, or None, which drops it."""
    def write(r: Record) -> None:
        for f in fs:
            try:
                changed = f(r)
            except Exception as e:
                _complain(3, f"a function of log.pipe() raised {_said(e)}; the record is not written, and later errors of such functions are not shown")
                return
            if changed is None:
                return
            r = _cleaned(changed)
        sink(r)
    return write


class _To:
    def __init__(self, sink: Sink) -> None:
        self.sink = sink

    def __enter__(self) -> None:
        _thread.stack.append(self.sink)

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
        _thread.stack.pop()


def to(sink: Sink, /) -> AbstractContextManager[None]:
    """with log.to(sink): this thread's records go to `sink` in the block, and to nothing else."""
    return _To(sink)


@final
class Capture:
    """The records of a `with log.capture() as cap:` block."""

    def __init__(self) -> None:
        self.records: list[Record] = []

    def messages(self) -> list[str]:
        return [r.msg for r in self.records]


class _Capturing:
    def __init__(self) -> None:
        self.capture = Capture()

    def __enter__(self) -> Capture:
        _thread.stack.append(self.capture.records.append)
        return self.capture

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
        _thread.stack.pop()


def capture() -> AbstractContextManager[Capture]:
    """with log.capture() as cap: this thread's records are kept in cap.records."""
    return _Capturing()


# -- the calls ---------------------------------------------------------------------------------------

_LIBRARY = tuple(os.path.normcase(os.path.realpath(d)) + os.sep for d in (os.path.dirname(os.__file__), os.path.dirname(__file__)))
_files: dict[str, str] = {}


def _library(path: str) -> bool:
    return path.startswith("<frozen") or os.path.normcase(os.path.realpath(path)).startswith(_LIBRARY)


def _root() -> str:
    """The directory a build of the program names its files from."""
    main = sys.modules["__main__"]
    file = getattr(main, "__file__", None)
    if file is None:
        return os.getcwd()
    root = os.path.dirname(os.path.abspath(str(file)))
    spec = getattr(main, "__spec__", None)
    if spec is not None:  # python -m package.module
        for _ in range(spec.name.count(".")):
            root = os.path.dirname(root)
    return root


def _file(code: CodeType) -> str:
    path = code.co_filename
    name = _files.get(path)
    if name is None:
        name = path
        if not path.startswith("<"):
            try:
                name = os.path.relpath(path, _root()).replace(os.sep, "/")
            except ValueError:  # (another drive)
                pass
        _files[path] = name
    return name


def _logger_name(frame: FrameType) -> str:
    """The calling module's name; the main module's is its file's, a package's __main__ the package's."""
    name = frame.f_globals.get("__name__", "__main__")
    if name != "__main__":
        return str(name)
    spec = frame.f_globals.get("__spec__")
    if spec is not None:
        return str(spec.name).removesuffix(".__main__")
    file = frame.f_globals.get("__file__")
    return "__main__" if file is None or str(file).startswith("<") else os.path.basename(str(file)).removesuffix(".py")


def _emit(level: int, frame: FrameType, name: str | None, msg: str, bound: dict[str, Any], values: dict[str, object], what: str) -> None:
    _check_keys(what, values)
    s = _settings()
    if name is None:
        name = _logger_name(frame)
    if _limited(level) < s.level_of(name):
        return
    if _thread.in_sink:
        _complain(1, "a sink logged while it handled a record; such records are dropped, and later ones are not shown")
        return
    code = frame.f_code
    converted = _clean(_merged(_converted(values), bound, s.values), s.redact)
    sink = _thread.stack[-1] if _thread.stack else s.sink
    r = Record(time.time_ns(), level, name, msg, converted, _file(code), frame.f_lineno, code.co_qualname, threading.get_ident(), "", "", "")
    _thread.in_sink = True
    try:
        sink(r)
    except Exception as e:
        _sink_raised(e)
    finally:
        _thread.in_sink = False


@final
class Logger:
    """A logger's name with values of its own; never changed, so threads may share one."""

    def __init__(self, name: str, values: dict[str, Any]) -> None:
        self._name = name
        self._values = values

    @property
    def name(self) -> str:
        return self._name

    def debug(self, msg: str, /, **values: object) -> None:
        _emit(DEBUG, sys._getframe(1), self._name, msg, self._values, values, "debug")

    def info(self, msg: str, /, **values: object) -> None:
        _emit(INFO, sys._getframe(1), self._name, msg, self._values, values, "info")

    def warning(self, msg: str, /, **values: object) -> None:
        _emit(WARNING, sys._getframe(1), self._name, msg, self._values, values, "warning")

    def error(self, msg: str, /, **values: object) -> None:
        _emit(ERROR, sys._getframe(1), self._name, msg, self._values, values, "error")

    def log(self, level: int, msg: str, /, **values: object) -> None:
        _emit(level, sys._getframe(1), self._name, msg, self._values, values, "log")

    def enabled(self, level: int, /) -> bool:
        return _limited(level) >= _settings().level_of(self._name)

    def bind(self, **values: object) -> Logger:
        """A logger with these values too."""
        _check_keys("bind", values)
        return Logger(self._name, _merged(_converted(values), self._values))


def debug(msg: str, /, **values: object) -> None:
    _emit(DEBUG, sys._getframe(1), None, msg, {}, values, "debug")


def info(msg: str, /, **values: object) -> None:
    _emit(INFO, sys._getframe(1), None, msg, {}, values, "info")


def warning(msg: str, /, **values: object) -> None:
    _emit(WARNING, sys._getframe(1), None, msg, {}, values, "warning")


def error(msg: str, /, **values: object) -> None:
    _emit(ERROR, sys._getframe(1), None, msg, {}, values, "error")


def log(level: int, msg: str, /, **values: object) -> None:
    _emit(level, sys._getframe(1), None, msg, {}, values, "log")


def enabled(level: int, /) -> bool:
    """Whether a record of this level is wanted of the calling module: for a value that costs to compute."""
    return _limited(level) >= _settings().level_of(_logger_name(sys._getframe(1)))


def bind(**values: object) -> Logger:
    """A logger of the calling module's name with these values."""
    _check_keys("bind", values)
    return Logger(_logger_name(sys._getframe(1)), _converted(values))


def logger(name: str, /, **values: object) -> Logger:
    """A logger of another name than the module's."""
    _check_keys("logger", values)
    return Logger(name, _converted(values))

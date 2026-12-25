# `snakehead.log`: a log library, and `logging` over it

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Step 1 is built; spans, `traced`, `on_error`, `logging` on it and
`adopt_logging()` (sections 12 and 15) are decided, for 0.4, and step 3 comes after it. What a program and a host write is in [stdlib.md](../stdlib.md) ("The log
library") and [hosts.md](../hosts.md) ("A host's log"). Every point is
decided here, with what it gives up; section 14 lists what was refused.

`snakehead.log` is a log library of Snakehead's own: a message and typed values, to stderr without
any setup, as text for a person and as JSON lines for a machine. The same program runs under
CPython 3.14 with a twin in the support package that writes the same bytes. The standard `logging`
stays CPython's in everything a program can see, and is built on the same parts.

```python
from snakehead import log

log.info("loaded", path=path, items=n)
```

```
09:57:16.123 INFO    app: loaded path=/tmp/a.txt items=3
{"time":"2026-12-24T09:57:16.123456Z","level":"INFO","logger":"app","msg":"loaded","path":"/tmp/a.txt","items":3,"file":"app.py","line":12,"func":"load"}
```

The first line is what a terminal shows, the second what a pipe or a file gets.

## 1. What the others do

Read on 2026-12-24 from each project's repository (the rendered sites of docs.rs and
docs.python.org were not reachable; tracing and CPython were read from their sources on GitHub).
What is from memory says so.

| | What it has that matters here | What is taken | What is not |
|---|---|---|---|
| **Logbook** 1.10 | Handlers on a stack: `with handler:` binds one for the current context (on `contextvars` since 1.9; the thread forms are deprecated aliases), `push_application()` for the process. `bubble` says whether a record goes on to the handler below. `TestHandler` keeps records for a test. `FingersCrossedHandler(handler, action_level=ERROR, buffer_size=0)` keeps records back until one reaches the action level, then writes them all. No output without setup since 1.0. Messages are `str.format` templates. Its levels are 9 to 15 | `with log.to(sink):`, `log.capture()`, `log.on_error()`; a function that changes a record or drops it, around one sink (`log.pipe`) | `bubble`, processors on a stack, format templates |
| **Go `log/slog`** (go1.27) | A `Logger` is a front over a `Handler` of four methods (`Enabled`, `Handle`, `WithAttrs`, `WithGroup`). A `Record` is time, message, level and the caller's PC, with attributes of typed `Value`s (bool, int64, uint64, float64, string, time, duration, group, any). `Logger.With` hands the attributes to the handler once. `LogValuer` lets a type say its own value, the documented way to redact one. Levels -4, 0, 4, 8 with room between them, chosen to match OpenTelemetry. Output keys `time`, `level`, `msg`, `source`. An odd argument gets the key `!BADKEY` at run time | the front and back apart, typed values, `bind`, the key names, levels with room between them | key and value as alternating arguments (keywords cannot be odd), `ReplaceAttr`, groups opened on a logger |
| **Rust `tracing`** 0.1.45 | Spans (a period, entered and left; the current span is per thread) and events. Each call site is a static `Metadata` (name, target, level, file, line, module, field names) with its `Interest` cached in one atomic byte, rebuilt when the subscriber changes: a site nobody wants is one load. `#[instrument]` makes a span per call, at INFO, with every argument as a field. Nothing is carried to another thread or task unless the program moves the span there. `RUST_LOG=warn,tokio::net=info` | the static site and its cached byte, spans, the explicit parent, the environment's syntax | arguments recorded by default, fields recorded later, `%` and `?` |
| **structlog** 26.1 | `bind()` gives a new logger. A chain of processors turns a dict into a line; the message's key is `event`. Works without configuration (to stdout, coloured on a terminal, `NO_COLOR` honoured). `capture_logs()` for tests; `dict_tracebacks` gives an exception as data (type, value, frames) | the default that works, an exception as data, `NO_COLOR` | the processor chain as the way everything is set up: `log.pipe` is for the program that needs one, the levels, the values and the redaction do without |
| **loguru** 0.8 | One `logger`, ready on import, to stderr at DEBUG. `add(sink, level=, format=, serialize=, rotation=, retention=, compression=, enqueue=, backtrace=, diagnose=...)`: one call with many options. `diagnose=True` by default prints the values of variables in a traceback, which its own documentation says to turn off in production. `serialize=True` nests everything under `record` | the one import, rotation by size | a default that leaks, the options, colour markup in messages |
| **OpenTelemetry** logs (data model: stable) | A record is Timestamp, ObservedTimestamp, TraceId (16 bytes), SpanId (8 bytes), TraceFlags, SeverityText, SeverityNumber (DEBUG 5 to 8, INFO 9 to 12, WARN 13 to 16, ERROR 17 to 20, FATAL 21 to 24), Body, Resource, InstrumentationScope, Attributes, EventName. Conventions: `exception.type`, `exception.message`, `exception.stacktrace`, `code.file.path`, `code.line.number`, `code.function.name`. OTLP/JSON spells ids as hex and 64-bit ints as decimal strings. Its file exporter (JSON lines) is still in development | a record that maps on it without loss (section 6), `trace_id` and `span_id` as hex | its key names in our own lines; an exporter before 0.4 |

CPython's own `logging` is what this library is measured against: a tree of loggers with levels,
handlers and `propagate` at every node, `%` formats filled late, values that are either baked into
the message or passed through `extra=` into the record's namespace, and a call that prints nothing
or something odd until `basicConfig` has run.

## 2. The whole library

Most programs need the first five lines.

```python
log.debug(msg, **values)          log.info(msg, **values)
log.warning(msg, **values)        log.error(msg, **values)
log.bind(**values) -> Logger      # the same four methods, and bind
with log.span(name, **values):    # step 2
@log.traced                       # step 2

log.configure(level=, levels=, sink=, redact=, values=)
with log.to(sink):                with log.capture() as cap:

# a sink is any function of a record; these make one
log.stderr()  log.Text(stream)  log.Json(stream)  log.tee((level, sink), ...)  log.pipe(sink, f, ...)
log.File(path)                                    # step 1
log.on_error(sink)                                # step 2
```

### 2.1 Signatures

As mypy and pyright read them (`cpython-compat/snakehead/log.py`; the compiled side declares the
same in `stdlib/`).

```python
from typing import Any, Final, Protocol, final
from collections.abc import Callable
from contextlib import AbstractContextManager
from dataclasses import dataclass

DEBUG: Final = 10
INFO: Final = 20
WARNING: Final = 30
ERROR: Final = 40
CRITICAL: Final = 50

def debug(msg: str, /, **values: object) -> None: ...
def info(msg: str, /, **values: object) -> None: ...
def warning(msg: str, /, **values: object) -> None: ...
def error(msg: str, /, **values: object) -> None: ...
def log(level: int, msg: str, /, **values: object) -> None: ...
def enabled(level: int, /) -> bool: ...
def bind(**values: object) -> Logger: ...
def logger(name: str, /, **values: object) -> Logger: ...

@final
class Logger:
    @property
    def name(self) -> str: ...
    def debug(self, msg: str, /, **values: object) -> None: ...
    def info(self, msg: str, /, **values: object) -> None: ...
    def warning(self, msg: str, /, **values: object) -> None: ...
    def error(self, msg: str, /, **values: object) -> None: ...
    def log(self, level: int, msg: str, /, **values: object) -> None: ...
    def enabled(self, level: int, /) -> bool: ...
    def bind(self, **values: object) -> Logger: ...

@dataclass(frozen=True)
class Record:
    time_ns: int                 # since 1970, UTC
    level: int
    logger: str
    msg: str
    values: dict[str, Any]       # None, bool, int, float, str, list[Any], dict[str, Any] only (section 3)
    file: str
    line: int
    func: str
    thread: int                  # threading.get_ident()
    span: str                    # "request>parse"; "" outside any span
    trace_id: str                # 32 hex digits; "" outside any span
    span_id: str                 # 16 hex digits; "" outside any span
    def with_values(self, **values: object) -> Record: ...   # a copy; these win over the ones it has

Sink = Callable[[Record], None]

def configure(*, level: int | None = None, levels: dict[str, int] | None = None,
              sink: Sink | None = None, redact: list[str] | None = None,
              values: dict[str, Any] | None = None) -> None: ...
def to(sink: Sink, /) -> AbstractContextManager[None]: ...
def capture() -> AbstractContextManager[Capture]: ...

class SupportsWrite(Protocol):                         # sys.stdout, sys.stderr, an io.StringIO, a class of one's own
    def write(self, s: str, /) -> int: ...             # (what csv's writers take, and io's streams have)

def stderr() -> Sink: ...                              # what a program has before any configure
def Text(stream: SupportsWrite, /, *, color: bool = False, time: bool = True) -> Sink: ...
def Json(stream: SupportsWrite, /) -> Sink: ...
def tee(*sinks: tuple[int, Sink]) -> Sink: ...
def pipe(sink: Sink, /, *fs: Callable[[Record], Record | None]) -> Sink: ...
@final
class Capture:
    records: list[Record]
    def messages(self) -> list[str]: ...

def File(path: str, /, *, text: bool = False, max_bytes: int = 0, keep: int = 3) -> Sink: ...

# step 2
def adopt_logging(level: int = DEBUG, /) -> None: ...  # section 12
@final
class Span:
    @property
    def name(self) -> str: ...
    def set(self, **values: object) -> None: ...       # into its closing record
def span(name: str, level: int = INFO, /, *, parent: Span | None = None,
         **values: object) -> AbstractContextManager[Span]: ...
def current_span() -> Span | None: ...
def traced[**P, R](f: Callable[P, R], /) -> Callable[P, R]: ...
def on_error(sink: Sink, /, *, keep: int = 200, level: int = INFO) -> Sink: ...
```

### 2.2 By example

```python
from snakehead import log

log.info("listening", port=8080)                 # the logger is named after the module

net = log.bind(peer=addr)                        # peer= is converted once, here
net.warning("slow answer", ms=412.5)
db = log.logger("app.db", pool=3)                # another name than the module's

if log.enabled(log.DEBUG):                       # for a value that costs to compute
    log.debug("state", dump=expensive(state))

try:
    load(path)
except OSError as e:
    log.error("load failed", path=path, error=e) # the exception as data: type, message, frames

log.info("request", http={"method": m, "status": 200})   # a dict is a group
```

```python
log.configure(level=log.WARNING, levels={"app.db": log.DEBUG}, sink=log.Json(sys.stdout))

def test_load() -> None:
    with log.capture() as cap:
        load("a.txt")
    assert cap.messages() == ["loaded"]
    items = cap.records[0].values["items"]       # an Any: narrowed before it is used, as any
    assert isinstance(items, int) and items == 3
```

```python
records: list[log.Record] = []
log.configure(sink=records.append)               # any function of a record: a bound method,
log.configure(sink=lambda r: print(r.msg))       # a lambda, a def

log.configure(sink=log.tee((log.INFO, log.stderr()), (log.ERROR, alert)))

def mask(r: log.Record) -> log.Record | None:
    if r.msg == "heartbeat":
        return None                              # dropped
    return r.with_values(peer="-") if "peer" in r.values else r

log.configure(sink=log.pipe(log.stderr(), mask), values={"service": "shop", "version": 3})
```

```python
with log.span("request", id=rid):                # step 2
    parse(body)                                  # records in here carry span="request" and id=
with log.span("query") as s:
    s.set(rows=len(rows))                        # known only at the end: in the closing record
# on leaving: one record "request" with duration_ms=; at ERROR with error= if an exception left

@log.traced                                      # a span per call, named after the function, at DEBUG
def parse(body: bytes) -> Tree: ...
```

### 2.3 The decisions of the front

- **Keywords only, and the message apart.** `log.info("loaded", path=path)`; no `%s`, no `{}`
  in the message. The message is what one searches for, and stays the same from call to call.
  Given up: a sentence with the values in it. An f-string still works as a message; its values
  are then text.
- **The logger's name is the calling module's**, taken from the call site (section 4), with no
  `getLogger(__name__)` line. **The main module is named after its file**: `app.py` logs as
  `app`, `pkg/__main__.py` as `pkg`, not as `__main__`: the name is for people and for
  `SNAKEHEAD_LOG=app=debug`, and `__main__` says nothing in a line. Only a program without a
  file (the REPL's input) is `__main__`. `log.logger(name)` is for a name that is not a
  module's. Given up: the name is not always `__name__`; `logging.getLogger(__name__)` keeps
  giving `__main__`, as CPython's does.
- **Four levels have functions**: `debug`, `info`, `warning`, `error`. The numbers are
  `logging`'s (10 to 50), so the wrapper and `log.log(level, ...)` need no table; `CRITICAL` is
  a number without a function, since a program that is about to die writes an error and dies.
  No `TRACE`: `@log.traced` at DEBUG is that. A number between two names prints as `INFO+5`,
  as slog's. Given up: slog's and OpenTelemetry's numbers in our own records; section 6 maps them.
- **`bind` gives a new `Logger`** that cannot be changed, so it is shared between threads without
  a lock. There is no `unbind`.
- **No lazy values.** A lambda as a value was in the outline; it is refused. The conversion of
  a value already happens only when the record is wanted (section 3), and what costs to
  *compute* is put under `if log.enabled(...)`, which reads the same under CPython. Given up:
  one line instead of two, for the rare case.
- **`Span.set(**values)`** (step 2) adds values to the span's own closing record, for what is
  known only when the work is done; a key set twice has the last value. The records inside the
  span do not get them: they were, or will be, written by what the span was opened with. Given
  up: a span that never changes; `Span` has a lock for it.
- **A span writes one record, when it ends**, with its duration: the one wide line per unit of
  work. It writes nothing when it starts. A span whose level is off does not exist: no values,
  no clock, and the records inside do not carry it. Given up: seeing that something began
  before it hangs; write a `log.debug` there.
- **`@log.traced` records no arguments** and has no options. `tracing` records all of them by
  default, which is where secrets and megabytes get into logs. What is wanted is written as
  `with log.span(name, key=value):`. Not on a generator or an `async def` until step 3 (a
  compile error; under CPython a `TypeError` when the function is decorated).
- **The level is INFO** until something says otherwise.
- **Precedence of equal keys**: the call's, then the logger's bound ones, then the spans' from
  the inside out, then those of `configure(values=)`. The first wins and the others are not
  written. A key of a record's own
  (`time`, `level`, `logger`, `msg`, `file`, `line`, `func`, `thread`, `span`, `trace_id`,
  `span_id`, `duration_ms`) is refused: a compile error, since keys are written at the call, and
  a `ValueError` under CPython and in dynamic code. slog writes the duplicate; a line with two
  `level` keys helps nobody.

## 3. Values

`**values: object` takes anything for mypy. What a value *becomes* is decided by its type, by
the compiler from the static type and by the twin from the object's class; the table is written
so that the two agree.

| The value | In a record | Text | JSON |
|---|---|---|---|
| `None`, `bool`, `str` | itself | `None`, `True`, the text (quoted with `repr()` when empty or holding a space, `=`, a quote or a control character) | `null`, `true`, a string |
| `int`, the fixed-width integers | an `int` | digits | a number, all its digits (below) |
| `float`, `f32`, `f64` | a `float` | `repr()` | a number; `"nan"`, `"inf"`, `"-inf"` as strings, which JSON has no numbers for |
| `list[T]`, `tuple`, `tuple[T, ...]` | a `list[Any]` of converted items | `[1, 2]` | an array |
| `dict[str, T]`, a dict display with str keys, a `TypedDict` | a `dict[str, Any]` of converted items | `http.method=GET http.status=200` | an object |
| a `BaseException` | a dict: `type`, `message`, `frames` (a list of `file`, `line`, `func`), `notes` if any, `cause` or `context` (the same shape, at most 8 deep) | `error=OSError: no such file`, and the traceback on the lines below | that object |
| an `Enum` member | the str `Color.RED` (class and name) | | |
| a `datetime`, `date` or `time` of `datetime` | the str `x.isoformat()` | `at=2026-12-24T09:57:16+00:00` | a string |
| a `timedelta` | the float `x.total_seconds()` | `took=1.5` | a number |
| a `Path`, a `UUID`, a `Decimal` | the str `str(x)` | | |
| `bytes`, `bytearray`, any other object | the str `repr(x)` | | |
| `T \| None`, a union, an `Any` | by what it holds when the call runs | | |
| a `set`, a `frozenset`; a dict whose keys are not strs | refused: a compile error in typed code, `TypeError` under CPython and in dynamic code (`log: a set has no order; pass sorted(s)`) | | |

- **A record holds data, not objects**: the conversion copies. So a record can be kept
  (`capture`, `on_error`), handed to another thread or to a host, and shows what the value was
  at the call. Given up: a sink cannot ask an object anything; a class says what it shows in
  its `__repr__`.
- **The conversion runs only for a record that is wanted.** Under CPython too: the twin tests
  the level first. So `__repr__` is not called for a record that is off, in both.
- **A `__repr__` that raises** gives the value `<repr failed: ValueError: ...>`. A log call
  raises nothing of its own except the two errors of this section and of 2.3, which are errors
  of the program's text. What is no `Exception` goes on: a `__repr__` that calls `sys.exit()` ends
  the program, and a function that logs such a value cannot be claimed `@noraise`.
- **No hook like slog's `LogValuer`** and no dataclass as a group. A dataclass with a field
  `password` would then be written field by field past its own `__repr__`. The few types of the
  standard library with a text everyone means (the table's dates, `Path`, `UUID`, `Decimal`) are
  a closed list, not a hook; of them 0.3 has the module `datetime`, and the others come with
  their modules. Given up:
  `user=user` as a JSON object; write `user={"id": user.id, "name": user.name}`.
- **Secrets by key.** A value whose key (at any depth) is in the redact list is written as
  `"***"`. The list starts as `password`, `passwd`, `secret`, `authorization`, `cookie`,
  `api_key`, `access_token`, `refresh_token`, `private_key`, compared without case;
  `configure(redact=[...])` replaces it, an empty list turns it off. `token` alone is not in
  it: a lexer logs tokens. It holds before a record reaches any sink or any function of a
  `pipe` (section 5). Given up: redaction by type or by pattern in the text, which costs
  on every record and still misses.
- **In dynamic code** a value is what it is when the program runs, secrets inside its dicts masked, and
  the `TypeError`s are CPython's. A `Logger` needs its type written (`x: log.Logger = log.bind(...)`):
  a call is made where the program is compiled, and one on a value of no known type is a `TypeError`
  that says so.
- **What the compiler does not take yet**, each a compile error where CPython's side converts it: a
  `TypedDict` (write the dict out), an object known only by a Protocol, an Enum with a `__repr__` of
  its own (pass `x.name`), a value of a type parameter's type, and an object whose class has no
  `__repr__` that prints here. A subclass of `list`, `dict` or `tuple` (a `NamedTuple`, a
  `defaultdict`) is shown by its `repr()`, in both.
- **Size is not limited**, depth is (below). A list of a million ints is written. Given up: a guard
  against the mistake; a limit that cuts silently is worse than the long line.
- **A value that holds itself ends.** The conversion keeps the lists, dicts and exceptions it
  is inside of, by identity; one met again on that path becomes the str `<cycle>` (`xs` that
  holds itself is `["<cycle>"]`; an exception whose `__cause__` or `__context__` leads back to
  it has `"cause": "<cycle>"`). **At most 64 deep**: a list, a tuple, a dict or an exception inside
  of 64 others becomes the str `<more>`, so that no value, however deep, can overflow the stack
  of a program that logs it, and what reads the JSON meets no line its own limit refuses. An exception's chain past 8 deep ends with the str `<more>` in
  the same place. The same object twice side by side is no cycle and is written twice. Both
  sides use the same rule, so the bytes are the same.
- **Ints of any length** are a record's ints, and are written as all their digits, in text and
  as a JSON number (which JSON allows; a reader that holds numbers as doubles loses digits
  past 2\*\*53, and that is the reader's). CPython's limit of 4300 digits on `str(int)` holds
  here too: a larger int is written as the str `<int of N bits>`, in both.
- **A str is written as UTF-8.** In JSON: `"`, `\` and the characters below U+0020 escaped
  (`\n`, `\t`, `\r`, `\b`, `\f`, else `\u00XX`), a lone surrogate as `\udXXX` (it has no
  UTF-8), everything else as itself. In text: section 6.

## 4. What the compiler does

Today `**kwargs` is out of the typed subset (SPEC.md 3.4), a parameter's type is one type, and
only a box (`Any`) holds a value of any type, with a short list of what may be boxed
(types.md, "Any"). A log call fits none of it, and should not: its keys are constants and its
values' types are known where it is written. Three additions, all for standard modules only
(`Stdmods.in_std_module`), as `Iterable[T]` parameters and `@cpp` are today.

**As built**, the three are one form of the checker's (`Log_calls`, `Check.log_call`), over nodes the
HIR has already, so its JSON and the VM's image keep their versions:

```cpp
if (snakehead::log::on<"app", 20>()) {
    auto made = snakehead::log::emit("app", 20, "loaded", "path items", "app.py", 12, "load", path, n);
    if (made.index() != 1)                       // a sink of the program's is to see it
        ::snk::_snakehead_log::_deliver(*std::get_if<0>(&made), "app", 20, "loaded", "app.py", 12, "load");
}
```

A site is one of the logger's name and the level, not one of the call: every `info` of a module tests the
same byte, and there is a byte for each pair. The call's place goes to `emit` as arguments, which cost
nothing where the record is off. The rest of this section to "What follows from these" is the design this came from: there is no `Site` for each call
(the runtime's `Site` is a name and a level), no `site()` and no table of keys.

**C1. The call site as a parameter.** A function of a standard module may end its parameters
with `_site: Site = site()` (`snakehead.site`, a marker). A call that leaves it out passes the
address of a constant the compiler writes for that call: file, line, function, module. It is
C++'s `std::source_location::current()` as a default argument. In C++:

```cpp
static constinit snakehead::log::Site site_3{"app.py", 12, "load", "app", snakehead::log::INFO, keys_3, 2};
```

Such a function is not a value (`f = log.info` is a compile error that says to wrap it in a
lambda, as for a function with `*args` today). `logging` uses the same parameter (section 12).

**C2. Keyword values.** A `@cpp` function of a standard module may take `**values: object`.
At a call, each keyword is checked (2.3's own keys, a key given twice), its name goes into the
site's constant key table, and its value is converted by its static type to a
`snakehead::log::Value` (16 bytes: a tag, and an int64, a double, a bool, a str's pointer, or a
pointer to items) with one overloaded function, `snakehead::log::value(x)`, generated as `repr`
is for a class. The C++ function receives `(const Site&, std::span<const Value>)`. No dict is
made and nothing is boxed. `f(**d)` stays out in typed code.

**C3. The test first.** The compiler writes the level test around the conversion and the call:

```cpp
// L12: log.info("loaded", path=path, items=n)
if (site_3.on) [[unlikely]] {
    const snakehead::log::Value v_[] = {snakehead::log::value(path), snakehead::log::value(n)};
    snakehead::log::emit(site_3, "loaded"_s, v_);
}
```

The arguments are evaluated before the test, in Python's order, as CPython evaluates them
whether or not the record is written. Where the side-effect levels (`Levels`) show that an
argument reads only and cannot raise, it is evaluated inside the `if`. A call on a `Logger`
tests the site, then the logger's own name's level inside `emit`.

What follows from these, with nothing more to build:

- **Effects.** A log call in typed code is `noraise` (a sink's error is caught, section 5;
  the errors of sections 2.3 and 3 are compile errors there), so it is accepted in a
  `@noraise` function. In dynamic code it may raise those two errors, as any call there may.
- **A log call is a call of the program's code.** A sink may be a function of the program, so for
  every analysis `emit` is a call that allocates, runs script code and is a safe point: the
  collector may run there (its values are held in the frame's shadow stack like any call's
  arguments), a field narrowed before the call is checked again after it (SPEC.md 4.3 row 10),
  and it is not accepted under `@noalloc`. Given up: debug lines in `@noalloc` code, and a
  narrowing kept across a log line; read the field into a local. A record that is off does
  none of it, but the analyses are about what may happen.
- **Where no script code may run, no record is written.** The subset has no `__del__`
  (SPEC.md 3.4). A generator's `finally` run when the collector drops it (5.2 A8) is ordinary
  script code at an idle point, and may log. After a fatal error no sink of the program's is
  called (4.4): what `on_error` kept is written by the C++ sinks alone. A host's finalizer,
  root tracer and interrupt poll must not call the host's `emit` (section 11).
- **`with log.span(...)`** without `as` is an object in its function's frame (SPEC.md 5.1): the
  manager is a `@final` class whose `__enter__` and `__exit__` borrow `self`.
- **`@log.traced`** is a `ParamSpec` decorator of another module, which docs/design/decorators.md
  lists first among what is not built; it expands to the `with` above. It needs the
  function's name: C1's site of the `def`.
- **Dynamic code** (`# snakehead: dynamic`) has `**kwargs` already: there the keys are a dict's
  and each value is converted by its box's tag, which is the twin's rule. The site comes from
  the call's line record.

## 5. Where records go

One place decides: the process's configuration, an object that is never changed, replaced as a
whole by `configure`.

- **Levels by name prefix.** `levels={"app.db": DEBUG}` holds for `app.db` and `app.db.pool`;
  the longest prefix wins; `level=` is for the rest. There are no logger objects in a tree, no
  handlers on them and no `propagate`: a name is a str.
- **The environment wins.** `SNAKEHEAD_LOG=info,app.db=debug,json`: a level alone for all, a
  name with a level, and `json` or `text` for the format of `log.stderr()`. **Only a
  stand-alone program reads it** (a generated `main`, `snakehead run`, the twin under CPython):
  once, at the first record or `configure`, and a process made by `fork` keeps what its parent
  read. Under a host nothing reads the environment; the host decides (section 11). On
  WebAssembly and a microcontroller there is none. Its levels are applied over every
  `configure`: the person who runs the program decides last. What the variable says of a name holds
  for every name under it (`app=debug` over a program's `app.db=error`), and a level alone for all,
  so that `SNAKEHEAD_LOG=debug` shows everything. A word that is not understood is one line on stderr at start
  (`snakehead.log: SNAKEHEAD_LOG: unknown level 'inf'`), and the rest is used. Given up: a
  program that forbids being turned to DEBUG.
- **One sink for the process, and a stack per thread.** `configure(sink=...)` sets the first.
  `with log.to(sink):` sends this thread's records to another one for the block, instead of it;
  `capture()` is `to(records.append)` of a new list. A new thread starts with an empty stack.
  Given up: `capture()` does not see other threads' records; a test that wants them writes
  `configure(sink=records.append)`.
- **A sink is a function of a record**: `Sink = Callable[[Record], None]`, with nothing to
  derive from and no `handle()`. `records.append` of a `list[Record]`, a lambda, a bound method
  and a `def` are sinks as they are. The built-in ones are such functions too, so a program's
  own sink can call one (`err = log.stderr()`, then `err(r)` where it wants). What makes them
  is spelled as a function also where the name is a noun (`Text`, `Json`, `File`): none is a
  class one can test for. Given up: a sink with a `close()` or a `flush()`; nothing is buffered.
- **Several sinks**: `log.tee((level, sink), ...)` gives each record to every sink whose level
  it reaches, in the order written. The levels are a second sieve: `configure`'s come first, so
  a `tee` at DEBUG under `level=INFO` sees no DEBUG. A sink that raises does not keep the record
  from the next. No `bubble`: every sink stands for itself.
- **Middleware**: `log.pipe(sink, f, ...)` hands a record through each `f` in turn, then to the
  sink. An `f` gives the record, another one (`r.with_values(...)`, or `dataclasses.replace`),
  or None, which drops it. Three rules keep a mask a mask:
  - an `f` that raises: **the record is not written**, never the unmasked one instead, and one
    line on stderr says so (`snakehead.log: a function of log.pipe() raised ValueError: ...; the
    record is not written, and later errors of such functions are not shown`);
  - the redaction by keys is applied before the first `f`, and again to what comes out of each,
    so a key `password` that an `f` adds is `"***"`;
  - an `f` runs only for a record that is wanted: levels are tested first, and no `Record` is
    made for one that is off.
- **A line has each key once.** A record's own keys (2.3) are refused in a call, where the program is
  compiled, and in `configure(values=)`, a `ValueError` before anything is changed. A function of a
  `pipe` may still build a `Record` whose values have one, and a host may give one: its value is written
  as `msg_`, with as many underscores as no other key has.
- **`configure(values={...})`** puts values on every record of the process (a service's name, a
  version), converted once, in `configure`. The built-in sinks write them without a `Record`.
- **`log.stderr()`** writes text when stderr is a terminal and JSON otherwise, unless
  `SNAKEHEAD_LOG` says which. Colour only on a terminal and not when `NO_COLOR` is set
  (section 6). It writes through one function of the runtime, a whole line to stderr
  (`snakehead::detail::write_whole`), so a record, a `print` to stderr and a traceback keep
  their order: it goes through the runtime's own stream (docs/design/output.md).
- **A record is one write.** `Text` and `Json` build the whole line and call `write()` once;
  `File` and the runtime's stderr make it one `write(2)`. Nothing is kept in a buffer of the
  library's, so there is nothing to flush at the end and nothing lost in a crash. Given up:
  throughput (a system call per record, about a microsecond), which the background writer
  of step 3 gives back to those who ask for it. `Text(sys.stdout)` and `Json(sys.stdout)` are the
  exception: they write where `print` does, through its buffer, so that records and prints keep
  their order; what a program killed by a signal had not flushed is lost, as its prints are.
- **A write that a signal interrupts** is finished; one that fails (a full disk, a closed stderr)
  is lost without a word where it was stderr's own, and the program goes on; as after a `print` that a full
  stream lost, its exit status is then 120.
- **A level is an `int`**, and one past 64 bits is the last one there is: `log.log(10**30, ...)`
  is logged, and shown as `CRITICAL+9223372036854775756`. A sink of the program's gets it as it was.
- **A sink that raises** does not reach the program: the first time, one line on stderr
  (`snakehead.log: a sink raised ValueError: ...; later errors of sinks are not shown`: one line for the process, whichever sink it is), and the
  record is lost. A sink that logs while it handles a record has those records dropped and
  counted in the same way. CPython's `logging` prints a traceback every time (`raiseExceptions`).
- **`on_error(sink, keep=200, level=INFO)`** (step 2) passes records at `level` and above on at
  once and keeps the last `keep` below it; a record at ERROR or above first writes what is
  kept, in order. An uncaught exception and a fatal error write it too, before the report. The
  configured level must let the low records through (`configure(level=log.DEBUG,
  sink=log.on_error(log.stderr()))`): they are then paid for, which is the price of having them.
- **`File(path)`** appends JSON lines (`text=True`: text), each one `write(2)`. `max_bytes` above 0 renames
  `path` to `path.1` (up to `keep`) before the write that would pass it; a line longer than that alone gets
  a file of its own. The renames are not safe for two processes on one path, are by size only, and compress
  nothing: `logrotate` does the rest, with `copytruncate`, as the file is held open.
  - It is opened in the call, whose `OSError` is `open()`'s. The path is taken from the directory of that
    moment. One path is one file of the process, whatever sinks name it: a second `File` of it opens it
    again, which is how a program starts anew after the file was moved, and its `max_bytes` and `keep` hold
    from then on for the first one too.
  - A write or a rename that fails is one line on stderr, the first time; the record is lost where it
    could not be written, and a file that cannot be renamed is written on, past its size.
  - It is never closed by itself: the process holds one open file for each path. So Windows, which removes and
    renames no open file, refuses to remove a directory the program has logged into, under CPython too.
  - On a microcontroller there is none: `OSError`, function not implemented. A WebAssembly program that uses it has
    node's own files, as one that uses `open()` has, and does not start in a browser.
- **The uncaught exception's report stays CPython's traceback** on stderr (SPEC.md 4.8), also
  when the records are JSON. A program that wants it as a record catches it in `main`.

## 6. The lines

Text, for a person:

```
09:57:16.123 INFO    app: loaded path=/tmp/a.txt items=3
09:57:16.130 WARNING app.db[request>query]: slow answer ms=412.5 peer=10.0.0.7 id=17
09:57:16.131 ERROR   app: load failed path='my file.txt' error=FileNotFoundError: [Errno 2] ...
  Traceback (most recent call last):
    File "app.py", line 31, in main
```

Local time to the millisecond without the date, the level padded to seven, the logger, the
spans in brackets, the message, then `key=value` in the precedence order of 2.3. Below them, for each
exception that is a value: its frames, a line `note: ...` for each note, and its cause as `caused by
KeyError: 'k'` (or what it was raised while handling, `while handling KeyError: 'k'`) with its own
frames. The exception a person looks for is so on the first line, where CPython's traceback puts it last.

**Colours** (`log.stderr()` on a terminal, `Text(..., color=True)`): the level's name, DEBUG grey
(`90`), INFO green (`32`), WARNING yellow (`33`), ERROR and above bold red (`1;31`), a level
between two names as the one below it; the time, the logger with its spans, and each key with its
`=` dim (`2`); an exception's type red (`31`), its traceback's lines dim. The message and the
values have the terminal's own colour. Only the 16 basic colours, which every theme maps to
something readable, and no setting. On Windows the console's VT mode is turned on
(`ENABLE_VIRTUAL_TERMINAL_PROCESSING`); where that fails there is no colour.

**A record is one line of text, whatever its strs hold.** A message built from input
(`log.info(f"hello {name}")`) must not start a second line that looks like a record, nor send
escape sequences to a terminal. So in the message, a logger's and a span's name, an exception's
message and a traceback's file and function names, every character for which `str.isprintable()`
is false, but the space, is written as `repr()` writes it inside a str (`\n`, `\x1b`, `\x7f`,
`\u2028`, a lone surrogate `\udc80`); a str value is quoted by `repr()` already (section 3),
which does the same. A backslash is left as it is in the unquoted parts, so `\n` typed as two
characters and an escaped newline read alike there: text is for reading, and JSON is exact.
The only newlines of a text record are its own: the one at its end and those before the
traceback's lines, each of which starts with two spaces. Keys are Python identifiers. The
twin uses `str.isprintable()` and `repr()` themselves; the runtime has both from its Unicode
tables of CPython 3.14.

JSON, one object a line, keys in this order: `time` (UTC, RFC 3339, microseconds, `Z`), `level`,
`logger`, `msg`, the values, then `span`, `trace_id`, `span_id` (inside a span), `thread` (not
on the main thread), `file`, `line`, `func`. Our own short keys, slog's where it has one;
OpenTelemetry's names are for its exporter:

| Ours | OpenTelemetry's |
|---|---|
| `time` | Timestamp (nanoseconds; the record has them) |
| `level` | SeverityText, and SeverityNumber: 10 → 5, 20 → 9, 30 → 13, 40 → 17, 50 → 21, between two by a quarter of the distance |
| `msg` | Body |
| `logger` | InstrumentationScope's name |
| values | Attributes; an exception under `error` as `exception.type`, `exception.message`, `exception.stacktrace` |
| `trace_id`, `span_id` | TraceId, SpanId (hex, as OTLP/JSON spells them) |
| `file`, `line`, `func` | `code.file.path`, `code.line.number`, `code.function.name` |
| `thread` | `thread.id` |
| a span's closing record | a Span of the trace signal, with its start and `duration_ms` |

- **The clock** is the system's wall clock in UTC nanoseconds for `time`, and the monotonic
  clock for a span's duration. It cannot be replaced; a test of text passes `time=False`.
  Given up: a pluggable clock and time zone options (text shows local time, JSON UTC).
- **Ids** (step 2): a span's `span_id` is 8 random bytes, a root span's `trace_id` 16, from a
  generator per thread seeded by the system. They are in JSON and in `Record`, not in text.

## 7. Python and C++

| Part | Where |
|---|---|
| The site, the level table and each site's byte, `SNAKEHEAD_LOG`, `Value` and its conversions, the redaction, the text and JSON writers, stderr, `File`, the ring of `on_error`, ids | C++: `runtime/include/snakehead/log.hpp`, `runtime/src/log.cpp` |
| What a program sees, and whatever calls the program's functions: `Logger`, `Record`, `Capture`, `configure`, `to`, `capture`, `tee`, `pipe`, the per-thread stacks of `to`, a sink that raises, `span`, `traced`, `adopt_logging` | Snakehead: `stdlib/_snakehead_log.py`, typed; `from snakehead import log` is read as an import of it, as `heap_info`'s is |
| `logging` | Snakehead: `stdlib/logging/`, the dynamic tier, as today |
| The twin | Python: `cpython-compat/snakehead/log.py` |

- **The built-in sinks do not see a `Record`.** `configure()` and `to()` recognise what
  `stderr()`, `Text` and `Json` of `sys.stderr` or `sys.stdout`, `File`, and a `tee` of such made,
  and hand C++ a plan of it; a record then goes from the call's values into a buffer on the
  stack. A `Record`, with its dict, is made only where a function of the program is to see it: a
  sink or a middleware of its own, or a stream that is an object of its own. In a `tee` that is
  decided record by record: one that only built-in sinks want makes none.
- **`emit` calls no code of the program's.** It writes the record, or gives the converted values
  back as a dict, and the call goes on to a function of the module in Snakehead, which makes
  the `Record` and calls the sink. So the collector, the analyses, the VM and an exception see
  an ordinary call, and the runtime needs no way of its own back into the program.

## 8. The twin under CPython

`cpython-compat/snakehead/log.py`, on the standard library alone (`sys`, `os`, `time`, `json`
only for strings' escapes, `threading`, `traceback`). The same program, the same bytes, but for
what SPEC.md 8.1 lists already (paths and library frames in a traceback, item 4) and what no
two runs share (times, thread and span ids).

- The site is `sys._getframe(1)`: its `f_globals["__name__"]`, `co_filename` as the build
  names files (relative to the program's directory), `f_lineno`, `co_qualname`. For
  `__main__` the name is `__spec__.name` less a final `.__main__` where the program was started
  with `-m`, else the file's name without `.py`, else `__main__` (2.3).
- A value is converted by `type(x)` in the table's order: an Enum before `int` (an `IntEnum`
  is an int for CPython), `bool` before `int`, an exception before the rest.
- JSON is written by the twin's own code, not `json.dumps`: key order, floats as `repr()`, the
  three float strings and ints of any length are then the same by construction.
- A sink is called as what it is; the twin's own are closures. `SupportsWrite` is any object
  with a `write(str)`.
- The per-thread stacks are `threading.local`. Not `contextvars`: a free-threaded CPython 3.14
  lets a new thread inherit its starter's context by default (`thread_inherit_context`, from
  memory), and a new thread is to inherit nothing here.
- `tests/cases/log_*.py` run under both as the corpus does; the programs use `capture()`, or
  `Text(out, time=False)` and a `Json` whose `time` they cut (`out` an object with `write`).

## 9. Cost

**Measured** (`bench/log/cost.py`, instructions a call in a loop, x86-64, the release build; the CI's
"speed" job compares them with stored figures):

| | Goal | Step 1 |
|---|---|---|
| Off, module function | 2 | 4 |
| Off for every name, on a `Logger` | 2 | 5 |
| On a `Logger`, the byte on and the name's level off | 4 | 90: a call that looks the name up, and counts its thread as a reader (13) |
| On, three scalars, JSON to stderr | 400 | 3,050 |
| Three scalars more | 120 | 1,230 |
| On, three scalars, to a function of the program's | 1,500 | 3,510, and the collection of its objects |
| `bind` of two values | 150 | 1,290, and the collection of its objects |

What is off meets its goal but for two or three instructions. What is on does not, and the goals were wrong for
it. Where a record's go, three scalars as JSON (callgrind; about a microsecond, as the write itself):

| Part | Instructions |
|---|---|
| The shortest digits of the one float (`repr(x)`'s) | 500 |
| The texts of the line, each looked at for what JSON escapes, and quoted | 550 |
| The rest of the line: its fixed parts, the time, the level, two ints | 640 |
| The values: converted, their keys looked at for `redact`, a key twice | 720 |
| The route, the time read, the thread's number | 240 |
| The write: the stream's lock and `fwrite` | 350 |

The numbers and the texts are written straight into the line's buffer, a piece of the stack. A key is known when
the program is compiled, so its quoted text and whether it is the first of its name could be made then; that and
a `Logger` that keeps its name's level are what is left to gain. `bind` is its objects: two keys, two boxes, a
dict with its table and the `Logger`, nearly all of its 1,290. To gain there it would keep
the converted values without a dict until one is asked for.

The goals, as they were set before the code:

| | Goal |
|---|---|
| A record that is off, module function | 2 instructions: a byte loaded and compared, a branch not taken. No call, no store |
| A record that is off for every name, on a `Logger` | the same 2 instructions |
| A record on a `Logger` whose site's byte is on and whose name's level is off | 2 more: 1 load and 2 compares in all after the byte, inline; no call, no conversion (below) |
| A record that is on, three scalar values, to `stderr()` or `File` as JSON | at most 400 instructions before the `write`, no allocation, one lock (the stream's) |
| Each further scalar value | at most 40 |
| The same to a sink of the program's | at most 1,500, and the `Record`, its dict and its strs |
| `bind` of two values | at most 150, one object |
| A span that is off | 2 instructions on entry, 2 on exit |
| A span that is on | two clock reads, one record |

The two items that follow are the design from before the code: a site is now a name and a level (section 4), and a
`Logger` looks its name up at each record that its byte lets through.

- **The byte.** Each site has `on`, one byte: 0 off, 1 on, 2 not yet known. The first run of a
  site finds 2, registers the site in a list and sets the byte from the configuration; a
  `configure` sets every registered site's byte again. This is `tracing`'s interest cache.
  `log.to()` does not touch it: levels are the process's.
- **What the byte means depends on the site.** A module function's site knows its name: the
  byte is on exactly when the site's level reaches that name's level. A method's site
  (`net.info(...)`) does not know which `Logger` it will be called on, so its byte is on when
  the site's level reaches **the lowest level any name has** in the configuration (`level=`,
  every entry of `levels=`, the environment's): with `levels={"app.db": DEBUG}` every method
  site at DEBUG is on, and no record of `app.db` is lost. `emit` then decides for the logger's
  own name: a `Logger` keeps its name's level beside the configuration it was looked up in,
  so that is a load and two compares, and it comes before any value is converted: on a
  method's site the generated test is `if (site.on && logger->wants(site))`, with C3's
  conversion and `emit` inside it. `log.log(level, ...)` and `enabled(level)` with a level that
  is not a constant have no byte and take the same path. `logger(name)` with a name known
  only when the program runs is why this cannot be static.
- Arguments are still evaluated for a record that is off unless C3 moves them. The figure is
  the cost of the log call itself.

## 10. The register VM

- **As built: natives, no instruction.** `log.on`, `log.emit` and the others are natives as `len` of a dict
  is, so the image's version stays. `log.emit` takes each value with its type's index, as `print` does, and
  converts it to the same `Value`; everything after that is the C++ path's code. A record that is off is a
  native's call and a look at the levels, not one instruction: a table of sites and an instruction for it are
  there to be added when a program's debug lines are measured to cost it.
- On a microcontroller: the text writer to the board's output, no JSON unless the build asks,
  no environment, no colour, no `File`. Levels are set by `configure` or by the REPL.
- Threads are not in the VM (SPEC.md 5.3), so the stacks are single.

## 11. A host

A program that embeds Snakehead wants the records in its own log, not on stderr.

```cpp
namespace snakehead::log {
struct HostRecord {            // views, valid during the call only
    std::int64_t time_ns; int level; std::string_view logger, msg, file, func, span;
    int line; std::uint64_t thread; std::span<const std::string_view> keys; std::span<const Value> values;
};
using HostSink = void (*)(const HostRecord&, void* data);
void set_host_sink(HostSink sink, void* data);       // takes the place of stderr()
void set_level(std::string_view prefix, int level);  // "" for all; as configure's
void apply(std::string_view spec);                   // SNAKEHEAD_LOG's syntax; wins over configure, as the variable does
std::size_t to_json(const HostRecord&, char* out, std::size_t size);
std::size_t to_text(const HostRecord&, char* out, std::size_t size);
void emit(int level, std::string_view logger, std::string_view msg,
          std::span<const std::string_view> keys, std::span<const Value> values);
}
```

`host.h` has the same in C (`snakehead_log_set_sink`, ...; a record's values there through its line, as JSON or
text). In the VM the host's own records reach the built-in sinks alone.

- **The environment is the host's.** Under a host `SNAKEHEAD_LOG` is not read (section 5). A
  host that wants it calls `apply(std::getenv("SNAKEHEAD_LOG"))`, or gives `apply` a text from
  its own settings; one that does not call it has turned it off. Under CPython a host's twin
  removes the variable before the program's first record, or leaves it.
- **The sink** is called on the thread that logs, with no lock of the library's held, inside
  the script's call: it must not run script code, enter the runtime again or collect, and it
  may allocate memory of its own. The thread still counts as running script code, so a sink
  that waits (a socket, a full pipe) holds up the other threads' collections: it should copy
  the record to a queue of the host's and return. It replaces the process's sink only: a
  program's own `configure(sink=)` still wins, since a program that names a sink means it.
- **`emit` from the host** may reach a sink of the program's, so it is a call into script code:
  inside a host entry only, on the thread that runs script code (SPEC.md 9.3 rule 1), and never
  from a finalizer, a root tracer, the interrupt poll or a signal handler. A debug build stops
  there with the fatal error "a host broke its contract".
- `emit` lets a host write its own records through the same sinks, so that one file holds both.
- Under CPython the host's twin is a function of a record, given to `configure`.
- `print`'s `LineSink` stays what it is: text printed is not a record.

## 12. `logging`

**What "over `snakehead.log`" can mean is limited by one fact: under CPython a program that
imports `logging` gets CPython's.** There is no twin to shape. So compiled `logging` must
write what CPython's writes, byte for byte: `WARNING:root:message` after `basicConfig`, the
bare message through `lastResort`, the tree, `propagate`, handlers and formats as they are.
Making its default output the structured line would be exactly the silent difference the rule
forbids. Decided:

1. **`logging` keeps CPython's behaviour and is built on the parts of `snakehead.log`.** The
   port (`stdlib/logging/`, the dynamic tier) stays the wrapper (filters, `LoggerAdapter`, `extra=` and
   threads are in the history alone: commit 11020a95d, which ac86d67f3 took back until this
   is built), and its tests, `tests/cases/std_logging.py` and
   `tests/expect/stdlib/logging_lineno.py`, are its specification, the second one turned round:
   - the call site (C1) gives a `LogRecord` its `pathname`, `filename`, `module`, `lineno` and
     `funcName`, so `%(lineno)d` and the others are supported, where today they are a
     `ValueError`;
   - `thread`, `threadName` (the main thread's and `Thread-N (target)` as `threading` names
     them), `created`, `relativeCreated`, `process` and `taskName` (None) come from what
     `snakehead.log` keeps per record;
   - a `StreamHandler` without a stream writes through the same stderr path, one write a record;
   - the wrapper's own levels, tree, filters and formatters stay Python in the wrapper, and
     cost what they cost in CPython's design. The two-instruction test is not theirs.
2. **One output is one call: `log.adopt_logging()`.** It puts a handler on `logging`'s root
   logger, sets the root's level to `level`, and from then on every `LogRecord` that reaches
   the root becomes a record of `snakehead.log`: `name` as the logger, `levelno` as the level,
   `getMessage()` as the message, the fields of `extra=` as values, `exc_info` as `error=`, the
   record's own file, line and function. Levels by prefix and the environment then apply to
   it as to any record. Under CPython the twin does the same with a real `logging.Handler`, so
   the program has one output in both. Given up: the owner's outline had this happen by
   itself; it takes one line, because CPython cannot be made to do it without one.

**0.4's, with `adopt_logging()`.** The port of `logging` in 0.3 keeps neither the file, the line nor the function of
a call, and refuses `extra=`, all of which CPython's side has: an adopted record would differ from CPython's without a
word. What it needs: the compiler hands each call of `logging` its place (C1), those on an `Any` in dynamic code
too, which gives `%(lineno)d` and the others by the same work; and the port with filters and `extra=`. Nothing of
`snakehead.log` changes for it.

The mapping, and where it stops (for 0.4; what `logging` has now is in [stdlib.md](../stdlib.md)):

| `logging` | Compiled |
|---|---|
| `getLogger`, the tree, `propagate`, `setLevel`, `disable`, `addLevelName` | as CPython's, in the wrapper |
| `%` formats, `Formatter`, `Filter`, `LoggerAdapter`, `extra=`, `basicConfig(stream=, format=, datefmt=, level=, handlers=, force=)` | as CPython's |
| `StreamHandler`, `NullHandler`; `FileHandler` once `File` is | as CPython's |
| `exc_info=`, `logging.exception` | as CPython's, with the traceback text of SPEC.md 8.1 item 4 |
| `%(lineno)d`, `%(funcName)s`, `%(pathname)s`, `%(filename)s`, `%(module)s`, `%(thread)d`, `%(threadName)s`, `%(process)d`, `%(created)f`, `%(relativeCreated)d` | supported through C1 |
| `stacklevel=` above 1, `stack_info=True` | `NotImplementedError`: a site is the call's own, and nothing walks the stack |
| `Formatter(style="{")` and `"$"` | `ValueError` when the formatter is made, as today |
| `%(processName)s`; `logging.config`, `logging.handlers`; `setLoggerClass`, `setLogRecordFactory`; `captureWarnings`; `raiseExceptions` | an error that names it: a `ValueError` for the format, an import error for the modules, `NotImplementedError` for the functions |
| a call through a value (`f = logger.info; f("x")`) in typed code | a compile error (C1); in dynamic code the site is the line of the call |
| the "--- Logging error ---" report | CPython's first lines, without the traceback of the logging call (documented in docs/stdlib.md already) |

## 13. Threads

- **The configuration** is one object that is never written after it is published; `configure`
  builds another and stores its address atomically. A record reads the address once and uses
  that configuration to its end. A record counts its
  thread as a reader while it is made, and a change frees the replaced ones when it finds no reader.
- **A site's byte** is an atomic read with relaxed order. The list of registered sites and the
  writes of every byte at a `configure` are under one `snakehead::os::mutex`; a thread that
  reads a stale byte writes or skips one record by the old levels, which is what a record made
  a moment earlier would have done.
- **Per thread** (SPEC.md 5.3 T4, in the thread's record): the stack of `to()`, the stack of
  spans, the id generator, and the flag "in a sink". A new thread has them empty. To carry a
  span across, the program passes it: `parent = log.current_span()` before, `with
  log.span("work", parent=parent):` in the thread; the new span has the parent's `trace_id` and
  path, and its values.
- **A `Logger`** is not changed after it is made; its values are converted already. A `Span`
  changes by `set` alone, under a lock of its own. Both are shared as any object of the shared
  heap is.
- **Sinks.** stderr has the stream's lock; `File` has an `os::mutex` of its own around the
  rotation test and the write; `on_error`'s ring has one. No lock is held across two of them.
  A sink of the program's is called with none held and from any thread. `records.append` is
  atomic (SPEC.md 5.3 T7), so `Capture` needs no lock; a sink of several steps takes a
  `threading.Lock`. Records of one thread keep their order;
  between threads the order is that of the writes.
- **Jobs** (private heaps): a job has the process's configuration and the C++ sinks. A sink
  of the program's is an object of another heap: a job's records go to the C++ sinks only, and
  where the configured sink is the program's, to `stderr()` with one line saying so at the
  job's first record.
- **Waiting.** A thread that waits for a sink's lock or in its write counts as blocked for the
  collector, as `print` does.

## 14. Left out, and why

| Left out | Why |
|---|---|
| Lazy values (a lambda) | 2.3: the conversion is late already; `if log.enabled(...)` says the rest plainly |
| Messages with placeholders | 2.3: the message and the values are apart; that is the library |
| Logger trees, handlers on loggers, `propagate`, filters | 5: levels by prefix and one sink, or a `tee`, say the same. `logging` has them for programs that are written to them |
| A filter by a span's values (`request{id=17}=debug`) | It would make whether a site is on a question for every record, where it is one byte today; a function in a `pipe` can look at `r.values` |
| Sampling and rate limits | A sink of twenty lines for the program that needs one; no default would be right, and a default that drops records is a silent one |
| Custom formats, colours of one's own, colour markup | Each is a second way to shape a line. A program that wants its own line writes a sink, which is one function |
| A `LogValuer` per type, dataclasses as groups, redaction by type | 3: a record holds data, and an object shows itself through `__repr__` only; the standard library's few are a closed list |
| Arguments recorded by `@log.traced`, a span's "started" record | 2.3 |
| `TRACE`, `critical()`, `exception()` | 2.3; `error("...", error=e)` is `exception` with the exception named |
| A pluggable clock, time zones, date formats | 6 |
| Buffers and a flush | 5: a record is one write. The background writer (step 3) is where a buffer and its policy belong |
| Rotation by time, compression, retention by age | 5: the system's tools do them, and a second process is where they go wrong |
| The uncaught exception as a JSON record | 5: SPEC.md 4.8 fixes the report |
| Log calls under `@noalloc` | 4 |
| `adopt_logging` by default | 12 |
| OpenTelemetry's key names in our lines | 6: the exporter maps them; `time`, `level`, `msg` are what a person greps |

## 15. Steps

Each is useful alone and is tested against CPython on the same source.

**Step 1 (0.3).** Values, `bind`, sinks, `File`, the environment, `capture`.

- The compiler: C1, C2, C3; the reserved and repeated keys; the set and dict-key errors.
  `tests/rejects/log_*.py` for each compile error, `tests/golden` for a call's C++.
- The runtime: `log.hpp`, `log.cpp`; `stderr()` with one write of a whole line, through one
  function.
- `stdlib/_snakehead_log.py` and the twin: the functions, `Logger`, `Record`, `Sink`, `Text`,
  `Json`, `tee`, `pipe`, `Capture`, `configure`, `to`, `capture`, `enabled`.
- `tests/cases/log_values.py` (every row of section 3, text and JSON; a list and an exception
  that hold themselves; ints of 30 and of 5,000 digits; a lone surrogate), `log_inject.py`
  (newlines, escape sequences and U+2028 in a message, a logger's name and a value: one line
  each), `tests/modules/log_names` (the main module's name), `log_bind.py`
  (with a `Logger` of a name whose level is lower than the module's),
  `log_levels.py` (prefixes, `configure`), `log_sinks.py` (a list's `append`, a lambda, a bound
  method, a def; a built-in sink called by the program's; `tee`; a sink that raises, one that
  logs), `log_pipe.py` (a record changed, dropped, one whose function raises, a secret added),
  `log_colors.py`, `threads_log.py` (lines whole, a new thread's empty stack);
  `tests/log_env_test.py` runs a built program and CPython under several `SNAKEHEAD_LOG`
  values, with and without a terminal; `tests/cpython-compat` unit tests for the twin;
  `tests/hosts/log` for section 11; the VM runs the same cases.
- (0.4) `logging` on the site, and `adopt_logging`: `logging_lineno.py` becomes a case that prints the line, and
  `std_logging.py` grows the fields of section 12; `log_adopt.py` uses both libraries and
  compares one JSON output.
- `File` with rotation: `tests/cases/log_file.py`, `threads_log_file.py`, and a full disk in `tests/log_env_test.py`.
  `logging.FileHandler` on it waits for `logging`.
- `bench/log/`: section 9's figures, stored.

**Step 2 (0.4).** `logging` (section 12), spans, `traced`, `on_error`. A `Record` has
the fields of a span already, empty, so no line changes its form.

- `span`, `Span.set`, `current_span`, `parent=`, ids; `@log.traced` (waits on decorators of another
  module); `on_error` with the uncaught exception's and the fatal error's flush.
- `tests/cases/log_span.py` (nesting, precedence, an exception leaving, a span that is off),
  `threads_log_span.py` (the explicit parent), `log_on_error.py`, `tests/expect/log_on_error.py`
  (what is kept comes before the traceback).

**Step 3 (after it), with the I/O runtime.**

- Spans per task: the span stack moves with the task, and the twin changes to `contextvars`
  with a context a new thread does not inherit; `@log.traced` on `async def`.
- `log.background(sink, queue=8192)`: a writer thread. When the queue is full, records below
  ERROR are dropped and counted, and the next record written is followed by `records dropped
  count=N`; a record at ERROR or above waits. Flushed at exit and in a fatal error's path.
- An OTLP/HTTP JSON exporter by section 6's table, the spans as the trace signal, and a span
  made from a `traceparent` header.

## 16. Questions

None is open. `logging` keeps CPython's bytes and joins by `log.adopt_logging()` (section 12);
sinks are functions, with `tee`, `pipe` and `configure(values=)` beside them (section 5); the
colours are fixed (section 6).

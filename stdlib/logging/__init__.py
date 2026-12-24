# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""Logging package for Python.

Snakehead: the loggers, levels, filters, adapters, handlers that write to a stream and %-style
formatters, to stderr by default. A record has name, levelno, levelname, msg, args, created,
msecs, exc_text, message and what extra= gives it; a format that asks for the caller's line or
the thread (%(lineno)d, %(funcName)s, %(threadName)s and the others) is a ValueError when the
formatter is made: nothing knows them. stack_info= and stacklevel= are a NotImplementedError.
No file handlers, no logging.config or logging.handlers. A logger may be used by several
threads; no lock is held while a record is written, so a stream of the program's own gets one
write() a record. A message is formatted from what an Any holds: give a
typed list or dict of other than Anys through str().

Written to the behaviour of CPython 3.14's Lib/logging/__init__.py, with its docstrings.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: a part of the module, written for the Snakehead subset.
"""

import datetime
import sys
import traceback
from typing import Any

__all__ = ["CRITICAL", "DEBUG", "ERROR", "FATAL", "Filter", "Formatter", "Handler", "INFO", "LogRecord", "Logger",
           "LoggerAdapter",
           "NOTSET", "NullHandler", "StreamHandler", "WARN", "WARNING", "addLevelName", "basicConfig",
           "critical", "debug", "disable", "error", "exception", "getLevelName", "getLogger", "info", "log",
           "warn", "warning"]

CRITICAL: int = 50
FATAL: int = 50
ERROR: int = 40
WARNING: int = 30
WARN: int = 30
INFO: int = 20
DEBUG: int = 10
NOTSET: int = 0

BASIC_FORMAT = "%(levelname)s:%(name)s:%(message)s"

_names = {CRITICAL: "CRITICAL", ERROR: "ERROR", WARNING: "WARNING", INFO: "INFO", DEBUG: "DEBUG",
          NOTSET: "NOTSET"}
_levels = {"CRITICAL": 50, "FATAL": 50, "ERROR": 40, "WARN": 30, "WARNING": 30, "INFO": 20, "DEBUG": 10,
           "NOTSET": 0}


def getLevelName(level: Any) -> Any:
    """Return the textual representation of logging level 'level' (or the level of a name)."""
    if level in _names:
        return _names[level]
    if level in _levels:
        return _levels[level]
    return "Level %s" % level


def addLevelName(level: int, levelName: str) -> None:
    """Associate 'levelName' with 'level'."""
    _names[level] = levelName
    _levels[levelName] = level


def _checkLevel(level: Any) -> int:
    if isinstance(level, int):
        return level
    if isinstance(level, str):
        if level not in _levels:
            raise ValueError("Unknown level: %r" % level)
        return _levels[level]
    raise TypeError("Level not an integer or a valid string: %r" % (level,))


class LogRecord:
    """A LogRecord instance represents an event being logged."""

    def __init__(self, name: str, level: int, msg: Any, args: Any, exc_text: str) -> None:
        self.name = name
        self.levelno = level
        self.levelname = getLevelName(level)
        self.msg = msg
        # one dict alone is the mapping a %(key)s reads
        if len(args) == 1 and isinstance(args[0], dict) and args[0]:
            args = args[0]
        self.args = args
        now = datetime.datetime.now()
        self.created = now
        self.msecs = now.microsecond // 1000
        self.exc_text = exc_text
        self.message = ""

    def getMessage(self) -> str:
        """Return the message for this LogRecord, the arguments merged in."""
        msg = str(self.msg)
        if self.args:
            msg = msg % self.args
        return msg


_fields = ("name", "levelname", "levelno", "msg", "message", "asctime", "msecs")
# what a record of CPython's has and one of this module has not: the caller, the thread, the process
_unknown = ("pathname", "filename", "module", "lineno", "funcName", "created", "relativeCreated", "thread",
            "threadName", "process", "processName", "taskName", "exc_info", "stack_info")


class Formatter:
    """Formats a LogRecord with a %-style format."""

    def __init__(self, fmt: str | None = None, datefmt: str | None = None, style: str = "%") -> None:
        if style != "%":
            raise ValueError("logging: only the % style is supported")
        self._fmt = "%(message)s" if fmt is None else fmt
        self.datefmt = datefmt
        # every %(name) must be a field a record of this module has
        rest = self._fmt.replace("%%", "")
        parts = rest.split("%(")
        self._extra: list[str] = []
        for part in parts[1:]:
            field = part.split(")")[0]
            if field in _unknown:
                raise ValueError("logging: %(" + field + ") is not supported")
            if field not in _fields:
                self._extra.append(field)  # a record's, by extra=

    def formatTime(self, record: Any, datefmt: str | None = None) -> str:
        if datefmt is not None and datefmt:
            return record.created.strftime(datefmt)
        return "%s,%03d" % (record.created.strftime("%Y-%m-%d %H:%M:%S"), record.msecs)

    def usesTime(self) -> bool:
        return "%(asctime)" in self._fmt

    def format(self, record: Any) -> str:
        """Format the specified record as text."""
        record.message = record.getMessage()
        values: dict[str, Any] = {"name": record.name, "levelname": record.levelname, "levelno": record.levelno,
                                  "msg": record.msg, "message": record.message, "msecs": record.msecs}
        for field in self._extra:
            if not hasattr(record, field):
                raise ValueError("Formatting field not found in record: '" + field + "'")
            values[field] = getattr(record, field)
        if self.usesTime():
            values["asctime"] = self.formatTime(record, self.datefmt)
        s = self._fmt % values
        if record.exc_text:
            if s[-1:] != "\n":
                s = s + "\n"
            s = s + record.exc_text
        return s


_defaultFormatter = Formatter()


class Filter:
    """A filter that lets through the records of a logger and of its descendants."""

    def __init__(self, name: str = "") -> None:
        self.name = name
        self.nlen = len(name)

    def filter(self, record: Any) -> Any:
        if self.nlen == 0:
            return True
        elif self.name == record.name:
            return True
        elif record.name.find(self.name, 0, self.nlen) != 0:
            return False
        return record.name[self.nlen] == "."


class Filterer:
    """What Logger and Handler share: their filters."""

    def __init__(self) -> None:
        self.filters: list[Any] = []

    def addFilter(self, filter: Any) -> None:
        """Add the specified filter: an object with filter(record), or a function."""
        if filter not in self.filters:
            self.filters.append(filter)

    def removeFilter(self, filter: Any) -> None:
        if filter in self.filters:
            self.filters.remove(filter)

    def filter(self, record: Any) -> Any:
        """the record to go on with, or False where a filter refuses it"""
        for f in self.filters:
            result = f.filter(record) if hasattr(f, "filter") else f(record)
            if not result:
                return False
            if isinstance(result, LogRecord):
                record = result
        return record


class Handler(Filterer):
    """Handler instances dispatch logging events to specific destinations."""

    def __init__(self, level: Any = NOTSET) -> None:
        super().__init__()
        self.level = _checkLevel(level)
        self.formatter: Any = None

    def setLevel(self, level: Any) -> None:
        self.level = _checkLevel(level)

    def setFormatter(self, fmt: Any) -> None:
        self.formatter = fmt

    def format(self, record: Any) -> str:
        fmt = self.formatter if self.formatter is not None else _defaultFormatter
        return fmt.format(record)

    def emit(self, record: Any) -> None:
        raise NotImplementedError("emit must be implemented by Handler subclasses")

    def handle(self, record: Any) -> None:
        found = self.filter(record)
        if found:
            self.emit(found)

    def handleError(self, record: Any, error: Exception) -> None:
        # CPython prints this with the traceback; the program goes on
        print("--- Logging error ---", file=sys.stderr)
        print("%s: %s" % (type(error).__name__, error), file=sys.stderr)
        print("Message: %r\nArguments: %s" % (record.msg, record.args), file=sys.stderr)


class StreamHandler(Handler):
    """A handler which writes to a stream: stderr, or an object with write()."""

    def __init__(self, stream: Any = None) -> None:
        super().__init__()
        self.stream = stream

    def emit(self, record: Any) -> None:
        try:
            msg = self.format(record)
            if self.stream is None:
                print(msg + "\n", end="", file=sys.stderr)  # one write, so lines do not mix
            else:
                self.stream.write(msg + "\n")
        except Exception as e:
            self.handleError(record, e)


class NullHandler(Handler):
    """This handler does nothing."""

    def handle(self, record: Any) -> None:
        pass

    def emit(self, record: Any) -> None:
        pass


_disable = [0]


class Logger(Filterer):
    """A logger. Make one with getLogger()."""

    def __init__(self, name: str, level: Any = NOTSET) -> None:
        super().__init__()
        self.name = name
        self.level = _checkLevel(level)
        # (how many loggers there were, the parent found then), put in one store for other threads
        self._found: Any = (-1, None)
        self.propagate = True
        self.handlers: list[Any] = []
        self.disabled = False

    def setLevel(self, level: Any) -> None:
        self.level = _checkLevel(level)

    @property
    def parent(self) -> Any:
        """The nearest ancestor there is; found again when a logger has been made since."""
        if self.name == "root":
            return None
        count = len(_loggers)
        found = self._found
        if found[0] != count:
            above: Any = root
            i = self.name.rfind(".")
            while i > 0:
                prefix = self.name[:i]
                if prefix in _loggers:
                    above = _loggers[prefix]
                    break
                i = self.name.rfind(".", 0, i)
            self._found = (count, above)
            return above
        return found[1]

    def getEffectiveLevel(self) -> int:
        logger: Any = self
        while logger is not None:
            if logger.level:
                return logger.level
            logger = logger.parent
        return NOTSET

    def isEnabledFor(self, level: int) -> bool:
        if self.disabled or _disable[0] >= level:
            return False
        return level >= self.getEffectiveLevel()

    def addHandler(self, hdlr: Any) -> None:
        if hdlr not in self.handlers:
            self.handlers.append(hdlr)

    def removeHandler(self, hdlr: Any) -> None:
        if hdlr in self.handlers:
            self.handlers.remove(hdlr)

    def hasHandlers(self) -> bool:
        c: Any = self
        while c is not None:
            if c.handlers:
                return True
            if not c.propagate:
                break
            c = c.parent
        return False

    def getChild(self, suffix: str) -> Any:
        if self is not root:
            suffix = self.name + "." + suffix
        return getLogger(suffix)

    def _log(self, level: int, msg: Any, args: Any, kwargs: Any) -> None:
        exc_text = ""
        extra: Any = None
        for key in kwargs:
            if key == "exc_info":
                if kwargs[key]:
                    exc_text = traceback.format_exc().rstrip("\n")
                    if exc_text == "NoneType: None":
                        exc_text = ""
            elif key == "extra":
                extra = kwargs[key]
            elif key in ("stack_info", "stacklevel"):
                raise NotImplementedError("logging: " + key + "= is not supported")
            else:
                raise TypeError("Logger._log() got an unexpected keyword argument '" + key + "'")
        record = LogRecord(self.name, level, msg, args, exc_text)
        if extra is not None:
            for key in extra:
                if key in ("message", "asctime") or key in _unknown or hasattr(record, key):
                    raise KeyError("Attempt to overwrite %r in LogRecord" % key)
                setattr(record, key, extra[key])
        self.handle(record)

    def handle(self, record: Any) -> None:
        if self.disabled:
            return
        record = self.filter(record)
        if not record:
            return
        c: Any = self
        found = 0
        while c is not None:
            for hdlr in c.handlers:
                found += 1
                if record.levelno >= hdlr.level:
                    hdlr.handle(record)
            c = c.parent if c.propagate else None
        # CPython's last resort: a warning or worse that no handler takes goes to stderr
        if found == 0 and record.levelno >= WARNING:
            print(record.getMessage() + ("\n" + record.exc_text if record.exc_text else ""), file=sys.stderr)

    def debug(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        """Log 'msg % args' with severity 'DEBUG'."""
        if self.isEnabledFor(DEBUG):
            self._log(DEBUG, msg, args, kwargs)

    def info(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        """Log 'msg % args' with severity 'INFO'."""
        if self.isEnabledFor(INFO):
            self._log(INFO, msg, args, kwargs)

    def warning(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        """Log 'msg % args' with severity 'WARNING'."""
        if self.isEnabledFor(WARNING):
            self._log(WARNING, msg, args, kwargs)

    def warn(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        self.warning(msg, *args, **kwargs)

    def error(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        """Log 'msg % args' with severity 'ERROR'."""
        if self.isEnabledFor(ERROR):
            self._log(ERROR, msg, args, kwargs)

    def exception(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        """Log an ERROR with the exception being handled."""
        if "exc_info" not in kwargs:
            kwargs["exc_info"] = True
        self.error(msg, *args, **kwargs)

    def critical(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        """Log 'msg % args' with severity 'CRITICAL'."""
        if self.isEnabledFor(CRITICAL):
            self._log(CRITICAL, msg, args, kwargs)

    def fatal(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        self.critical(msg, *args, **kwargs)

    def log(self, level: int, msg: Any, *args: Any, **kwargs: Any) -> None:
        if not isinstance(level, int):
            raise TypeError("level must be an integer")
        if self.isEnabledFor(level):
            self._log(level, msg, args, kwargs)


root = Logger("root", WARNING)
_loggers: dict[str, Any] = {}


def getLogger(name: str | None = None) -> Logger:
    """Return a logger with the specified name (the root logger without one)."""
    if name is None or name == "" or name == root.name:
        return root
    if name in _loggers:
        return _loggers[name]
    # (setdefault: two threads asking at once get one logger)
    return _loggers.setdefault(name, Logger(name))


class LoggerAdapter:
    """An adapter for loggers which makes it easier to specify contextual information in
    logging output."""

    def __init__(self, logger: Any, extra: Any = None, merge_extra: bool = False) -> None:
        self.logger = logger
        self.extra = extra
        self.merge_extra = merge_extra

    def process(self, msg: Any, kwargs: Any) -> Any:
        """The message and the keyword arguments to log with: the adapter's extra put in."""
        if self.merge_extra and "extra" in kwargs:
            merged: dict[str, Any] = {}
            if self.extra is not None:
                for key in self.extra:
                    merged[key] = self.extra[key]
            given = kwargs["extra"]
            for key in given:
                merged[key] = given[key]
            kwargs["extra"] = merged
        else:
            kwargs["extra"] = self.extra
        return msg, kwargs

    def log(self, level: int, msg: Any, *args: Any, **kwargs: Any) -> None:
        if self.isEnabledFor(level):
            msg, kwargs = self.process(msg, kwargs)
            self.logger.log(level, msg, *args, **kwargs)

    def debug(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        self.log(DEBUG, msg, *args, **kwargs)

    def info(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        self.log(INFO, msg, *args, **kwargs)

    def warning(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        self.log(WARNING, msg, *args, **kwargs)

    def error(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        self.log(ERROR, msg, *args, **kwargs)

    def exception(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        if "exc_info" not in kwargs:
            kwargs["exc_info"] = True
        self.log(ERROR, msg, *args, **kwargs)

    def critical(self, msg: Any, *args: Any, **kwargs: Any) -> None:
        self.log(CRITICAL, msg, *args, **kwargs)

    def isEnabledFor(self, level: int) -> bool:
        return self.logger.isEnabledFor(level)

    def setLevel(self, level: Any) -> None:
        self.logger.setLevel(level)

    def getEffectiveLevel(self) -> int:
        return self.logger.getEffectiveLevel()

    def hasHandlers(self) -> bool:
        return self.logger.hasHandlers()


def disable(level: int = CRITICAL) -> None:
    """Disable all logging calls of severity 'level' and below."""
    _disable[0] = level


def basicConfig(**kwargs: Any) -> None:
    """Do basic configuration of the root logger: level, format, datefmt, style, stream,
    handlers and force, as CPython's; it does nothing where the root logger has handlers."""
    if "force" in kwargs and kwargs["force"]:
        root.handlers.clear()
    for key in kwargs:
        if key in ("filename", "filemode", "encoding", "errors"):
            raise NotImplementedError("logging: " + key + "= is not supported (no file handlers)")
        if key not in ("force", "level", "format", "datefmt", "style", "stream", "handlers"):
            raise ValueError("Unrecognised argument(s): " + key)
    if root.handlers:
        return
    if "handlers" in kwargs and "stream" in kwargs:
        raise ValueError("'stream' and 'filename' should not be specified together with 'handlers'")
    handlers = kwargs["handlers"] if "handlers" in kwargs else [StreamHandler(kwargs["stream"] if "stream" in kwargs else None)]
    fmt = Formatter(kwargs.get("format", BASIC_FORMAT), kwargs.get("datefmt", None), kwargs.get("style", "%"))
    for h in handlers:
        if h.formatter is None:
            h.setFormatter(fmt)
        root.addHandler(h)
    if "level" in kwargs:
        root.setLevel(kwargs["level"])


def _ready() -> Any:
    # CPython's functions of the module configure the root logger first
    if not root.handlers:
        basicConfig()
    return root


def debug(msg: Any, *args: Any, **kwargs: Any) -> None:
    _ready().debug(msg, *args, **kwargs)


def info(msg: Any, *args: Any, **kwargs: Any) -> None:
    _ready().info(msg, *args, **kwargs)


def warning(msg: Any, *args: Any, **kwargs: Any) -> None:
    _ready().warning(msg, *args, **kwargs)


def warn(msg: Any, *args: Any, **kwargs: Any) -> None:
    _ready().warning(msg, *args, **kwargs)


def error(msg: Any, *args: Any, **kwargs: Any) -> None:
    _ready().error(msg, *args, **kwargs)


def exception(msg: Any, *args: Any, **kwargs: Any) -> None:
    _ready().exception(msg, *args, **kwargs)


def critical(msg: Any, *args: Any, **kwargs: Any) -> None:
    _ready().critical(msg, *args, **kwargs)


def log(level: int, msg: Any, *args: Any, **kwargs: Any) -> None:
    _ready().log(level, msg, *args, **kwargs)

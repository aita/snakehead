# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
# mypy: disable-error-code="empty-body"
"""DB-API 2.0 interface for SQLite databases.

Snakehead: the C library SQLite itself, which snakehead build links into a program that imports this
module (docs/design/native-libs.md; runtime/native/sqlite3.cpp calls it). Parameters
are a tuple, a list or a dict of ints, floats, strs, bytes, bytearrays, bools and None. The database is a
str. Not there: text_factory, detect_types, autocommit=, factory= and uri paths of other
types; collations, window functions and hooks; adapters and converters;
backup(), blobs, iterdump() and serialize().

A row is an Any, as typeshed has it, so that typed code says first what the row is, then what each column is:

    for row in con.execute("select name, age from people"):
        if isinstance(row, tuple):   # (with con.row_factory = sqlite3.Row: isinstance(row, sqlite3.Row))
            name, age = row[0], row[1]
            if isinstance(name, str) and isinstance(age, int):
                print(name, age + 1)

The logic, the errors and the docstrings are those of CPython 3.14's Modules/_sqlite (module.c,
connection.c, cursor.c, row.c, statement.c, util.c).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: in
Python, over functions of the runtime's that make one SQLite call each; the statement cache a dict.
"""

from collections.abc import Callable, Iterator
from typing import Any, Final

from snakehead import cpp

__all__ = ["Connection", "Cursor", "DataError", "DatabaseError", "Error", "IntegrityError", "InterfaceError",
           "InternalError", "LEGACY_TRANSACTION_CONTROL", "NotSupportedError", "OperationalError",
           "ProgrammingError", "Row", "SQLITE_ABORT", "SQLITE_ABORT_ROLLBACK", "SQLITE_AUTH",
           "SQLITE_AUTH_USER", "SQLITE_BUSY", "SQLITE_BUSY_RECOVERY", "SQLITE_BUSY_SNAPSHOT",
           "SQLITE_BUSY_TIMEOUT", "SQLITE_CANTOPEN", "SQLITE_CANTOPEN_CONVPATH",
           "SQLITE_CANTOPEN_DIRTYWAL", "SQLITE_CANTOPEN_FULLPATH", "SQLITE_CANTOPEN_ISDIR",
           "SQLITE_CANTOPEN_NOTEMPDIR", "SQLITE_CANTOPEN_SYMLINK", "SQLITE_CONSTRAINT",
           "SQLITE_CONSTRAINT_CHECK", "SQLITE_CONSTRAINT_COMMITHOOK", "SQLITE_CONSTRAINT_FOREIGNKEY",
           "SQLITE_CONSTRAINT_FUNCTION", "SQLITE_CONSTRAINT_NOTNULL", "SQLITE_CONSTRAINT_PINNED",
           "SQLITE_CONSTRAINT_PRIMARYKEY", "SQLITE_CONSTRAINT_ROWID", "SQLITE_CONSTRAINT_TRIGGER",
           "SQLITE_CONSTRAINT_UNIQUE", "SQLITE_CONSTRAINT_VTAB", "SQLITE_CORRUPT",
           "SQLITE_CORRUPT_INDEX", "SQLITE_CORRUPT_SEQUENCE", "SQLITE_CORRUPT_VTAB", "SQLITE_DONE",
           "SQLITE_EMPTY", "SQLITE_ERROR", "SQLITE_ERROR_MISSING_COLLSEQ", "SQLITE_ERROR_RETRY",
           "SQLITE_ERROR_SNAPSHOT", "SQLITE_FORMAT", "SQLITE_FULL", "SQLITE_INTERNAL",
           "SQLITE_INTERRUPT", "SQLITE_IOERR", "SQLITE_IOERR_ACCESS", "SQLITE_IOERR_AUTH",
           "SQLITE_IOERR_BEGIN_ATOMIC", "SQLITE_IOERR_BLOCKED", "SQLITE_IOERR_CHECKRESERVEDLOCK",
           "SQLITE_IOERR_CLOSE", "SQLITE_IOERR_COMMIT_ATOMIC", "SQLITE_IOERR_CONVPATH",
           "SQLITE_IOERR_CORRUPTFS", "SQLITE_IOERR_DATA", "SQLITE_IOERR_DELETE",
           "SQLITE_IOERR_DELETE_NOENT", "SQLITE_IOERR_DIR_CLOSE", "SQLITE_IOERR_DIR_FSYNC",
           "SQLITE_IOERR_FSTAT", "SQLITE_IOERR_FSYNC", "SQLITE_IOERR_GETTEMPPATH", "SQLITE_IOERR_LOCK",
           "SQLITE_IOERR_MMAP", "SQLITE_IOERR_NOMEM", "SQLITE_IOERR_RDLOCK", "SQLITE_IOERR_READ",
           "SQLITE_IOERR_ROLLBACK_ATOMIC", "SQLITE_IOERR_SEEK", "SQLITE_IOERR_SHMLOCK",
           "SQLITE_IOERR_SHMMAP", "SQLITE_IOERR_SHMOPEN", "SQLITE_IOERR_SHMSIZE",
           "SQLITE_IOERR_SHORT_READ", "SQLITE_IOERR_TRUNCATE", "SQLITE_IOERR_UNLOCK",
           "SQLITE_IOERR_VNODE", "SQLITE_IOERR_WRITE", "SQLITE_LIMIT_ATTACHED", "SQLITE_LIMIT_COLUMN",
           "SQLITE_LIMIT_COMPOUND_SELECT", "SQLITE_LIMIT_EXPR_DEPTH", "SQLITE_LIMIT_FUNCTION_ARG",
           "SQLITE_LIMIT_LENGTH", "SQLITE_LIMIT_LIKE_PATTERN_LENGTH", "SQLITE_LIMIT_SQL_LENGTH",
           "SQLITE_LIMIT_TRIGGER_DEPTH", "SQLITE_LIMIT_VARIABLE_NUMBER", "SQLITE_LIMIT_VDBE_OP",
           "SQLITE_LIMIT_WORKER_THREADS", "SQLITE_LOCKED", "SQLITE_LOCKED_SHAREDCACHE",
           "SQLITE_LOCKED_VTAB", "SQLITE_MISMATCH", "SQLITE_MISUSE", "SQLITE_NOLFS", "SQLITE_NOMEM",
           "SQLITE_NOTADB", "SQLITE_NOTFOUND", "SQLITE_NOTICE", "SQLITE_NOTICE_RECOVER_ROLLBACK",
           "SQLITE_NOTICE_RECOVER_WAL", "SQLITE_OK", "SQLITE_OK_LOAD_PERMANENTLY", "SQLITE_OK_SYMLINK",
           "SQLITE_PERM", "SQLITE_PROTOCOL", "SQLITE_RANGE", "SQLITE_READONLY",
           "SQLITE_READONLY_CANTINIT", "SQLITE_READONLY_CANTLOCK", "SQLITE_READONLY_DBMOVED",
           "SQLITE_READONLY_DIRECTORY", "SQLITE_READONLY_RECOVERY", "SQLITE_READONLY_ROLLBACK",
           "SQLITE_ROW", "SQLITE_SCHEMA", "SQLITE_TOOBIG", "SQLITE_WARNING", "SQLITE_WARNING_AUTOINDEX",
           "Warning", "apilevel", "complete_statement", "connect", "paramstyle", "sqlite_version",
           "sqlite_version_info", "threadsafety"]


# The runtime's (runtime/include/snakehead/native.hpp). An Any is a connection, a statement, or the
# reply of a call: what it made and how it went.


@cpp("snakehead::sqlite3::failure", allocates=None)
def _failure(reply: Any) -> int: ...


@cpp("snakehead::sqlite3::message", allocates=None)
def _message(reply: Any) -> str: ...


@cpp("snakehead::sqlite3::left", allocates=None)
def _number(reply: Any) -> int: ...


@cpp("snakehead::sqlite3::made", allocates=None)
def _made(reply: Any) -> Any: ...


@cpp("snakehead::sqlite3::open", raises=False, waits=True, allocates="allocates a connection")
def _open(path: str, timeout: float, uri: bool) -> Any: ...


@cpp("snakehead::sqlite3::close", waits=True, allocates=None)
def _close(connection: Any) -> None: ...


@cpp("snakehead::sqlite3::exec", waits=True, allocates="allocates a reply")
def _exec(connection: Any, sql: str) -> Any: ...


# (SQLite calls the program's functions in these, by _calls: what Connection._snk_called has)
@cpp("snakehead::sqlite3::script", waits=True, allocates="calls the program's functions, which may do anything")
def _script(connection: Any, sql: str, calls: Callable[[int, int, int], None]) -> Any: ...


@cpp("snakehead::sqlite3::prepare", waits=True, allocates="allocates a statement")
def _prepare(connection: Any, sql: str) -> Any: ...


@cpp("snakehead::sqlite3::step", waits=True, allocates="calls the program's functions, which may do anything")
def _step(statement: Any, calls: Callable[[int, int, int], None]) -> int: ...


@cpp("snakehead::sqlite3::error", waits=True, allocates="allocates a reply")
def _error(statement: Any) -> Any: ...


@cpp("snakehead::sqlite3::reset", waits=True, allocates="calls the program's functions, which may do anything")
def _reset(statement: Any, calls: Callable[[int, int, int], None]) -> None: ...


@cpp("snakehead::sqlite3::bind", waits=True, allocates=None)
def _bind(statement: Any, position: int, value: Any) -> int: ...


@cpp("snakehead::sqlite3::next", waits=True, allocates="calls the program's functions, which may do anything")
def _next(statement: Any, calls: Callable[[int, int, int], None]) -> Any: ...


@cpp("snakehead::sqlite3::status", waits=True, allocates=None)
def _status(statement: Any) -> int: ...


@cpp("snakehead::sqlite3::data", allocates=None)
def _data(reply: Any) -> bytes: ...


@cpp("snakehead::sqlite3::undecodable", waits=True, allocates="allocates a str")
def _undecodable(statement: Any) -> str: ...


@cpp("snakehead::sqlite3::column_count", waits=True, allocates=None)
def _column_count(statement: Any) -> int: ...


@cpp("snakehead::sqlite3::parameter_count", waits=True, allocates=None)
def _parameter_count(statement: Any) -> int: ...


@cpp("snakehead::sqlite3::column_name", waits=True, allocates="allocates a str")
def _column_name(statement: Any, i: int) -> str: ...


@cpp("snakehead::sqlite3::parameter_name", waits=True, allocates="allocates a str")
def _parameter_name(statement: Any, i: int) -> str: ...


@cpp("snakehead::sqlite3::figure", waits=True, allocates=None)
def _figure(connection: Any, which: int) -> int: ...


@cpp("snakehead::sqlite3::limit", waits=True, allocates=None)
def _limit(connection: Any, category: int, value: int) -> int: ...


@cpp("snakehead::sqlite3::interrupt", allocates=None)
def _interrupt(connection: Any) -> None: ...


@cpp("snakehead::sqlite3::hold", waits=True, allocates=None)
def _hold(connection: Any) -> None: ...


@cpp("snakehead::sqlite3::let_go", allocates=None)
def _let_go(connection: Any) -> None: ...


@cpp("snakehead::sqlite3::define", waits=True, allocates=None)
def _define(connection: Any, name: str, count: int, number: int, kind: int) -> bool: ...


@cpp("snakehead::sqlite3::calling", allocates=None)
def _calling(connection: Any) -> bool: ...


@cpp("snakehead::sqlite3::call_values", allocates="allocates a tuple")
def _call_values(connection: Any) -> Any: ...


@cpp("snakehead::sqlite3::call_result", allocates=None)
def _call_result(connection: Any, value: Any) -> int: ...


@cpp("snakehead::sqlite3::call_failed", allocates=None)
def _call_failed(connection: Any, how: int, message: str) -> None: ...


@cpp("snakehead::sqlite3::tidy", raises=False, waits=True, allocates=None)
def _tidy() -> bool: ...


@cpp("snakehead::sqlite3::version", raises=False, allocates="allocates a str")
def _version() -> str: ...


@cpp("snakehead::sqlite3::complete", raises=False, allocates=None)
def _complete(sql: str) -> bool: ...


@cpp("snakehead::sqlite3::this_thread", raises=False, allocates=None)
def _get_ident() -> int: ...


# _figure()'s numbers
_CHANGES: Final = 0
_TOTAL_CHANGES: Final = 1
_LAST_ROWID: Final = 2
_NO_TRANSACTION: Final = 3

SQLITE_ABORT: Final = 4
SQLITE_AUTH: Final = 23
SQLITE_BUSY: Final = 5
SQLITE_CANTOPEN: Final = 14
SQLITE_CONSTRAINT: Final = 19
SQLITE_CORRUPT: Final = 11
SQLITE_DONE: Final = 101
SQLITE_EMPTY: Final = 16
SQLITE_ERROR: Final = 1
SQLITE_FORMAT: Final = 24
SQLITE_FULL: Final = 13
SQLITE_INTERNAL: Final = 2
SQLITE_INTERRUPT: Final = 9
SQLITE_IOERR: Final = 10
SQLITE_LOCKED: Final = 6
SQLITE_MISMATCH: Final = 20
SQLITE_MISUSE: Final = 21
SQLITE_NOLFS: Final = 22
SQLITE_NOMEM: Final = 7
SQLITE_NOTADB: Final = 26
SQLITE_NOTFOUND: Final = 12
SQLITE_OK: Final = 0
SQLITE_PERM: Final = 3
SQLITE_PROTOCOL: Final = 15
SQLITE_RANGE: Final = 25
SQLITE_READONLY: Final = 8
SQLITE_ROW: Final = 100
SQLITE_SCHEMA: Final = 17
SQLITE_TOOBIG: Final = 18
SQLITE_NOTICE: Final = 27
SQLITE_WARNING: Final = 28
SQLITE_ABORT_ROLLBACK: Final = 516
SQLITE_BUSY_RECOVERY: Final = 261
SQLITE_CANTOPEN_FULLPATH: Final = 782
SQLITE_CANTOPEN_ISDIR: Final = 526
SQLITE_CANTOPEN_NOTEMPDIR: Final = 270
SQLITE_CORRUPT_VTAB: Final = 267
SQLITE_IOERR_ACCESS: Final = 3338
SQLITE_IOERR_BLOCKED: Final = 2826
SQLITE_IOERR_CHECKRESERVEDLOCK: Final = 3594
SQLITE_IOERR_CLOSE: Final = 4106
SQLITE_IOERR_DELETE: Final = 2570
SQLITE_IOERR_DELETE_NOENT: Final = 5898
SQLITE_IOERR_DIR_CLOSE: Final = 4362
SQLITE_IOERR_DIR_FSYNC: Final = 1290
SQLITE_IOERR_FSTAT: Final = 1802
SQLITE_IOERR_FSYNC: Final = 1034
SQLITE_IOERR_LOCK: Final = 3850
SQLITE_IOERR_NOMEM: Final = 3082
SQLITE_IOERR_RDLOCK: Final = 2314
SQLITE_IOERR_READ: Final = 266
SQLITE_IOERR_SEEK: Final = 5642
SQLITE_IOERR_SHMLOCK: Final = 5130
SQLITE_IOERR_SHMMAP: Final = 5386
SQLITE_IOERR_SHMOPEN: Final = 4618
SQLITE_IOERR_SHMSIZE: Final = 4874
SQLITE_IOERR_SHORT_READ: Final = 522
SQLITE_IOERR_TRUNCATE: Final = 1546
SQLITE_IOERR_UNLOCK: Final = 2058
SQLITE_IOERR_WRITE: Final = 778
SQLITE_LOCKED_SHAREDCACHE: Final = 262
SQLITE_READONLY_CANTLOCK: Final = 520
SQLITE_READONLY_RECOVERY: Final = 264
SQLITE_CONSTRAINT_CHECK: Final = 275
SQLITE_CONSTRAINT_COMMITHOOK: Final = 531
SQLITE_CONSTRAINT_FOREIGNKEY: Final = 787
SQLITE_CONSTRAINT_FUNCTION: Final = 1043
SQLITE_CONSTRAINT_NOTNULL: Final = 1299
SQLITE_CONSTRAINT_PRIMARYKEY: Final = 1555
SQLITE_CONSTRAINT_TRIGGER: Final = 1811
SQLITE_CONSTRAINT_UNIQUE: Final = 2067
SQLITE_CONSTRAINT_VTAB: Final = 2323
SQLITE_READONLY_ROLLBACK: Final = 776
SQLITE_IOERR_MMAP: Final = 6154
SQLITE_NOTICE_RECOVER_ROLLBACK: Final = 539
SQLITE_NOTICE_RECOVER_WAL: Final = 283
SQLITE_BUSY_SNAPSHOT: Final = 517
SQLITE_IOERR_GETTEMPPATH: Final = 6410
SQLITE_WARNING_AUTOINDEX: Final = 284
SQLITE_CANTOPEN_CONVPATH: Final = 1038
SQLITE_IOERR_CONVPATH: Final = 6666
SQLITE_CONSTRAINT_ROWID: Final = 2579
SQLITE_READONLY_DBMOVED: Final = 1032
SQLITE_AUTH_USER: Final = 279
SQLITE_IOERR_VNODE: Final = 6922
SQLITE_IOERR_AUTH: Final = 7178
SQLITE_OK_LOAD_PERMANENTLY: Final = 256
SQLITE_IOERR_BEGIN_ATOMIC: Final = 7434
SQLITE_IOERR_COMMIT_ATOMIC: Final = 7690
SQLITE_IOERR_ROLLBACK_ATOMIC: Final = 7946
SQLITE_ERROR_MISSING_COLLSEQ: Final = 257
SQLITE_ERROR_RETRY: Final = 513
SQLITE_READONLY_CANTINIT: Final = 1288
SQLITE_READONLY_DIRECTORY: Final = 1544
SQLITE_CORRUPT_SEQUENCE: Final = 523
SQLITE_LOCKED_VTAB: Final = 518
SQLITE_CANTOPEN_DIRTYWAL: Final = 1294
SQLITE_ERROR_SNAPSHOT: Final = 769
SQLITE_CANTOPEN_SYMLINK: Final = 1550
SQLITE_CONSTRAINT_PINNED: Final = 2835
SQLITE_OK_SYMLINK: Final = 512
SQLITE_BUSY_TIMEOUT: Final = 773
SQLITE_CORRUPT_INDEX: Final = 779
SQLITE_IOERR_DATA: Final = 8202
SQLITE_IOERR_CORRUPTFS: Final = 8458
SQLITE_LIMIT_ATTACHED: Final = 7
SQLITE_LIMIT_COLUMN: Final = 2
SQLITE_LIMIT_COMPOUND_SELECT: Final = 4
SQLITE_LIMIT_EXPR_DEPTH: Final = 3
SQLITE_LIMIT_FUNCTION_ARG: Final = 6
SQLITE_LIMIT_LENGTH: Final = 0
SQLITE_LIMIT_LIKE_PATTERN_LENGTH: Final = 8
SQLITE_LIMIT_SQL_LENGTH: Final = 1
SQLITE_LIMIT_TRIGGER_DEPTH: Final = 10
SQLITE_LIMIT_VARIABLE_NUMBER: Final = 9
SQLITE_LIMIT_VDBE_OP: Final = 5
SQLITE_LIMIT_WORKER_THREADS: Final = 11

LEGACY_TRANSACTION_CONTROL: Final = -1
apilevel: Final = "2.0"
paramstyle: Final = "qmark"
threadsafety: Final = 3
sqlite_version: str = _version()
sqlite_version_info: tuple[Any, ...] = tuple([int(x) for x in sqlite_version.split(".")])

_ERROR_NAMES: dict[int, str] = {
    4: "SQLITE_ABORT", 23: "SQLITE_AUTH", 5: "SQLITE_BUSY", 14: "SQLITE_CANTOPEN", 19:
    "SQLITE_CONSTRAINT", 11: "SQLITE_CORRUPT", 101: "SQLITE_DONE", 16: "SQLITE_EMPTY", 1: "SQLITE_ERROR",
    24: "SQLITE_FORMAT", 13: "SQLITE_FULL", 2: "SQLITE_INTERNAL", 9: "SQLITE_INTERRUPT", 10:
    "SQLITE_IOERR", 6: "SQLITE_LOCKED", 20: "SQLITE_MISMATCH", 21: "SQLITE_MISUSE", 22: "SQLITE_NOLFS",
    7: "SQLITE_NOMEM", 26: "SQLITE_NOTADB", 12: "SQLITE_NOTFOUND", 0: "SQLITE_OK", 3: "SQLITE_PERM", 15:
    "SQLITE_PROTOCOL", 25: "SQLITE_RANGE", 8: "SQLITE_READONLY", 100: "SQLITE_ROW", 17: "SQLITE_SCHEMA",
    18: "SQLITE_TOOBIG", 27: "SQLITE_NOTICE", 28: "SQLITE_WARNING", 516: "SQLITE_ABORT_ROLLBACK", 261:
    "SQLITE_BUSY_RECOVERY", 782: "SQLITE_CANTOPEN_FULLPATH", 526: "SQLITE_CANTOPEN_ISDIR", 270:
    "SQLITE_CANTOPEN_NOTEMPDIR", 267: "SQLITE_CORRUPT_VTAB", 3338: "SQLITE_IOERR_ACCESS", 2826:
    "SQLITE_IOERR_BLOCKED", 3594: "SQLITE_IOERR_CHECKRESERVEDLOCK", 4106: "SQLITE_IOERR_CLOSE", 2570:
    "SQLITE_IOERR_DELETE", 5898: "SQLITE_IOERR_DELETE_NOENT", 4362: "SQLITE_IOERR_DIR_CLOSE", 1290:
    "SQLITE_IOERR_DIR_FSYNC", 1802: "SQLITE_IOERR_FSTAT", 1034: "SQLITE_IOERR_FSYNC", 3850:
    "SQLITE_IOERR_LOCK", 3082: "SQLITE_IOERR_NOMEM", 2314: "SQLITE_IOERR_RDLOCK", 266:
    "SQLITE_IOERR_READ", 5642: "SQLITE_IOERR_SEEK", 5130: "SQLITE_IOERR_SHMLOCK", 5386:
    "SQLITE_IOERR_SHMMAP", 4618: "SQLITE_IOERR_SHMOPEN", 4874: "SQLITE_IOERR_SHMSIZE", 522:
    "SQLITE_IOERR_SHORT_READ", 1546: "SQLITE_IOERR_TRUNCATE", 2058: "SQLITE_IOERR_UNLOCK", 778:
    "SQLITE_IOERR_WRITE", 262: "SQLITE_LOCKED_SHAREDCACHE", 520: "SQLITE_READONLY_CANTLOCK", 264:
    "SQLITE_READONLY_RECOVERY", 275: "SQLITE_CONSTRAINT_CHECK", 531: "SQLITE_CONSTRAINT_COMMITHOOK", 787:
    "SQLITE_CONSTRAINT_FOREIGNKEY", 1043: "SQLITE_CONSTRAINT_FUNCTION", 1299:
    "SQLITE_CONSTRAINT_NOTNULL", 1555: "SQLITE_CONSTRAINT_PRIMARYKEY", 1811: "SQLITE_CONSTRAINT_TRIGGER",
    2067: "SQLITE_CONSTRAINT_UNIQUE", 2323: "SQLITE_CONSTRAINT_VTAB", 776: "SQLITE_READONLY_ROLLBACK",
    6154: "SQLITE_IOERR_MMAP", 539: "SQLITE_NOTICE_RECOVER_ROLLBACK", 283: "SQLITE_NOTICE_RECOVER_WAL",
    517: "SQLITE_BUSY_SNAPSHOT", 6410: "SQLITE_IOERR_GETTEMPPATH", 284: "SQLITE_WARNING_AUTOINDEX", 1038:
    "SQLITE_CANTOPEN_CONVPATH", 6666: "SQLITE_IOERR_CONVPATH", 2579: "SQLITE_CONSTRAINT_ROWID", 1032:
    "SQLITE_READONLY_DBMOVED", 279: "SQLITE_AUTH_USER", 6922: "SQLITE_IOERR_VNODE", 7178:
    "SQLITE_IOERR_AUTH", 256: "SQLITE_OK_LOAD_PERMANENTLY", 7434: "SQLITE_IOERR_BEGIN_ATOMIC", 7690:
    "SQLITE_IOERR_COMMIT_ATOMIC", 7946: "SQLITE_IOERR_ROLLBACK_ATOMIC", 257:
    "SQLITE_ERROR_MISSING_COLLSEQ", 513: "SQLITE_ERROR_RETRY", 1288: "SQLITE_READONLY_CANTINIT", 1544:
    "SQLITE_READONLY_DIRECTORY", 523: "SQLITE_CORRUPT_SEQUENCE", 518: "SQLITE_LOCKED_VTAB", 1294:
    "SQLITE_CANTOPEN_DIRTYWAL", 769: "SQLITE_ERROR_SNAPSHOT", 1550: "SQLITE_CANTOPEN_SYMLINK", 2835:
    "SQLITE_CONSTRAINT_PINNED", 512: "SQLITE_OK_SYMLINK", 773: "SQLITE_BUSY_TIMEOUT", 779:
    "SQLITE_CORRUPT_INDEX", 8202: "SQLITE_IOERR_DATA", 8458: "SQLITE_IOERR_CORRUPTFS",
}


class Warning(Exception):
    pass


class Error(Exception):
    def __init__(self, message: str = "") -> None:
        super().__init__(message)
        # (0 and the empty str where the error is not SQLite's own: CPython's has no such attribute then)
        self.sqlite_errorcode: int = 0
        self.sqlite_errorname: str = ""


class InterfaceError(Error):
    pass


class DatabaseError(Error):
    pass


class InternalError(DatabaseError):
    pass


class OperationalError(DatabaseError):
    pass


class ProgrammingError(DatabaseError):
    pass


class IntegrityError(DatabaseError):
    pass


class DataError(DatabaseError):
    pass


class NotSupportedError(DatabaseError):
    pass


def _error_of(code: int, message: str) -> Error:
    primary = code & 255
    if primary in [SQLITE_INTERNAL, SQLITE_NOTFOUND]:
        return InternalError(message)
    if primary in [SQLITE_ERROR, SQLITE_PERM, SQLITE_ABORT, SQLITE_BUSY, SQLITE_LOCKED, SQLITE_READONLY,
                   SQLITE_INTERRUPT, SQLITE_IOERR, SQLITE_FULL, SQLITE_CANTOPEN, SQLITE_PROTOCOL,
                   SQLITE_EMPTY, SQLITE_SCHEMA]:
        return OperationalError(message)
    if primary == SQLITE_TOOBIG:
        return DataError(message)
    if primary in [SQLITE_CONSTRAINT, SQLITE_MISMATCH]:
        return IntegrityError(message)
    if primary in [SQLITE_MISUSE, SQLITE_RANGE]:
        return InterfaceError(message)
    return DatabaseError(message)


def _check(reply: Any) -> None:
    """raises what a call's reply says went wrong"""
    failure = _failure(reply)
    if failure == 0:
        return
    if failure == 3:
        raise MemoryError()
    code = _number(reply)
    e: Error = _error_of(code, _message(reply))
    e.sqlite_errorcode = code
    e.sqlite_errorname = _ERROR_NAMES.get(code, "unknown")
    raise e


def _waits_for_dropped(reply: Any) -> bool:
    """whether a call failed on a lock that a cursor dropped in the middle of its rows may hold, and those are gone now"""
    if _failure(reply) != 1:
        return False
    if _number(reply) & 255 not in [SQLITE_BUSY, SQLITE_LOCKED] and _message(reply) != "cannot VACUUM - SQL statements in progress":
        return False
    return _tidy()


def _run_sql(connection: Any, sql: str) -> None:
    """a statement of the module's own (BEGIN, COMMIT, ROLLBACK)"""
    reply = _exec(connection, sql)
    if _waits_for_dropped(reply):
        reply = _exec(connection, sql)
    _check(reply)


def _no_calls(what: int, number: int, aggregate: int) -> None:
    """(of a connection that the program gave no function)"""


class _Statement:
    def __init__(self, sql: str, handle: Any, flags: int) -> None:
        self.sql: str = sql
        self.handle: Any = handle
        # each parameter's name, "" for a "?"
        self.names: list[str] = [_parameter_name(handle, i) for i in range(1, _parameter_count(handle) + 1)]
        self.is_dml: bool = flags & 1 != 0
        self.readonly: bool = flags & 2 != 0


class Row:
    def __init__(self, cursor: Cursor, data: tuple[Any, ...], /) -> None:
        self._snk_data: Any = data
        described: tuple[Any, ...] | None = cursor.description
        self._snk_names: list[str] = [] if described is None else [str(d[0]) for d in described]

    def keys(self) -> list[str]:
        """Returns the keys of the row."""
        return list(self._snk_names)

    def __len__(self) -> int:
        return len(self._snk_data)

    def __iter__(self) -> Iterator[Any]:
        for value in self._snk_data:
            yield value

    def __getitem__(self, key: Any, /) -> Any:
        if isinstance(key, int):
            if key >= len(self._snk_data) or key < -len(self._snk_data):
                raise IndexError("tuple index out of range")
            return self._snk_data[key]
        if isinstance(key, str):
            i = 0
            for name in self._snk_names:
                if name == key or (name.isascii() and key.isascii() and name.lower() == key.lower()):
                    return self._snk_data[i]
                i += 1
            raise IndexError("No item with that key" if self._snk_names else f"No item with key {key!r}")
        raise IndexError("Index must be int or string")

    def __eq__(self, other: object, /) -> bool:
        if not isinstance(other, Row):
            return NotImplemented
        return self._snk_names == other._snk_names and self._snk_data == other._snk_data

    def __hash__(self) -> int:
        return hash(tuple(self._snk_names)) ^ hash(self._snk_data)


class Cursor:
    """SQLite database cursor class."""

    def __init__(self, connection: Connection, /) -> None:
        connection._snk_check_thread()
        self.connection: Connection = connection
        self.arraysize: int = 1
        self.rowcount: int = -1
        self.lastrowid: int | None = None
        self.description: tuple[Any, ...] | None = None
        self.row_factory: Any = None
        self._snk_statement: _Statement | None = None
        self._snk_closed: bool = False
        self._snk_locked: bool = False   # execute() runs, which may call the program's code: an iterator of parameters

    def _snk_check(self) -> None:
        if self._snk_closed:
            raise ProgrammingError("Cannot operate on a closed cursor.")
        self.connection._snk_check_thread()
        self.connection._snk_check_open()
        if self._snk_locked:
            raise ProgrammingError("Recursive use of cursors not allowed.")

    # What threads that share a connection may both do is done under _hold(): a statement is taken from a cursor
    # once, and the cache changes whole. (No code of the program's runs there.)

    def _snk_drop(self) -> None:
        if self._snk_statement is None:
            return
        connection: Connection = self.connection
        handle = connection._snk_handle
        _hold(handle)
        statement = self._snk_statement
        self._snk_statement = None
        _let_go(handle)
        if statement is not None:
            _reset(statement.handle, connection._snk_calls)   # (an aggregate's finalize() may run)
            _hold(handle)
            connection._snk_give_back(statement)
            _let_go(handle)

    def _snk_lock(self) -> None:
        """the cursor for one execute() at a time"""
        handle = self.connection._snk_handle
        _hold(handle)
        locked = self._snk_locked
        self._snk_locked = True
        _let_go(handle)
        if locked:
            raise ProgrammingError("Recursive use of cursors not allowed.")

    def _snk_bind_one(self, statement: _Statement, position: int, value: Any) -> None:
        trouble = _bind(statement.handle, position, value)
        if trouble == 0:
            return
        if trouble < 0:
            _check(_error(statement.handle))
        if trouble == 1:
            raise ProgrammingError(f"Error binding parameter {position}: type '{type(value).__name__}' is not supported")
        if trouble == 2:
            raise OverflowError("Python int too large to convert to SQLite INTEGER")
        if trouble == 5:
            str(value).encode()   # (raises: a surrogate)
        raise OverflowError("string longer than INT_MAX bytes" if trouble == 3 else "BLOB longer than INT_MAX bytes")

    def _snk_bind_all(self, statement: _Statement, parameters: Any) -> None:
        needed = len(statement.names)
        if isinstance(parameters, dict):
            i = 0
            for name in statement.names:
                i += 1
                if not name:
                    raise ProgrammingError(f"Binding {i} has no name, but you supplied a "
                                           "dictionary (which has only names).")
                if name[1:] not in parameters:
                    raise ProgrammingError(f"You did not supply a value for binding parameter :{name[1:]}.")
                self._snk_bind_one(statement, i, parameters[name[1:]])
            return
        if isinstance(parameters, str):
            parameters = list(parameters)
        if not isinstance(parameters, (tuple, list)):
            raise ProgrammingError("parameters are of unsupported type")
        supplied = len(parameters)
        if supplied != needed:
            raise ProgrammingError("Incorrect number of bindings supplied. The current "
                                   f"statement uses {needed}, and there are {supplied} supplied.")
        i = 0
        for value in parameters:
            i += 1
            name = statement.names[i - 1]
            if name and name[0] != "?":
                raise ProgrammingError(f"Binding {i} ('{name}') is a named parameter, but you "
                                       "supplied a sequence which requires nameless (qmark) placeholders.")
            self._snk_bind_one(statement, i, value)

    def _snk_run(self, sql: str, sets: Any, many: bool) -> None:
        self._snk_check()
        self._snk_lock()
        try:
            self._snk_run_locked(sql, sets, many)
        finally:
            self._snk_locked = False

    def _snk_run_locked(self, sql: str, sets: Any, many: bool) -> None:
        connection: Connection = self.connection
        self.description = None
        self._snk_drop()
        try:
            statement = connection._snk_statement_of(sql)
            self._snk_statement = statement
            if many and statement.readonly:
                raise ProgrammingError("executemany() can only execute DML statements.")
            self.rowcount = 0 if statement.is_dml else -1
            # We start a transaction implicitly before a DML statement.
            # SELECT is the only exception. See #9924.
            level = connection._snk_level
            if level is not None and statement.is_dml and not connection.in_transaction:
                _run_sql(connection._snk_handle, "BEGIN " + level)
            row = False
            for parameters in sets:
                self._snk_bind_all(statement, parameters)
                status = _step(statement.handle, connection._snk_calls)
                if status < 0:
                    reply = _error(statement.handle)
                    if _waits_for_dropped(reply):
                        _reset(statement.handle, connection._snk_calls)
                        status = _step(statement.handle, connection._snk_calls)
                        if status < 0:
                            reply = _error(statement.handle)
                    if status < 0:
                        _check(reply)
                row = status > 0
                if self.description is None:
                    columns = _column_count(statement.handle)
                    if columns > 0:
                        self.description = tuple([(_column_name(statement.handle, i), None, None, None, None, None, None)
                                                  for i in range(columns)])
                if not row:
                    if statement.is_dml:
                        self.rowcount += _figure(connection._snk_handle, _CHANGES)
                    _reset(statement.handle, connection._snk_calls)
            if not many:
                self.lastrowid = _figure(connection._snk_handle, _LAST_ROWID)
            if not row:
                self._snk_drop()
        except BaseException:
            self._snk_drop()
            self.rowcount = -1
            raise

    def execute(self, sql: str, parameters: Any = (), /) -> Cursor:
        """Executes an SQL statement."""
        self._snk_run(sql, [parameters], False)
        return self

    def executemany(self, sql: str, seq_of_parameters: Any, /) -> Cursor:
        """Repeatedly executes an SQL statement."""
        self._snk_run(sql, seq_of_parameters, True)
        return self

    def executescript(self, sql_script: str, /) -> Cursor:
        """Executes multiple SQL statements at once."""
        self._snk_check()
        if "\0" in sql_script:
            raise ValueError("embedded null character")
        connection: Connection = self.connection
        if len(sql_script.encode()) > _limit(connection._snk_handle, SQLITE_LIMIT_SQL_LENGTH, -1):
            raise DataError("query string is too large")
        # Commit if needed
        if connection.in_transaction:
            _run_sql(connection._snk_handle, "COMMIT")
        reply = _script(connection._snk_handle, sql_script, connection._snk_calls)
        if _waits_for_dropped(reply):
            reply = _script(connection._snk_handle, _data(reply).decode(), connection._snk_calls)   # (from the statement that failed on)
        _check(reply)
        return self

    def _snk_raw(self) -> tuple[Any, ...] | None:
        """the next row, before row_factory; None: there is none"""
        self._snk_check()
        statement = self._snk_statement
        if statement is None:
            return None
        handle = statement.handle
        connection: Connection = self.connection
        self._snk_locked = len(connection._snk_functions) > 0   # (SQLite may call one, for the row after this one)
        row: Any = _next(handle, connection._snk_calls)
        self._snk_locked = False
        if row is None:
            text = _undecodable(handle)
            self.connection._snk_check_open()   # (another thread's close() in the meantime)
            if not text:   # (another thread took the last row)
                return None
            raise OperationalError(text)
        status = _status(handle)
        if status <= 0:
            if status < 0:
                reply = _error(handle)
                self._snk_drop()
                _check(reply)
            if statement.is_dml:
                self.rowcount = _figure(self.connection._snk_handle, _CHANGES)
            self._snk_drop()
        return row

    def _snk_given(self, row: tuple[Any, ...]) -> Any:
        """a row as row_factory makes it, which may be None"""
        factory = self.row_factory
        return row if factory is None else factory(self, row)

    def fetchone(self) -> Any:
        """Fetches one row from the resultset."""
        row: tuple[Any, ...] | None = self._snk_raw()
        return None if row is None else self._snk_given(row)

    def fetchmany(self, size: int | None = None) -> list[Any]:
        """Fetches several rows from the resultset.

          size
            The default value is set by the Cursor.arraysize attribute.
        """
        left = self.arraysize if size is None else size
        if left < 0:
            raise ValueError("Cannot convert negative int")
        if left > 0xFFFFFFFF:
            raise OverflowError("Python int too large for C uint32_t")
        rows: list[Any] = []
        while left > 0:
            row: tuple[Any, ...] | None = self._snk_raw()
            if row is None:
                break
            rows.append(self._snk_given(row))
            left -= 1
        return rows

    def fetchall(self) -> list[Any]:
        """Fetches all rows from the resultset."""
        rows: list[Any] = []
        while True:
            row: tuple[Any, ...] | None = self._snk_raw()
            if row is None:
                return rows
            rows.append(self._snk_given(row))

    def __iter__(self) -> Iterator[Any]:
        while True:
            row: tuple[Any, ...] | None = self._snk_raw()
            if row is None:
                return
            yield self._snk_given(row)

    def __next__(self) -> Any:
        row: tuple[Any, ...] | None = self._snk_raw()
        if row is None:
            raise StopIteration
        return self._snk_given(row)

    def close(self) -> None:
        """Closes the cursor."""
        if self._snk_locked:
            raise ProgrammingError("Recursive use of cursors not allowed.")
        self.connection._snk_check_thread()
        self.connection._snk_check_open()
        self._snk_drop()
        self._snk_closed = True

    def setinputsizes(self, sizes: Any, /) -> None:
        """Required by DB-API. Does nothing in sqlite3."""

    def setoutputsize(self, size: Any, column: Any = None, /) -> None:
        """Required by DB-API. Does nothing in sqlite3."""


def _level_of(level: str | None) -> str | None:
    if level is None:
        return None
    upper = level.upper()
    if upper not in ["", "DEFERRED", "IMMEDIATE", "EXCLUSIVE"]:
        raise ValueError("isolation_level string must be '', 'DEFERRED', 'IMMEDIATE', or 'EXCLUSIVE'")
    return upper


class Connection:
    """SQLite database connection object."""

    def __init__(self, database: str, *, timeout: float = 5.0, isolation_level: str | None = "",
                 check_same_thread: bool = True, cached_statements: int = 128, uri: bool = False) -> None:
        self._snk_level: str | None = _level_of(isolation_level)
        self._snk_same_thread: bool = check_same_thread
        self._snk_thread: int = _get_ident()
        self._snk_cache: dict[str, Any] = {}
        self._snk_cache_size: int = cached_statements
        self._snk_functions: list[Any] = []   # those the program gave, and its aggregates' classes
        self._snk_aggregates: dict[int, Any] = {}   # the objects of the aggregates under way
        self._snk_calls: Callable[[int, int, int], None] = _no_calls
        self.row_factory: Any = None
        if "\0" in database:
            raise ValueError("embedded null byte")
        reply = _open(database, timeout, uri)
        _check(reply)
        self._snk_handle: Any = _made(reply)
        self._snk_is_open: bool = True

    def _snk_check_thread(self) -> None:
        if self._snk_same_thread and _get_ident() != self._snk_thread:
            raise ProgrammingError("SQLite objects created in a thread can only be used in that same thread. "
                                   f"The object was created in thread id {self._snk_thread} and this is thread id "
                                   f"{_get_ident()}.")

    def _snk_check_open(self) -> None:
        if not self._snk_is_open:
            raise ProgrammingError("Cannot operate on a closed database.")

    def _snk_statement_of(self, sql: str) -> _Statement:
        """a statement of an SQL text that no other cursor uses: out of the cache, or a new one"""
        kept = self._snk_cache.pop(sql, None)
        if kept is not None:
            return kept
        if len(sql.encode()) > _limit(self._snk_handle, SQLITE_LIMIT_SQL_LENGTH, -1):
            raise DataError("query string is too large")
        if "\0" in sql:
            raise ProgrammingError("the query contains a null character")
        reply = _prepare(self._snk_handle, sql)
        _check(reply)
        flags = _number(reply)
        if flags < 0:
            raise ProgrammingError("You can only execute one statement at a time.")
        return _Statement(sql, _made(reply), flags)

    def _snk_give_back(self, statement: _Statement) -> None:
        """(under _hold()) a cursor is done with a statement, which is reset: into the cache, as the one used last. (One of a cursor that was
        dropped in the middle of its rows is in no cache, so the collector finalizes it.)"""
        if self._snk_cache_size > 0 and self._snk_is_open:
            self._snk_cache.pop(statement.sql, None)
            if len(self._snk_cache) >= self._snk_cache_size:
                for oldest in self._snk_cache:
                    break
                self._snk_cache.pop(oldest, None)
            self._snk_cache[statement.sql] = statement

    @property
    def isolation_level(self) -> str | None:
        self._snk_check_open()
        return self._snk_level

    @isolation_level.setter
    def isolation_level(self, level: str | None) -> None:
        new = _level_of(level)
        if new is None:
            # Execute a COMMIT to re-enable autocommit mode
            self._snk_check_open()
            if self.in_transaction:
                _run_sql(self._snk_handle, "COMMIT")
        self._snk_level = new

    @property
    def in_transaction(self) -> bool:
        self._snk_check_open()
        return _figure(self._snk_handle, _NO_TRANSACTION) == 0

    @property
    def total_changes(self) -> int:
        self._snk_check_open()
        return _figure(self._snk_handle, _TOTAL_CHANGES)

    # (attributes that CPython's has and that cannot be set here: a store says so)
    @property
    def autocommit(self) -> int:
        return LEGACY_TRANSACTION_CONTROL

    @property
    def text_factory(self) -> Any:
        return str

    def cursor(self) -> Cursor:
        """Return a cursor for the connection."""
        self._snk_check_thread()
        self._snk_check_open()
        cursor = Cursor(self)
        cursor.row_factory = self.row_factory
        return cursor

    def execute(self, sql: str, parameters: Any = (), /) -> Cursor:
        """Executes an SQL statement."""
        return self.cursor().execute(sql, parameters)

    def executemany(self, sql: str, parameters: Any, /) -> Cursor:
        """Repeatedly executes an SQL statement."""
        return self.cursor().executemany(sql, parameters)

    def executescript(self, sql_script: str, /) -> Cursor:
        """Executes multiple SQL statements at once."""
        return self.cursor().executescript(sql_script)

    def create_function(self, name: str, narg: int, func: Any, *, deterministic: bool = False) -> None:
        """Creates a new function."""
        self._snk_define("function", name, narg, func, 1 if deterministic else 0)

    def create_aggregate(self, name: str, n_arg: int, aggregate_class: Any) -> None:
        """Creates a new aggregate."""
        self._snk_define("aggregate", name, n_arg, aggregate_class, 2)

    def _snk_define(self, what: str, name: str, count: int, func: Any, kind: int) -> None:
        self._snk_check_thread()
        self._snk_check_open()
        if "\0" in name:
            raise ValueError("embedded null character")
        most = _limit(self._snk_handle, SQLITE_LIMIT_FUNCTION_ARG, -1)
        if not -1 <= count <= most:
            raise ProgrammingError(f"'narg' must be between -1 and {most}, not {count}")
        self._snk_functions.append(func)
        self._snk_calls = self._snk_called
        if not _define(self._snk_handle, name, count, len(self._snk_functions) - 1, kind):
            raise OperationalError(f"Error creating {what}")

    def _snk_called(self, what: int, number: int, aggregate: int) -> None:
        """SQLite calls a function of the program's. What it raises goes no further, as in CPython: the statement fails."""
        failed = "user-defined function raised exception"
        try:
            func = self._snk_functions[number]
            if what < 2:
                values: Any = _call_values(self._snk_handle)
                if not isinstance(values, tuple):
                    raise ValueError("a text that is no UTF-8")
            if what == 0:
                self._snk_result(func(*values))
                return
            if what == 1:
                if aggregate not in self._snk_aggregates:
                    failed = "user-defined aggregate's '__init__' method raised error"
                    self._snk_aggregates[aggregate] = func()
                failed = "user-defined aggregate's 'step' method not defined"
                step = self._snk_aggregates[aggregate].step
                failed = "user-defined aggregate's 'step' method raised error"
                step(*values)
                return
            made = self._snk_aggregates.pop(aggregate, None)
            if made is None:   # (its class could not be called)
                return
            failed = "user-defined aggregate's 'finalize' method not defined"
            finalize = made.finalize
            failed = "user-defined aggregate's 'finalize' method raised error"
            self._snk_result(finalize())
        except MemoryError:
            _call_failed(self._snk_handle, 1, "")
        except OverflowError:
            _call_failed(self._snk_handle, 2, "")
        except BaseException:
            _call_failed(self._snk_handle, 0, failed)

    def _snk_result(self, value: Any) -> None:
        trouble = _call_result(self._snk_handle, value)
        if 2 <= trouble <= 4:
            raise OverflowError("no place for it in SQLite")
        if trouble != 0:
            raise ValueError("no type of SQLite's")

    def commit(self) -> None:
        """Commit any pending transaction to the database.

        If there is no open transaction, this method is a no-op.
        """
        self._snk_check_thread()
        if self.in_transaction:
            _run_sql(self._snk_handle, "COMMIT")

    def rollback(self) -> None:
        """Roll back to the start of any pending transaction.

        If there is no open transaction, this method is a no-op.
        """
        self._snk_check_thread()
        if self.in_transaction:
            _run_sql(self._snk_handle, "ROLLBACK")

    def close(self) -> None:
        """Close the database connection.

        Any pending transaction is not committed implicitly.
        """
        self._snk_check_thread()
        if _calling(self._snk_handle):
            raise ProgrammingError("a function that SQLite calls cannot close its connection")
        _hold(self._snk_handle)
        self._snk_cache = {}
        _let_go(self._snk_handle)
        if self._snk_is_open:
            self._snk_is_open = False
            _close(self._snk_handle)

    def interrupt(self) -> None:
        """Abort any pending database operation."""
        self._snk_check_open()
        _interrupt(self._snk_handle)

    def getlimit(self, category: int, /) -> int:
        """Get connection run-time limits.

          category
            The limit category to be queried.
        """
        return self.setlimit(category, -1)

    def setlimit(self, category: int, limit: int, /) -> int:
        """Set connection run-time limits.

          category
            The limit category to be set.
          limit
            The new limit. If the new limit is a negative number, the limit is
            unchanged.

        Attempts to increase a limit above its hard upper bound are silently truncated
        to the hard upper bound. Regardless of whether or not the limit was changed,
        the prior value of the limit is returned.
        """
        self._snk_check_thread()
        self._snk_check_open()
        old = _limit(self._snk_handle, category, max(-1, min(limit, 0x7FFFFFFF))) if 0 <= category <= 0xFFFF else -1
        if old < 0:
            raise ProgrammingError("'category' is out of bounds")
        return old

    def __enter__(self) -> Connection:
        """Called when the connection is used as a context manager.

        Returns itself as a convenience to the caller.
        """
        self._snk_check_open()
        return self

    def __exit__(self, exc_type: Any, exc_value: Any, exc_tb: Any, /) -> bool:
        """Called when the connection is used as a context manager.

        If there was any exception, a rollback takes place; otherwise we commit.
        """
        if exc_type is not None:
            self.rollback()
            return False
        try:
            self.commit()
        except BaseException:
            # Commit failed; try to rollback in order to unlock the database.
            self.rollback()
            raise
        return False


def connect(database: str, *, timeout: float = 5.0, isolation_level: str | None = "", check_same_thread: bool = True,
            cached_statements: int = 128, uri: bool = False) -> Connection:
    """Open a connection to the SQLite database file 'database'.

    You can use ":memory:" to open a database connection to a database that
    resides in RAM instead of on disk.
    """
    return Connection(database, timeout=timeout, isolation_level=isolation_level, check_same_thread=check_same_thread,
                      cached_statements=cached_statements, uri=uri)


def complete_statement(statement: str) -> bool:
    """Checks if a string contains a complete SQL statement."""
    return _complete(statement)

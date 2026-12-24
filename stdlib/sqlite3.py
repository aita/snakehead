# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
# mypy: disable-error-code="empty-body"
"""DB-API 2.0 interface for SQLite databases.

Snakehead: the C library SQLite itself, which snakehead build links into a program that imports this
module (docs/design/native-libs.md; runtime/native/sqlite3.cpp calls it). A row is a tuple. Parameters
are a tuple, a list or a dict of ints, floats, strs, bytes, bytearrays, bools and None. The database is a
str. Not there: row_factory, text_factory, detect_types, autocommit=, factory= and uri paths of other
types; what has SQLite call Python (create_function(), collations, hooks); adapters and converters;
backup(), blobs, iterdump() and serialize().

The logic, the errors and the docstrings are those of CPython 3.14's Modules/_sqlite (module.c,
connection.c, cursor.c, statement.c, util.c).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: in
Python, over functions of the runtime's that make one SQLite call each; the statement cache a dict.
"""

from collections.abc import Iterator
from typing import Any, Final

from snakehead import cpp

__all__ = ["Connection", "Cursor", "DataError", "DatabaseError", "Error", "IntegrityError", "InterfaceError",
           "InternalError", "LEGACY_TRANSACTION_CONTROL", "NotSupportedError", "OperationalError",
           "ProgrammingError", "SQLITE_ABORT", "SQLITE_ABORT_ROLLBACK", "SQLITE_AUTH",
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
           "SQLITE_IOERR_VNODE", "SQLITE_IOERR_WRITE", "SQLITE_LOCKED", "SQLITE_LOCKED_SHAREDCACHE",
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


@cpp("snakehead::sqlite3::failure", raises=False, allocates=None)
def _failure(reply: Any) -> int: ...


@cpp("snakehead::sqlite3::message", raises=False, allocates=None)
def _message(reply: Any) -> str: ...


@cpp("snakehead::sqlite3::left", raises=False, allocates=None)
def _number(reply: Any) -> int: ...


@cpp("snakehead::sqlite3::made", raises=False, allocates=None)
def _made(reply: Any) -> Any: ...


@cpp("snakehead::sqlite3::open", raises=False, waits=True, allocates="allocates a connection")
def _open(path: str, timeout: float, uri: bool) -> Any: ...


@cpp("snakehead::sqlite3::close", raises=False, waits=True, allocates=None)
def _close(connection: Any) -> None: ...


@cpp("snakehead::sqlite3::exec", raises=False, waits=True, allocates="allocates a reply")
def _exec(connection: Any, sql: str) -> Any: ...


@cpp("snakehead::sqlite3::script", raises=False, waits=True, allocates="allocates a reply")
def _script(connection: Any, sql: str) -> Any: ...


@cpp("snakehead::sqlite3::prepare", raises=False, waits=True, allocates="allocates a statement")
def _prepare(connection: Any, sql: str) -> Any: ...


@cpp("snakehead::sqlite3::step", raises=False, waits=True, allocates="allocates a reply")
def _step(statement: Any) -> Any: ...


@cpp("snakehead::sqlite3::reset", raises=False, waits=True, allocates=None)
def _reset(statement: Any) -> None: ...


@cpp("snakehead::sqlite3::bind", raises=False, waits=True, allocates="allocates a reply")
def _bind(statement: Any, position: int, value: Any) -> Any: ...


@cpp("snakehead::sqlite3::column", raises=False, waits=True, allocates="allocates a value")
def _column(statement: Any, i: int) -> Any: ...


@cpp("snakehead::sqlite3::undecodable", raises=False, waits=True, allocates="allocates a str")
def _undecodable(statement: Any) -> str: ...


@cpp("snakehead::sqlite3::busy", raises=False, waits=True, allocates=None)
def _busy(statement: Any) -> bool: ...


@cpp("snakehead::sqlite3::column_count", raises=False, waits=True, allocates=None)
def _column_count(statement: Any) -> int: ...


@cpp("snakehead::sqlite3::parameter_count", raises=False, waits=True, allocates=None)
def _parameter_count(statement: Any) -> int: ...


@cpp("snakehead::sqlite3::column_name", raises=False, waits=True, allocates="allocates a str")
def _column_name(statement: Any, i: int) -> str: ...


@cpp("snakehead::sqlite3::parameter_name", raises=False, waits=True, allocates="allocates a str")
def _parameter_name(statement: Any, i: int) -> str: ...


@cpp("snakehead::sqlite3::figure", raises=False, waits=True, allocates=None)
def _figure(connection: Any, which: int) -> int: ...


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
_SQL_LENGTH: Final = 4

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


class _Statement:
    def __init__(self, handle: Any, flags: int) -> None:
        self.handle: Any = handle
        self.is_dml: bool = flags & 1 != 0
        self.readonly: bool = flags & 2 != 0


class Cursor:
    """SQLite database cursor class."""

    def __init__(self, connection: Connection, /) -> None:
        connection._check_thread()
        self.connection: Connection = connection
        self.arraysize: int = 1
        self.rowcount: int = -1
        self.lastrowid: int | None = None
        self.description: tuple[Any, ...] | None = None
        self._statement: _Statement | None = None
        self._closed: bool = False

    def _check(self) -> None:
        if self._closed:
            raise ProgrammingError("Cannot operate on a closed cursor.")
        self.connection._check_thread()
        self.connection._check_open()

    def _drop(self) -> None:
        statement = self._statement
        if statement is not None:
            _reset(statement.handle)
            self._statement = None

    def _bind_one(self, statement: _Statement, position: int, value: Any) -> None:
        reply = _bind(statement.handle, position, value)
        _check(reply)
        trouble = _number(reply)
        if trouble == 0:
            return
        if trouble == 1:
            raise ProgrammingError(f"Error binding parameter {position}: type '{type(value).__name__}' is not supported")
        if trouble == 2:
            raise OverflowError("Python int too large to convert to SQLite INTEGER")
        raise OverflowError("string longer than INT_MAX bytes" if trouble == 3 else "BLOB longer than INT_MAX bytes")

    def _bind_all(self, statement: _Statement, parameters: Any) -> None:
        handle = statement.handle
        needed = _parameter_count(handle)
        if isinstance(parameters, dict):
            for i in range(1, needed + 1):
                name = _parameter_name(handle, i)
                if not name:
                    raise ProgrammingError(f"Binding {i} has no name, but you supplied a "
                                           "dictionary (which has only names).")
                if name[1:] not in parameters:
                    raise ProgrammingError(f"You did not supply a value for binding parameter :{name[1:]}.")
                self._bind_one(statement, i, parameters[name[1:]])
            return
        if not isinstance(parameters, (tuple, list)):
            raise ProgrammingError("parameters are of unsupported type")
        supplied = len(parameters)
        if supplied != needed:
            raise ProgrammingError("Incorrect number of bindings supplied. The current "
                                   f"statement uses {needed}, and there are {supplied} supplied.")
        i = 0
        for value in parameters:
            i += 1
            name = _parameter_name(handle, i)
            if name and name[0] != "?":
                raise ProgrammingError(f"Binding {i} ('{name}') is a named parameter, but you "
                                       "supplied a sequence which requires nameless (qmark) placeholders.")
            self._bind_one(statement, i, value)

    def _run(self, sql: str, sets: Any, many: bool) -> None:
        self._check()
        connection = self.connection
        self.description = None
        self._drop()
        try:
            statement = connection._statement_of(sql)
            if many and statement.readonly:
                raise ProgrammingError("executemany() can only execute DML statements.")
            self._statement = statement
            _reset(statement.handle)
            self.rowcount = 0 if statement.is_dml else -1
            # We start a transaction implicitly before a DML statement.
            # SELECT is the only exception. See #9924.
            connection._see_level()
            level = connection._level
            if level is not None and statement.is_dml and not connection.in_transaction:
                _check(_exec(connection._handle, "BEGIN " + level))
            row = False
            for parameters in sets:
                self._bind_all(statement, parameters)
                reply = _step(statement.handle)
                _check(reply)
                row = _number(reply) == 1
                if self.description is None:
                    columns = _column_count(statement.handle)
                    if columns > 0:
                        self.description = tuple([(_column_name(statement.handle, i), None, None, None, None, None, None)
                                                  for i in range(columns)])
                if not row:
                    if statement.is_dml:
                        self.rowcount += _figure(connection._handle, _CHANGES)
                    _reset(statement.handle)
            if not many:
                self.lastrowid = _figure(connection._handle, _LAST_ROWID)
            if not row:
                self._statement = None
        except BaseException:
            self._drop()
            self.rowcount = -1
            raise

    def execute(self, sql: str, parameters: Any = (), /) -> Cursor:
        """Executes an SQL statement."""
        self._run(sql, [parameters], False)
        return self

    def executemany(self, sql: str, seq_of_parameters: Any, /) -> Cursor:
        """Repeatedly executes an SQL statement."""
        self._run(sql, seq_of_parameters, True)
        return self

    def executescript(self, sql_script: str, /) -> Cursor:
        """Executes multiple SQL statements at once."""
        self._check()
        if "\0" in sql_script:
            raise ValueError("embedded null character")
        connection = self.connection
        if len(sql_script.encode()) > _figure(connection._handle, _SQL_LENGTH):
            raise DataError("query string is too large")
        # Commit if needed
        if connection.in_transaction:
            _check(_exec(connection._handle, "COMMIT"))
        _check(_script(connection._handle, sql_script))
        return self

    def fetchone(self) -> tuple[Any, ...] | None:
        """Fetches one row from the resultset."""
        self._check()
        statement = self._statement
        if statement is None:
            return None
        handle = statement.handle
        row: tuple[Any, ...] = tuple([_column(handle, i) for i in range(_column_count(handle))])
        trouble = _undecodable(handle)
        if trouble:
            raise OperationalError(trouble)
        reply = _step(handle)
        if _failure(reply) != 0:
            self._drop()
            _check(reply)
        if _number(reply) == 0:
            if statement.is_dml:
                self.rowcount = _figure(self.connection._handle, _CHANGES)
            self._drop()
        return row

    def fetchmany(self, size: int | None = None) -> list[tuple[Any, ...]]:
        """Fetches several rows from the resultset.

          size
            The default value is set by the Cursor.arraysize attribute.
        """
        left = self.arraysize if size is None else size
        rows: list[tuple[Any, ...]] = []
        while left > 0:
            row: tuple[Any, ...] | None = self.fetchone()
            if row is None:
                break
            rows.append(row)
            left -= 1
        return rows

    def fetchall(self) -> list[tuple[Any, ...]]:
        """Fetches all rows from the resultset."""
        rows: list[tuple[Any, ...]] = []
        while True:
            row: tuple[Any, ...] | None = self.fetchone()
            if row is None:
                return rows
            rows.append(row)

    def __iter__(self) -> Iterator[tuple[Any, ...]]:
        while True:
            row: tuple[Any, ...] | None = self.fetchone()
            if row is None:
                return
            yield row

    def __next__(self) -> tuple[Any, ...]:
        row: tuple[Any, ...] | None = self.fetchone()
        if row is None:
            raise StopIteration
        return row

    def close(self) -> None:
        """Closes the cursor."""
        self.connection._check_thread()
        self.connection._check_open()
        self._drop()
        self._closed = True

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
        self._level: str | None = _level_of(isolation_level)
        self.isolation_level: str | None = self._level
        self._same_thread: bool = check_same_thread
        self._thread: int = _get_ident()
        self._cache: dict[str, Any] = {}
        self._cache_size: int = cached_statements
        if "\0" in database:
            raise ValueError("embedded null byte")
        reply = _open(database, timeout, uri)
        _check(reply)
        self._handle: Any = _made(reply)
        self._is_open: bool = True

    def _check_thread(self) -> None:
        if self._same_thread and _get_ident() != self._thread:
            raise ProgrammingError("SQLite objects created in a thread can only be used in that same thread. "
                                   f"The object was created in thread id {self._thread} and this is thread id "
                                   f"{_get_ident()}.")

    def _check_open(self) -> None:
        if not self._is_open:
            raise ProgrammingError("Cannot operate on a closed database.")

    def _statement_of(self, sql: str) -> _Statement:
        """the statement of an SQL text: the one kept, unless another cursor is in the middle of it"""
        kept = self._cache.pop(sql, None)
        if kept is not None:
            self._cache[sql] = kept   # (the one used last is the last)
            if not _busy(kept.handle):
                return kept
        if len(sql.encode()) > _figure(self._handle, _SQL_LENGTH):
            raise DataError("query string is too large")
        if "\0" in sql:
            raise ProgrammingError("the query contains a null character")
        reply = _prepare(self._handle, sql)
        _check(reply)
        flags = _number(reply)
        if flags < 0:
            raise ProgrammingError("You can only execute one statement at a time.")
        statement = _Statement(_made(reply), flags)
        if kept is None and self._cache_size > 0:
            if len(self._cache) >= self._cache_size:
                for oldest in self._cache:
                    break
                del self._cache[oldest]
            self._cache[sql] = statement
        return statement

    def _see_level(self) -> None:
        """what a store into isolation_level does in CPython, done at the connection's next use"""
        level = _level_of(self.isolation_level)
        if level != self._level:
            self._level = level
            if level is None and self.in_transaction:
                # Execute a COMMIT to re-enable autocommit mode
                _check(_exec(self._handle, "COMMIT"))

    @property
    def in_transaction(self) -> bool:
        self._check_open()
        return _figure(self._handle, _NO_TRANSACTION) == 0

    @property
    def total_changes(self) -> int:
        self._check_open()
        return _figure(self._handle, _TOTAL_CHANGES)

    def cursor(self) -> Cursor:
        """Return a cursor for the connection."""
        self._check_thread()
        self._check_open()
        return Cursor(self)

    def execute(self, sql: str, parameters: Any = (), /) -> Cursor:
        """Executes an SQL statement."""
        return self.cursor().execute(sql, parameters)

    def executemany(self, sql: str, parameters: Any, /) -> Cursor:
        """Repeatedly executes an SQL statement."""
        return self.cursor().executemany(sql, parameters)

    def executescript(self, sql_script: str, /) -> Cursor:
        """Executes multiple SQL statements at once."""
        return self.cursor().executescript(sql_script)

    def commit(self) -> None:
        """Commit any pending transaction to the database.

        If there is no open transaction, this method is a no-op.
        """
        self._check_thread()
        if self.in_transaction:
            _check(_exec(self._handle, "COMMIT"))

    def rollback(self) -> None:
        """Roll back to the start of any pending transaction.

        If there is no open transaction, this method is a no-op.
        """
        self._check_thread()
        if self.in_transaction:
            _check(_exec(self._handle, "ROLLBACK"))

    def close(self) -> None:
        """Close the database connection.

        Any pending transaction is not committed implicitly.
        """
        self._check_thread()
        self._cache = {}
        if self._is_open:
            self._is_open = False
            _close(self._handle)

    def __enter__(self) -> Connection:
        """Called when the connection is used as a context manager.

        Returns itself as a convenience to the caller.
        """
        self._check_open()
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

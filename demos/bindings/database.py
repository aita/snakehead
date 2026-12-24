# SPDX-License-Identifier: MIT
"""SQLite: a table filled and queried with prepared statements, rows given to a callback, and a
function of the program's called from SQL."""

from types import TracebackType
from typing import Annotated, Any, TypeAlias

from _sqlite import ffi, lib

Value: TypeAlias = int | float | str | bytes | None
Statement: TypeAlias = Annotated[ffi.CData, "sqlite3_stmt *"]

class DatabaseError(Exception):
    pass


class Rows:
    """What on_row, which C calls, is given: its state, a handle's object."""

    def __init__(self) -> None:
        self.found: list[list[str]] = []


@ffi.def_extern()
def on_row(arg: Any, n: int, values: Any, names: Any) -> int:
    rows: object = ffi.from_handle(arg)
    if isinstance(rows, Rows):
        rows.found.append([ffi.string(values[i]).decode() if values[i] != ffi.NULL else "NULL" for i in range(n)])
    return 0


@ffi.def_extern()
def triple(context: Any, n: int, args: Any) -> None:
    lib.sqlite3_result_int64(context, 3 * lib.sqlite3_value_int64(args[0]))


class Database:
    """A connection; `with` closes it."""

    def __init__(self, path: str) -> None:
        out = ffi.new("sqlite3 **")
        code = lib.sqlite3_open(path.encode(), out)
        self.db = out[0]
        self.check(code)

    def __enter__(self) -> "Database":
        return self

    def __exit__(self, kind: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> None:
        lib.sqlite3_close(self.db)

    def check(self, code: int) -> None:
        if code not in (lib.SQLITE_OK, lib.SQLITE_ROW, lib.SQLITE_DONE):
            raise DatabaseError(ffi.string(lib.sqlite3_errmsg(self.db)).decode())

    def script(self, sql: str) -> list[list[str]]:
        """Any number of statements; their rows as text."""
        rows = Rows()
        handle = ffi.new_handle(rows)
        self.check(lib.sqlite3_exec(self.db, sql.encode(), lib.on_row, handle, ffi.NULL))
        return rows.found

    def query(self, sql: str, *values: Value) -> list[list[Value]]:
        out = ffi.new("sqlite3_stmt **")
        self.check(lib.sqlite3_prepare_v2(self.db, sql.encode(), -1, out, ffi.NULL))
        statement = out[0]
        rows: list[list[Value]] = []
        try:
            for i, value in enumerate(values, 1):
                self.check(bind(statement, i, value))
            while True:
                code = lib.sqlite3_step(statement)
                self.check(code)
                if code == lib.SQLITE_DONE:
                    return rows
                rows.append([column(statement, i) for i in range(lib.sqlite3_column_count(statement))])
        finally:
            lib.sqlite3_finalize(statement)


def bind(statement: Statement, i: int, value: Value) -> int:
    if value is None:
        code = lib.sqlite3_bind_null(statement, i)
    elif isinstance(value, int):
        code = lib.sqlite3_bind_int64(statement, i, value)
    elif isinstance(value, float):
        code = lib.sqlite3_bind_double(statement, i, value)
    elif isinstance(value, str):
        text = value.encode()
        code = lib.sqlite3_bind_text(statement, i, text, len(text), lib.SQLITE_TRANSIENT)
    else:
        code = lib.sqlite3_bind_blob(statement, i, value, len(value), lib.SQLITE_TRANSIENT)
    return int(code)


def column(statement: Statement, i: int) -> Value:
    value: Value = None
    kind = lib.sqlite3_column_type(statement, i)
    if kind == lib.SQLITE_INTEGER:
        value = lib.sqlite3_column_int64(statement, i)
    elif kind == lib.SQLITE_FLOAT:
        value = lib.sqlite3_column_double(statement, i)
    elif kind == lib.SQLITE_TEXT:
        value = ffi.string(lib.sqlite3_column_text(statement, i)).decode()
    elif kind == lib.SQLITE_BLOB:
        value = ffi.buffer(lib.sqlite3_column_blob(statement, i), lib.sqlite3_column_bytes(statement, i))[:]
    return value


def main() -> None:
    people: list[tuple[str, float | None, bytes | None]] = [
        ("ann", 1.5, b"\x00\x01"),
        ("bob", None, None),
        ("ren\u00e9", 2.25, b"raw"),
    ]
    with Database(":memory:") as db:
        db.script("create table people(id integer primary key, name text, height real, data blob)")
        for name, height, data in people:
            db.query("insert into people(name, height, data) values (?, ?, ?)", name, height, data)
        for row in db.query("select * from people where id > ? order by id", 0):
            print(row)
        print(db.script("select name, height from people; select count(*) from people"))
        db.check(lib.sqlite3_create_function(db.db, b"triple", 1, lib.SQLITE_UTF8, ffi.NULL, lib.triple, ffi.NULL, ffi.NULL))
        print(db.query("select triple(id) from people"))
        for wrong in ["select age from people", "selec"]:
            try:
                db.query(wrong)
            except DatabaseError as e:
                print("error:", e)


if __name__ == "__main__":
    main()

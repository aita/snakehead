# SPDX-License-Identifier: MIT
"""SQLite as a cffi module, _sqlite, with two functions of the program's that it calls."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    #define SQLITE_OK ...
    #define SQLITE_ROW ...
    #define SQLITE_DONE ...
    #define SQLITE_INTEGER ...
    #define SQLITE_FLOAT ...
    #define SQLITE_TEXT ...
    #define SQLITE_BLOB ...
    #define SQLITE_UTF8 ...

    typedef ... sqlite3;
    typedef ... sqlite3_stmt;
    typedef ... sqlite3_context;
    typedef ... sqlite3_value;
    typedef long long sqlite3_int64;
    typedef void (*sqlite3_destructor_type)(void *);
    static const sqlite3_destructor_type SQLITE_TRANSIENT;

    int sqlite3_open(const char *filename, sqlite3 **ppDb);
    int sqlite3_close(sqlite3 *db);
    const char *sqlite3_errmsg(sqlite3 *db);
    int sqlite3_exec(sqlite3 *db, const char *sql, int (*callback)(void *, int, char **, char **), void *arg, char **errmsg);
    int sqlite3_prepare_v2(sqlite3 *db, const char *sql, int nByte, sqlite3_stmt **ppStmt, const char **pzTail);
    int sqlite3_bind_int64(sqlite3_stmt *s, int i, sqlite3_int64 v);
    int sqlite3_bind_double(sqlite3_stmt *s, int i, double v);
    int sqlite3_bind_text(sqlite3_stmt *s, int i, const char *text, int n, sqlite3_destructor_type d);
    int sqlite3_bind_blob(sqlite3_stmt *s, int i, const void *data, int n, sqlite3_destructor_type d);
    int sqlite3_bind_null(sqlite3_stmt *s, int i);
    int sqlite3_step(sqlite3_stmt *s);
    int sqlite3_finalize(sqlite3_stmt *s);
    int sqlite3_column_count(sqlite3_stmt *s);
    int sqlite3_column_type(sqlite3_stmt *s, int i);
    sqlite3_int64 sqlite3_column_int64(sqlite3_stmt *s, int i);
    double sqlite3_column_double(sqlite3_stmt *s, int i);
    const unsigned char *sqlite3_column_text(sqlite3_stmt *s, int i);
    const void *sqlite3_column_blob(sqlite3_stmt *s, int i);
    int sqlite3_column_bytes(sqlite3_stmt *s, int i);
    int sqlite3_create_function(sqlite3 *db, const char *name, int nArg, int rep, void *app,
        void (*xFunc)(sqlite3_context *, int, sqlite3_value **),
        void (*xStep)(sqlite3_context *, int, sqlite3_value **), void (*xFinal)(sqlite3_context *));
    sqlite3_int64 sqlite3_value_int64(sqlite3_value *v);
    void sqlite3_result_int64(sqlite3_context *c, sqlite3_int64 v);

    extern "Python" void triple(sqlite3_context *, int, sqlite3_value **);
    extern "Python" int on_row(void *, int, char **, char **);
""")
ffibuilder.set_source("_sqlite", "#include <sqlite3.h>", libraries=["sqlite3"])

if __name__ == "__main__":
    ffibuilder.compile(verbose=False)

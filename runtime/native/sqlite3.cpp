// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime: sqlite3 over the C library (stdlib/sqlite3.py; docs/design/native-libs.md). Built
// only for a program that imports sqlite3.
//
// Which SQLite call each step makes, the test for a second statement, the types a parameter may have and the
// messages are those of CPython 3.14's Modules/_sqlite (statement.c, cursor.c, connection.c, util.c).
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (runtime/LICENSE-CPYTHON in this repository). Changes: C++;
// one SQLite call a function, the cursor's and the connection's logic in Python; an error is a reply that the
// Python module raises.
//
// A connection and its statements are used by one thread at a time: each call holds the connection's
// lock, also while it copies what SQLite points to.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <atomic>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>
#include <vector>

#include <sqlite3.h>

#if defined(SNAKEHEAD_GC_CONSERVATIVE)
#include "snakehead/gc/conservative.hpp"
#endif
#include "snakehead/os.hpp"
#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::sqlite3 {

namespace {

using native::Failure;
using native::Reply;
using native::Resource;

// The thread, by an address of its own
thread_local const char this_one = 0;

// A call of a function of the program's, which SQLite is in: what the call is given, and where its result goes.
struct Call {
    sqlite3_context* to;
    int count;
    sqlite3_value** values;
    Call* outer;
};

struct Statement;
struct Connection {
    ::sqlite3* db = nullptr;   // null once closed
    os::mutex lock;
    // Under `lock`, which the thread that `inside` names holds: it is in a call of the program's, and may use the connection.
    std::atomic<const char*> inside = nullptr;
    std::atomic<bool> functions = false;   // whether the program defined one
    const Calls* calls = nullptr;
    Call* call = nullptr;
    std::int64_t aggregates = 0;   // how many have begun: the last one's number
    os::mutex python;   // hold()'s, which sqlite3.py's cursors and cache are changed under; taken before `lock`
    // under a lock of their own, held for a moment only: a finalizer does not wait for `lock`, which another
    // thread may hold through a long call. `live`: the statements there are, which close() finalizes, as
    // SQLite keeps the file open for them. `dropped`: those the collector found dropped, for the next call.
    os::mutex statements_lock;
    std::unordered_set<Statement*> live;
    std::vector<sqlite3_stmt*> dropped;

    // Whether there was one.
    bool finalize_dropped()
    {
        std::vector<sqlite3_stmt*> all;
        {
            const std::lock_guard<os::mutex> hold(statements_lock);
            all.swap(dropped);
        }
        for (sqlite3_stmt* const st : all)
            (void)sqlite3_finalize(st);
        return !all.empty();
    }
    ~Connection()
    {
        finalize_dropped();
        (void)sqlite3_close_v2(db);
    }
};

// A connection's lock, which a thread in a call of SQLite's has already.
class Locked {
public:
    explicit Locked(Connection& c, bool wait = true) : c_(c), taken_(c.inside.load(std::memory_order_relaxed) != &this_one)
    {
        if (!taken_)
            return;
        if (wait)
            c.lock.lock();
        else
            has_ = taken_ = c.lock.try_lock();
    }
    ~Locked()
    {
        if (taken_)
            c_.lock.unlock();
    }
    Locked(const Locked&) = delete;
    Locked& operator=(const Locked&) = delete;
    bool has() const { return has_; }

private:
    Connection& c_;
    bool taken_;
    bool has_ = true;
};

// The program's functions may be called from here to the end of the scope (under the connection's lock).
class Callable {
public:
    Callable(Connection& c, const Calls& calls) : c_(c), outer_(std::exchange(c.calls, &calls)) {}
    ~Callable() { c_.calls = outer_; }
    Callable(const Callable&) = delete;
    Callable& operator=(const Callable&) = delete;

private:
    Connection& c_;
    const Calls* outer_;
};

struct Statement {
    std::shared_ptr<Connection> of;
    sqlite3_stmt* st = nullptr;   // null for an SQL text with no statement in it, and once the connection is closed
    std::string message;   // of the call that failed last, with its code
    int code = 0;
    int status = 0;   // the last step's: 1 a row, which is not read yet, 0 the end, -1 an error
    int undecodable = -1;   // a TEXT column of the row read last that is no UTF-8
};
using Held = std::shared_ptr<Connection>;

// Every connection of the program's, for tidy(). (Never destroyed: a finalizer may run at the exit.)
struct Connections {
    os::mutex lock;
    std::vector<std::weak_ptr<Connection>> all;
};
Connections& connections()
{
    static auto* const it = new Connections;
    return *it;
}

void release_connection(void* p) noexcept { delete static_cast<Held*>(p); }
void release_statement(void* p) noexcept
{
    auto* const s = static_cast<Statement*>(p);
    {
        const std::lock_guard<os::mutex> hold(s->of->statements_lock);
        s->of->live.erase(s);
        if (s->st != nullptr)
            s->of->dropped.push_back(s->st);
    }
    delete s;   // (with the connection, where this was the last of it)
}


constexpr const char* closed_message = "Cannot operate on a closed database.";

// What a call gives back, in C++'s memory: no heap object is made under Blocked. `value`: a number of the
// call's own, or with a failure SQLite's extended code.
struct Outcome {
    Failure failure = Failure::none;
    std::int64_t value = 0;
    std::string message;

    void fail(int code, const char* text)
    {
        failure = (code & 0xff) == SQLITE_NOMEM ? Failure::memory_error : Failure::module_error;
        value = code;
        message = text != nullptr ? text : "";
    }
    void fail(::sqlite3* db)
    {
        if (db != nullptr)
            fail(sqlite3_extended_errcode(db), sqlite3_errmsg(db));
        else   // (another thread closed it meanwhile)
            fail(SQLITE_MISUSE, closed_message);
    }
};

Any reply(const Outcome& o, void* made = nullptr, void (*release)(void*) noexcept = nullptr, std::size_t bytes = 0, std::string_view rest = {})
{
    const str message(o.message);
    const snakehead::bytes data(rest);
    Resource* resource = nullptr;
    if (made != nullptr) {
        resource = make<Resource>();
        resource->p = made;
        resource->release = release;
        resource->bytes = bytes;
        ffi::detail::outside_taken(bytes);
    }
    auto* const r = make<Reply>();
    r->failure = o.failure;
    r->left = o.value;
    r->message = snakehead::stored_new(r, message);
    r->data = snakehead::stored_new(r, data);
    r->made = snakehead::stored_new(r, resource);
    return Any::of_object(&Reply::descriptor, r);
}

// f(the connection or the statement) in a call that may be long: the object kept, the others free to
// stop the world, the connection's lock held. False: it is another object, a TypeError raised.
template <class F>
bool in_connection(const Any& connection, F&& f)
{
    Resource* const resource = native::resource_of(connection, &release_connection);
    if (resource == nullptr)
        return false;
    const shadow::Kept<Resource*> kept(resource);
    Connection& c = **static_cast<Held*>(resource->p);
    const threading::Blocked waiting;
    const Locked hold(c);
    c.finalize_dropped();
    f(c);
    return true;
}
template <class F>
bool in_statement(const Any& statement, F&& f)
{
    Resource* const resource = native::resource_of(statement, &release_statement);
    if (resource == nullptr)
        return false;
    const shadow::Kept<Resource*> kept(resource);
    auto& s = *static_cast<Statement*>(resource->p);
    const threading::Blocked waiting;
    const Locked hold(*s.of);
    f(s);
    return true;
}

// The same for a call that is never long: the lock taken without telling the collector, where it is free.
template <class F>
bool in_statement_briefly(const Any& statement, F&& f)
{
    Resource* const resource = native::resource_of(statement, &release_statement);
    if (resource == nullptr)
        return false;
    auto& s = *static_cast<Statement*>(resource->p);
    if (const Locked hold(*s.of, false); hold.has()) {
        f(s);
        return true;
    }
    return in_statement(statement, f);
}

// What went wrong in a statement's call, kept for error(); -1.
int failed(Statement& s)
{
    s.code = s.of->db != nullptr ? sqlite3_extended_errcode(s.of->db) : SQLITE_MISUSE;
    s.message = s.of->db != nullptr ? sqlite3_errmsg(s.of->db) : closed_message;
    return -1;
}

// The first character of `sql` that is no white space and in no comment, or null.
const char* first_word(const char* sql)
{
    for (const char* p = sql; *p != '\0'; ++p) {
        if (*p == ' ' || *p == '\t' || *p == '\f' || *p == '\n' || *p == '\r')
            continue;
        if (*p == '-' && p[1] == '-') {
            for (p += 2; *p != '\0' && *p != '\n'; ++p) {
            }
            if (*p == '\0')
                return nullptr;
            continue;
        }
        if (*p == '/' && p[1] == '*') {
            for (p += 2; *p != '\0' && (*p != '*' || p[1] != '/'); ++p) {
            }
            if (*p == '\0')
                return nullptr;
            ++p;
            continue;
        }
        return p;
    }
    return nullptr;
}

bool changes_data(const char* sql)
{
    const char* const p = first_word(sql);
    return p != nullptr && (sqlite3_strnicmp(p, "insert", 6) == 0 || sqlite3_strnicmp(p, "update", 6) == 0
                            || sqlite3_strnicmp(p, "delete", 6) == 0 || sqlite3_strnicmp(p, "replace", 7) == 0);
}

bool valid_utf8(std::string_view s)
{
    const auto at = [&](std::size_t i) { return static_cast<unsigned char>(s[i]); };
    for (std::size_t i = 0; i < s.size();) {
        const unsigned char c = at(i);
        const std::size_t more = c < 0x80 ? 0 : c >= 0xC2 && c <= 0xDF ? 1 : c >= 0xE0 && c <= 0xEF ? 2 : c >= 0xF0 && c <= 0xF4 ? 3 : 4;
        if (more == 4 || i + more >= s.size())
            return false;
        // (no overlong form, no surrogate, nothing past U+10FFFF)
        if ((c == 0xE0 && at(i + 1) < 0xA0) || (c == 0xED && at(i + 1) > 0x9F) || (c == 0xF0 && at(i + 1) < 0x90) || (c == 0xF4 && at(i + 1) > 0x8F))
            return false;
        for (std::size_t k = 1; k <= more; ++k)
            if ((at(i + k) & 0xC0) != 0x80)
                return false;
        i += more + 1;
    }
    return true;
}

}  // namespace

Any open(const str& path, double timeout, bool uri)
{
    Outcome o;
    const std::string name(path.view());
    const Held c(new (std::nothrow) Connection);
    if (c == nullptr)
        o.fail(SQLITE_NOMEM, "");
    else {
        const threading::Blocked waiting;
        // (NOMUTEX: every call of SQLite's is under `lock`, but interrupt()'s, which needs none)
        const int rc = sqlite3_open_v2(name.c_str(), &c->db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | (uri ? SQLITE_OPEN_URI : 0), nullptr);
        if (rc == SQLITE_OK)
            (void)sqlite3_busy_timeout(c->db, timeout * 1000 >= INT_MAX ? INT_MAX : timeout > 0 ? static_cast<int>(timeout * 1000) : 0);
        else if (c->db == nullptr)
            o.fail(SQLITE_NOMEM, "");
        else
            o.fail(c->db);
    }
    auto* const held = o.failure == Failure::none ? new (std::nothrow) Held(c) : nullptr;
    if (held != nullptr) {
        Connections& cs = connections();
        const std::lock_guard<os::mutex> hold(cs.lock);
        std::erase_if(cs.all, [](const std::weak_ptr<Connection>& w) { return w.expired(); });
        cs.all.push_back(c);
    }
    if (held != nullptr)
        return reply(o, held, &release_connection, 64 * 1024);
    if (o.failure == Failure::none)
        o.fail(SQLITE_NOMEM, "");
    return reply(o);
}

void close(const Any& connection)
{
    in_connection(connection, [](Connection& c) {
        {
            const std::lock_guard<os::mutex> hold(c.statements_lock);
            for (Statement* const s : c.live)
                c.dropped.push_back(std::exchange(s->st, nullptr));
        }
        c.finalize_dropped();
        ::sqlite3* db = nullptr;
        {
            const std::lock_guard<os::mutex> hold(c.statements_lock);   // (interrupt()'s)
            db = std::exchange(c.db, nullptr);
        }
        (void)sqlite3_close_v2(db);
    });
}

Any exec(const Any& connection, const str& sql)
{
    Outcome o;
    const std::string text(sql.view());
    if (!in_connection(connection, [&](Connection& c) {
        sqlite3_stmt* st = nullptr;
        int rc = c.db == nullptr ? SQLITE_MISUSE : sqlite3_prepare_v2(c.db, text.c_str(), static_cast<int>(text.size()) + 1, &st, nullptr);
        if (rc == SQLITE_OK) {
            (void)sqlite3_step(st);
            rc = sqlite3_finalize(st);
        }
        if (rc != SQLITE_OK)
            o.fail(c.db);
    }))
        return Any();
    return reply(o);
}

// Each statement of `sql`. The reply's data, where one fails: the text from it on.
Any script(const Any& connection, const str& sql, const Calls& calls)
{
    Outcome o;
    std::string rest;
    const std::string text(sql.view());
    if (!in_connection(connection, [&](Connection& c) {
        const Callable callable(c, calls);
        const char* at = text.c_str();
        while (o.failure == Failure::none) {
            sqlite3_stmt* st = nullptr;
            const char* tail = nullptr;
            const std::size_t left = text.size() - static_cast<std::size_t>(at - text.c_str());
            int rc = c.db == nullptr ? SQLITE_MISUSE : sqlite3_prepare_v2(c.db, at, static_cast<int>(left) + 1, &st, &tail);
            if (rc == SQLITE_OK) {
                do
                    rc = sqlite3_step(st);
                while (rc == SQLITE_ROW);
                rc = sqlite3_finalize(st);
            }
            if (rc != SQLITE_OK) {
                o.fail(c.db);
                rest = at;
            }
            else if (*tail == '\0')
                break;
            at = tail;
        }
    }))
        return Any();
    return reply(o, nullptr, nullptr, 0, rest);
}

// Stops the connection's call that another thread is in, whose lock it does not wait for.
void interrupt(const Any& connection)
{
    Resource* const resource = native::resource_of(connection, &release_connection);
    if (resource == nullptr)
        return;
    Connection& c = **static_cast<Held*>(resource->p);
    const std::lock_guard<os::mutex> hold(c.statements_lock);
    if (c.db != nullptr)
        sqlite3_interrupt(c.db);
}

// A limit of the connection, which `value` changes unless it is negative; -1: no such limit.
Int limit(const Any& connection, Int category, Int value)
{
    int out = -1;
    in_connection(connection, [&](Connection& c) {
        if (c.db != nullptr)
            out = sqlite3_limit(c.db, static_cast<int>(category.value()), static_cast<int>(value.value()));
    });
    return Int(std::int64_t{out});
}

// The statement of `sql`, or value -1: there is a second one. value: 1 for an INSERT, UPDATE, DELETE or
// REPLACE, 2 more where it only reads.
Any prepare(const Any& connection, const str& sql)
{
    Outcome o;
    const std::string text(sql.view());
    Resource* const resource = native::resource_of(connection, &release_connection);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept(resource);
    std::unique_ptr<Statement> s(new (std::nothrow) Statement);
    if (s == nullptr) {
        o.fail(SQLITE_NOMEM, "");
        return reply(o);
    }
    s->of = *static_cast<Held*>(resource->p);
    in_connection(connection, [&](Connection& c) {
        const char* tail = nullptr;
        if (c.db == nullptr || sqlite3_prepare_v2(c.db, text.c_str(), static_cast<int>(text.size()) + 1, &s->st, &tail) != SQLITE_OK)
            o.fail(c.db);
        else if (first_word(tail) != nullptr) {
            (void)sqlite3_finalize(s->st);
            s->st = nullptr;
            o.value = -1;
        }
        else {
            o.value = (changes_data(text.c_str()) ? 1 : 0) + (sqlite3_stmt_readonly(s->st) != 0 ? 2 : 0);
            const std::lock_guard<os::mutex> hold(c.statements_lock);
            c.live.insert(s.get());
        }
    });
    if (o.failure != Failure::none || o.value < 0)
        return reply(o);
    return reply(o, s.release(), &release_statement, 2 * 1024);
}

namespace {
void step_held(Statement& s)
{
    s.undecodable = -1;
    if (s.st == nullptr && s.of->db != nullptr) {
        s.status = 0;
        return;
    }
    const int rc = s.st == nullptr ? SQLITE_MISUSE : sqlite3_step(s.st);
    s.status = rc == SQLITE_ROW ? 1 : rc == SQLITE_DONE ? 0 : failed(s);
}
}  // namespace

// 1 for a row, 0 at the end, -1 for an error, which error() has.
Int step(const Any& statement, const Calls& calls)
{
    int out = 0;
    in_statement(statement, [&](Statement& s) {
        const Callable callable(*s.of, calls);
        step_held(s);
        out = s.status;
    });
    return Int(std::int64_t{out});
}
// The same of the last step made, next()'s too.
Int status(const Any& statement)
{
    int out = 0;
    in_statement_briefly(statement, [&](Statement& s) { out = s.status; });
    return Int(std::int64_t{out});
}

// The reply of the statement's call that failed last.
Any error(const Any& statement)
{
    Outcome o;
    if (!in_statement_briefly(statement, [&](Statement& s) { o.fail(s.code, s.message.c_str()); }))
        return Any();
    return reply(o);
}

// (SQLite ends the aggregates of a statement that is left in the middle of its rows here)
void reset(const Any& statement, const Calls& calls)
{
    Resource* const resource = native::resource_of(statement, &release_statement);
    if (resource == nullptr)
        return;
    const auto done = [&](Statement& s) {
        const Callable callable(*s.of, calls);
        (void)sqlite3_reset(s.st);
    };
    if (static_cast<Statement*>(resource->p)->of->functions.load(std::memory_order_relaxed))
        in_statement(statement, done);
    else
        in_statement_briefly(statement, done);
}

namespace {
// A value of the program's for SQLite, copied out of the heap.
struct Given {
    enum { null, integer, real, text, blob } is = null;
    std::int64_t number = 0;
    double value = 0;
    std::string bytes;
    // 0, or why SQLite has no place for it: 1 its type, 2 an int past 64 bits, 3 and 4 a str or bytes past INT_MAX,
    // 5 a str with a surrogate.
    int trouble = 0;

    explicit Given(const Any& v)
    {
        const Descriptor* const type = v.type();
        if (v.is_none())
            return;
        if (v.kind() == Kind::Str) {
            is = text;
            bytes = str::of_object(static_cast<StrObject*>(v.object())).view();
            trouble = bytes.size() > INT_MAX ? 3 : valid_utf8(bytes) ? 0 : 5;
        }
        else if (dyn::is_bytes_like(v)) {
            is = blob;
            bytes = type == &BytesObject::descriptor ? snakehead::bytes::of_object(static_cast<BytesObject*>(v.object())).view()
                                                     : bytearray::of_object(static_cast<ByteArrayObject*>(v.object())).view();
            trouble = bytes.size() > INT_MAX ? 4 : 0;
        }
        else if (v.kind() == Kind::Float) {
            is = real;
            value = v.float_value();
        }
        else if (v.kind() == Kind::Bool) {
            is = integer;
            number = v.bool_value() ? 1 : 0;
        }
        else if (v.kind() == Kind::Int) {
            is = integer;
            const Int i = v.int_value();
#if SNAKEHEAD_INT_BITS == 0
            if (!bigint::to_i64(i.word(), number))
                trouble = 2;
#else   // (of a fixed size: the word is the number)
            number = i.value();
#endif
        }
        else
            trouble = 1;
    }
    int size() const { return static_cast<int>(bytes.size()); }
};

// A value of SQLite's, copied before the heap is touched.
struct Cell {
    int type = SQLITE_NULL;
    std::int64_t number = 0;
    double real = 0;
    std::string text;

    Any boxed() const
    {
        switch (type) {
        case SQLITE_INTEGER: return box(Int(number));
        case SQLITE_FLOAT: return box(real);
        case SQLITE_TEXT: return box(str(text));
        case SQLITE_NULL: return Any();
        default: {
            const bytes b(text);
            return Any::of_object(&BytesObject::descriptor, b.object());
        }
        }
    }
};
}  // namespace

// The parameter at `position` (from 1). 0, or Given's trouble with the value; -1 for an error, which error() has.
Int bind(const Any& statement, Int position, const Any& value)
{
    int out = 0;
    const int at = static_cast<int>(position.value());
    // (a bytearray's bytes are copied before the lock: another thread may change them)
    const Given given(value);
    if (given.trouble != 0)
        return Int(std::int64_t{given.trouble});
    in_statement_briefly(statement, [&](Statement& s) {
        int rc = SQLITE_OK;
        switch (given.is) {
        case Given::null: rc = sqlite3_bind_null(s.st, at); break;
        case Given::real: rc = sqlite3_bind_double(s.st, at, given.value); break;
        case Given::text: rc = sqlite3_bind_text(s.st, at, given.bytes.data(), given.size(), SQLITE_TRANSIENT); break;
        case Given::blob: rc = sqlite3_bind_blob(s.st, at, given.bytes.data(), given.size(), SQLITE_TRANSIENT); break;
        case Given::integer: rc = sqlite3_bind_int64(s.st, at, given.number); break;
        }
        if (rc != SQLITE_OK)
            out = failed(s);
    });
    return Int(std::int64_t{out});
}

// The row the last step gave, a tuple, and the step to the one after it. None: there is none, or a text of it is no
// UTF-8 (undecodable() has the message).
Any next(const Any& statement, const Calls& calls)
{
    std::vector<Cell> cells;
    bool decodable = true;
    if (!in_statement(statement, [&](Statement& s) {
        if (s.st == nullptr || s.status != 1) {   // (closed by another thread: undecodable() says so)
            decodable = false;
            return;
        }
        cells.resize(static_cast<std::size_t>(sqlite3_data_count(s.st)));
        for (std::size_t i = 0; i < cells.size(); ++i) {
            Cell& c = cells[i];
            const int at = static_cast<int>(i);
            c.type = sqlite3_column_type(s.st, at);
            if (c.type == SQLITE_INTEGER)
                c.number = sqlite3_column_int64(s.st, at);
            else if (c.type == SQLITE_FLOAT)
                c.real = sqlite3_column_double(s.st, at);
            else if (c.type != SQLITE_NULL) {
                const void* const p = c.type == SQLITE_TEXT ? sqlite3_column_text(s.st, at) : sqlite3_column_blob(s.st, at);
                const int size = sqlite3_column_bytes(s.st, at);
                if (p != nullptr)
                    c.text.assign(static_cast<const char*>(p), static_cast<std::size_t>(size));
                if (c.type == SQLITE_TEXT && !valid_utf8(c.text)) {
                    s.undecodable = at;
                    decodable = false;
                    return;
                }
            }
        }
        const Callable callable(*s.of, calls);
        step_held(s);
    }))
        return Any();
    if (!decodable)
        return Any();
    tuple_of<Any> out;
    for (const Cell& c : cells)
        out.append(c.boxed());
    return box(out);
}

// A column of the last row that is no UTF-8: CPython's message, or the empty str.
str undecodable(const Any& statement)
{
    std::string message;
    in_statement(statement, [&](Statement& s) {
        if (s.of->db == nullptr) {
            message = closed_message;
            return;
        }
        if (s.undecodable < 0 || s.st == nullptr)
            return;
        char buf[200];
        std::snprintf(buf, sizeof buf - 1, "Could not decode to UTF-8 column '%s' with text '%s'",
                      sqlite3_column_name(s.st, s.undecodable), reinterpret_cast<const char*>(sqlite3_column_text(s.st, s.undecodable)));
        for (const char* p = buf; *p != '\0'; ++p)
            if (static_cast<unsigned char>(*p) < 128)
                message += *p;
            else
                message += "\xef\xbf\xbd";
    });
    return str(message);
}

namespace {
template <class F>
auto asked(const Any& statement, F&& f)
{
    // (no statement: an SQL text with none in it, or another thread has closed the connection)
    decltype(f(static_cast<sqlite3_stmt*>(nullptr))) out{};
    in_statement_briefly(statement, [&](Statement& s) {
        if (s.st != nullptr)
            out = f(s.st);
    });
    return out;
}
std::string text_or_empty(const char* p) { return p != nullptr ? p : ""; }
}  // namespace

Int column_count(const Any& statement) { return Int(std::int64_t{asked(statement, [](sqlite3_stmt* st) { return sqlite3_column_count(st); })}); }
Int parameter_count(const Any& statement) { return Int(std::int64_t{asked(statement, [](sqlite3_stmt* st) { return sqlite3_bind_parameter_count(st); })}); }
str column_name(const Any& statement, Int i)
{
    return str(asked(statement, [&](sqlite3_stmt* st) { return text_or_empty(sqlite3_column_name(st, static_cast<int>(i.value()))); }));
}
str parameter_name(const Any& statement, Int i)
{
    return str(asked(statement, [&](sqlite3_stmt* st) { return text_or_empty(sqlite3_bind_parameter_name(st, static_cast<int>(i.value()))); }));
}

// A number of the connection's: 0 the rows the last statement changed, 1 those of all, 2 the last rowid,
// 3 whether no transaction is open.
Int figure(const Any& connection, Int which)
{
    std::int64_t out = 0;
    in_connection(connection, [&](Connection& c) {
        if (c.db == nullptr)
            return;
        switch (which.value()) {
        case 0: out = sqlite3_changes(c.db); break;
        case 1: out = sqlite3_total_changes(c.db); break;
        case 2: out = sqlite3_last_insert_rowid(c.db); break;
        default: out = sqlite3_get_autocommit(c.db); break;
        }
    });
    return Int(out);
}

// sqlite3.py's lock of a connection: taken with the others free to stop the world. What is done under it
// calls no code of the program's.
void hold(const Any& connection)
{
    Resource* const resource = native::resource_of(connection, &release_connection);
    if (resource == nullptr)
        return;
    os::mutex& lock = (*static_cast<Held*>(resource->p))->python;
    if (lock.try_lock())
        return;
    const shadow::Kept<Resource*> kept(resource);
    const threading::Blocked waiting;
    lock.lock();
}
void let_go(const Any& connection)
{
    Resource* const resource = native::resource_of(connection, &release_connection);
    if (resource != nullptr)
        (*static_cast<Held*>(resource->p))->python.unlock();
}

namespace {
// The program's function `number`, which SQLite calls: in the thread's wait, and out of it for the call.
void called(Connection& c, sqlite3_context* to, int count, sqlite3_value** values, int what, int number, std::int64_t aggregate)
{
    if (c.calls == nullptr) {   // (a statement that the collector found dropped, or close() ends)
        sqlite3_result_error(to, "user-defined function raised exception", -1);
        return;
    }
    Call call{to, count, values, c.call};
    c.call = &call;
    const char* const outer = c.inside.exchange(&this_one, std::memory_order_relaxed);
    bool stopped = false;
    {
        const threading::Unblocked running;
        (*c.calls)(Int(std::int64_t{what}), Int(std::int64_t{number}), Int(aggregate));
        stopped = raised();
    }
    c.inside.store(outer, std::memory_order_relaxed);
    c.call = call.outer;
    if (stopped)   // (sqlite3.py's function raises nothing itself: the program ends)
        sqlite3_result_error(to, "user-defined function raised exception", -1);
}

struct Defined {
    Connection& of;
    int number;
};
void forget(void* p) noexcept { delete static_cast<Defined*>(p); }

void run_function(sqlite3_context* to, int count, sqlite3_value** values)
{
    const Defined& d = *static_cast<Defined*>(sqlite3_user_data(to));
    called(d.of, to, count, values, 0, d.number, 0);
}
void run_step(sqlite3_context* to, int count, sqlite3_value** values)
{
    const Defined& d = *static_cast<Defined*>(sqlite3_user_data(to));
    auto* const own = static_cast<std::int64_t*>(sqlite3_aggregate_context(to, sizeof(std::int64_t)));
    if (own == nullptr) {
        sqlite3_result_error_nomem(to);
        return;
    }
    if (*own == 0)
        *own = ++d.of.aggregates;
    called(d.of, to, count, values, 1, d.number, *own);
}
void run_end(sqlite3_context* to)
{
    const Defined& d = *static_cast<Defined*>(sqlite3_user_data(to));
    const auto* const own = static_cast<std::int64_t*>(sqlite3_aggregate_context(to, 0));
    if (own != nullptr && *own != 0)   // (it was given no row)
        called(d.of, to, 0, nullptr, 2, d.number, *own);
}

// The call that the thread is in, or null with a TypeError raised.
Call* call_of(const Any& connection)
{
    Resource* const resource = native::resource_of(connection, &release_connection);
    if (resource == nullptr)
        return nullptr;
    Connection& c = **static_cast<Held*>(resource->p);
    if (c.inside.load(std::memory_order_relaxed) == &this_one && c.call != nullptr)
        return c.call;
    raise_kind(FaultKind::TypeError, "SQLite calls no function of the program here");
    return nullptr;
}
}  // namespace

// Gives the connection the program's function `number` under a name: of `count` values, -1 for any. kind: 0 a function,
// 1 one that gives the same for the same values, 2 an aggregate. Whether SQLite took it.
bool define(const Any& connection, const str& name, Int count, Int number, Int kind)
{
    bool took = false;
    const std::string text(name.view());
    in_connection(connection, [&](Connection& c) {
        auto* const d = c.db != nullptr ? new (std::nothrow) Defined{c, static_cast<int>(number.value())} : nullptr;
        if (d == nullptr)
            return;
        c.functions.store(true, std::memory_order_relaxed);
        const bool aggregate = kind.value() == 2;
        // (SQLite deletes `d` where it fails too)
        took = sqlite3_create_function_v2(c.db, text.c_str(), static_cast<int>(count.value()), SQLITE_UTF8 | (kind.value() == 1 ? SQLITE_DETERMINISTIC : 0), d,
                                          aggregate ? nullptr : &run_function, aggregate ? &run_step : nullptr, aggregate ? &run_end : nullptr, &forget)
               == SQLITE_OK;
    });
    return took;
}

// Whether the thread is in a function that SQLite calls for the connection.
bool calling(const Any& connection)
{
    Resource* const resource = native::resource_of(connection, &release_connection);
    return resource != nullptr && (*static_cast<Held*>(resource->p))->inside.load(std::memory_order_relaxed) == &this_one;
}

// The values of the call, a tuple. None: a text of them is no UTF-8.
Any call_values(const Any& connection)
{
    const Call* const call = call_of(connection);
    if (call == nullptr)
        return Any();
    tuple_of<Any> out;
    for (int i = 0; i < call->count; ++i) {
        sqlite3_value* const v = call->values[i];
        Cell c;
        c.type = sqlite3_value_type(v);
        if (c.type == SQLITE_INTEGER)
            c.number = sqlite3_value_int64(v);
        else if (c.type == SQLITE_FLOAT)
            c.real = sqlite3_value_double(v);
        else if (c.type != SQLITE_NULL) {
            const void* const p = c.type == SQLITE_TEXT ? sqlite3_value_text(v) : sqlite3_value_blob(v);
            if (p != nullptr)
                c.text.assign(static_cast<const char*>(p), static_cast<std::size_t>(sqlite3_value_bytes(v)));
            if (c.type == SQLITE_TEXT && !valid_utf8(c.text))
                return Any();
        }
        out.append(c.boxed());
    }
    return box(out);
}

// Gives the call its result: 0, or Given's trouble with the value.
Int call_result(const Any& connection, const Any& value)
{
    const Call* const call = call_of(connection);
    if (call == nullptr)
        return Int(std::int64_t{0});
    const Given given(value);
    if (given.trouble == 0)
        switch (given.is) {
        case Given::null: sqlite3_result_null(call->to); break;
        case Given::real: sqlite3_result_double(call->to, given.value); break;
        case Given::text: sqlite3_result_text(call->to, given.bytes.data(), given.size(), SQLITE_TRANSIENT); break;
        case Given::blob: sqlite3_result_blob(call->to, given.bytes.data(), given.size(), SQLITE_TRANSIENT); break;
        case Given::integer: sqlite3_result_int64(call->to, given.number); break;
        }
    return Int(std::int64_t{given.trouble});
}

// Ends the call with an error. how: 0 one with the message, 1 no memory, 2 a value too large.
void call_failed(const Any& connection, Int how, const str& message)
{
    const Call* const call = call_of(connection);
    if (call == nullptr)
        return;
    if (how.value() == 1)
        sqlite3_result_error_nomem(call->to);
    else if (how.value() == 2)
        sqlite3_result_error_toobig(call->to);
    else
        sqlite3_result_error(call->to, std::string(message.view()).c_str(), -1);
}

// A collection, and an end to the statements it finds dropped, every connection's: a cursor dropped in the middle
// of its rows holds its lock on the database until then. Whether there was one.
bool tidy()
{
    bool some = false;
#if defined(SNAKEHEAD_GC_MINI)
    (void)snakehead::gc::collect();   // (it scans the stack too)
#else
#if defined(SNAKEHEAD_GC_CONSERVATIVE)
    const bool done = snakehead::gc::conservative::collect_beneath != nullptr && snakehead::gc::conservative::collect_beneath();
#else
    constexpr bool done = false;
#endif
    // (as collect_for: every caller's references are rooted, or it does nothing)
    const std::uint32_t depth = snakehead::gc::unrooted_frames();
    if (!done && (depth == 0 || depth == ctx().rooted_depth)) {
        snakehead::gc::set_unrooted_frames(0);
        (void)snakehead::collect();
        snakehead::gc::set_unrooted_frames(depth);
    }
#endif
    std::vector<Held> all;
    {
        Connections& cs = connections();
        const std::lock_guard<os::mutex> hold(cs.lock);
        for (const std::weak_ptr<Connection>& w : cs.all)
            if (Held c = w.lock(); c != nullptr)
                all.push_back(std::move(c));
    }
    const threading::Blocked waiting;
    for (const Held& c : all)
        // (one in a call finalizes its own at its next)
        if (const Locked hold(*c, false); hold.has())
            some = c->finalize_dropped() || some;
    return some;
}

#if defined(SNAKEHEAD_NATIVE_INSIDE)
namespace {
const bool noted = (add_third_party_notices(
#include "sqlite3_notice.inc"
                        ),
                    true);
}
#endif

str version() { return str(std::string_view(sqlite3_libversion())); }
Int this_thread()
{
#if defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_VM_THREADS)
    return threading::get_ident();
#else
    return Int(std::int64_t{1});
#endif
}
bool complete(const str& sql) { return sqlite3_complete(std::string(sql.view()).c_str()) != 0; }

}  // namespace snakehead::sqlite3

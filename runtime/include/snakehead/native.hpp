// SPDX-License-Identifier: MIT
// Snakehead runtime: the standard modules over a C library (docs/design/native-libs.md): what their
// bindings (runtime/native/) share, and the functions stdlib/ declares with @cpp. The bindings alone
// include the library's headers, and only a program that imports the module is built with them.
//
// A binding gives back a Reply: how the call went, and what it made, together, so that two threads
// that use one stream each have their own answer. The Python module raises its exceptions.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstddef>
#include <cstdint>
#include <string>
#endif

#include "any.hpp"
#include "bytes.hpp"
#include "core.hpp"
#include "ffi.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead::native {

// Something a C library made (a stream, a connection), freed by its finalizer. `bytes`: about what
// it takes of C's heap, which paces the collector as ffi.new's memory does.
struct Resource : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    void* p = nullptr;
    void (*release)(void*) noexcept = nullptr;
    std::size_t bytes = 0;
    static inline void finalize(Object* o) noexcept
    {
        auto* const r = static_cast<Resource*>(o);
        if (r->p != nullptr)
            r->release(r->p);
        ffi::detail::outside_freed(r->bytes);
    }
};
inline const GcType Resource::gc_type = heap_type<Resource, &Resource::finalize>();
inline const Descriptor Resource::descriptor = snakehead::detail::runtime_descriptor<Resource>("Resource");

// How a call went: nothing wrong, or which exception the module raises with `message`.
enum class Failure : std::uint8_t { none, module_error, value_error, memory_error };

struct Reply : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Failure failure = Failure::none;
    bool ended = false;           // the stream's end was reached
    std::int64_t left = 0;        // bytes of the input not used
    str message;
    bytes data;
    Resource* made = nullptr;     // a new stream
    inline void trace_fields(Tracer& t) const
    {
        trace(t, message);
        trace(t, data);
        t.edge(made);
    }
};
inline const GcType Reply::gc_type = heap_type<Reply>();
inline const Descriptor Reply::descriptor = snakehead::detail::runtime_descriptor<Reply>("Reply");

// A Reply's parts, for the module's Python (which holds it as an Any).
inline const Reply* reply_of(const Any& r) { return static_cast<const Reply*>(r.object()); }
inline Int failure(const Any& r) { return Int(static_cast<std::int64_t>(reply_of(r)->failure)); }
inline str message(const Any& r) { return reply_of(r)->message; }
inline bytes data(const Any& r) { return reply_of(r)->data; }
inline bool ended(const Any& r) { return reply_of(r)->ended; }
inline Int left(const Any& r) { return Int(reply_of(r)->left); }
inline Any made(const Any& r) { return Any::of_object(&Resource::descriptor, reply_of(r)->made); }

}  // namespace snakehead::native

// zlib (runtime/native/zlib.cpp): each gives a Reply but the checksums and version(). An int is one a
// C int holds; zlib.py has checked it.
SNAKEHEAD_EXPORT namespace snakehead::zlib {

using native::data;
using native::ended;
using native::failure;
using native::left;
using native::made;
using native::message;

Any compress(const bytes& data, Int level, Int wbits);
Any decompress(const bytes& data, Int wbits, Int bufsize);
// An empty zdict: none.
Any open_deflate(Int level, Int method, Int wbits, Int mem_level, Int strategy, const bytes& zdict);
Any open_inflate(Int wbits, const bytes& zdict);
Any deflate(const Any& stream, const bytes& data, Int flush);
// max_length: 0 for no limit. finish: Decompress.flush(), which takes the rest of the stream.
Any inflate(const Any& stream, const bytes& data, const bytes& zdict, Int max_length, bool finish);
Any copy(const Any& stream);
Int crc32(const bytes& data, Int value);
Int adler32(const bytes& data, Int value);
// The version: the header's the binding was compiled with, or the library's.
str version(bool runtime);

}  // namespace snakehead::zlib

// sqlite3 (runtime/native/sqlite3.cpp): a connection and a statement are Resources; a Reply's left() is the
// call's number, or with a failure SQLite's extended code.
SNAKEHEAD_EXPORT namespace snakehead::sqlite3 {

using native::failure;
using native::left;
using native::made;
using native::message;

Any open(const str& path, double timeout, bool uri);
void close(const Any& connection);
Any exec(const Any& connection, const str& sql);
Any script(const Any& connection, const str& sql);
Any prepare(const Any& connection, const str& sql);
Int step(const Any& statement);
Any error(const Any& statement);
void reset(const Any& statement);
Int bind(const Any& statement, Int position, const Any& value);
Any row(const Any& statement);
str undecodable(const Any& statement);
Int column_count(const Any& statement);
Int parameter_count(const Any& statement);
str column_name(const Any& statement, Int i);
str parameter_name(const Any& statement, Int i);
Int figure(const Any& connection, Int which);
Int limit(const Any& connection, Int category, Int value);
void interrupt(const Any& connection);
str version();
bool complete(const str& sql);
// threading.get_ident(), or 1 in a program without threads
Int this_thread();

}  // namespace snakehead::sqlite3

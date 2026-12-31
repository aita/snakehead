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

// What Python gives back is checked, as any code can store into a module's private field: `a` as a
// resource of the library whose `release` it is, or null, a TypeError raised.
SNAKEHEAD_RAISES inline Resource* resource_of(const Any& a, void (*release)(void*) noexcept)
{
    if (a.type() == &Resource::descriptor && a.object() != nullptr) {
        auto* const r = static_cast<Resource*>(a.object());
        if (r->release == release)
            return r;
    }
    raise_kind(FaultKind::TypeError, "an object of a C library's is expected here");
    return nullptr;
}

// How a call went: nothing wrong, or which exception the module raises with `message`.
enum class Failure : std::uint8_t { none, module_error, value_error, memory_error };

struct Reply : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Failure failure = Failure::none;
    bool ended = false;           // the stream's end was reached
    std::int64_t left = 0;        // bytes of the input not used; -1: the call failed before it counted them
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

// A Reply's parts, for the module's Python (which holds it as an Any); a TypeError for anything else.
SNAKEHEAD_RAISES inline const Reply* reply_of(const Any& r)
{
    if (r.type() == &Reply::descriptor && r.object() != nullptr)
        return static_cast<const Reply*>(r.object());
    raise_kind(FaultKind::TypeError, "a C library's reply is expected here");
    return nullptr;
}
SNAKEHEAD_RAISES inline Int failure(const Any& r)
{
    const Reply* const p = reply_of(r);
    return p != nullptr ? Int(static_cast<std::int64_t>(p->failure)) : Int{};
}
SNAKEHEAD_RAISES inline str message(const Any& r)
{
    const Reply* const p = reply_of(r);
    return p != nullptr ? p->message : str{};
}
SNAKEHEAD_RAISES inline bytes data(const Any& r)
{
    const Reply* const p = reply_of(r);
    return p != nullptr ? p->data : bytes{};
}
SNAKEHEAD_RAISES inline bool ended(const Any& r)
{
    const Reply* const p = reply_of(r);
    return p != nullptr && p->ended;
}
SNAKEHEAD_RAISES inline Int left(const Any& r)
{
    const Reply* const p = reply_of(r);
    return p != nullptr ? Int(p->left) : Int{};
}
SNAKEHEAD_RAISES inline Any made(const Any& r)
{
    const Reply* const p = reply_of(r);
    return p != nullptr && p->made != nullptr ? Any::of_object(&Resource::descriptor, p->made) : Any();
}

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

using native::data;
using native::failure;
using native::left;
using native::made;
using native::message;

// What sqlite3.py runs for a function of the program's that SQLite calls: what (0 a function, 1 an aggregate's step,
// 2 its end), the function's number, the aggregate's. It takes the call's values and gives its result by the calls below, and raises nothing.
using Calls = fn<void(Int, Int, Int)>;

Any open(const str& path, double timeout, bool uri);
void close(const Any& connection);
Any exec(const Any& connection, const str& sql);
Any script(const Any& connection, const str& sql, const Calls& calls);
Any prepare(const Any& connection, const str& sql);
Int step(const Any& statement, const Calls& calls);
Any error(const Any& statement);
void reset(const Any& statement, const Calls& calls);
Int bind(const Any& statement, Int position, const Any& value);
Int status(const Any& statement);
Any next(const Any& statement, const Calls& calls);
str undecodable(const Any& statement);
Int column_count(const Any& statement);
Int parameter_count(const Any& statement);
str column_name(const Any& statement, Int i);
str parameter_name(const Any& statement, Int i);
Int figure(const Any& connection, Int which);
Int limit(const Any& connection, Int category, Int value);
void interrupt(const Any& connection);
void hold(const Any& connection);
void let_go(const Any& connection);
bool define(const Any& connection, const str& name, Int count, Int number, Int kind);
bool calling(const Any& connection);
Any call_values(const Any& connection);
Int call_result(const Any& connection, const Any& value);
void call_failed(const Any& connection, Int how, const str& message);
bool tidy();
str version();
bool complete(const str& sql);
// threading.get_ident(), or 1 in a program without threads
Int this_thread();

}  // namespace snakehead::sqlite3

// bz2 (runtime/native/bz2.cpp)
SNAKEHEAD_EXPORT namespace snakehead::bz2 {

using native::data;
using native::ended;
using native::failure;
using native::left;
using native::made;
using native::message;

Any open_compress(Int level);
Any open_decompress();
Any compress(const Any& stream, const bytes& data, bool finish);
// max_length: negative for no limit, never 0
Any decompress(const Any& stream, const bytes& data, Int max_length);

}  // namespace snakehead::bz2

// lzma (runtime/native/lzma.cpp): filters are bytes, as _lzma.py packs them.
SNAKEHEAD_EXPORT namespace snakehead::lzma {

using native::data;
using native::ended;
using native::failure;
using native::left;
using native::made;
using native::message;

// chain: the program gave filters
Any open_compress(Int format, Int check, Int preset, const bytes& filters, bool chain);
// memlimit: negative for none
Any open_decompress(Int format, Int memlimit, const bytes& filters);
Any compress(const Any& stream, const bytes& data, bool finish);
// max_length: negative for no limit
Any decompress(const Any& stream, const bytes& data, Int max_length);
Int check(const Any& stream);
bool is_check_supported(Int check);

}  // namespace snakehead::lzma

// compression.zstd (runtime/native/zstd.cpp): a dictionary is a Resource, as a stream is.
SNAKEHEAD_EXPORT namespace snakehead::zstd {

using native::data;
using native::ended;
using native::failure;
using native::left;
using native::made;
using native::message;

str version();
Int version_number();
Int default_level();
Any bound(Int key, bool compressing, bool highest);
Any open_dict(const bytes& content);
Any open(bool compressing);
Any set_parameter(const Any& stream, Int key, Int value);
Any load_dict(const Any& stream, const Any& dict, Int how);
Any pledge(const Any& stream, Int size);
Any compress(const Any& stream, const bytes& data, Int mode);
Any decompress(const Any& stream, const bytes& data, Int max_length);
Any train(const bytes& samples, const bytes& sizes, Int dict_size);
Any finalize(const bytes& content, const bytes& samples, const bytes& sizes, Int dict_size, Int level);
Any frame_size(const bytes& data);
Any frame_info(const bytes& data);

}  // namespace snakehead::zstd

// hashlib (runtime/native/hashlib.cpp): a hash is a Resource; an algorithm a number, hashlib.py's.
SNAKEHEAD_EXPORT namespace snakehead::hashlib {

Any open(Int algorithm);
// node_offset: 64 bits, in two halves
Any open_blake2(bool big, Int digest_size, const bytes& key, const bytes& salt, const bytes& person, Int fanout, Int depth, Int leaf_size,
                Int node_offset_high, Int node_offset_low, Int node_depth, Int inner_size, bool last_node);
void update(const Any& hash, const bytes& data);
// length: a shake's
bytes digest(const Any& hash, Int length);
Any copy(const Any& hash);
bytes pbkdf2(Int algorithm, const bytes& password, const bytes& salt, Int iterations, Int dklen);
bytes padded(const bytes& key, Int size, Int with);
bool same(const bytes& a, const bytes& b);

}  // namespace snakehead::hashlib

// The system's sockets (runtime/native/socket.cpp): a result below zero is an error's number, an address a sockaddr in a bytes.
SNAKEHEAD_EXPORT namespace snakehead::socket {

using native::data;
using native::failure;
using native::left;
using native::made;
using native::message;

Int constant(const str& name);
Any open(Int family, Int type, Int proto);
Any adopt(Int fd);
Any pair(Int family, Int type, Int proto);
Int close(const Any& s, bool keep);
Int close_fd(Int fd);
Int duplicate(Int fd);
Int set_blocking(Int fd, bool on);
bool is_blocking(Int fd);
Int inheritable(Int fd, Int on);
Int wait(Int fd, bool writing, double timeout);
Int connect(Int fd, const bytes& address, double timeout, bool again);
Int bind(Int fd, const bytes& address);
Int listen(Int fd, Int backlog);
Any accept(Int fd, double timeout);
Any recv(Int fd, Int size, Int flags, double timeout);
Any recvfrom(Int fd, Int size, Int flags, double timeout);
Int send(Int fd, const bytes& data, Int at, Int flags, const bytes& address, double timeout);
Int send_message(Int fd, const bytes& data, const bytes& ancillary, Int flags, const bytes& address, double timeout);
Any receive_message(Int fd, Int size, Int ancillary, Int flags, double timeout);
Int message_space(Int size, bool padded);
Int shutdown(Int fd, Int how);
Any name(Int fd, bool peer);
Any get_option(Int fd, Int level, Int option, Int size);
Int set_option(Int fd, Int level, Int option, Int value);
Int set_option_bytes(Int fd, Int level, Int option, const bytes& value);
Int set_option_none(Int fd, Int level, Int option, Int size);
Int family_of(const bytes& address);
str host_of(const bytes& address);
Int number_of(const bytes& address, Int which);
bytes internet(const bytes& address, Int port, Int flow, Int scope);
bytes local(const bytes& path);
bytes path_of(const bytes& address);
Any resolve(const bytes& host, Int family);
Any getaddrinfo(const bytes& host, bool any_host, const bytes& port, bool any_port, Int family, Int type, Int proto, Int flags);
Any getnameinfo(const bytes& address, Int flags);
Any host_entry(const bytes& address, const bytes& given, bool by_address);
Any hostname();
Int service_port(const bytes& name, const bytes& protocol);
bytes service_name(Int port, const bytes& protocol);
Int protocol_number(const bytes& name);
Any pton(Int family, const bytes& text);
str ntop(Int family, const bytes& packed);
bytes aton(const bytes& text);
Any interfaces();
Int interface_number(const bytes& name);
Any interface_name(Int number);

}  // namespace snakehead::socket

// TLS (runtime/native/ssl.cpp), over OpenSSL: a reply that failed has OpenSSL's code in `left`.
SNAKEHEAD_EXPORT namespace snakehead::ssl {

using native::data;
using native::failure;
using native::left;
using native::made;
using native::message;

Any new_context(Int protocol);
Int setting(const Any& context, Int which);
bool set(const Any& context, Int which, Int value);
Any set_ciphers(const Any& context, const bytes& list);
Any get_ciphers(const Any& context);
Any load_cert_chain(const Any& context, const bytes& certificate, const bytes& key, const bytes& password, bool has_password);
Any load_verify_locations(const Any& context, const bytes& file, const bytes& directory);
Any add_certificates(const Any& context, const bytes& data, bool pem);
Any set_default_verify_paths(const Any& context);
Any default_verify_paths();
Any store(const Any& context, bool words, bool numbers);
bool set_alpn(const Any& context, const bytes& protocols);
Any set_curve(const Any& context, const bytes& name);
Any set_keylog(const Any& context, const bytes& name);
Any wrap(const Any& context, Int fd, bool server, const bytes& hostname, bool check, bool later);
Any handshake(const Any& connection, double timeout);
Any read(const Any& connection, Int size, double timeout);
Any write(const Any& connection, const bytes& data, Int at, double timeout);
Any shut(const Any& connection, double timeout);
Int pending(const Any& connection);
Any about(const Any& connection, Int which);
Any peer(const Any& connection, bool words);
Any chain(const Any& connection, bool verified);
Any binding(const Any& connection);
Any ask_certificate(const Any& connection);
Any session(const Any& connection);
Any use_session(const Any& connection, const Any& of);
bool session_reused(const Any& connection);
Any session_about(const Any& of);
str version();
Int version_number();
Any random(Int size);
bool random_ready();
void add_random(const bytes& data, double entropy);
Any decode_file(const bytes& name);
Any system_certificates(const bytes& name);

}  // namespace snakehead::ssl

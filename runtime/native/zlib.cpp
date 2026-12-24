// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime: zlib over the C library (stdlib/zlib.py; docs/design/native-libs.md). Built only
// for a program that imports zlib.
//
// The loops, which errors there are and their messages are those of CPython 3.14's Modules/zlibmodule.c,
// and the sizes of the output's blocks those of Include/internal/pycore_blocks_output_buffer.h.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (runtime/LICENSE-CPYTHON in this repository). Changes: C++;
// the output in one block of C's heap that grows; an error is a reply that the Python module raises.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <mutex>
#include <new>
#include <string>
#include <string_view>

#include <zlib.h>

#include "snakehead/os.hpp"
#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::zlib {

namespace {

using native::Failure;
using native::Reply;
using native::Resource;

// A stream of the program's: deflate's or inflate's. The lock: one call of zlib's at a time.
struct Stream {
    z_stream z{};
    bool deflating = false;
    bool open = false;   // deflateEnd or inflateEnd is due
    os::mutex lock;
};

int end(Stream& s) noexcept
{
    if (!s.open)
        return Z_OK;
    s.open = false;
    return s.deflating ? deflateEnd(&s.z) : inflateEnd(&s.z);
}

void release(void* p) noexcept
{
    auto* const s = static_cast<Stream*>(p);
    (void)end(*s);
    delete s;
}

// What a call gives back, in C++'s memory: no heap object is made or touched under Blocked.
struct Outcome {
    Failure failure = Failure::none;
    std::string message;
    bool ended = false;
    std::int64_t left = 0;

    void fail(Failure f, std::string text)
    {
        failure = f;
        message = std::move(text);
    }
    // zlib_error(): "Error -3 while decompressing data: incorrect header check"
    void zlib_error(const z_stream& z, int err, const char* doing)
    {
        const char* why = err == Z_VERSION_ERROR ? "library version mismatch" : z.msg;
        if (why == nullptr)
            why = err == Z_BUF_ERROR      ? "incomplete or truncated stream"
                  : err == Z_STREAM_ERROR ? "inconsistent stream state"
                  : err == Z_DATA_ERROR   ? "invalid input data"
                                          : nullptr;
        std::string text = "Error " + std::to_string(err) + " " + doing;
        if (why != nullptr)
            text.append(": ").append(std::string_view(why).substr(0, 200));
        fail(Failure::module_error, std::move(text));
    }
};

// The output: a block of C's heap that grows by CPython's steps, as what deflate writes at level 0
// depends on the room it is given.
class Output {
public:
    Output() = default;
    Output(const Output&) = delete;
    Output& operator=(const Output&) = delete;
    ~Output() { std::free(data_); }

    // Room for `first` bytes, or for a step of at most `limit` bytes in all (0: no limit).
    bool start(z_stream& z, std::size_t limit, std::size_t first = 0)
    {
        limit_ = limit;
        z.avail_out = 0;
        return grow(z, first != 0 ? first : step());
    }
    bool more(z_stream& z) { return grow(z, step()); }
    std::size_t size(const z_stream& z) const { return room_ - z.avail_out; }
    std::string_view first(std::size_t n) const { return {reinterpret_cast<const char*>(data_), n}; }
    std::string_view view(const z_stream& z) const { return first(size(z)); }

private:
    std::size_t step()
    {
        static constexpr unsigned kib[] = {32,    64,    256,   1024,  4096,  8192,   16384,  16384, 32768,
                                           32768, 32768, 32768, 65536, 65536, 131072, 131072, 262144};
        const std::size_t n = std::size_t{kib[std::min(steps_, std::size(kib) - 1)]} * 1024;
        ++steps_;
        return limit_ != 0 ? std::min(n, limit_ - room_) : n;
    }
    bool grow(z_stream& z, std::size_t by)
    {
        auto* const p = static_cast<Bytef*>(std::realloc(data_, room_ + by));
        if (p == nullptr)
            return false;
        data_ = p;
        z.next_out = p + room_;
        z.avail_out = static_cast<uInt>(by);
        room_ += by;
        return true;
    }

    Bytef* data_ = nullptr;
    std::size_t room_ = 0, limit_ = 0, steps_ = 0;
};

// The input, given to zlib in pieces that a uInt counts.
class Input {
public:
    Input(z_stream& z, std::string_view data) : z_(z), rest_(data.size())
    {
        z.next_in = reinterpret_cast<Bytef*>(const_cast<char*>(data.data()));
        z.avail_in = 0;
    }
    void next()
    {
        z_.avail_in = static_cast<uInt>(std::min<std::size_t>(rest_, UINT_MAX));
        rest_ -= z_.avail_in;
    }
    bool last() const { return rest_ == 0; }
    std::size_t left() const { return rest_ + z_.avail_in; }

private:
    z_stream& z_;
    std::size_t rest_;
};

constexpr const char* no_memory_compressing = "Out of memory while compressing data";
constexpr const char* no_memory_decompressing = "Out of memory while decompressing data";

// deflate() of all of `data` into `out`; its last status.
int run_deflate(z_stream& z, std::string_view data, int flush, Output& out, Outcome& o, const char* doing)
{
    Input in(z, data);
    int err = Z_OK;
    if (!out.start(z, 0)) {
        o.fail(Failure::memory_error, no_memory_compressing);
        return Z_MEM_ERROR;
    }
    do {
        in.next();
        const int mode = in.last() ? flush : Z_NO_FLUSH;
        do {
            if (z.avail_out == 0 && !out.more(z)) {
                o.fail(Failure::memory_error, no_memory_compressing);
                return Z_MEM_ERROR;
            }
            err = ::deflate(&z, mode);
            if (err == Z_STREAM_ERROR) {
                o.zlib_error(z, err, doing);
                return err;
            }
        } while (z.avail_out == 0);
    } while (!in.last());
    return err;
}

Any reply(Outcome&& o, std::string_view data, Stream* made = nullptr)
{
    const str message(o.message);
    const bytes out(o.failure == Failure::none ? data : std::string_view());
    Resource* resource = nullptr;
    if (made != nullptr) {
        resource = make<Resource>();
        resource->p = made;
        resource->release = &release;
        // (zlib.h: the sizes of the two states with the default window)
        resource->bytes = made->deflating ? 268 * 1024 : 40 * 1024;
        ffi::detail::outside_taken(resource->bytes);
    }
    auto* const r = make<Reply>();
    r->failure = o.failure;
    r->ended = o.ended;
    r->left = o.left;
    r->message = snakehead::stored_new(r, message);
    r->data = snakehead::stored_new(r, out);
    r->made = snakehead::stored_new(r, resource);
    return Any::of_object(&Reply::descriptor, r);
}

int c_int(Int v) { return static_cast<int>(v.value()); }

// (a checksum of less is not worth the two steps under the threads' lock)
constexpr std::size_t long_input = 64 * 1024;

template <class F>
Int checksum(const bytes& data, Int value, F f)
{
    std::string_view rest = data.view();
    auto sum = static_cast<uLong>(static_cast<std::uint32_t>(value.value()));
    const auto run = [&] {
        while (!rest.empty()) {
            const std::size_t n = std::min<std::size_t>(rest.size(), UINT_MAX);
            sum = f(sum, reinterpret_cast<const Bytef*>(rest.data()), static_cast<uInt>(n));
            rest.remove_prefix(n);
        }
    };
    if (rest.size() < long_input)
        run();
    else {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        run();
    }
    return Int(static_cast<std::int64_t>(sum & 0xffffffffU));
}

}  // namespace

Any compress(const bytes& data, Int level, Int wbits)
{
    Outcome o;
    Output out;
    z_stream z{};
    {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        int err = deflateInit2(&z, c_int(level), Z_DEFLATED, c_int(wbits), 8, Z_DEFAULT_STRATEGY);
        if (err == Z_MEM_ERROR)
            o.fail(Failure::memory_error, no_memory_compressing);
        else if (err == Z_STREAM_ERROR)
            o.fail(Failure::module_error, "Bad compression level");
        else if (err != Z_OK)
            o.zlib_error(z, err, "while compressing data");
        else {
            (void)run_deflate(z, data.view(), Z_FINISH, out, o, "while compressing data");
            err = deflateEnd(&z);
            if (o.failure == Failure::none && err != Z_OK)
                o.zlib_error(z, err, "while finishing compression");
        }
    }
    return reply(std::move(o), out.view(z));
}

Any decompress(const bytes& data, Int wbits, Int bufsize)
{
    // the first block's size, as asked for; what is too much to begin with comes when it is needed
    const auto first = static_cast<std::size_t>(std::clamp<std::int64_t>(bufsize.value(), 1, std::int64_t{64} << 20));
    Outcome o;
    Output out;
    z_stream z{};
    {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        Input in(z, data.view());
        int err = inflateInit2(&z, c_int(wbits));
        if (err == Z_MEM_ERROR)
            o.fail(Failure::memory_error, no_memory_decompressing);
        else if (err != Z_OK)
            o.zlib_error(z, err, "while preparing to decompress data");
        else {
            bool memory = out.start(z, 0, first);
            while (memory) {
                in.next();
                const int mode = in.last() ? Z_FINISH : Z_NO_FLUSH;
                do {
                    if (z.avail_out == 0 && !(memory = out.more(z)))
                        break;
                    err = ::inflate(&z, mode);
                } while (z.avail_out == 0 && (err == Z_OK || err == Z_BUF_ERROR));
                if (err != Z_OK && err != Z_BUF_ERROR)
                    break;
                if (in.last())
                    break;
            }
            if (!memory || err == Z_MEM_ERROR)
                o.fail(Failure::memory_error, no_memory_decompressing);
            else if (err != Z_STREAM_END)
                o.zlib_error(z, err, "while decompressing data");
            err = inflateEnd(&z);
            if (o.failure == Failure::none && err != Z_OK)
                o.zlib_error(z, err, "while finishing decompression");
        }
    }
    return reply(std::move(o), out.view(z));
}

Any open_deflate(Int level, Int method, Int wbits, Int mem_level, Int strategy, const bytes& zdict)
{
    Outcome o;
    auto* s = new (std::nothrow) Stream;
    if (s == nullptr) {
        o.fail(Failure::memory_error, "Can't allocate memory for compression object");
        return reply(std::move(o), {});
    }
    s->deflating = true;
    const int err = deflateInit2(&s->z, c_int(level), c_int(method), c_int(wbits), c_int(mem_level), c_int(strategy));
    if (err == Z_OK) {
        s->open = true;
        const std::string_view d = zdict.view();
        if (!d.empty()) {
            const int set = deflateSetDictionary(&s->z, reinterpret_cast<const Bytef*>(d.data()), static_cast<uInt>(d.size()));
            if (set != Z_OK)
                o.fail(Failure::value_error, set == Z_STREAM_ERROR ? "Invalid dictionary" : "deflateSetDictionary()");
        }
    }
    else if (err == Z_MEM_ERROR)
        o.fail(Failure::memory_error, "Can't allocate memory for compression object");
    else if (err == Z_STREAM_ERROR)
        o.fail(Failure::value_error, "Invalid initialization option");
    else
        o.zlib_error(s->z, err, "while creating compression object");
    return reply(std::move(o), {}, s);
}

Any open_inflate(Int wbits, const bytes& zdict)
{
    Outcome o;
    auto* s = new (std::nothrow) Stream;
    if (s == nullptr) {
        o.fail(Failure::memory_error, "Can't allocate memory for decompression object");
        return reply(std::move(o), {});
    }
    const int err = inflateInit2(&s->z, c_int(wbits));
    if (err == Z_OK) {
        s->open = true;
        const std::string_view d = zdict.view();
        // (a raw stream does not say that it needs one)
        if (!d.empty() && wbits.value() < 0) {
            const int set = inflateSetDictionary(&s->z, reinterpret_cast<const Bytef*>(d.data()), static_cast<uInt>(d.size()));
            if (set != Z_OK)
                o.zlib_error(s->z, set, "while setting zdict");
        }
    }
    else if (err == Z_STREAM_ERROR)
        o.fail(Failure::value_error, "Invalid initialization option");
    else if (err == Z_MEM_ERROR)
        o.fail(Failure::memory_error, "Can't allocate memory for decompression object");
    else
        o.zlib_error(s->z, err, "while creating decompression object");
    return reply(std::move(o), {}, s);
}

Any deflate(const Any& stream, const bytes& data, Int flush)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const int mode = c_int(flush);
    const char* const doing = mode == Z_NO_FLUSH ? "while compressing data" : "while flushing";
    Outcome o;
    Output out;
    std::size_t size = 0;
    {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        int err = run_deflate(s.z, data.view(), mode, out, o, doing);
        size = out.size(s.z);
        if (o.failure == Failure::none && mode != Z_NO_FLUSH) {
            if (err == Z_STREAM_END && mode == Z_FINISH) {
                err = end(s);
                if (err != Z_OK)
                    o.zlib_error(s.z, err, "while finishing compression");
            }
            else if (err != Z_OK && err != Z_BUF_ERROR)
                o.zlib_error(s.z, err, doing);
        }
    }
    return reply(std::move(o), out.first(size));
}

Any inflate(const Any& stream, const bytes& data, const bytes& zdict, Int max_length, bool finish)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const auto limit = static_cast<std::size_t>(std::min<std::uint64_t>(static_cast<std::uint64_t>(max_length.value()), SIZE_MAX));
    Outcome o;
    Output out;
    std::size_t size = 0;
    {
        const shadow::Kept<bytes> kept(data);
        const shadow::Kept<bytes> kept_dictionary(zdict);
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        z_stream& z = s.z;
        Input in(z, data.view());
        int err = Z_OK;
        bool memory = out.start(z, limit), full = false, dictionary = true;
        while (memory) {
            in.next();
            const int mode = !finish ? Z_SYNC_FLUSH : in.last() ? Z_FINISH : Z_NO_FLUSH;
            bool again = false;
            do {
                if (z.avail_out == 0) {
                    if (limit != 0 && out.size(z) == limit) {
                        full = true;
                        break;
                    }
                    if (!(memory = out.more(z)))
                        break;
                }
                err = ::inflate(&z, mode);
                again = z.avail_out == 0 && (err == Z_OK || err == Z_BUF_ERROR);
                if (err == Z_NEED_DICT && !finish && !zdict.view().empty()) {
                    const std::string_view d = zdict.view();
                    const int set = inflateSetDictionary(&z, reinterpret_cast<const Bytef*>(d.data()), static_cast<uInt>(d.size()));
                    dictionary = again = set == Z_OK;
                    if (!dictionary)
                        o.zlib_error(z, set, "while setting zdict");
                }
            } while (again);
            if (full || !memory || !dictionary || (err != Z_OK && err != Z_BUF_ERROR) || in.last())
                break;
        }
        size = out.size(z);
        o.left = memory && dictionary ? static_cast<std::int64_t>(in.left()) : -1;   // (CPython keeps nothing of the input then)
        z.avail_in = 0;
        if (!memory)
            o.fail(Failure::memory_error, no_memory_decompressing);
        else if (dictionary) {
            o.ended = err == Z_STREAM_END;
            if (finish) {
                if (o.ended && (err = end(s)) != Z_OK)
                    o.zlib_error(z, err, "while finishing decompression");
            }
            else if (!o.ended && err != Z_OK && err != Z_BUF_ERROR)
                o.zlib_error(z, err, "while decompressing data");
        }
    }
    return reply(std::move(o), out.first(size));
}

Any copy(const Any& stream)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    Outcome o;
    auto* to = new (std::nothrow) Stream;
    if (to == nullptr) {
        o.fail(Failure::memory_error, s.deflating ? "Can't allocate memory for compression object" : "Can't allocate memory for decompression object");
        return reply(std::move(o), {});
    }
    to->deflating = s.deflating;
    {
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        const int err = s.deflating ? deflateCopy(&to->z, &s.z) : inflateCopy(&to->z, &s.z);
        const char* const what = s.deflating ? "compression object" : "decompression object";
        if (err == Z_OK)
            to->open = true;
        else if (err == Z_STREAM_ERROR)
            o.fail(Failure::value_error, "Inconsistent stream state");
        else if (err == Z_MEM_ERROR)
            o.fail(Failure::memory_error, std::string("Can't allocate memory for ") + what);
        else
            o.zlib_error(s.z, err, s.deflating ? "while copying compression object" : "while copying decompression object");
    }
    return reply(std::move(o), {}, to);
}

Int crc32(const bytes& data, Int value)
{
    return checksum(data, value, [](uLong sum, const Bytef* p, uInt n) { return ::crc32(sum, p, n); });
}

Int adler32(const bytes& data, Int value)
{
    return checksum(data, value, [](uLong sum, const Bytef* p, uInt n) { return ::adler32(sum, p, n); });
}

#if defined(SNAKEHEAD_NATIVE_INSIDE)
// the library is in the program (its sources, a port, a static library): so is its licence
namespace {
const bool noted = (add_third_party_notices(
#include "zlib_notice.inc"
                        ),
                    true);
}
#endif

str version(bool runtime) { return str(std::string_view(runtime ? zlibVersion() : ZLIB_VERSION)); }

}  // namespace snakehead::zlib

// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime: bz2 over the C library libbzip2 (stdlib/bz2.py; docs/design/native-libs.md). Built only
// for a program that imports bz2.
//
// The loops over BZ2_bzCompress() and BZ2_bzDecompress() and the messages are those of CPython 3.14's
// Modules/_bz2module.c.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (runtime/LICENSE-CPYTHON in this repository). Changes: C++; an
// error is a reply that the Python module raises, which keeps the input that is left too.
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

#include <bzlib.h>

#include "snakehead/os.hpp"
#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::bz2 {

namespace {

#include "output.hpp"

using native::Failure;
using native::Reply;
using native::Resource;

// A stream of the program's. The lock: one call of libbzip2's at a time.
struct Stream {
    bz_stream z{};
    bool compressing = false;
    bool open = false;
    bool flushed = false;
    bool broken = false;   // (entered again after an error, BZ2_bzDecompress() may write out of bounds)
    os::mutex lock;
};

void release(void* p) noexcept
{
    auto* const s = static_cast<Stream*>(p);
    if (s->open)
        (void)(s->compressing ? BZ2_bzCompressEnd(&s->z) : BZ2_bzDecompressEnd(&s->z));
    delete s;
}

// What a call gives back, in C++'s memory: no heap object is made or touched under Blocked.
struct Outcome {
    Failure failure = Failure::none;
    std::string message;
    bool ended = false;
    std::int64_t left = 0;

    void fail(Failure f, const char* text)
    {
        failure = f;
        message = text;
    }
    // catch_bz2_error(): whether `code` is an error (module_error: the module's OSError)
    bool failed(int code)
    {
        switch (code) {
        case BZ_OK:
        case BZ_RUN_OK:
        case BZ_FLUSH_OK:
        case BZ_FINISH_OK:
        case BZ_STREAM_END: return false;
        case BZ_PARAM_ERROR: fail(Failure::value_error, "Internal error - invalid parameters passed to libbzip2"); break;
        case BZ_MEM_ERROR: fail(Failure::memory_error, ""); break;
        case BZ_DATA_ERROR:
        case BZ_DATA_ERROR_MAGIC: fail(Failure::module_error, "Invalid data stream"); break;
        default: fail(Failure::module_error, ("Unrecognized error from libbzip2: " + std::to_string(code)).c_str()); break;
        }
        return true;
    }
};

Any reply(const Outcome& o, std::string_view data, Stream* made = nullptr, std::size_t bytes_held = 0)
{
    const str message(o.message);
    const bytes out(o.failure == Failure::none ? data : std::string_view());
    Resource* resource = nullptr;
    if (made != nullptr) {
        resource = make<Resource>();
        resource->p = made;
        resource->release = &release;
        resource->bytes = bytes_held;
        ffi::detail::outside_taken(bytes_held);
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

// Another block of the output for libbzip2 to write to.
bool more(Output& out, bz_stream& z)
{
    z.avail_out = 0;
    if (!out.grow())
        return false;
    z.next_out = out.block();
    z.avail_out = static_cast<unsigned>(out.room());
    return true;
}

unsigned piece(std::size_t n) { return static_cast<unsigned>(std::min<std::size_t>(n, UINT_MAX)); }

}  // namespace

Any open_compress(Int level)
{
    Outcome o;
    auto* const s = new (std::nothrow) Stream;
    if (s == nullptr) {
        o.fail(Failure::memory_error, "");
        return reply(o, {});
    }
    s->compressing = true;
    const auto blocks = static_cast<int>(std::clamp<std::int64_t>(level.value(), 1, 9));
    s->open = !o.failed(BZ2_bzCompressInit(&s->z, blocks, 0, 0));
    // (bzip2.1, "MEMORY MANAGEMENT": 400 KB and 8 times the block)
    return reply(o, {}, s, 400 * 1024 + static_cast<std::size_t>(blocks) * 800 * 1000);
}

Any open_decompress()
{
    Outcome o;
    auto* const s = new (std::nothrow) Stream;
    if (s == nullptr) {
        o.fail(Failure::memory_error, "");
        return reply(o, {});
    }
    s->open = !o.failed(BZ2_bzDecompressInit(&s->z, 0, 0));
    return reply(o, {}, s, 64 * 1024 + 4 * 900 * 1000);   // (100 KB and 4 times the largest block)
}

Any compress(const Any& stream, const bytes& data, bool finish)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    Outcome o;
    Output out;
    std::size_t size = 0;
    {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        bz_stream& z = s.z;
        std::string_view rest = data.view();
        if (s.flushed || !s.compressing)
            o.fail(Failure::value_error, finish ? "Repeated call to flush()" : "Compressor has been flushed");
        else if (!more(out, z))
            o.fail(Failure::memory_error, "");
        else {
            s.flushed = finish;
            z.next_in = const_cast<char*>(rest.data());
            z.avail_in = 0;
            for (;;) {
                if (z.avail_in == 0 && !rest.empty()) {
                    z.avail_in = piece(rest.size());
                    rest.remove_prefix(z.avail_in);
                }
                if (!finish && z.avail_in == 0)
                    break;
                if (z.avail_out == 0 && !more(out, z)) {
                    o.fail(Failure::memory_error, "");
                    break;
                }
                const int code = BZ2_bzCompress(&z, finish ? BZ_FINISH : BZ_RUN);
                if (o.failed(code) || (finish && code == BZ_STREAM_END))
                    break;
            }
            size = out.size(z.avail_out);
        }
    }
    return reply(o, out.first(size));
}

// max_length: negative for no limit, never 0.
Any decompress(const Any& stream, const bytes& data, Int max_length)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const std::size_t limit = max_length.value() <= 0 ? 0 : static_cast<std::size_t>(std::min<std::uint64_t>(static_cast<std::uint64_t>(max_length.value()), SIZE_MAX));
    Outcome o;
    Output out(limit);
    std::size_t size = 0;
    {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        bz_stream& z = s.z;
        std::size_t left = data.view().size();
        if (s.broken || s.compressing)
            o.fail(Failure::value_error, "Decompressor is unusable after a previous error");
        else if (!more(out, z))
            o.fail(Failure::memory_error, "");
        else {
            z.next_in = const_cast<char*>(data.view().data());
            for (;;) {
                z.avail_in = piece(left);
                left -= z.avail_in;
                const int code = BZ2_bzDecompress(&z);
                left += z.avail_in;
                if (o.failed(code)) {
                    s.broken = true;
                    break;
                }
                if (code == BZ_STREAM_END) {
                    o.ended = true;
                    s.broken = true;   // (nothing more is read with it)
                    break;
                }
                if (left == 0)
                    break;
                if (z.avail_out == 0) {
                    if (limit != 0 && out.size(0) == limit)
                        break;
                    if (!more(out, z)) {
                        o.fail(Failure::memory_error, "");
                        break;
                    }
                }
            }
            size = out.size(z.avail_out);
        }
        z.next_in = nullptr;
        z.avail_in = 0;
        o.left = static_cast<std::int64_t>(left);
    }
    return reply(o, out.first(size));
}

#if defined(SNAKEHEAD_NATIVE_INSIDE)
// the library is in the program (its sources, a port, a static library): so is its licence
namespace {
const bool noted = (add_third_party_notices(
#include "bz2_notice.inc"
                        ),
                    true);
}
#endif

}  // namespace snakehead::bz2

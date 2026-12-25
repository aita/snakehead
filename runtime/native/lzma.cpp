// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime: lzma over the C library liblzma (stdlib/_lzma.py; docs/design/native-libs.md). Built only
// for a program that imports lzma.
//
// The loops over lzma_code(), which function of liblzma's makes each stream, and the messages are those of
// CPython 3.14's Modules/_lzmamodule.c.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (runtime/LICENSE-CPYTHON in this repository). Changes: C++; an
// error is a reply that the Python module raises, which keeps the input that is left too; filters come as numbers.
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
#include <utility>

#if defined(SNAKEHEAD_NATIVE_INSIDE)
#define LZMA_API_STATIC   // (Windows: not from a DLL)
#endif
#include <lzma.h>

#include "snakehead/os.hpp"
#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::lzma {

namespace {

#include "output.hpp"

using native::Failure;
using native::Resource;

// _lzma.py's
enum Format : std::int64_t { format_auto, format_xz, format_alone, format_raw };
constexpr std::int64_t check_unknown = LZMA_CHECK_ID_MAX + 1;

// A stream of the program's. The lock: one call of liblzma's at a time.
struct Stream {
    lzma_stream z = LZMA_STREAM_INIT;
    std::int64_t check = check_unknown;
    bool compressing = false;
    bool flushed = false;
    os::mutex lock;
};

void release(void* p) noexcept
{
    auto* const s = static_cast<Stream*>(p);
    lzma_end(&s->z);
    delete s;
}

// catch_lzma_error(): whether `code` is an error (module_error: LZMAError)
bool failed(Outcome& o, lzma_ret code)
{
    const char* why = nullptr;
    switch (code) {
    case LZMA_OK:
    case LZMA_GET_CHECK:
    case LZMA_NO_CHECK:
    case LZMA_STREAM_END: return false;
    case LZMA_MEM_ERROR: o.fail(Failure::memory_error, ""); return true;
    case LZMA_UNSUPPORTED_CHECK: why = "Unsupported integrity check"; break;
    case LZMA_MEMLIMIT_ERROR: why = "Memory usage limit exceeded"; break;
    case LZMA_FORMAT_ERROR: why = "Input format not supported by decoder"; break;
    case LZMA_OPTIONS_ERROR: why = "Invalid or unsupported options"; break;
    case LZMA_DATA_ERROR: why = "Corrupt input data"; break;
    case LZMA_BUF_ERROR: why = "Insufficient buffer space"; break;
    case LZMA_PROG_ERROR: why = "Internal error"; break;
    default: break;
    }
    o.fail(Failure::module_error, why != nullptr ? why : "Unrecognized error from liblzma: " + std::to_string(static_cast<int>(code)));
    return true;
}

// The filters _lzma.py gives (_packed() there): for each its id, a bit for each of the nine numbers after it
// that the program gave, and those numbers, of 8 bytes each, the lowest first.
class Filters {
public:
    static constexpr std::size_t numbers = 11, wrong = 9;   // (the bit `wrong`: a key or a value that is none of the filter's)

    // Whether they are taken; else `o` says why.
    bool read(std::string_view packed, Outcome& o)
    {
        const std::size_t n = std::min<std::size_t>(packed.size() / (numbers * 8), LZMA_FILTERS_MAX);
        for (std::size_t i = 0; i < n; ++i) {
            const auto number = [&](std::size_t k) {
                std::uint64_t v = 0;
                for (std::size_t b = 8; b-- > 0;)
                    v = v << 8 | static_cast<unsigned char>(packed[(i * numbers + k) * 8 + b]);
                return v;
            };
            const std::uint64_t given = number(1);
            const auto option = [&](std::size_t k, std::uint32_t otherwise) {
                return (given >> k & 1) != 0 ? static_cast<std::uint32_t>(number(2 + k)) : otherwise;
            };
            lzma_filter& f = filters[i];
            const char* kind = nullptr;
            f.id = number(0);
            switch (f.id) {
            case LZMA_FILTER_LZMA1:
            case LZMA_FILTER_LZMA2: {
                lzma_options_lzma& l = lzma_[i];
                const std::uint32_t preset = option(0, LZMA_PRESET_DEFAULT);
                if (lzma_lzma_preset(&l, preset)) {
                    o.fail(Failure::module_error, "Invalid compression preset: " + std::to_string(preset));
                    return false;
                }
                l.dict_size = option(1, l.dict_size);
                l.lc = option(2, l.lc);
                l.lp = option(3, l.lp);
                l.pb = option(4, l.pb);
                l.mode = static_cast<lzma_mode>(option(5, static_cast<std::uint32_t>(l.mode)));
                l.nice_len = option(6, l.nice_len);
                l.mf = static_cast<lzma_match_finder>(option(7, static_cast<std::uint32_t>(l.mf)));
                l.depth = option(8, l.depth);
                f.options = &l;
                kind = "LZMA";
                break;
            }
            case LZMA_FILTER_DELTA:
                delta_[i].type = LZMA_DELTA_TYPE_BYTE;
                delta_[i].dist = option(0, 1);
                f.options = &delta_[i];
                kind = "delta";
                break;
            default:   // (_lzma.py lets the BCJ filters through alone)
                bcj_[i].start_offset = option(0, 0);
                f.options = &bcj_[i];
                kind = "BCJ";
                break;
            }
            if ((given >> wrong & 1) != 0) {
                o.fail(Failure::value_error, std::string("Invalid filter specifier for ") + kind + " filter");
                return false;
            }
        }
        filters[n].id = LZMA_VLI_UNKNOWN;
        return true;
    }

    lzma_filter filters[LZMA_FILTERS_MAX + 1] = {};

private:
    lzma_options_lzma lzma_[LZMA_FILTERS_MAX] = {};
    lzma_options_delta delta_[LZMA_FILTERS_MAX] = {};
    lzma_options_bcj bcj_[LZMA_FILTERS_MAX] = {};
};

// What a stream takes of C's heap, where liblzma says (UINT64_MAX: options it does not take).
std::size_t held(std::uint64_t bytes)
{
    return bytes < (std::uint64_t{1} << 40) ? static_cast<std::size_t>(bytes) : 0;
}

// Another block of the output for liblzma to write to.
bool more(Output& out, lzma_stream& z)
{
    z.avail_out = 0;
    if (!out.grow())
        return false;
    z.next_out = reinterpret_cast<std::uint8_t*>(out.block());
    z.avail_out = out.room();
    return true;
}

const std::uint8_t* start(std::string_view data) { return reinterpret_cast<const std::uint8_t*>(data.data()); }

}  // namespace

// `chain`: the program gave filters.
Any open_compress(Int format, Int check, Int preset, const bytes& filters, bool chain)
{
    Outcome o;
    auto* const s = new (std::nothrow) Stream;
    if (s == nullptr) {
        o.fail(Failure::memory_error, "");
        return reply(o, {});
    }
    s->compressing = true;
    Filters given;
    const auto level = static_cast<std::uint32_t>(preset.value());
    const auto integrity = static_cast<lzma_check>(check.value());
    std::uint64_t takes = UINT64_MAX;
    if (!chain || given.read(filters.view(), o)) {
        lzma_options_lzma options{};
        const bool bad_level = !chain && lzma_lzma_preset(&options, level);
        const lzma_filter by_level[] = {{LZMA_FILTER_LZMA2, &options}, {LZMA_VLI_UNKNOWN, nullptr}};
        if (!bad_level)
            takes = lzma_raw_encoder_memusage(chain ? given.filters : by_level);
        const lzma_filter* const f = given.filters;
        lzma_ret code = LZMA_OK;
        if (format.value() == format_xz)
            code = chain ? lzma_stream_encoder(&s->z, f, integrity) : lzma_easy_encoder(&s->z, level, integrity);
        else if (format.value() == format_raw)
            code = lzma_raw_encoder(&s->z, f);
        else if (bad_level)
            o.fail(Failure::module_error, "Invalid compression preset: " + std::to_string(level));
        else if (!chain)
            code = lzma_alone_encoder(&s->z, &options);
        else if (f[0].id == LZMA_FILTER_LZMA1 && f[1].id == LZMA_VLI_UNKNOWN)
            code = lzma_alone_encoder(&s->z, static_cast<const lzma_options_lzma*>(f[0].options));
        else
            o.fail(Failure::value_error, "Invalid filter chain for FORMAT_ALONE - must be a single LZMA1 filter");
        if (o.failure == Failure::none)
            (void)failed(o, code);
    }
    return reply(o, {}, s, &release, held(takes));
}

// memlimit: negative for none.
Any open_decompress(Int format, Int memlimit, const bytes& filters)
{
    Outcome o;
    auto* const s = new (std::nothrow) Stream;
    if (s == nullptr) {
        o.fail(Failure::memory_error, "");
        return reply(o, {});
    }
    constexpr std::uint32_t tell = LZMA_TELL_ANY_CHECK | LZMA_TELL_NO_CHECK;
    const std::uint64_t limit = memlimit.sign() < 0 ? UINT64_MAX : static_cast<std::uint64_t>(memlimit.clamped());
    std::uint64_t takes = (8 << 20) + 128 * 1024;   // (the default preset's dictionary: the stream says its own later)
    switch (format.value()) {
    case format_xz: (void)failed(o, lzma_stream_decoder(&s->z, limit, tell)); break;
    case format_alone:
        s->check = LZMA_CHECK_NONE;
        (void)failed(o, lzma_alone_decoder(&s->z, limit));
        break;
    case format_raw: {
        s->check = LZMA_CHECK_NONE;
        Filters given;
        if (given.read(filters.view(), o)) {
            takes = lzma_raw_decoder_memusage(given.filters);
            (void)failed(o, lzma_raw_decoder(&s->z, given.filters));
        }
        break;
    }
    default: (void)failed(o, lzma_auto_decoder(&s->z, limit, tell)); break;
    }
    return reply(o, {}, s, &release, held(takes));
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
        lzma_stream& z = s.z;
        if (s.flushed || !s.compressing)
            o.fail(Failure::value_error, finish ? "Repeated call to flush()" : "Compressor has been flushed");
        else if (!more(out, z))
            o.fail(Failure::memory_error, "");
        else {
            s.flushed = finish;
            z.next_in = start(data.view());
            z.avail_in = data.view().size();
            const bool none = z.avail_in == 0;
            for (;;) {
                lzma_ret code = lzma_code(&z, finish ? LZMA_FINISH : LZMA_RUN);
                if (code == LZMA_BUF_ERROR && none && z.avail_out > 0)
                    code = LZMA_OK;   // (nothing to do is not an error)
                if (failed(o, code) || (finish ? code == LZMA_STREAM_END : z.avail_in == 0))
                    break;
                if (z.avail_out == 0 && !more(out, z)) {
                    o.fail(Failure::memory_error, "");
                    break;
                }
            }
            size = out.size(z.avail_out);
        }
        z.next_in = nullptr;
        z.avail_in = 0;
    }
    return reply(o, out.first(size));
}

// max_length: negative for no limit.
Any decompress(const Any& stream, const bytes& data, Int max_length)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const bool nothing = max_length.value() == 0;   // (no room at all, which liblzma may be called with)
    const std::size_t limit = max_length.value() <= 0 ? 0 : static_cast<std::size_t>(std::min<std::uint64_t>(static_cast<std::uint64_t>(max_length.value()), SIZE_MAX));
    Outcome o;
    Output out(limit);
    std::size_t size = 0;
    {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        lzma_stream& z = s.z;
        z.avail_out = 0;
        if (!nothing && !more(out, z))
            o.fail(Failure::memory_error, "");
        else {
            z.next_in = start(data.view());
            z.avail_in = data.view().size();
            for (;;) {
                lzma_ret code = lzma_code(&z, LZMA_RUN);
                if (code == LZMA_BUF_ERROR && z.avail_in == 0 && z.avail_out > 0)
                    code = LZMA_OK;   // (more input is needed: not an error)
                if (failed(o, code))
                    break;
                if (code == LZMA_GET_CHECK || code == LZMA_NO_CHECK)
                    s.check = lzma_get_check(&z);
                if (code == LZMA_STREAM_END) {
                    o.ended = true;
                    break;
                }
                // (the output first: with no input left there may still be more of it)
                if (z.avail_out == 0) {
                    if (nothing || (limit != 0 && out.size(0) == limit))
                        break;
                    if (!more(out, z)) {
                        o.fail(Failure::memory_error, "");
                        break;
                    }
                } else if (z.avail_in == 0)
                    break;
            }
            size = out.size(z.avail_out);
            o.left = static_cast<std::int64_t>(z.avail_in);
        }
        z.next_in = nullptr;
        z.avail_in = 0;
    }
    return reply(o, out.first(size));
}

// The integrity check of the input so far.
Int check(const Any& stream)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Int{};
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const threading::Blocked waiting;
    const std::lock_guard<os::mutex> hold(s.lock);
    return Int(s.check);
}

bool is_check_supported(Int check)
{
    return lzma_check_is_supported(static_cast<lzma_check>(check.value())) != 0;
}

#if defined(SNAKEHEAD_NATIVE_INSIDE)
// the library is in the program (its sources, a static library): so is its licence
namespace {
const bool noted = (add_third_party_notices(
#include "lzma_notice.inc"
                        ),
                    true);
}
#endif

}  // namespace snakehead::lzma

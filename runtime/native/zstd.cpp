// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime: compression.zstd over the C library libzstd (stdlib/compression/zstd.py;
// docs/design/native-libs.md). Built only for a program that imports compression.zstd.
//
// The loops over ZSTD_compressStream2() and ZSTD_decompressStream(), how a dictionary is given to a stream, and the
// messages are those of CPython 3.14's Modules/_zstd (_zstdmodule.c, compressor.c, decompressor.c, zstddict.c).
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (runtime/LICENSE-CPYTHON in this repository). Changes: C++; an
// error is a reply that the Python module raises, which keeps the input that is left too.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <algorithm>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include <zdict.h>
#include <zstd.h>

#include "snakehead/os.hpp"
#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::zstd {

namespace {

#include "output.hpp"

using native::Failure;
using native::Resource;

// A dictionary, and what libzstd made of it: for each level of compression, and to decompress. The streams that use
// it own it too, as the collector frees what it finds in any order.
struct Dict {
    std::string content;
    std::map<int, ZSTD_CDict*> compressing;
    ZSTD_DDict* decompressing = nullptr;
    os::mutex lock;

    Dict() = default;
    Dict(const Dict&) = delete;
    Dict& operator=(const Dict&) = delete;
    ~Dict()
    {
        for (const auto& [level, d] : compressing)
            (void)ZSTD_freeCDict(d);
        (void)ZSTD_freeDDict(decompressing);
    }
};
using Shared = std::shared_ptr<Dict>;

void release_dict(void* p) noexcept { delete static_cast<Shared*>(p); }

// A stream of the program's: one of the two contexts. The lock: one call of libzstd's at a time.
struct Stream {
    ZSTD_CCtx* c = nullptr;
    ZSTD_DCtx* d = nullptr;
    int level = ZSTD_defaultCLevel();
    bool threads = false;   // (libzstd's own: nb_workers)
    std::vector<Shared> dicts;
    os::mutex lock;

    Stream() = default;
    Stream(const Stream&) = delete;
    Stream& operator=(const Stream&) = delete;
    ~Stream()
    {
        (void)ZSTD_freeCCtx(c);
        (void)ZSTD_freeDCtx(d);
    }
    std::size_t held() const { return c != nullptr ? ZSTD_sizeof_CCtx(c) : ZSTD_sizeof_DCtx(d); }
};

void release(void* p) noexcept { delete static_cast<Stream*>(p); }

// set_zstd_error(): whether `code` is an error (module_error: ZstdError)
bool failed(Outcome& o, std::size_t code, const char* doing)
{
    if (ZSTD_isError(code) == 0)
        return false;
    o.fail(Failure::module_error, std::string("Unable to ") + doing + ": " + ZSTD_getErrorName(code));
    return true;
}

bool bounded(ZSTD_bounds& b, int key, bool compressing)
{
    b = compressing ? ZSTD_cParam_getBounds(static_cast<ZSTD_cParameter>(key)) : ZSTD_dParam_getBounds(static_cast<ZSTD_dParameter>(key));
    return ZSTD_isError(b.error) == 0;
}

// set_parameter_error()
void bad_parameter(Outcome& o, int key, int value, bool compressing)
{
    static constexpr std::pair<int, const char*> names[] = {
        {ZSTD_c_compressionLevel, "compression_level"},
        {ZSTD_c_windowLog, "window_log"},
        {ZSTD_c_hashLog, "hash_log"},
        {ZSTD_c_chainLog, "chain_log"},
        {ZSTD_c_searchLog, "search_log"},
        {ZSTD_c_minMatch, "min_match"},
        {ZSTD_c_targetLength, "target_length"},
        {ZSTD_c_strategy, "strategy"},
        {ZSTD_c_enableLongDistanceMatching, "enable_long_distance_matching"},
        {ZSTD_c_ldmHashLog, "ldm_hash_log"},
        {ZSTD_c_ldmMinMatch, "ldm_min_match"},
        {ZSTD_c_ldmBucketSizeLog, "ldm_bucket_size_log"},
        {ZSTD_c_ldmHashRateLog, "ldm_hash_rate_log"},
        {ZSTD_c_contentSizeFlag, "content_size_flag"},
        {ZSTD_c_checksumFlag, "checksum_flag"},
        {ZSTD_c_dictIDFlag, "dict_id_flag"},
        {ZSTD_c_nbWorkers, "nb_workers"},
        {ZSTD_c_jobSize, "job_size"},
        {ZSTD_c_overlapLog, "overlap_log"},
    };
    std::string name = "unknown parameter (key " + std::to_string(key) + ")";
    if (compressing) {
        for (const auto& [k, n] : names)
            if (k == key)
                name = n;
    } else if (key == ZSTD_d_windowLogMax)
        name = "window_log_max";
    const std::string kind = compressing ? "compression" : "decompression";
    ZSTD_bounds b{};
    if (!bounded(b, key, compressing))
        o.fail(Failure::value_error, "invalid " + kind + " parameter '" + name + "'");
    else
        o.fail(Failure::value_error, kind + " parameter '" + name + "' received an illegal value " + std::to_string(value)
                                         + "; the valid range is [" + std::to_string(b.lowerBound) + ", " + std::to_string(b.upperBound) + "]");
}

int c_int(Int v) { return static_cast<int>(v.value()); }

// Another block of the output, of `first` bytes or the next size, for libzstd to write to.
bool more(Output& out, ZSTD_outBuffer& z, std::size_t first = 0)
{
    if (!out.grow(first))
        return false;
    z = {out.block(), out.room(), 0};
    return true;
}

// The sizes of the samples, as zstd.py packs them: 8 bytes each, the lowest first.
std::vector<std::size_t> unpacked(std::string_view sizes)
{
    std::vector<std::size_t> out(sizes.size() / 8);
    for (std::size_t i = 0; i < out.size(); ++i)
        for (std::size_t b = 8; b-- > 0;)
            out[i] = out[i] << 8 | static_cast<unsigned char>(sizes[i * 8 + b]);
    return out;
}

// A stream takes most of its memory at its first call: what it holds more than before, for the collector's pace.
class Growth {
public:
    Growth(Resource* r, const Stream& s) : r_(r), s_(s) {}
    void read()   // (under the stream's lock)
    {
        const std::size_t now = s_.held();
        if (now > r_->bytes) {
            by_ = now - r_->bytes;
            r_->bytes = now;
        }
    }
    void tell() const
    {
        if (by_ != 0)
            ffi::detail::outside_taken(by_);
    }

private:
    Resource* r_;
    const Stream& s_;
    std::size_t by_ = 0;
};

}  // namespace

str version() { return str(std::string_view(ZSTD_versionString())); }
Int version_number() { return Int(static_cast<std::int64_t>(ZSTD_versionNumber())); }
Int default_level() { return Int(static_cast<std::int64_t>(ZSTD_defaultCLevel())); }

// The reply's left: the lowest or the highest value of a parameter.
Any bound(Int key, bool compressing, bool highest)
{
    Outcome o;
    ZSTD_bounds b{};
    if (bounded(b, c_int(key), compressing))
        o.left = highest ? b.upperBound : b.lowerBound;
    else
        (void)failed(o, b.error, compressing ? "get zstd compression parameter bounds" : "get zstd decompression parameter bounds");
    return reply(o, {});
}

// The reply's left: the dictionary's id, 0 for one without a header.
Any open_dict(const bytes& content)
{
    Outcome o;
    auto* const p = new Shared(std::make_shared<Dict>());
    (*p)->content = content.view();
    o.left = ZSTD_getDictID_fromDict((*p)->content.data(), (*p)->content.size());
    return reply(o, {}, p, &release_dict, (*p)->content.size());
}

Any open(bool compressing)
{
    Outcome o;
    auto* const s = new Stream;
    if (compressing)
        s->c = ZSTD_createCCtx();
    else
        s->d = ZSTD_createDCtx();
    if (s->c == nullptr && s->d == nullptr) {
        o.fail(Failure::module_error, compressing ? "Unable to create ZSTD_CCtx instance." : "Unable to create ZSTD_DCtx instance.");
        delete s;
        return reply(o, {});
    }
    return reply(o, {}, s, &release, s->held());
}

Any set_parameter(const Any& stream, Int key, Int value)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const int k = c_int(key), v = c_int(value);
    Outcome o;
    {
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        if (s.c != nullptr && k == ZSTD_c_compressionLevel) {
            if (v < ZSTD_minCLevel() || v > ZSTD_maxCLevel())
                o.fail(Failure::value_error, "illegal compression level " + std::to_string(v) + "; the valid range is ["
                                                 + std::to_string(ZSTD_minCLevel()) + ", " + std::to_string(ZSTD_maxCLevel()) + "]");
            else {
                s.level = v;
                (void)failed(o, ZSTD_CCtx_setParameter(s.c, ZSTD_c_compressionLevel, v), "set zstd compression level");
            }
        } else {
            const std::size_t code = s.c != nullptr ? ZSTD_CCtx_setParameter(s.c, static_cast<ZSTD_cParameter>(k), v)
                                                    : ZSTD_DCtx_setParameter(s.d, static_cast<ZSTD_dParameter>(k), v);
            if (ZSTD_isError(code) != 0)
                bad_parameter(o, k, v, s.c != nullptr);
            else if (s.c != nullptr && k == ZSTD_c_nbWorkers && v != 0)
                s.threads = true;
        }
    }
    return reply(o, {});
}

// how: 0 a digested dictionary, 1 one that is not, 2 a prefix.
Any load_dict(const Any& stream, const Any& dict, Int how)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    Resource* const given = native::resource_of(dict, &release_dict);
    if (given == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const Shared shared = *static_cast<Shared*>(given->p);
    Dict& d = *shared;
    Outcome o;
    {
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        const std::lock_guard<os::mutex> hold_dict(d.lock);
        s.dicts.push_back(shared);
        const char* const text = d.content.data();
        const std::size_t size = d.content.size();
        const char* made = nullptr;
        std::size_t code = 0;
        if (s.c != nullptr) {
            if (how.value() == 0) {
                ZSTD_CDict*& digested = d.compressing[s.level];
                if (digested == nullptr)
                    digested = ZSTD_createCDict(text, size, s.level);
                if (digested == nullptr)
                    made = "ZSTD_CDict";
                else
                    code = ZSTD_CCtx_refCDict(s.c, digested);
            } else
                code = how.value() == 1 ? ZSTD_CCtx_loadDictionary(s.c, text, size) : ZSTD_CCtx_refPrefix(s.c, text, size);
        } else if (how.value() == 0) {
            if (d.decompressing == nullptr)
                d.decompressing = ZSTD_createDDict(text, size);
            if (d.decompressing == nullptr)
                made = "ZSTD_DDict";
            else
                code = ZSTD_DCtx_refDDict(s.d, d.decompressing);
        } else
            code = how.value() == 1 ? ZSTD_DCtx_loadDictionary(s.d, text, size) : ZSTD_DCtx_refPrefix(s.d, text, size);
        if (made != nullptr)
            o.fail(Failure::module_error, std::string("Failed to create a ") + made + " instance from Zstandard dictionary content.");
        else
            (void)failed(o, code, s.c != nullptr ? "load Zstandard dictionary or prefix for compression"
                                                 : "load Zstandard dictionary or prefix for decompression");
    }
    return reply(o, {});
}

// size: negative for one not known.
Any pledge(const Any& stream, Int size)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    Outcome o;
    {
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        const unsigned long long n = size.sign() < 0 ? ZSTD_CONTENTSIZE_UNKNOWN : static_cast<unsigned long long>(size.clamped());
        if (s.c != nullptr)
            (void)failed(o, ZSTD_CCtx_setPledgedSrcSize(s.c, n), "set pledged uncompressed content size");
    }
    return reply(o, {});
}

// mode: ZSTD_EndDirective's number.
Any compress(const Any& stream, const bytes& data, Int mode)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const auto directive = static_cast<ZSTD_EndDirective>(c_int(mode));
    Outcome o;
    Output out;
    Growth growth(resource, s);
    ZSTD_outBuffer z{};
    if (s.c == nullptr) {
        o.fail(Failure::value_error, "this stream decompresses");
        return reply(o, {});
    }
    {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        ZSTD_inBuffer in{data.view().data(), data.view().size(), 0};
        // libzstd's own threads take the input, and give what they have of the output, whenever they are ready
        const bool ready = s.threads && directive == ZSTD_e_continue;
        const std::size_t first = ready ? 0 : ZSTD_compressBound(in.size);
        if (ZSTD_isError(first) != 0 || !more(out, z, first))
            o.fail(Failure::memory_error, "");
        while (o.failure == Failure::none) {
            std::size_t left = 0;
            do
                left = ZSTD_compressStream2(s.c, &z, &in, directive);
            while (ready && z.pos != z.size && in.pos != in.size && ZSTD_isError(left) == 0);
            if (failed(o, left, "compress Zstandard data"))
                break;
            if (ready ? z.pos != z.size : left == 0)
                break;
            if (z.pos == z.size && !more(out, z))
                o.fail(Failure::memory_error, "");
        }
        if (o.failure != Failure::none)
            (void)ZSTD_CCtx_reset(s.c, ZSTD_reset_session_only);
        growth.read();
    }
    growth.tell();
    return reply(o, out.view(z.size - z.pos));
}

// max_length: negative for no limit.
Any decompress(const Any& stream, const bytes& data, Int max_length)
{
    Resource* const resource = native::resource_of(stream, &release);
    if (resource == nullptr)
        return Any();
    const shadow::Kept<Resource*> kept_stream(resource);
    auto& s = *static_cast<Stream*>(resource->p);
    const bool nothing = max_length.value() == 0;   // (no room at all, which libzstd may be called with)
    const std::size_t limit = max_length.value() <= 0 ? 0 : static_cast<std::size_t>(std::min<std::uint64_t>(static_cast<std::uint64_t>(max_length.value()), SIZE_MAX));
    Outcome o;
    Output out(limit);
    Growth growth(resource, s);
    ZSTD_outBuffer z{};
    if (s.d == nullptr) {
        o.fail(Failure::value_error, "this stream compresses");
        return reply(o, {});
    }
    {
        const shadow::Kept<bytes> kept(data);
        const threading::Blocked waiting;
        const std::lock_guard<os::mutex> hold(s.lock);
        ZSTD_inBuffer in{data.view().data(), data.view().size(), 0};
        if (!nothing && !more(out, z))
            o.fail(Failure::memory_error, "");
        while (o.failure == Failure::none) {
            const std::size_t left = ZSTD_decompressStream(s.d, &z, &in);
            if (failed(o, left, "decompress Zstandard data"))
                break;
            if (left == 0) {
                o.ended = true;
                break;
            }
            // (the output first: with no input left there may still be more of it)
            if (z.pos == z.size) {
                if (nothing || (limit != 0 && out.size(0) == limit))
                    break;
                if (!more(out, z))
                    o.fail(Failure::memory_error, "");
            } else if (in.pos == in.size)
                break;
        }
        if (o.failure != Failure::none)
            (void)ZSTD_DCtx_reset(s.d, ZSTD_reset_session_only);
        o.left = static_cast<std::int64_t>(in.size - in.pos);
        growth.read();
    }
    growth.tell();
    return reply(o, out.view(z.size - z.pos));
}

// The reply's data: a dictionary of at most dict_size bytes, trained on the samples (all of them, and the size of each).
Any train(const bytes& samples, const bytes& sizes, Int dict_size)
{
    Outcome o;
    Output out;
    std::size_t size = 0;
    const std::vector<std::size_t> each = unpacked(sizes.view());
    {
        const shadow::Kept<bytes> kept(samples);
        const threading::Blocked waiting;
        if (!out.grow(static_cast<std::size_t>(dict_size.value())))
            o.fail(Failure::memory_error, "");
        else {
            const std::size_t n = ZDICT_trainFromBuffer(out.block(), out.room(), samples.view().data(), each.data(), static_cast<unsigned>(each.size()));
            if (!failed(o, n, "train the Zstandard dictionary"))
                size = n;
        }
    }
    return reply(o, out.first(size));
}

Any finalize(const bytes& content, const bytes& samples, const bytes& sizes, Int dict_size, Int level)
{
    Outcome o;
    Output out;
    std::size_t size = 0;
    const std::vector<std::size_t> each = unpacked(sizes.view());
    {
        const shadow::Kept<bytes> kept(samples), kept_content(content);
        const threading::Blocked waiting;
        if (!out.grow(static_cast<std::size_t>(dict_size.value())))
            o.fail(Failure::memory_error, "");
        else {
            ZDICT_params_t how{};   // (no messages; an id of libzstd's choice)
            how.compressionLevel = c_int(level);
            const std::size_t n = ZDICT_finalizeDictionary(out.block(), out.room(), content.view().data(), content.view().size(), samples.view().data(),
                                                           each.data(), static_cast<unsigned>(each.size()), how);
            if (!failed(o, n, "finalize the Zstandard dictionary"))
                size = n;
        }
    }
    return reply(o, out.first(size));
}

// The reply's left: the bytes of the first frame of `data`.
Any frame_size(const bytes& data)
{
    Outcome o;
    const std::size_t n = ZSTD_findFrameCompressedSize(data.view().data(), data.view().size());
    if (ZSTD_isError(n) != 0)
        o.fail(Failure::module_error, std::string("Error when finding the compressed size of a Zstandard frame. Ensure the frame_buffer argument "
                                                  "starts from the beginning of a frame, and its length is not less than this complete frame. "
                                                  "Zstd error message: ") + ZSTD_getErrorName(n) + ".");
    else
        o.left = static_cast<std::int64_t>(n);
    return reply(o, {});
}

// The reply's message: the size of the first frame's content in digits, nothing where its header does not say;
// left: its dictionary's id, or 0.
Any frame_info(const bytes& data)
{
    Outcome o;
    const std::string_view text = data.view();
    const unsigned long long n = ZSTD_getFrameContentSize(text.data(), text.size());
    if (n == ZSTD_CONTENTSIZE_ERROR)
        o.fail(Failure::module_error, "Error when getting information from the header of a Zstandard frame. Ensure the frame_buffer argument "
                                      "starts from the beginning of a frame, and its length is not less than the frame header (6~18 bytes).");
    else {
        if (n != ZSTD_CONTENTSIZE_UNKNOWN)
            o.message = std::to_string(n);
        o.left = ZSTD_getDictID_fromFrame(text.data(), text.size());
    }
    return reply(o, {});
}

#if defined(SNAKEHEAD_NATIVE_INSIDE)
// the library is in the program (its sources, a static library): so is its licence
namespace {
const bool noted = (add_third_party_notices(
#include "zstd_notice.inc"
                        ),
                    true);
}
#endif

}  // namespace snakehead::zstd

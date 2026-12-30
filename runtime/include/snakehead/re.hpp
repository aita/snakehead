// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's part of the module re (stdlib/re declares these with @cpp, Stdmods.externs;
// docs/design/re.md).
//
// Adapted from CPython 3.14's Modules/_sre/sre.c (unicode_iscased; sre_category in src/re.cpp).
// Copyright (c) 1997-2001 by Secret Labs AB. All rights reserved.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Of the SRE
// library CPython says: This version of the SRE library can be redistributed under CNRI's Python
// 1.6 license. For any other use, please contact Secret Labs AB (info@pythonware.com). Portions of
// this engine have been developed in cooperation with CNRI. Hewlett-Packard provided funding for
// 1.6 integration and other work.
// Changes: C++ over the runtime's own Unicode tables.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <cstdint>
#include <cstring>
#endif

#include "any.hpp"
#include "bytes.hpp"
#include "core.hpp"
#include "int.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead::re {

// The one character c lowers or uppers to: the first of its full mapping, as CPython's
// Py_UNICODE_TOLOWER and Py_UNICODE_TOUPPER give it.
std::uint32_t lower_code(std::uint32_t c);
std::uint32_t upper_code(std::uint32_t c);

inline Int lower(Int c) { return Int(static_cast<std::int64_t>(lower_code(static_cast<std::uint32_t>(c.value())))); }
// Whether c has another case
inline bool iscased(Int c)
{
    const std::uint32_t u = static_cast<std::uint32_t>(c.value());
    return u != lower_code(u) || u != upper_code(u);
}

// -- the text a pattern is matched against --------------------------------------------------------
//
// The engine holds a str or a bytes as the object it is (a snakehead::Any), and a place in it as a
// byte offset from the object's start: the first byte is at text_start(), and nothing but the
// object is read to load one. The engine tests every place against the text's end before it loads
// (no check here). A str is UTF-8: the functions of characters are for a str that is not all ASCII.

inline Any text_of_str(const str& s) { return box(s); }
inline Any text_of_bytes(const bytes& b)
{
    // (the object alone: box() has no form for a bytes)
    return Any::of_object(&BytesObject::descriptor, const_cast<BytesObject*>(b.object()));
}
inline std::int64_t str_start() { return static_cast<std::int64_t>(sizeof(StrObject)); }
inline std::int64_t bytes_start() { return static_cast<std::int64_t>(sizeof(BytesObject)); }
// the size in bytes
inline std::int64_t str_size(const str& s) { return static_cast<std::int64_t>(s.view().size()); }

namespace detail {
SNAKEHEAD_INLINE const unsigned char* base(const Any& t) { return reinterpret_cast<const unsigned char*>(t.object_unchecked()); }
SNAKEHEAD_INLINE bool continues(unsigned char b) { return (b & 0xC0) == 0x80; }
}  // namespace detail

SNAKEHEAD_INLINE std::int64_t load(const Any& t, std::int64_t at) { return detail::base(t)[at]; }

// The character at `at`, whose first byte is not ASCII; the place after it; the place of the one
// before `at` (of any text: a byte that is no continuation starts a character).
inline std::int64_t code_at(const Any& t, std::int64_t at)
{
    const unsigned char* p = detail::base(t) + at;
    if (p[0] < 0xE0)
        return (p[0] & 0x1F) << 6 | (p[1] & 0x3F);
    if (p[0] < 0xF0)
        return (p[0] & 0x0F) << 12 | (p[1] & 0x3F) << 6 | (p[2] & 0x3F);
    return (p[0] & 0x07) << 18 | (p[1] & 0x3F) << 12 | (p[2] & 0x3F) << 6 | (p[3] & 0x3F);
}
SNAKEHEAD_INLINE std::int64_t after(const Any& t, std::int64_t at)
{
    const unsigned char b = detail::base(t)[at];
    return at + (b < 0x80 ? 1 : b < 0xE0 ? 2 : b < 0xF0 ? 3 : 4);
}
SNAKEHEAD_INLINE std::int64_t before(const Any& t, std::int64_t at)
{
    const unsigned char* p = detail::base(t);
    do
        --at;
    while (detail::continues(p[at]));
    return at;
}

// table[c] of a table of 256 bytes
SNAKEHEAD_INLINE bool flag(const bytes& table, std::int64_t c) { return table.object()->data()[c] != 0; }

// The first place from `at` whose byte the table does not have (span) or has (skip); `end` if none.
inline std::int64_t span(const Any& t, std::int64_t at, std::int64_t end, const bytes& table)
{
    const unsigned char *p = detail::base(t), *f = table.object()->data();
    while (at < end && f[p[at]] != 0)
        ++at;
    return at;
}
inline std::int64_t skip(const Any& t, std::int64_t at, std::int64_t end, const bytes& table)
{
    const unsigned char *p = detail::base(t), *f = table.object()->data();
    while (at < end && f[p[at]] == 0)
        ++at;
    return at;
}

// The first place in [at, end) that has its bytes at each of `places` places (8 at most): the byte c may be the k-th where bit
// k of masks[c] (a table of 256 bytes) is set. `end` if there is none. (Shift-and: bit k of `held` says that the k + 1 bytes
// read last may be the first k + 1.)
inline std::int64_t find_heads(const Any& t, std::int64_t at, std::int64_t end, const bytes& masks, std::int64_t places)
{
    const unsigned char *p = detail::base(t), *m = masks.object()->data();
    const unsigned whole = 1u << (places - 1);
    unsigned held = 0;
    for (; at < end; ++at) {
        held = (held << 1 | 1u) & m[p[at]];
        if ((held & whole) != 0)
            return at - places + 1;
    }
    return end;
}

// The first place of the byte b in [at, end), or `end`; the last in [from, at], or -1 (the byte at
// `at` is the text's too, or its NUL).
inline std::int64_t find_byte(const Any& t, std::int64_t at, std::int64_t end, std::int64_t b)
{
    if (at >= end)
        return end;
    const unsigned char* p = detail::base(t);
    const void* found = std::memchr(p + at, static_cast<int>(b), static_cast<std::size_t>(end - at));
    return found != nullptr ? static_cast<const unsigned char*>(found) - p : end;
}
inline std::int64_t rfind_byte(const Any& t, std::int64_t from, std::int64_t at, std::int64_t b)
{
    const unsigned char* p = detail::base(t);
    while (at >= from && p[at] != b)
        --at;
    return at >= from ? at : -1;
}

// Whether the bytes of `part` are at `at`; the first place of them in [at, end), or -1.
SNAKEHEAD_INLINE bool has_at(const Any& t, std::int64_t at, std::int64_t end, const bytes& part)
{
    const BytesObject* o = part.object();
    const unsigned char *p = detail::base(t) + at, *q = o->data();
    // (most places differ in the first byte: no call for those)
    return static_cast<std::int64_t>(o->size) <= end - at && (o->size == 0 || (*p == *q && std::memcmp(p, q, o->size) == 0));
}
std::int64_t find_part(const Any& t, std::int64_t at, std::int64_t end, const bytes& part);
// Whether the n bytes at a and at b are the same
inline bool same_bytes(const Any& t, std::int64_t a, std::int64_t b, std::int64_t n)
{
    return std::memcmp(detail::base(t) + a, detail::base(t) + b, static_cast<std::size_t>(n)) == 0;
}

// Whether the character c is of the category (the numbers of stdlib/re/_constants.py).
bool in_category(std::int64_t category, std::int64_t c);

// The character's one-character lower or upper case, as lower() and lower_code() above
inline std::int64_t lower_char(std::int64_t c) { return lower_code(static_cast<std::uint32_t>(c)); }
inline std::int64_t upper_char(std::int64_t c) { return upper_code(static_cast<std::uint32_t>(c)); }

// A safe point (interrupt.hpp): library code has none of its own, and a match may take long.
SNAKEHEAD_INLINE void poll()
{
#if !defined(SNAKEHEAD_NO_INTERRUPT_CHECKS)
    [[maybe_unused]] const bool goes_on = safepoint();   // (false: KeyboardInterrupt is pending)
#endif
}

// Between a str's code points and its bytes (without the object's header): through its index.
std::int64_t offset_of_index(const str& s, std::int64_t index);
std::int64_t index_of_offset(const str& s, std::int64_t offset);
// the str of the bytes [a, b) of s
str part_of(const str& s, std::int64_t a, std::int64_t b);
// the byte of s at `at`, or 0 past its end
SNAKEHEAD_INLINE std::int64_t byte_or_none(const str& s, std::int64_t at)
{
    const std::string_view t = s.view();
    return static_cast<std::uint64_t>(at) < t.size() ? static_cast<unsigned char>(t[static_cast<std::size_t>(at)]) : 0;
}
// The str of those bytes that `names` holds; else a new one, put there. (`names`: a hash table of a power of 2 places, ""
// where one is free, which grows to as many places as s has bytes)
str json_name(const str& s, std::int64_t a, std::int64_t b, const list<str>& names);
str json_name(const str& s, std::int64_t a, std::int64_t b, const list<Object*>& names);   // (the VM's list[str])
// The place of that str in `shared`, a hash table of a power of 2 places that keeps the first names it is given, whatever
// document they are of: put there where it has room, or -1 (a long name's too)
std::int64_t json_place(const str& s, std::int64_t a, std::int64_t b, const list<str>& shared);
std::int64_t json_place(const str& s, std::int64_t a, std::int64_t b, const list<Object*>& shared);
// Whether the bytes of s from `at` on are the name's, and a quote after them
SNAKEHEAD_INLINE bool json_is_name(const str& s, std::int64_t at, const str& name)
{
    const std::string_view t = s.view(), n = name.view();
    const auto from = static_cast<std::size_t>(at);
    return !n.empty() && from + n.size() < t.size() && t[from + n.size()] == '"' && t[from] == n[0] && std::memcmp(t.data() + from, n.data(), n.size()) == 0;
}
// Room for n entries in a new dict
template <class D>
void json_room(const D& d, std::int64_t n) { d.reserve(n); }
// The first byte of s from `at` on that ends a run of a JSON string's plain characters: a quote, a backslash or, with
// `controls`, a control character; the size of s where there is none
std::int64_t json_plain_end(const str& s, std::int64_t at, bool controls);

// Whether s holds none of & < > (and with `attribute`, none of " \t \n \r)
bool xml_plain(const str& s, bool attribute);
// What a JSON document's text is written into: a str at its end; a str in quotes with its escapes (with `ascii`, of
// each character that is not ASCII too); and the text as a str
void json_put(const bytearray& out, const str& s);
void json_quote(const bytearray& out, const str& s, bool ascii);
str json_text(const bytearray& out);

}  // namespace snakehead::re

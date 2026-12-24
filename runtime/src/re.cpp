// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's part of the module re (snakehead/re.hpp, whose notice is this file's too: the
// categories are Modules/_sre/sre.c's sre_category). str.cpp has what reads a str's index.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include <cstdint>
#include <cstring>
#include <string_view>

#include "snakehead/re.hpp"
#include "snakehead/core/unicode.hpp"
#endif

namespace snakehead::re {

namespace {

std::uint32_t mapped(std::uint32_t c, std::int32_t field, bool several)
{
    if (several)
        return snk_unicode_special[field & 0xFFFFFF];
    return static_cast<std::uint32_t>(static_cast<std::int32_t>(c) + field);
}

}  // namespace

std::uint32_t lower_code(std::uint32_t c)
{
    const snk_unicode_record& r = snk_unicode_records[snk_unicode_find(c)];
    return mapped(c, r.lower, (r.flags & SNK_UNICODE_EXT_LOWER) != 0);
}

std::uint32_t upper_code(std::uint32_t c)
{
    const snk_unicode_record& r = snk_unicode_records[snk_unicode_find(c)];
    return mapped(c, r.upper, (r.flags & SNK_UNICODE_EXT_UPPER) != 0);
}

bool in_category(std::int64_t category, std::int64_t c)
{
    // (in stdlib/re/_constants.py's order: ASCII's, the C locale's, whose letters are ASCII's, Unicode's;
    // each category is followed by its negation)
    const bool negated = (category & 1) != 0;
    const std::int64_t kind = category >> 1;
    const char32_t u = static_cast<char32_t>(c);
    const bool lower_or_upper = (u | 32) >= 'a' && (u | 32) <= 'z';
    const bool digit = u >= '0' && u <= '9';
    bool in = false;
    switch (kind) {
    case 0: in = digit; break;
    case 1: in = u == ' ' || (u >= 9 && u <= 13); break;
    case 2:
    case 4: in = digit || lower_or_upper || u == '_'; break;
    case 3: in = u == '\n'; break;
    case 5: in = u < 0x80 ? digit : (snk_unicode_flags(u) & SNK_UNICODE_DECIMAL) != 0; break;
    case 6:
        in = u == ' ' || (u >= 9 && u <= 13) || (u >= 0x1C && u <= 0x1F) || u == 0x85 || u == 0xA0 || u == 0x1680 ||
             (u >= 0x2000 && u <= 0x200A) || u == 0x2028 || u == 0x2029 || u == 0x202F || u == 0x205F || u == 0x3000;
        break;
    case 7:
        in = u < 0x80 ? digit || lower_or_upper || u == '_'
                      : (snk_unicode_flags(u) & (SNK_UNICODE_ALPHA | SNK_UNICODE_DECIMAL | SNK_UNICODE_DIGIT | SNK_UNICODE_NUMERIC)) != 0;
        break;
    case 8: in = (u >= 10 && u <= 13) || (u >= 0x1C && u <= 0x1E) || u == 0x85 || u == 0x2028 || u == 0x2029; break;
    default: return false;
    }
    return in != negated;
}

std::int64_t find_part(const Any& t, std::int64_t at, std::int64_t end, const bytes& part)
{
    if (at > end)
        return -1;
    const std::string_view text(reinterpret_cast<const char*>(detail::base(t)), static_cast<std::size_t>(end));
    const std::size_t found = text.find(part.view(), static_cast<std::size_t>(at));
    return found == std::string_view::npos ? -1 : static_cast<std::int64_t>(found);
}

}  // namespace snakehead::re

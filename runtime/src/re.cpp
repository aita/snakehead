// SPDX-License-Identifier: MIT
// The runtime's part of the module re (snakehead/re.hpp).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include <cstdint>

#include "snakehead/re.hpp"
#endif
#include "unicode_data.hpp"

namespace snakehead::re {

namespace {

std::uint32_t mapped(std::uint32_t c, std::int32_t field, bool several)
{
    if (several)
        return unicode::special[field & 0xFFFFFF];
    return static_cast<std::uint32_t>(static_cast<std::int32_t>(c) + field);
}

}  // namespace

std::uint32_t lower_code(std::uint32_t c)
{
    const unicode::Record& r = unicode::record(c);
    return mapped(c, r.lower, (r.flags & unicode::ext_lower) != 0);
}

std::uint32_t upper_code(std::uint32_t c)
{
    const unicode::Record& r = unicode::record(c);
    return mapped(c, r.upper, (r.flags & unicode::ext_upper) != 0);
}

}  // namespace snakehead::re

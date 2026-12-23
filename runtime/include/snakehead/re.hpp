// SPDX-License-Identifier: MIT AND PSF-2.0
// The runtime's part of the module re (stdlib/re declares these with @cpp, Stdmods.externs;
// docs/design/re.md).
//
// Adapted from CPython 3.14's Modules/_sre/sre.c (unicode_iscased).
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
#endif

#include "core.hpp"
#include "int.hpp"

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

}  // namespace snakehead::re

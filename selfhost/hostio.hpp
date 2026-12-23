// SPDX-License-Identifier: MIT
// Reading and writing files for the compiled port (hostio.pyi); hostio.py is the same under CPython.
#pragma once

#include <fstream>
#include <iterator>
#include <string>
#include <string_view>

#include "snakehead/host.h"

namespace hostio_detail {

inline void fail(std::string_view path) noexcept
{
    std::string text = "cannot open " + std::string(path);
    snakehead_host_fault("OSError", text.data(), text.size());
}

}  // namespace hostio_detail

namespace hostio {

// The caller copies the result; the buffer lives until the next call.
inline std::string_view read_text(std::string_view path) noexcept
{
    static std::string text;
    std::ifstream in{std::string(path), std::ios::binary};
    if (!in) {
        hostio_detail::fail(path);
        return {};
    }
    text.assign(std::istreambuf_iterator<char>(in), {});
    return text;
}

inline void write_text(std::string_view path, std::string_view text) noexcept
{
    std::ofstream out{std::string(path), std::ios::binary};
    if (!out) return hostio_detail::fail(path);
    out.write(text.data(), static_cast<std::streamsize>(text.size()));
}

}  // namespace hostio

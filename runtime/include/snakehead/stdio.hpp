// SPDX-License-Identifier: MIT
// What a host that has C's FILE may give the runtime: a line sink told the stream as stdout or stderr
// (set_stream_sink, str.hpp, is the same with the runtime's own name of it). Included by str.hpp, not on its own.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

using LineSink = void (*)(std::FILE* stream, const std::string& line, void* data);
inline void set_line_sink(LineSink sink, void* data)
{
    detail::set_sink([](detail::AnySink s, Stream stream, const std::string& line, void* d) {
        reinterpret_cast<LineSink>(s)(stream == Stream::err ? stderr : stdout, line, d);
    }, reinterpret_cast<detail::AnySink>(sink), data);
}

}  // namespace snakehead

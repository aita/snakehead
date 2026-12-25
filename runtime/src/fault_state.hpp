// SPDX-License-Identifier: MIT
// What errors.cpp and report.cpp share (the runtime's own, not installed). Included after the
// standard headers (std::string), by those two files only.
#pragma once

namespace snakehead {

// -- the report of an exception (report.cpp, E3) --
// A frame of a traceback as the report shows it: the function's name, the Python file, the line,
// and the function's def line (which tells two functions of one name apart).
struct TracebackFrame {
    std::string name;
    std::string file;
    std::int32_t line;
    std::int32_t def_line;
};
// The frames of a traceback, outermost first.
std::vector<TracebackFrame> traceback_frames(const Traceback* tb);
// traceback.format_exception's text: what CPython's excepthook writes for e.
std::string format_exception_text(const BaseException* e);
// str(e) as the report writes it: the class's own __str__, or "<exception str() failed>"; [stopped]
// gets the fatal error that stopped that __str__ (Fatal::none: none)
std::string exception_text(const BaseException* e, Fatal* stopped = nullptr);
#if defined(SNAKEHEAD_MCU)
// What exception_text does where an exception may hold more than a str (link_argument_texts, any.hpp)
extern std::string (*whole_text_hook)(const BaseException* e, Fatal* stopped);
#endif
// A fatal error's frames from the native stack (the Traceback line and the frames), or nothing.
std::string fatal_frames();
namespace detail {
#if defined(SNAKEHEAD_THREADS)
// The report of what left a thread's run (threads.cpp).
void report_thread(const std::string& name);
#endif
}  // namespace detail
}  // namespace snakehead

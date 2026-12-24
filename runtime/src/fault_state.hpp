// SPDX-License-Identifier: MIT
// What errors.cpp and report.cpp share (the runtime's own, not installed). Included after the
// standard headers (std::string), by those two files only.
#pragma once

namespace snakehead {

// the message of the fault a cleanup replaced (the report's context)
extern thread_local std::string context_text;
const char* kind_name(FaultKind kind);
// the generated C++ line of a return address, from debug information (report.cpp)
bool cpp_line(void* address, std::string& file, unsigned long& line_number,
              bool (*accept)(const std::string&, unsigned long) = nullptr);
// whether a C++ line is the program's own (the source map)
bool program_line(const std::string& file, unsigned long line);
// the address unset_fault_in_caller reports at (errors.cpp writes it, report.cpp reads it): each
// thread's own, as a job's thread reports its faults
extern thread_local void* past_generated_at;
std::string location_lines(void* address);
std::string fault_report_text();
// -- the report of an exception (report.cpp, E3) --
// A frame of a traceback as the report shows it: the function's name, the Python file, the line,
// and the function's def line (which tells two functions of one name apart).
struct TracebackFrame {
    std::string name;
    std::string file;
    std::int32_t line;
    std::int32_t def_line;
};
// The frames of a traceback, outermost first: its constant entries, and its native ones turned
// into the program's frames (debug information, the source map).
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
// unwind(): the frames a jump to the record at stop leaves, recorded in front of e's traceback.
void native_leg(BaseException* e, const void* stop);
// Set while a jump leaves a method whose entry refused the call (raise_refused): the innermost
// frame of the program is not one of the traceback's.
extern thread_local bool leaves_refused;
// The return addresses of the stack, innermost first, up to the frame holding stop (all: null).
std::size_t walk_stack(void** pcs, std::size_t cap, const void* stop);
// A fatal error's frames from the native stack (the Traceback line and the frames), or nothing.
std::string fatal_frames();
namespace detail {
// The report's last line for an exception that reached a host entry uncaught: "KeyError: 'k'",
// "ValueError: bad", or the type alone (no args, an empty str); E3 writes CPython's whole
// str(e).
std::string uncaught_message(const BaseException* e);
#if defined(SNAKEHEAD_THREADS)
// The report of what left a thread's run (threads.cpp).
void report_thread(const std::string& name);
#endif
}  // namespace detail
#if defined(__EMSCRIPTEN__)
// the fault's location, taken at the fault from the JavaScript stack (report.cpp)
extern std::string wasm_file;
extern std::string wasm_offset;
extern bool wasm_all_frames;
void wasm_location();
// The JavaScript stack kept at a fault for wasm_location and the walk at its jump (report.cpp),
// and dropped after the jump.
void wasm_keep_stack();
void wasm_forget_stack();
extern std::string context_wasm_file;
extern std::string context_wasm_offset;
#endif

}  // namespace snakehead

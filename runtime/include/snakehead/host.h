// SPDX-License-Identifier: MIT
// The Snakehead runtime's C API for host code (a host application's own C++, or a mock of it),
// usable without importing the module snakehead: a host function raises an exception in the
// script code that called it, and a host learns of a fatal error and clears it. A host function
// that raises returns normally right after (any value), and the caller raises the exception as
// the host function returns, at the line of the call, so no frame of the host is jumped over
// (specification 5.2 B4). It can raise any exception class. Making the exception object is not
// an allocation the call is checked for (host_call): it is on the path that raises (4.5).
#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Raises kind(text): kind is the name of a built-in exception class, any of CPython's hierarchy
// the runtime has ("ValueError", "KeyError", "PermissionError", "KeyboardInterrupt", ...; a name
// that is none of them is a RuntimeError); text, the message, UTF-8 with its size, becomes the
// exception's args, (text,), or () when it is empty.
void snakehead_host_fault(const char* kind, const char* text, size_t size);

// Raises the exception object `exception`, a snakehead::BaseException* (convert a pointer to a
// subclass to it first: a class with virtual functions has its BaseException part elsewhere), of
// any class: the host's own (declared in its stub, made with snakehead::make), a built-in one
// with a message (snakehead::exception_of<snakehead::ValueError>(text, size)), or the object a
// host entry's Outcome holds (snakehead::enter): a host function that ran script code under its
// own entry hands on what that code left uncaught, and the same object goes on in the calling
// script frame, with its traceback and chain (5.2 B5). Null raises a RuntimeError with no
// message. From C++, snakehead::host_raise(e) is the same (and takes a subclass pointer).
//
// What a host function raises is kept until the script code that called it takes it, on the
// calling thread: raised on a thread that runs no script code it is lost. A host function raises
// once and then returns at once (debug builds stop the program on a second raise). A host entry
// (snakehead::enter) keeps an exception raised but not yet taken aside while it runs, and what
// host code raised inside it that no script code took (the host's own implementation of a
// virtual, called by the host) is the entry's outcome. Host code that calls a virtual method
// which may land in a script override, outside an entry of its own (a host method called from
// script code), tests snakehead::raised() after the call and returns at once when it is set: the
// exception is pending, and the script caller's test takes it.
void snakehead_host_raise(void* exception);

// The fatal error that stopped script code on the calling thread (specification 4.4): 0 none,
// 1 memory, 2 native stack, 3 host contract, 4 value (snakehead::Fatal). While it is not 0, every
// host entry returns at once without running script code.
int snakehead_stopped(void);
// After a fatal error, at script depth 0, once the host dropped what it throws away: script code
// may run again (snakehead::restart()).
void snakehead_restart(void);

// For a host that runs script code on a stack it made (a fiber's): the calling thread's stack is
// now the size bytes from low up (snakehead::set_stack()). Call it after each switch, before script
// code runs on the new stack; low null: the thread's own again. RecursionError is then raised
// before that stack runs out (specification 4.3); without the call only the recursion limit guards it.
void snakehead_set_stack(void* low, unsigned long long size);

// The low-memory warning (specification 4.3; snakehead::set_low_memory): fn is called at an idle
// point after a finished mark whose live heap passed fraction (0 to 1] of limit bytes, with the
// heap's figures (live after that mark, in use now, the limit). limit 0 or fn null: none. The
// limit only measures: the heap is not stopped at it (running out is the fatal error, 1), and set
// above the memory really available the fatal error can come with no warning first. Set it before
// script code or jobs run; fn runs on the thread that collected.
typedef void (*snakehead_low_memory_fn)(unsigned long long live_bytes, unsigned long long in_use,
                                        unsigned long long limit, void* data);
void snakehead_set_low_memory(unsigned long long limit, double fraction, snakehead_low_memory_fn fn, void* data);
void snakehead_memory_figures(unsigned long long* live_bytes, unsigned long long* in_use, unsigned long long* limit);

// The calling thread's heap and what its collector cost: what snakehead.heap_info() gives a script. A pause is
// one uninterrupted piece of work (a step, a stop of all threads), not a whole collection.
struct snakehead_heap_info {
    unsigned long long live_bytes;    // after the last collection
    unsigned long long used_bytes;    // with what was allocated since
    unsigned long long collections;
    unsigned long long shared_bytes;  // several threads: their shared heap, an upper figure; what this one shared is in both
    unsigned long long shared_collections;
    long long last_pause_ns;
    long long longest_pause_ns;       // since the thread began
};
void snakehead_heap_info(struct snakehead_heap_info* out);
// The collector's work for about ns nanoseconds at most, for what is left of a frame
// (snakehead::collect_within()); call it between frames. 0, and nothing done, while script code runs (but for the mini collector's, which
// may collect at any time). It is
// a goal, not a guarantee: some pieces are not cut, such as the end of a mark. Of the thread's own heap, not of
// the one its threads share.
int snakehead_collect_within(long long ns);

// snakehead.log's records in the host's own log (snakehead::log::set_host_sink(); docs/hosts.md): `fn` takes the
// place of stderr. A record's texts are not ended by a NUL, and valid during the call only, in which fn must
// not run script code or enter the runtime. fn null: stderr again.
struct snakehead_log_text {
    const char* data;
    size_t size;
};
struct snakehead_log_record {
    long long time_ns;   // since 1970, UTC
    int level;           // 10 debug, 20 info, 30 warning, 40 error, 50 critical
    int line;
    long long thread;
    struct snakehead_log_text logger, msg, file, func, span, trace_id, span_id;
    const void* record;  // for the two below, which write its values too
};
typedef void (*snakehead_log_fn)(const struct snakehead_log_record* r, void* data);
void snakehead_log_set_sink(snakehead_log_fn fn, void* data);
// The level of the loggers under a prefix ("app.db"; "" for all), and all of it in SNAKEHEAD_LOG's syntax
// ("info,app.db=debug"), which wins over what the program configures.
void snakehead_log_set_level(const char* prefix, int level);
void snakehead_log_apply(const char* spec);
// The record as a line of JSON or of text, its newline included, into out (size bytes at most); its length.
size_t snakehead_log_json(const struct snakehead_log_record* r, char* out, size_t size);
size_t snakehead_log_line(const struct snakehead_log_record* r, char* out, size_t size);

#ifdef __cplusplus
}
#endif

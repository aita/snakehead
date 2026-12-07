// The Snakehead runtime's C API for host code (the engine's own C++, or a mock of it),
// usable without importing the module snakehead: a host function reports a fault to the script
// code that called it, and a host learns of a fatal error and clears it. A host function that
// reports a fault returns normally right after (any value), and the caller faults as the host
// function returns, so no frame of the host is jumped over (specification 4.3).
#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// kind: the Python exception's name ("ValueError", "IndexError", "ZeroDivisionError", ...;
// any other is a RuntimeError); text: the message, UTF-8 with its size.
void snakehead_host_fault(const char* kind, const char* text, size_t size);

// The fatal error that stopped script code on the calling thread (specification 4.4): 0 none,
// 1 memory, 2 native stack, 3 host contract, 4 value (snakehead::Fatal). While it is not 0, every
// host entry returns at once without running script code.
int snakehead_stopped(void);
// After a fatal error, at script depth 0, once the host dropped what it throws away: script code
// may run again (snakehead::restart()).
void snakehead_restart(void);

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

#ifdef __cplusplus
}
#endif

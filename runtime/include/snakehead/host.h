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

#ifdef __cplusplus
}
#endif

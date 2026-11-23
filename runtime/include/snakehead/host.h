// The Snakehead runtime's C API for host code (the engine's own C++, or a mock of it),
// usable without importing the module snakehead: a host function reports a fault to the script
// code that called it. It returns normally right after (any value), and the caller faults as
// the host function returns, so no frame of the host is jumped over (specification 4.3).
#pragma once

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// kind: the Python exception's name ("ValueError", "IndexError", "ZeroDivisionError", ...;
// any other is a RuntimeError); text: the message, UTF-8 with its size.
void snakehead_host_fault(const char* kind, const char* text, size_t size);

#ifdef __cplusplus
}
#endif

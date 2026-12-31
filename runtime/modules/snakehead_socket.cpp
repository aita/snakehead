// SPDX-License-Identifier: MIT
// socket's binding (runtime/native/socket.cpp) as a unit of the module `snakehead`, in a program built with
// modules that imports socket.
module;
#include "../native/socket_system.hpp"

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#include "snakehead/os.hpp"

module snakehead;

#define SNAKEHEAD_IN_MODULE
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)   // (as snakehead_impl.cpp)
extern "C++" {
#endif
#include "../native/socket.cpp"
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
}
#endif

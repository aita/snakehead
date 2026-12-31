// SPDX-License-Identifier: MIT
// The implementation unit of the C++ module `snakehead`: the runtime's sources
// (runtime/src), compiled as part of the module so that their definitions
// belong to it. The headers they include for the plain build are skipped
// (SNAKEHEAD_IN_MODULE); everything else they include comes first, in the global
// module fragment.
module;

#include <algorithm>
#include <array>
#include <cctype>
#include <cerrno>
#include <cfloat>
#include <charconv>
#include <chrono>
#include <climits>
#include <cmath>
#include <csetjmp>
#include <csignal>
#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <ctime>
#include <bit>
#include <cstring>
#include <deque>
#include <functional>
#include <initializer_list>
#include <limits>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <thread>
#include <tuple>
#include <type_traits>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <variant>
#include <vector>
// int.hpp's macros of the int's size, which the sources below test and which the module does not
// carry across
#if !defined(SNAKEHEAD_INT_BITS) && defined(SNAKEHEAD_BIGINT) && !SNAKEHEAD_BIGINT
#define SNAKEHEAD_INT_BITS 64
#elif !defined(SNAKEHEAD_INT_BITS)
#define SNAKEHEAD_INT_BITS 0
#endif
#ifndef SNAKEHEAD_BIGINT
#define SNAKEHEAD_BIGINT (SNAKEHEAD_INT_BITS == 0)
#endif
#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>   // _ReturnAddress (macros and headers do not cross module boundaries)
#endif
#if !defined(__EMSCRIPTEN__)
#include <thread>
#if !defined(_WIN32)
#include <pthread.h>   // jobs.cpp's worker threads (WorkerThread)
#endif
#endif
#if !defined(SNAKEHEAD_MCU)
#include <fcntl.h>   // set_stand_alone (interrupt.cpp), files (log.cpp)
#include <sys/stat.h>   // place.cpp, log.cpp
#if !defined(_WIN32)
#include <unistd.h>
#if !defined(__wasm__) && !defined(__APPLE__)
#include <sys/random.h>   // builtins.cpp: the secret of the hashes
#endif
#if defined(__APPLE__)
#include <mach-o/dyld.h>   // place.cpp
#include <TargetConditionals.h>   // ffi.cpp
#endif
#endif
#endif
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#elif defined(__linux__)
#include <fcntl.h>   // text.cpp: the outputs' writes
#include <poll.h>
#include <sys/stat.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <spawn.h>   // files.hpp: a symboliser
#include <sys/wait.h>
#include <sys/auxv.h>
#include <sys/resource.h>   // errors.cpp: the bounds of the native stack
#include <sys/syscall.h>
#include <linux/membarrier.h>   // threads.cpp
#include <unistd.h>
#include <unwind.h>
#elif !defined(_WIN32)
#include <fcntl.h>   // text.cpp: the outputs' writes
#include <poll.h>
#include <sys/stat.h>
#include <unistd.h>
#include <dlfcn.h>   // snakehead.ffi's loader (ffi.cpp) on other systems
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <io.h>   // text.cpp: the outputs' handles; _isatty (log.cpp)
#include <corecrt_startup.h>  // _configure_wide_argv (modules.cpp)
#include <dbghelp.h>
#include <bcrypt.h>   // builtins.cpp: the secret of the hashes
#include <malloc.h>
#include <fcntl.h>   // _O_BINARY (text.cpp)
#include <share.h>   // files.hpp
#include <sys/stat.h>
#endif
// excpt.h (through <windows.h>) defines exception_code as _exception_code; errors.cpp's own
// exception_code keeps its name.
#ifdef exception_code
#undef exception_code
#endif
// The collector (snakehead::gc), as in the interface (snakehead.cppm): in the global module fragment
#if defined(SNAKEHEAD_DEBUG) && !defined(SNAKEHEAD_GC_DEBUG)
#define SNAKEHEAD_GC_DEBUG 1
#endif
#include "snakehead/gc/gc.hpp"
#if defined(SNAKEHEAD_GC_STORE_ENTRY)   // (as core.hpp: a program with threads, gc.hpp)
#include "snakehead/gc/shared.hpp"
#endif
#if defined(SNAKEHEAD_GC_MINI)
#include "snakehead/gc/mini.hpp"
#endif
#include "../include/snakehead/host.h"   // the C entries core.cpp defines
#include "snakehead/gc/ref.hpp"
// the runtime's core and what it is written with: C linkage, so not attached to the module
#include <float.h>
#include "snakehead/low.hpp"
#include "snakehead/core/bigint.hpp"
#include "snakehead/core/bytes.hpp"
#include "snakehead/core/decimal.hpp"
#include "snakehead/core/hash.hpp"
#include "snakehead/set_order.hpp"
#include "snakehead/core/message.hpp"
#include "snakehead/core/number.hpp"
#include "snakehead/core/output.hpp"
#include "snakehead/core/text.hpp"
#include "snakehead/core/unicode.hpp"
#include "snakehead/os.hpp"   // the runtime's mutex (text.cpp, report.cpp)

module snakehead;

#define SNAKEHEAD_IN_MODULE
// attached as snakehead.cppm attaches the declarations: with clang 19 and 20, the global module
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
extern "C++" {
#endif
#include "../src/bigint.cpp"
#include "../src/builtins.cpp"
#include "../src/array.cpp"
#include "../src/bytes.cpp"
#include "../src/core.cpp"
#include "../src/core_bigint.cpp"
#include "../src/core_bytes.cpp"
#include "../src/core_decimal.cpp"
#include "../src/core_hash.cpp"
#include "../src/core_message.cpp"
#include "../src/core_number.cpp"
#include "../src/core_number_tables.cpp"
#include "../src/core_output.cpp"
#include "../src/core_text.cpp"
#include "../src/core_unicode.cpp"
#include "../src/dynamic.cpp"
#include "../src/dynamic_bytes.cpp"
#include "../src/dynamic_array.cpp"
#include "../src/dynamic_str.cpp"
#include "../src/errors.cpp"
#include "../src/interrupt.cpp"
#include "../src/math.cpp"
#include "../src/ffi.cpp"
#include "../src/jobs.cpp"
#include "../src/log.cpp"
#include "../src/modules.cpp"
#include "../src/notices.cpp"
#include "../src/place.cpp"
#include "../src/re.cpp"
#include "../src/reflect.cpp"
#include "../src/report.cpp"
#include "../src/str.cpp"
#include "../src/text.cpp"
#include "../src/threads.cpp"
#if defined(SNAKEHEAD_HOST_TRACE)
#include "../src/trace.cpp"
#endif
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
}
#endif

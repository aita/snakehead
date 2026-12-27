// SPDX-License-Identifier: MIT
// A binding's functions as natives of the register VM: native<&snakehead::zlib::crc32> takes the VM's
// words and gives one back, converted by the function's own type.
#pragma once

#include <cstdint>
#include <string_view>
#include <type_traits>
#include <utility>

#if defined(SNAKEHEAD_VM_MODULES)
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
import snakehead;
#else
#include "snakehead/snakehead.hpp"
#endif
#include "vm_host.hpp"

namespace snakehead::native {

template <class T>
T argument(std::uint64_t w)
{
    if constexpr (std::is_same_v<T, Any>)
        return vm::host::any_of_word(w);
    else if constexpr (std::is_same_v<T, bytes>)
        return bytes::of_object(reinterpret_cast<BytesObject*>(static_cast<std::uintptr_t>(w)));
    else if constexpr (vm::host::is_fn_t<T>::value)   // (a function of the program's, called by the binding)
        return vm::host::cross_from<T>(w);
    else
        return vm::host::from_word<T>(w);
}

inline std::uint64_t result(const Any& a) { return vm::host::word_of_any(a); }
inline std::uint64_t result(const bytes& b)
{
    BytesObject* o = b.object();
    if (o == nullptr) {   // (the VM's empty bytes is an object of no bytes)
        o = bytes(std::string_view("\0", 1)).object();
        o->size = 0;
    }
    return static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(o));
}
template <class T>
    requires(!std::is_same_v<T, Any> && !std::is_same_v<T, bytes>)
std::uint64_t result(const T& v) { return vm::host::to_word(v); }

template <class R, class... A, std::size_t... I>
std::uint64_t call(R (*f)(A...), const std::uint64_t* a, std::index_sequence<I...>)
{
    if constexpr (std::is_void_v<R>) {
        f(argument<std::remove_cvref_t<A>>(a[I])...);
        return 0;   // None
    }
    else
        return result(f(argument<std::remove_cvref_t<A>>(a[I])...));
}
template <class R, class... A>
std::uint64_t call(R (*f)(A...), const std::uint64_t* a) { return call(f, a, std::index_sequence_for<A...>{}); }

template <auto F>
void native(std::uint64_t* a, std::uint32_t, std::uint64_t* r) { *r = call(F, a); }

}  // namespace snakehead::native

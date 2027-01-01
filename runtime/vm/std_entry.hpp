// SPDX-License-Identifier: MIT
// The entries of the register VM's library of standard modules compiled to C++ (docs/design/stdlib-so.md): std_entry<&f> is a native of
// the VM's that calls f, a function of generated code, with the VM's words as the types it takes. A word goes as it is: the types are those
// that both sides hold alike (compiler/ocaml/src/vm/std_so.ml, crosses). An exception stays pending, which the VM asks for after each native.
#pragma once

#include "snakehead/snakehead.hpp"
#include "vm_host.hpp"

namespace snakehead::vm::host {

// The calls that wait below one of these, the VM's. Where activations are counted they count towards the recursion limit here too, as the VM's
// own natives never call so deep; elsewhere the native stack guards what is called (SPEC.md 4.3), and the VM's frames take none of it.
struct Below {
#if defined(SNAKEHEAD_COUNT_DEPTH)
    Below() { snakehead::ctx().depth_left -= frames; }
    ~Below() { snakehead::ctx().depth_left += frames; }
    const std::int32_t frames = snakehead::vm::frames_waiting();
#endif
    const snakehead::call_level level;
};

template <class T>
T std_from(std::uint64_t w)
{
    if constexpr (std::is_same_v<T, snakehead::Any>)
        return any_of_plain(w);
    else if constexpr (std::is_same_v<T, snakehead::bytes>)
        return snakehead::bytes::of_object(pointer_from_word<snakehead::BytesObject*>(w));
    else if constexpr (std::is_same_v<T, snakehead::bytearray>)
        return snakehead::bytearray::of_object(pointer_from_word<snakehead::ByteArrayObject*>(w));
    else if constexpr (is_list_t<T>::value) {
        static_assert(list_shared<typename is_list_t<T>::elem>, "a list that the VM holds otherwise");
        return cross_from<T>(w);
    } else
        return value_of_word<T>(w);
}

template <class T>
std::uint64_t std_to(const T& v)
{
    if constexpr (std::is_same_v<T, snakehead::Any>)
        return word_of_tree(v);
    else if constexpr (std::is_same_v<T, snakehead::bytes> || std::is_same_v<T, snakehead::bytearray>)
        return static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(static_cast<const snakehead::Object*>(v.object())));
    else if constexpr (is_list_t<T>::value)
        return snakehead::raised() ? 0 : cross_to(v);   // (none was made where it raised)
    else
        return to_word(v);
}

template <auto F>
struct StdCall;
template <class R, class... A, R (*F)(A...)>
struct StdCall<F> {
    template <std::size_t... I>
    static void call([[maybe_unused]] std::uint64_t* a, std::uint64_t* r, std::index_sequence<I...>)
    {
        const Below below;
        if constexpr (std::is_void_v<R>) {
            F(std_from<std::remove_cvref_t<A>>(a[I])...);
            *r = 0;
        } else
            *r = std_to<std::remove_cvref_t<R>>(F(std_from<std::remove_cvref_t<A>>(a[I])...));
    }
    static void native(std::uint64_t* a, std::uint32_t, std::uint64_t* r) { call(a, r, std::index_sequence_for<A...>{}); }
};

template <auto F>
inline constexpr Native std_entry = &StdCall<F>::native;

}  // namespace snakehead::vm::host

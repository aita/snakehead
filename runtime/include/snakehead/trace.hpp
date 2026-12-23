// SPDX-License-Identifier: MIT
// Snakehead runtime, the host trace: what crosses the boundary between script code and host
// code, written to the file SNAKEHEAD_HOST_TRACE names, for `snakehead-formal interp` to replay (the host
// as external calls, whose results come from the trace). Compiled in
// only by `snakehead-formal build` (the macro SNAKEHEAD_HOST_TRACE); there, without the variable,
// they write nothing.
//
// One event a line, its kind first:
//   C name args...   script code calls the host function or method `name` (a method's receiver
//                    first)
//   R value          ... which returned value
//   E class text     ... which raised (the exception's class and str())
//   B name args...   host code calls the script function or method `name`
//   Q                ... which returned
//   X class          ... which left an exception pending
//   O text           host code wrote a line to stdout
//   F text           the fatal error's kind and text (SPEC.md 4.4), as the report writes them
// The fields are separated by tabs. A value is b:0 or b:1, i:N, f:TEXT (the float as print shows
// it), s:TEXT (\\, \t and \n escaped), n (None), h:N:NAME (an object first seen coming from the
// host, its class's name, ? where script code cannot see its type), o:N (one first seen going to
// the host), h:N or o:N again for one seen before, ? for anything else.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead::host_trace {

// SNAKEHEAD_HOST_TRACE names a file (opened at the first event).
bool active();
// Write one event (its fields already joined).
void event(const std::string& line);
// Host code is running (a host call under way, or the host's own code before script code):
// what script code it calls and what it prints are events.
bool& in_host();
// The object's text as a value (h:... or o:...): [from_host] where it comes from the host.
std::string object_value(const Object* o, bool from_host);
// \\, \t and \n escaped
std::string escaped(std::string_view text);
// (the runtime's) a line written on [stream]: host code's on stdout is an O event
void host_line(std::FILE* stream, const std::string& line);
// (the runtime's) a fatal error's report: its F event
void fatal_event(const char* kind, const char* text);
// (the runtime's) a safe point taken out of line (an interrupt requested, or a poll callback
// set): counted since the last event
void safepoint_seen();
// (the runtime's) KeyboardInterrupt raised at a safe point: its I event, with the safe points
// counted since the last event (this one included)
void interrupted();

template <class T>
std::string value(const T& v, bool from_host)
{
    using D = std::decay_t<T>;
    if constexpr (std::is_same_v<D, bool>)
        return v ? "b:1" : "b:0";
    else if constexpr (std::is_same_v<D, Int>)
        return "i:" + to_text(v);
    else if constexpr (std::is_integral_v<D>)
        return "i:" + std::to_string(v);
    else if constexpr (std::is_floating_point_v<D>)
        return "f:" + to_text(static_cast<double>(v));
    else if constexpr (std::is_same_v<D, str>)
        return "s:" + escaped(v.text());
    else if constexpr (std::is_convertible_v<const D&, std::string_view>)
        return "s:" + escaped(std::string_view(v));
    else if constexpr (std::is_same_v<D, std::nullptr_t>)
        return "n";
    else if constexpr (requires { v.has_value(); *v; }) {
        if (!v.has_value())
            return "n";
        return value(*v, from_host);
    } else if constexpr (std::is_pointer_v<D>) {
        if constexpr (std::is_base_of_v<Object, std::remove_cv_t<std::remove_pointer_t<D>>>) {
            if (v == nullptr)
                return "n";
            return object_value(static_cast<const Object*>(v), from_host);
        } else
            return "?";
    } else if constexpr (requires { v.get(); })
        return value(v.get(), from_host);
    else
        return "?";
}

template <class... A>
std::string values(bool from_host, const A&... a)
{
    std::string out;
    ((out += '\t', out += value(a, from_host)), ...);
    return out;
}

// After a host call returned: R value, or E where it raised.
void raised_event();
template <class T>
void returned(const T& r)
{
    if (ctx().raised != nullptr)
        raised_event();
    else
        event("R\t" + value(r, true));
}
inline void returned_void()
{
    if (ctx().raised != nullptr)
        raised_event();
    else
        event("R\tn");
}

// A host call through host_call or host_call_allocating ([allocating]), traced.
template <bool allocating, class F, class... A>
decltype(auto) host_call(const char* name, F&& f, A&&... a)
{
    if (!active())
        return allocating ? snakehead::host_call_allocating(std::forward<F>(f), std::forward<A>(a)...)
                          : snakehead::host_call(std::forward<F>(f), std::forward<A>(a)...);
    event(std::string("C\t") + name + values(false, a...));
    const bool outer = in_host();
    in_host() = true;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        if constexpr (allocating)
            snakehead::host_call_allocating(std::forward<F>(f), std::forward<A>(a)...);
        else
            snakehead::host_call(std::forward<F>(f), std::forward<A>(a)...);
        in_host() = outer;
        returned_void();
    } else {
        auto result = allocating ? snakehead::host_call_allocating(std::forward<F>(f), std::forward<A>(a)...)
                                 : snakehead::host_call(std::forward<F>(f), std::forward<A>(a)...);
        in_host() = outer;
        returned(result);
        return result;
    }
}

// A host class's virtual method, traced (its receiver the first argument).
template <class F, class... A>
decltype(auto) host_method_virtual(const char* name, F&& f, A&&... a)
{
    if (!active())
        return snakehead::host_method_virtual(std::forward<F>(f), std::forward<A>(a)...);
    event(std::string("C\t") + name + values(false, a...));
    const bool outer = in_host();
    in_host() = true;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        snakehead::host_method_virtual(std::forward<F>(f), std::forward<A>(a)...);
        in_host() = outer;
        returned_void();
    } else {
        auto result = snakehead::host_method_virtual(std::forward<F>(f), std::forward<A>(a)...);
        in_host() = outer;
        returned(result);
        return result;
    }
}

// At the top of a script function or method of a traced build: where host code called it, the
// B event (its arguments, a method's receiver first), and Q or X as it returns.
class Entry {
public:
    template <class... A>
    Entry(const char* name, const A&... a)
    {
        if (!active() || !in_host())
            return;
        event(std::string("B\t") + name + values(true, a...));
        called_ = true;
        in_host() = false;
    }
    ~Entry();
    Entry(const Entry&) = delete;
    Entry& operator=(const Entry&) = delete;

private:
    bool called_ = false;
};

}  // namespace snakehead::host_trace

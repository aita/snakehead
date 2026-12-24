// SPDX-License-Identifier: MIT
// str.maketrans() and str.translate() of dynamic code (docs/design/microcontroller.md, 9.8), for both
// engines (a str's other methods: dynamic.cpp's str_call).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "snakehead/dynamic.hpp"

#include <algorithm>
#include <string>
#include <string_view>

#include "snakehead/builtins.hpp"
#endif

namespace snakehead::dyn {

namespace {

// (the message is taken over and let go of before the jump, which skips its destructor)
[[noreturn]] void bad_type(std::string message)
{
    raise_text<TypeError>(message.data(), message.size());
    std::string().swap(message);
    raise_onward();
}

str str_at(const Any& a) { return str::of_object(static_cast<StrObject*>(a.object())); }

list<Any> items(const Any& a) { return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object())); }

str text_arg(const Any* args, std::size_t i)
{
    if (args[i].kind() != Kind::Str)
        bad_type("maketrans() argument " + std::to_string(i + 1) + " must be str, not " + (args[i].is_none() ? "None" : type_name(args[i])));
    return str_at(args[i]);
}

}  // namespace

list<Any> maketrans(const Any* args, std::size_t n)
{
    if (n < 1 || n > 3)
        bad_type(std::string("maketrans expected at ") + (n < 1 ? "least 1 argument" : "most 3 arguments") + ", got " + std::to_string(n));
    list<Any> pairs;
    auto code = [](char32_t c) { return Any::of_int(static_cast<std::int64_t>(c)); };
    if (n == 1) {
        if (!any_is_list(args[0]))
            bad_type("if you give only one argument to maketrans it must be a dict");
        const list<Any> given = items(args[0]);
        for (std::int64_t i = 0; i + 1 < given.size().value(); i += 2) {
            const Any key = given[Int(i)];
            if (key.kind() == Kind::Str) {
                const str one = str_at(key);
                if (one.size() != Int(1)) {   // (first: a raise frees no std::vector)
                    raise_text<ValueError>("string keys in translatetable must be of length 1", 49);
                    raise_onward();
                }
                pairs.append(code(detail::code_points_of(one)[0]));
            } else if (key.kind() == Kind::Int || key.kind() == Kind::Bool)
                pairs.append(key);
            else
                bad_type("keys in translate table mustbe strings or integers");
            pairs.append(given[Int(i + 1)]);
        }
        return pairs;
    }
    if (args[0].kind() != Kind::Str)
        bad_type("first maketrans argument must be a string if there is a second argument");
    const str x = str_at(args[0]), y = text_arg(args, 1), z = n == 3 ? text_arg(args, 2) : str();
    if (x.size() != y.size()) {   // (the raises before there is a std::vector, which none frees)
        raise_text<ValueError>("the first two maketrans arguments must have equal length", 56);
        raise_onward();
    }
    const auto from = detail::code_points_of(x), to = detail::code_points_of(y);
    for (std::size_t i = 0; i < from.size(); i++) {
        pairs.append(code(from[i]));
        pairs.append(code(to[i]));
    }
    for (const char32_t c : detail::code_points_of(z)) {
        pairs.append(code(c));
        pairs.append(Any());
    }
    return pairs;
}

std::string translate(const str& s, const std::function<bool(const Any& code, Any& to)>& lookup)
{
    std::string out;
    for (const char32_t c : detail::code_points_of(s)) {
        Any to;
        if (!lookup(Any::of_int(static_cast<std::int64_t>(c)), to))
            detail::append_code_point(out, c);
        else if (to.kind() == Kind::Str)
            out += str_at(to).view();
        else if (to.kind() == Kind::Int) {
            const Int code = to.int_value();
            if (code < Int(0) || code > Int(0x10FFFF)) {
                raise_text<ValueError>("character mapping must be in range(0x110000)", 44);
                raise_onward();
            }
            detail::append_code_point(out, static_cast<char32_t>(code.value()));
        } else if (!to.is_none())
            bad_type("character mapping must return integer, None or str");
    }
    return out;
}

}  // namespace snakehead::dyn

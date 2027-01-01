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

void bad_type(std::string_view message) { raise_text<TypeError>(message.data(), message.size()); }

str str_at(const Any& a) { return str::of_object(static_cast<StrObject*>(a.object())); }

list<Any> items(const Any& a) { return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object())); }

str text_arg(const Any* args, std::size_t i)
{
    if (args[i].kind() != Kind::Str)
        return bad_type("maketrans() argument " + std::to_string(i + 1) + " must be str, not " + (args[i].is_none() ? "None" : type_name(args[i]))), str();
    return str_at(args[i]);
}

}  // namespace

list<Any> maketrans(const Any* args, std::size_t n)
{
    list<Any> pairs;
    if (n < 1 || n > 3)
        return bad_type(std::string("maketrans expected at ") + (n < 1 ? "least 1 argument" : "most 3 arguments") + ", got " + std::to_string(n)), pairs;
    auto code = [](char32_t c) { return Any::of_int(static_cast<std::int64_t>(c)); };
    if (n == 1) {
        if (!any_is_list(args[0]))
            return bad_type("if you give only one argument to maketrans it must be a dict"), pairs;
        const list<Any> given = items(args[0]);
        for (std::int64_t i = 0; i + 1 < given.size().value(); i += 2) {
            const Any key = given[Int(i)];
            if (key.kind() == Kind::Str) {
                const str one = str_at(key);
                if (one.size() != Int(1))
                    return raise_text<ValueError>("string keys in translatetable must be of length 1", 49), pairs;
                pairs.append(code(detail::code_points_of(one)[0]));
            } else if (key.kind() == Kind::Int || key.kind() == Kind::Bool)
                pairs.append(key);
            else
                return bad_type("keys in translate table mustbe strings or integers"), pairs;
            pairs.append(given[Int(i + 1)]);
        }
        return pairs;
    }
    if (args[0].kind() != Kind::Str)
        return bad_type("first maketrans argument must be a string if there is a second argument"), pairs;
    const str x = str_at(args[0]), y = text_arg(args, 1), z = n == 3 && !raised() ? text_arg(args, 2) : str();
    if (raised())
        return pairs;
    if (x.size() != y.size())
        return raise_text<ValueError>("the first two maketrans arguments must have equal length", 56), pairs;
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

std::string translate(const str& s, const std::function<bool(const Any& code, Any& to)>& lookup, bool once)
{
    const auto append = [&](std::string& out, char32_t c) {
        Any to;
        const bool there = lookup(Any::of_int(static_cast<std::int64_t>(c)), to);
        if (raised())
            return false;
        if (!there)
            detail::append_code_point(out, c);
        else if (to.kind() == Kind::Str)
            out += str_at(to).view();
        else if (to.kind() == Kind::Int) {
            const Int code = to.int_value();
            if (code < Int(0) || code > Int(0x10FFFF))
                return raise_text<ValueError>("character mapping must be in range(0x110000)", 44), false;
            detail::append_code_point(out, static_cast<char32_t>(code.value()));
        } else if (!to.is_none())
            return bad_type("character mapping must return integer, None or str"), false;
        return true;
    };
    std::string out;
    return detail::translate_text(out, s, append, once) ? out : std::string();
}

}  // namespace snakehead::dyn

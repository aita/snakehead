// SPDX-License-Identifier: MIT
// The methods of a str in dynamic code (docs/design/microcontroller.md, 9.8), for both engines:
// s.name(args...) with the arguments as Anys, positional then by keyword, checked as CPython
// checks them.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "snakehead/dynamic.hpp"

#include <algorithm>
#include <string>
#include <string_view>

#include "snakehead/builtins.hpp"
#endif

namespace snakehead::dyn {

namespace {

[[noreturn]] void bad_type(const std::string& message)
{
    raise_text<TypeError>(message.data(), message.size());
    raise_onward();
}

str str_at(const Any& a) { return str::of_object(static_cast<StrObject*>(a.object())); }

// The arguments of one call: those by keyword moved to their places
struct Args {
    std::string_view name;
    const Any* pos;
    std::size_t n;
    Any own[3];

    Args(std::string_view name_, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw) : name(name_), pos(args), n(npos)
    {
        if (nkw == 0)
            return;
        // the parameters CPython takes by keyword, by place
        static constexpr struct { std::string_view method, first, second; } named[] = {
            {"split", "sep", "maxsplit"}, {"rsplit", "sep", "maxsplit"}, {"splitlines", "keepends", ""},
            {"expandtabs", "tabsize", ""}, {"replace", "", ""}};
        for (std::size_t i = 0; i < npos && i < 3; i++)
            own[i] = args[i];
        pos = own;
        for (std::size_t k = 0; k < nkw; k++) {
            std::size_t at = 3;
            for (const auto& m : named)
                if (m.method == name)
                    at = kw[k] == m.first ? 0 : kw[k] == m.second ? 1 : name == "replace" && kw[k] == "count" ? 2 : 3;
            if (at == 3)
                bad_type("str." + std::string(name) + "() takes no keyword argument '" + std::string(kw[k]) + "'");
            if (at < npos)
                bad_type("argument for " + std::string(name) + "() given by name ('" + std::string(kw[k]) + "') and position (" + std::to_string(at + 1) + ")");
            own[at] = args[npos + k];
            n = std::max(n, at + 1);
        }
    }
    bool given(std::size_t i) const { return i < n && !pos[i].is_none(); }
    void count(std::size_t lo, std::size_t hi) const
    {
        if (n >= lo && n <= hi)
            return;
        const std::string who = "str." + std::string(name) + "()";
        if (lo == hi)
            bad_type(who + (hi == 0 ? " takes no arguments" : hi == 1 ? " takes exactly one argument" : " takes exactly " + std::to_string(hi) + " arguments")
                     + " (" + std::to_string(n) + " given)");
        const bool few = n < lo;
        bad_type(std::string(name) + " expected at " + (few ? "least " : "most ") + std::to_string(few ? lo : hi) + " argument"
                 + ((few ? lo : hi) == 1 ? "" : "s") + ", got " + std::to_string(n));
    }
    str text(std::size_t i) const
    {
        if (pos[i].kind() != Kind::Str)
            bad_type(std::string(name) + "() argument " + std::to_string(i + 1) + " must be str, not " + (pos[i].is_none() ? "None" : type_name(pos[i])));
        return str_at(pos[i]);
    }
    Int number(std::size_t i) const
    {
        if (pos[i].kind() != Kind::Int && pos[i].kind() != Kind::Bool)
            bad_type(std::string("'") + type_name(pos[i]) + "' object cannot be interpreted as an integer");
        return pos[i].kind() == Kind::Bool ? Int(pos[i].bool_value() ? 1 : 0) : pos[i].int_value();
    }
    // a slice's bound: None is left out
    Bound bound(std::size_t i) const
    {
        if (!given(i))
            return nullptr;
        if (pos[i].kind() != Kind::Int && pos[i].kind() != Kind::Bool)
            bad_type("slice indices must be integers or None or have an __index__ method");
        return Bound(number(i));
    }
    bool truth(std::size_t i) const
    {
        Any r;
        return unary(Op::Truth, pos[i], r) && r.bool_value();
    }
};

list<Any> items(const Any& a) { return list<Any>::of_object(static_cast<ListObject<Any>*>(a.object())); }

// s.startswith(x[, start[, end]]) and endswith: x a str or a tuple of them
bool with_affix(const str& s, const Args& a, bool start)
{
    a.count(1, 3);
    const Bound lo = a.bound(1), hi = a.bound(2);
    auto one = [&](const str& x) { return start ? s.startswith(x, lo, hi) : s.endswith(x, lo, hi); };
    if (a.pos[0].kind() == Kind::Str)
        return one(str_at(a.pos[0]));
    if (a.pos[0].type() != &tuple_type)
        bad_type(std::string(a.name) + " first arg must be str or a tuple of str, not " + type_name(a.pos[0]));
    for (const Any& x : items(a.pos[0])) {
        if (x.kind() != Kind::Str)
            bad_type("tuple for " + std::string(a.name) + " must only contain str, not " + type_name(x));
        if (one(str_at(x)))
            return true;
    }
    return false;
}

// str.maketrans(x[, y[, z]]): the table's keys and values by turns
void maketrans(const Args& a, list<Any>& pairs)
{
    auto code = [](char32_t c) { return Any::of_int(static_cast<std::int64_t>(c)); };
    if (a.n == 1) {
        if (a.pos[0].type() != &ListObject<Any>::descriptor)
            bad_type("if you give only one argument to maketrans it must be a dict");
        const list<Any> given = items(a.pos[0]);
        for (std::int64_t i = 0; i + 1 < given.size().value(); i += 2) {
            const Any key = given[Int(i)];
            if (key.kind() == Kind::Str) {
                const auto chars = detail::code_points_of(str_at(key));
                if (chars.size() != 1) {
                    raise_text<ValueError>("string keys in translatetable must be of length 1", 49);
                    raise_onward();
                }
                pairs.append(code(chars[0]));
            } else if (key.kind() == Kind::Int || key.kind() == Kind::Bool)
                pairs.append(key);
            else
                bad_type("keys in translate table mustbe strings or integers");
            pairs.append(given[Int(i + 1)]);
        }
        return;
    }
    if (a.pos[0].kind() != Kind::Str)
        bad_type("first maketrans argument must be a string if there is a second argument");
    const auto from = detail::code_points_of(str_at(a.pos[0])), to = detail::code_points_of(a.text(1));
    if (from.size() != to.size()) {
        raise_text<ValueError>("the first two maketrans arguments must have equal length", 56);
        raise_onward();
    }
    for (std::size_t i = 0; i < from.size(); i++) {
        pairs.append(code(from[i]));
        pairs.append(code(to[i]));
    }
    if (a.n == 3)
        for (const char32_t c : detail::code_points_of(a.text(2))) {
            pairs.append(code(c));
            pairs.append(Any());
        }
}

}  // namespace

bool str_method(const str& s, std::string_view name, const Any* args, std::size_t npos, const std::string_view* kw, std::size_t nkw,
                StrResult& out)
{
    const Args a(name, args, npos, kw, nkw);
    auto text = [&](const str& r) { out.value = box(r); return true; };
    auto truth = [&](bool r) { out.value = Any::of_bool(r); return true; };
    auto number = [&](Int r) { out.value = Any::of_int(r); return true; };
    auto strs = [&](const list<str>& r) { out.kind = StrResult::Strs; out.strs = r; return true; };

    static constexpr struct { std::string_view name; str (str::*f)() const; } plain[] = {
        {"upper", &str::upper}, {"lower", &str::lower}, {"title", &str::title}, {"capitalize", &str::capitalize},
        {"swapcase", &str::swapcase}, {"casefold", &str::casefold}};
    for (const auto& p : plain)
        if (name == p.name) {
            a.count(0, 0);
            return text((s.*p.f)());
        }
    static constexpr struct { std::string_view name; bool (str::*f)() const; } tests[] = {
        {"isdigit", &str::isdigit_}, {"isdecimal", &str::isdecimal_}, {"isnumeric", &str::isnumeric_}, {"isalpha", &str::isalpha_},
        {"isalnum", &str::isalnum_}, {"isupper", &str::isupper_}, {"islower", &str::islower_}, {"istitle", &str::istitle_},
        {"isprintable", &str::isprintable_}, {"isidentifier", &str::isidentifier_}, {"isspace", &str::isspace_}, {"isascii", &str::isascii_}};
    for (const auto& p : tests)
        if (name == p.name) {
            a.count(0, 0);
            return truth((s.*p.f)());
        }
    if (name == "strip" || name == "lstrip" || name == "rstrip") {
        a.count(0, 1);
        const bool chars = a.given(0);
        if (chars && a.pos[0].kind() != Kind::Str)
            bad_type(std::string(name) + " arg must be None or str");
        if (name == "strip")
            return text(chars ? s.strip(str_at(a.pos[0])) : s.strip());
        if (name == "lstrip")
            return text(chars ? s.lstrip(str_at(a.pos[0])) : s.lstrip());
        return text(chars ? s.rstrip(str_at(a.pos[0])) : s.rstrip());
    }
    if (name == "split" || name == "rsplit") {
        a.count(0, 2);
        const Int most = a.n > 1 ? a.number(1) : Int(-1);
        const bool right = name == "rsplit";
        if (!a.given(0))
            return strs(s.split_whitespace(most, right));
        if (a.pos[0].kind() != Kind::Str)
            bad_type(std::string("must be str or None, not ") + type_name(a.pos[0]));
        const str sep = str_at(a.pos[0]);
        return strs(right ? s.rsplit(sep, most) : s.split(sep, most));
    }
    if (name == "splitlines") {
        a.count(0, 1);
        return strs(s.splitlines(a.n > 0 && a.truth(0)));
    }
    if (name == "join") {   // (the engine gives the iterable's values as a list)
        a.count(1, 1);
        list<str> parts;
        for (const Any& x : items(a.pos[0])) {
            if (x.kind() != Kind::Str)
                bad_type("sequence item " + std::to_string(parts.size().value()) + ": expected str instance, " + type_name(x) + " found");
            parts.append(str_at(x));
        }
        return text(s.join(parts));
    }
    if (name == "startswith" || name == "endswith")
        return truth(with_affix(s, a, name == "startswith"));
    if (name == "find" || name == "rfind" || name == "index" || name == "rindex" || name == "count") {
        a.count(1, 3);
        const str part = a.text(0);
        const Bound lo = a.bound(1), hi = a.bound(2);
        if (name == "count")
            return number(s.count(part, lo, hi));
        if (name == "find")
            return number(s.find(part, lo, hi));
        if (name == "rfind")
            return number(s.rfind(part, lo, hi));
        return number(name == "index" ? s.index(part, lo, hi) : s.rindex(part, lo, hi));
    }
    if (name == "replace") {
        a.count(2, 3);
        return text(s.replace(a.text(0), a.text(1), a.n > 2 ? a.number(2) : Int(-1)));
    }
    if (name == "center" || name == "ljust" || name == "rjust") {
        a.count(1, 2);
        const Int width = a.number(0);
        if (a.n > 1 && a.pos[1].kind() != Kind::Str)
            bad_type(std::string("The fill character must be a unicode character, not ") + type_name(a.pos[1]));
        const str fill = a.n > 1 ? str_at(a.pos[1]) : str(" ");
        return text(name == "center" ? s.center(width, fill) : name == "ljust" ? s.ljust(width, fill) : s.rjust(width, fill));
    }
    if (name == "zfill") {
        a.count(1, 1);
        return text(s.zfill(a.number(0)));
    }
    if (name == "expandtabs") {
        a.count(0, 1);
        return text(s.expandtabs(a.n > 0 ? a.number(0) : Int(8)));
    }
    if (name == "removeprefix" || name == "removesuffix") {
        a.count(1, 1);
        return text(name == "removeprefix" ? s.removeprefix(a.text(0)) : s.removesuffix(a.text(0)));
    }
    if (name == "partition" || name == "rpartition") {
        a.count(1, 1);
        const auto [x, y, z] = name == "partition" ? s.partition(a.text(0)) : s.rpartition(a.text(0));
        out.kind = StrResult::Three;
        out.strs = list<str>{x, y, z};
        return true;
    }
    if (name == "maketrans") {
        a.count(1, 3);
        out.kind = StrResult::Table;
        maketrans(a, out.pairs);
        return true;
    }
    return false;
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

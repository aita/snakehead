// SPDX-License-Identifier: MIT
// pickle.dumps() and loads() of plain values in the register VM (stdlib/_snakehead_pickle.py, plain_dumps and plain_loads): what
// runtime/src/dynamic.cpp does for compiled code, over the VM's values. A value or a stream that these do not take is stdlib/pickle.py's, which
// takes every one and says what is wrong. Part of vm.cpp, after dynamic.inc.

namespace {

// A class of the program's whose objects are nothing but their fields, each of which every object has, in one order: `plain` is false
// where pickle.py's _Class refuses them, or they are written in another way (dynamic.cpp's PlainClass)
struct PlainVClass {
    const VClass* c;
    bool plain;
    std::string module, name;
    PlainVClass(const VClass* of, std::string_view modules) : c(of) { plain = look(modules); }

private:
    bool look(std::string_view modules)
    {
        if (c->image == nullptr || c->host_based || c->exception || c->namedtuple || c->slots || !c->closed || !c->has_vars_order || c->set_slot >= 0)
            return false;
        for (const VClass* k = c; k != nullptr; k = k->base_vc) {
            const std::string of = snakehead::type_attr_module(k->descp).text();
            if (of != "abc" && (" " + std::string(modules) + " ").find(" " + of + " ") == std::string::npos)
                return false;
            for (const auto& [n, f] : k->methods)
                for (const std::string_view special : {"__reduce__", "__reduce_ex__", "__getstate__", "__setstate__", "__getnewargs__", "__getnewargs_ex__", "__getinitargs__",
                                                       "__new__", "__slots__", "__setattr__", "__getattr__", "__getattribute__", "__del__", "__fspath__"})
                    if (special == n)
                        return false;
        }
        if (class_attr(c, "__slots__") != nullptr || std::any_of(c->members.begin(), c->members.end(), [](const auto& m) { return m.second == 9; }))
            return false;
        for (const std::string_view f : c->fields)
            if (f.starts_with("_snk_"))
                return false;
        module = snakehead::type_attr_module(c->descp).text();
        name = snakehead::type_attr_qualname(c->descp).text();
        if (name.find("<locals>") != std::string::npos)
            return false;
        int named = 0;   // (a class defined again has its name)
        for (const auto& [n, k] : linker.classes)
            if (k->image != nullptr && snakehead::type_attr_qualname(k->descp).view() == name && snakehead::type_attr_module(k->descp).view() == module)
                named++;
        return named == 1;
    }
};
struct PlainClasses {
    std::string_view modules;
    std::vector<std::unique_ptr<PlainVClass>> all;
    const PlainVClass& of(const VClass* c)
    {
        for (const auto& k : all)
            if (k->c == c)
                return *k;
        all.push_back(std::make_unique<PlainVClass>(c, modules));
        return *all.back();
    }
};

class VmPlainWriter : public snakehead::pickle::PlainText {
public:
    VmPlainWriter(int protocol, std::string_view modules) : PlainText(protocol), classes_{modules, {}} {}

    bool value(Word w, int depth)   // false: a value that it does not take
    {
        if (buf_.size() >= snakehead::pickle::frame_target)
            commit_frame();
        switch (any_kind(w)) {
        case A_NONE: buf_ += 'N'; return true;
        case A_BOOL: buf_ += w.u == anyw::true_ ? '\x88' : '\x89'; return true;
        case A_INT: integer(any_Int(w)); return true;
        case A_FLOAT: {
            const auto bits = std::bit_cast<std::uint64_t>(any_float(w));
            buf_ += 'G';
            for (int i = 56; i >= 0; i -= 8)
                buf_ += static_cast<char>(bits >> i & 0xFF);
            return true;
        }
        case A_OBJ: break;
        }
        Object* const o = w.p;
        if (o->type == &StrObject::gc_type || o->type == &BytesObject::gc_type) {
            const bool text = o->type == &StrObject::gc_type;
            const str s = text ? as_str(w) : str();
            const bytes b = text ? bytes() : as_bytes(w);
            const std::string_view t = text ? s.view() : b.view();
            const Object* const key = t.empty() ? empty(text ? 0 : 1) : o;
            if (!known(key)) {
                text ? sized(t, '\x8c', 'X', '\x8d') : sized(t, 'C', 'B', '\x8e');
                memoize(key);
            }
            return true;
        }
        // (an Enum's member, a type, ...: pickle.py's)
        if (depth == 0 || is_typebox(o) || enum_box(w) != nullptr)
            return false;
        if (is_typed_ref(o)) {   // (a list of typed code: known by itself, not by what stands for it here)
            const Object* const of = static_cast<const FieldListW*>(o)->of;
            if (known(of))
                return true;
            buf_ += ']';
            memoize(of);
            return batches(list_size(o), 1, 'a', 'e', [&](std::int64_t i) {
                const Word x = any_of_element(o, i);
                // (a tuple is made at each read, and has no address that lasts)
                return !raised() && !(any_kind(x) == A_OBJ && is_tuple_object(x.p)) && value(x, depth - 1);
            });
        }
        if (is_tuple_object(o))
            return tuple(o, depth);
        if (is_list_object(o)) {
            if (known(o))
                return true;
            buf_ += ']';
            memoize(o);
            return batches(list_size(o), 1, 'a', 'e', [&](std::int64_t i) { return value(any_of_element(o, i), depth - 1); });
        }
        if (is_a_dict(o) || is_dict_type_refs(o->type))   // (one of raw ints or floats is no Any)
            return dict(o, depth);
        if (const VClass* const c = script_class(w))
            return object(o, c, depth);
        return false;
    }

private:
    bool tuple(Object* o, int depth)
    {
        const std::int64_t n = tuple_size(o);
        if (n == 0) {
            buf_ += ')';
            return true;
        }
        if (known(o))
            return true;
        if (n > 3)
            buf_ += '(';
        for (std::int64_t i = 0; i < n; i++)
            if (!value(fields_of(o)[i], depth - 1))   // (one that an Any holds is of Anys)
                return false;
        if (find(o) >= 0)   // (it holds itself)
            return false;
        buf_ += n > 3 ? 't' : static_cast<char>(0x84 + n);
        memoize(o);
        return true;
    }
    bool dict(Object* o, int depth)
    {
        if (known(o))
            return true;
        std::vector<Word> items;   // (the dict holds them)
        snakehead::vm::each_item(wp(o).u, [](void* to, std::uint64_t k, std::uint64_t v) {
            Word key, x;
            key.u = k;
            x.u = v;
            static_cast<std::vector<Word>*>(to)->push_back(key);
            static_cast<std::vector<Word>*>(to)->push_back(x);
        }, &items);
        buf_ += '}';
        memoize(o);
        return batches(static_cast<std::int64_t>(items.size() / 2), 2, 's', 'u', [&](std::int64_t i) {
            return value(items[static_cast<std::size_t>(2 * i)], depth - 1) && value(items[static_cast<std::size_t>(2 * i + 1)], depth - 1);
        });
    }

    // One address for each name, as CPython's interned strs of attributes, classes and modules
    void name(std::string_view text)
    {
        if (buf_.size() >= snakehead::pickle::frame_target)
            commit_frame();
        const Object* o = nullptr;
        for (const auto& n : names_)
            if (n->text == text)
                o = reinterpret_cast<const Object*>(n.get());
        if (o == nullptr) {
            names_.push_back(std::make_unique<Name>(Name{std::string(text)}));
            o = reinterpret_cast<const Object*>(names_.back().get());
        }
        if (!known(o)) {
            sized(text, '\x8c', 'X', '\x8d');
            memoize(o);
        }
    }
    bool object(Object* o, const VClass* of, int depth)
    {
        const PlainVClass& p = classes_.of(of);
        if (!p.plain || (of->attrs_slot >= 0 && fields_of(o)[of->attrs_slot].p != nullptr))
            return false;
        if (known(o))
            return true;
        if (const auto* const cls = reinterpret_cast<const Object*>(of); !known(cls)) {
            name(p.module);
            name(p.name);
            buf_ += '\x93';
            memoize(cls);
        }
        buf_ += ")\x81";
        memoize(o);
        std::vector<std::pair<std::string_view, Word>> fields;
        for (const std::uint32_t i : of->vars_order) {
            Word w;
            if (of->fields[i].starts_with("<") || !read_field(o, i, &w))
                return false;
            fields.emplace_back(of->fields[i], w = box_field(w, of->image, of->field_types[i]));
            // (another object than the field's was made here, and has no address that lasts: pickle.py's)
            if (raised() || (any_kind(w) == A_OBJ && w.u != fields_of(o)[i].u && !(is_field_list(w) && static_cast<const FieldListW*>(w.p)->of == fields_of(o)[i].p)))
                return false;
        }
        if (fields.empty())
            return true;
        if (buf_.size() >= snakehead::pickle::frame_target)
            commit_frame();
        buf_ += '}';
        memoize(nullptr);
        const bool written = batches(static_cast<std::int64_t>(fields.size()), 2, 's', 'u', [&](std::int64_t i) {
            name(fields[static_cast<std::size_t>(i)].first);
            return value(fields[static_cast<std::size_t>(i)].second, depth - 1);
        });
        buf_ += 'b';
        return written;
    }

    struct alignas(16) Name {
        std::string text;
    };
    std::vector<std::unique_ptr<Name>> names_;
    PlainClasses classes_;
};

// The value of such a stream (and of protocols 2 and 3); false where it has another opcode or is not well formed, which pickle.py then
// reads from the start. The stack and the memo are lists of the VM's, which the collector finds.
bool plain_read(std::string_view data, std::string_view modules, Word* out)
{
    using snakehead::pickle::number_at;
    const list<Word> stack, memo;
    std::vector<std::size_t> marks;
    PlainClasses classes{modules, {}};
    std::vector<const Object*> open;   // the objects made that have no attributes yet: the last ones first
    const char* p = data.data();
    const char* const end = p + data.size();
    const auto left = [&] { return static_cast<std::uint64_t>(end - p); };
    const auto floor = [&] { return marks.empty() ? std::size_t{0} : marks.back(); };   // (what is above the last mark)
    const auto size = [&] { return stack.object()->items.size(); };
    const auto at = [&](std::size_t i) -> Word { return stack.object()->items[i]; };
    const auto drop = [&](std::size_t n) {   // (down to n)
        while (size() > n)
            stack.pop();
    };
    const auto tuple_of_top = [&](std::size_t n) {
        const Word t = wp(new_tuple(static_cast<std::uint32_t>(n), TREF_ANY));
        for (std::size_t i = 0; i < n; i++)
            shade_word(fields_of(t.p)[i] = at(size() - n + i));
        drop(size() - n);
        stack.append(t);
    };
    const auto is_key = [](Word k) { return any_kind(k) != A_OBJ || k.p->type == &StrObject::gc_type || k.p->type == &BytesObject::gc_type; };
    const auto is_plain_dict = [](Word w) { return any_kind(w) == A_OBJ && !is_typebox(w.p) && w.p->type == &VDictA::gc_type; };
    while (p != end) {
        const auto op = static_cast<unsigned char>(*p++);
        switch (op) {
        case 0x80:   // PROTO
            if (left() < 1 || static_cast<unsigned char>(*p++) > 5)
                return false;
            break;
        case 0x95:   // FRAME
            if (left() < 8 || number_at(p, 8) > left() - 8)
                return false;
            p += 8;
            break;
        case 0x94:   // MEMOIZE
            if (size() <= floor())
                return false;
            memo.append(at(size() - 1));
            break;
        case 'q': case 'r': {   // BINPUT, LONG_BINPUT
            const int n = op == 'q' ? 1 : 4;
            if (left() < static_cast<std::uint64_t>(n) || size() <= floor() || number_at(p, n) != memo.object()->items.size())
                return false;
            p += n;
            memo.append(at(size() - 1));
            break;
        }
        case 'h': case 'j': {   // BINGET, LONG_BINGET
            const int n = op == 'h' ? 1 : 4;
            if (left() < static_cast<std::uint64_t>(n) || number_at(p, n) >= memo.object()->items.size())
                return false;
            stack.append(memo.object()->items[static_cast<std::size_t>(number_at(p, n))]);
            p += n;
            break;
        }
        case 'K': case 'M': case 'J': {   // BININT1, BININT2, BININT
            const int n = op == 'K' ? 1 : op == 'M' ? 2 : 4;
            if (left() < static_cast<std::uint64_t>(n))
                return false;
            const std::uint64_t v = number_at(p, n);
            p += n;
            stack.append(box_int(Int(op == 'J' ? static_cast<std::int64_t>(static_cast<std::int32_t>(v)) : static_cast<std::int64_t>(v))));
            break;
        }
        case 0x8a: {   // LONG1
            if (left() < 1 || left() - 1 < static_cast<unsigned char>(*p))
                return false;
            const auto n = static_cast<unsigned char>(*p++);
            stack.append(box_int(n == 0 ? Int(0) : snakehead::int_from_bytes(snakehead::ByteView{reinterpret_cast<const unsigned char*>(p), n}, "little", true)));
            p += n;
            break;
        }
        case 'G': {   // BINFLOAT
            if (left() < 8)
                return false;
            std::uint64_t bits = 0;
            for (int i = 0; i < 8; i++)
                bits = bits << 8 | static_cast<unsigned char>(*p++);
            stack.append(box_float(std::bit_cast<double>(bits)));
            break;
        }
        case 'N': stack.append(wp(nullptr)); break;
        case 0x88: case 0x89: stack.append(box_bool(op == 0x88)); break;
        case 0x8c: case 'X': case 'C': case 'B': {   // SHORT_BINUNICODE, BINUNICODE, SHORT_BINBYTES, BINBYTES
            const int n = op == 0x8c || op == 'C' ? 1 : 4;
            if (left() < static_cast<std::uint64_t>(n) || number_at(p, n) > left() - static_cast<std::uint64_t>(n))
                return false;
            const std::string_view t(p + n, static_cast<std::size_t>(number_at(p, n)));
            p += static_cast<std::size_t>(n) + t.size();
            if (op == 'C' || op == 'B') {
                if (p == end)   // (nothing is left for STOP: pickle.py's to say)
                    return false;
                stack.append(wp(const_cast<Object*>(static_cast<const Object*>(bytes(t).object_or_empty()))));
            } else {
                if (!snakehead::pickle::utf8_or_surrogates(t))
                    return false;
                stack.append(of_str(str(t)));
            }
            break;
        }
        case ']': stack.append(wp(new_list(0))); break;
        case '}': stack.append(wp(snakehead::dict<AnyKey, Word>().object())); break;
        case ')': tuple_of_top(0); break;
        case '(': marks.push_back(size()); break;
        case 0x85: case 0x86: case 0x87:   // TUPLE1, TUPLE2, TUPLE3
            if (size() < floor() + (op - 0x84u))
                return false;
            tuple_of_top(op - 0x84u);
            break;
        case 't': case 'e': case 'u': case 'a': case 's': {   // TUPLE, APPENDS, SETITEMS, APPEND, SETITEM
            const bool marked = op == 't' || op == 'e' || op == 'u';
            if (marked && marks.empty())
                return false;
            const std::size_t from = marked ? marks.back() : size() - (op == 'a' ? 1 : 2);
            if (marked)
                marks.pop_back();
            if (op == 't') {
                tuple_of_top(size() - from);
                break;
            }
            if (from > size() || from <= floor())
                return false;
            const Word to = at(from - 1);
            if (op == 'e' || op == 'a') {
                if (any_kind(to) != A_OBJ || is_typebox(to.p) || to.p->type != &ListObject<Word>::gc_type)
                    return false;
                const list<Word> items = list<Word>::of_object(static_cast<ListObject<Word>*>(to.p));
                for (std::size_t i = from; i < size(); i++)
                    items.append(at(i));
            } else {
                if (!is_plain_dict(to) || (size() - from) % 2 != 0)
                    return false;
                for (std::size_t i = from; i < size(); i += 2) {
                    if (!is_key(at(i)))
                        return false;
                    set_dict_a(to.p, at(i), at(i + 1));
                }
            }
            drop(from);
            break;
        }
        case 0x93: {   // STACK_GLOBAL
            if (size() < floor() + 2)
                return false;
            const Word module = at(size() - 2), name = at(size() - 1);
            if (any_kind(module) != A_OBJ || module.p == nullptr || module.p->type != &StrObject::gc_type || any_kind(name) != A_OBJ || name.p == nullptr || name.p->type != &StrObject::gc_type)
                return false;
            const VClass* found = nullptr;
            for (const auto& [n, c] : linker.classes)
                if (found == nullptr && c->image != nullptr && snakehead::type_attr_qualname(c->descp).view() == as_str(name).view()
                    && snakehead::type_attr_module(c->descp).view() == as_str(module).view())
                    found = c;
            if (found == nullptr || !classes.of(found).plain)
                return false;
            drop(size() - 2);
            stack.append(box_type(found->descp));
            break;
        }
        case 0x81: {   // NEWOBJ: of a plain class, whose objects take no arguments
            if (size() < floor() + 2)
                return false;
            const Word cls = at(size() - 2), given = at(size() - 1);
            VClass* const c = pickled_class(cls);
            if (c == nullptr || !classes.of(c).plain || any_kind(given) != A_OBJ || given.p == nullptr || !is_tuple_object(given.p) || tuple_size(given.p) != 0)
                return false;
            const Word made = wp(new_object(c));
            if (raised())
                return false;
            open.push_back(made.p);
            drop(size() - 2);
            stack.append(made);
            break;
        }
        case 'b': {   // BUILD: the attributes of an object that has none yet, each a field of its class and no field left out
            if (size() < floor() + 2)
                return false;
            const Word state = at(size() - 1), x = at(size() - 2);
            const auto there = any_kind(x) == A_OBJ ? std::find(open.rbegin(), open.rend(), x.p) : open.rend();
            if (!is_plain_dict(state) || there == open.rend())
                return false;
            open.erase(std::next(there).base());
            const VClass* const c = script_class(x);
            std::size_t set = 0;
            for (const auto& e : static_cast<VDictA*>(state.p)->table.entries) {
                if (!e.live)
                    continue;
                if (any_kind(e.key.w) != A_OBJ || e.key.w.p->type != &StrObject::gc_type)
                    return false;
                const int i = field_of(c, as_str(e.key.w).view());
                // (a list or the like may be two things to typed code, by the field's hint: docs/design/pickle.md, "One object in two places")
                const bool holds = any_kind(e.value) == A_OBJ && script_class(e.value) == nullptr && e.value.p->type != &StrObject::gc_type && e.value.p->type != &BytesObject::gc_type;
                if (i < 0 || holds)
                    return false;
                const Word made = dyn_convert(e.value, c->image, c->field_types[static_cast<std::size_t>(i)], nullptr, Given::Keep);
                if (raised()) {   // (a value that the hint does not take)
                    (void)snakehead::take_raised();
                    return false;
                }
                shade_word(fields_of(x.p)[i] = made);
                record_set(x.p, static_cast<std::uint32_t>(i));
                set++;
            }
            if (set != c->vars_order.size())
                return false;
            drop(size() - 1);
            break;
        }
        case '.':
            if (size() <= floor() || !open.empty())
                return false;
            *out = at(size() - 1);
            return true;
        default: return false;
        }
    }
    return false;
}

Word pickle_plain_dumps(Word v, Int protocol, str modules)
{
    VmPlainWriter w(static_cast<int>(protocol.value()), modules.view());
    const bool taken = w.value(v, snakehead::pickle::deepest);
    if (raised())
        (void)snakehead::take_raised();   // (pickle.py meets it too)
    return taken ? wp(const_cast<Object*>(static_cast<const Object*>(bytes(w.finish()).object_or_empty()))) : wp(nullptr);
}
Word pickle_plain_loads(bytes data, str modules)
{
    Word v;
    v.u = 0;
    const bool read = plain_read(data.view(), modules.view(), &v);
    if (raised()) {
        (void)snakehead::take_raised();
        return wp(nullptr);
    }
    if (!read)
        return wp(nullptr);
    const list<Word> out;
    out.append(v);
    return wp(out.object());
}

}  // namespace

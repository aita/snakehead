// SPDX-License-Identifier: MIT
// The check of an image that comes from outside the program, before the VM loads it (docs/design/loading.md, 3).
//
// The registers are typed and hold no tag, so an image is refused unless every value is used as what it
// is. `Verifier::run` reads the image's bytes itself, before load_image sees them, and takes nothing it
// does not know: a type, a native or a dynamic operation without a rule here is a refusal, with its name.
// Each function is then run over abstract values (Val), a state of its registers at each place that a jump
// or a handler reaches. What is checked of each instruction is what its case in vm.cpp's `dispatch` relies on.
// Code that nothing reaches (the compiler leaves some) never runs, but the JIT reads it all the same: its jumps
// and its indexes into the image's tables are checked, not its values (`unreached`).
//
// The limits on size (states, steps) keep the time and the memory of a hostile image within bounds.
//
// Compiled with C++ exceptions, as the rest of the VM is not: a refusal ends the check from where it is, and
// verify_image lets none out.
#include "verify.hpp"

#include <algorithm>
#include <cstring>
#include <iterator>
#include <map>
#include <new>
#include <string_view>
#include <utility>
#include <vector>

#include "image_format.hpp"
#include "vm.hpp"

namespace snakehead::vm {
namespace {
using DOp = CheckedOp;

// The natives that a loaded module may call, with their arguments' and results' kinds:
//   i an int   b a bool   f a float   s a str   e an exception   E one or None   a an Any   B a bytes or a bytearray
//   o an object or None   T a type object   n None   ? what follows may be left out   * more of the last
//   S, J, F a list[str], a list[int], a list[float]
// Results alone: M a bytes, A a bytearray, B the kind of the first argument. A native whose types depend on its
// arguments' is in Verifier::native.
struct NativeRule {
    std::string_view name, rule;
};
constexpr NativeRule native_rules[] = {
    {"pickle.blank", "a>a"}, {"types.about", "a>a"}, {"types.attributes", "a>a"},   // (pickle_blank: None for a class that has more than Anys)
    // (the last argument of the "b." ones: which of their other arguments are left out; a loop over a bytearray gives none)
    {"b.add", "BBi>B"}, {"b.contains", "BBi>b"}, {"b.contains_i", "Bii>b"}, {"b.decode_ascii", "Bi>s"}, {"b.decode_latin1", "Bi>s"},
    {"b.decode_named", "Bssi>s"}, {"b.decode_utf8", "Bi>s"}, {"b.eq", "BBi>b"}, {"b.get", "Bi?i>i"}, {"b.hex", "Bi>s"}, {"b.len", "B?i>i"}, {"b.cmp", "BB>i"},
    {"b.lower", "Bi>B"}, {"b.mul", "Bii>B"}, {"b.to_list", "Bi>J"}, {"b.upper", "Bi>B"}, {"bytearray.fromhex", "s>A"},
    {"bytearray.new", ">A"}, {"bytearray.of_count", "i>A"}, {"bytearray.of_ints", "J>A"}, {"bytearray.of_view", "B>A"},
    {"bytes.fromhex", "s>M"}, {"bytes.new", ">M"}, {"bytes.of_count", "i>M"}, {"bytes.of_ints", "J>M"}, {"bytes.of_view", "B>M"},
    {"chr", "i>s"}, {"decline", ">b"}, {"divmod_f", "ff>f"},
    {"dyn.hand", "ai>a"}, {"dyn.holds_list", "ai>b"}, {"dyn.typed_list_of", "ai>a"}, {"dyn.handed", "a>a"}, {"dyn.has_vars", "a>b"}, {"dyn.known_vars", "a>a"}, {"dyn.module_is", "as>b"}, {"dyn.note_ordered", "a>n"}, {"dyn.note_vars", "a>n"},
    {"dyn.own_names", "a>b"}, {"dyn.set_vars", "aa>b"}, {"dyn.bump", "aaa>n"},
    {"encode_ascii", "s>M"}, {"encode_latin1", "s>M"}, {"encode_named", "sss>M"},
    {"dyn.chain", "a>a"}, {"dyn.heap_down", "aiib>b"}, {"dyn.heap_up", "aib>b"},
    {"dyn.starmap", "aa>a"}, {"dyn.zip_longest", "aa>a"},
    {"encode_utf8", "s>M"}, {"exc.cause", "e>E"}, {"exc.context", "e>E"}, {"exc.enter", "E>E"}, {"exc.handling", ">E"},
    {"exc.leave", "E>n"}, {"exc.own_repr", "E>s"}, {"exc.own_str", "E>s"}, {"exc.repr", "e>s"}, {"exc.repr_or_none", "E>s"},
    {"exc.reraise", ">e"}, {"exc.set_cause", "eE>n"}, {"exc.set_context", "eE>n"}, {"exc.set_suppress", "eb>n"}, {"exc.set_value", "eia>n"},
    {"exc.str_or_none", "E>s"}, {"exc.suppress_context", "e>b"}, {"exc.system_exit", "a>e"},
    {"exc.traceback", "e>a"}, {"exc.value", "e>a"}, {"fixed.op", "iii>i"}, {"flush", "b>n"}, {"format_bool", "bs>s"},
    {"format_float", "fs>s"}, {"format_int", "is>s"}, {"format_str", "ss>s"}, {"free_var", "bsb>n"}, {"hash_result", "i>i"},
    {"heap.collections", ">i"}, {"heap.last_pause", ">f"}, {"heap.live_bytes", ">i"}, {"heap.longest_pause", ">f"},
    {"heap.shared_bytes", ">i"}, {"heap.shared_collections", ">i"}, {"heap.used_bytes", ">i"}, {"import.above", "aas>a"}, {"import.above_call", "aasaa>a"}, {"import.derive", "aass>a"}, {"import.same", "a>a"}, {"import.star", "ss>n"}, {"import.star_has", "ss>b"}, {"import.first", "s>a"},
    {"import.from", "ss>a"}, {"import.module", "s>a"}, {"import.path", ">S"}, {"import.refused", ">s"}, {"int.bit_count", "i>i"}, {"int.bit_length", "i>i"}, {"int.from_bytes", "Bsb>i"},
    {"int.to_bytes", "iisb>M"}, {"int_base", "si>i"}, {"len_result", "i>i"}, {"list.as_floats", "J>F"}, {"list.sort_f", "F?b>n"},
    {"list.sort_i", "J?b>n"}, {"list.sort_s", "S?b>n"}, {"math.acos", "f>f"}, {"math.acosh", "f>f"}, {"math.asin", "f>f"},
    {"math.asinh", "f>f"}, {"math.atan", "f>f"}, {"math.atan2", "ff>f"}, {"math.atanh", "f>f"}, {"math.c_hypot", "ff>f"}, {"math.cbrt", "f>f"},
    {"math.ceil", "f>i"}, {"math.copysign", "ff>f"}, {"math.cos", "f>f"}, {"math.cosh", "f>f"}, {"math.erf", "f>f"}, {"math.erfc", "f>f"},
    {"math.exp", "f>f"}, {"math.exp2", "f>f"}, {"math.expm1", "f>f"}, {"math.fabs", "f>f"}, {"math.floor", "f>i"}, {"math.fma", "fff>f"},
    {"math.fmod", "ff>f"}, {"math.frexp_exponent", "f>i"}, {"math.frexp_mantissa", "f>f"}, {"math.gamma", "f>f"}, {"math.gcd2", "ii>i"},
    {"math.hypot2", "ff>f"}, {"math.hypot3", "fff>f"}, {"math.isfinite", "f>b"}, {"math.isinf", "f>b"}, {"math.isnan", "f>b"},
    {"math.ldexp", "fi>f"}, {"math.lgamma", "f>f"}, {"math.log", "f>f"}, {"math.log10", "f>f"}, {"math.log1p", "f>f"},
    {"math.log2", "f>f"}, {"math.modf_fraction", "f>f"}, {"math.modf_integer", "f>f"}, {"math.nextafter", "ff>f"},
    {"math.nextafter_steps", "ffi>f"}, {"math.pow", "ff>f"}, {"math.remainder", "ff>f"}, {"math.sin", "f>f"}, {"math.sinh", "f>f"},
    {"math.sqrt", "f>f"}, {"math.tan", "f>f"}, {"math.tanh", "f>f"}, {"math.trunc", "f>i"}, {"math.ulp", "f>f"}, {"max2_f", "ff>f"},
    {"max2_i", "ii>i"}, {"max2_s", "ss>s"}, {"max_f", "F>f"}, {"max_i", "J>i"}, {"max_s", "S>s"}, {"min2_f", "ff>f"}, {"min2_i", "ii>i"},
    {"min2_s", "ss>s"}, {"min_f", "F>f"}, {"min_i", "J>i"}, {"min_s", "S>s"}, {"module_var", "bss>n"}, {"ord", "s>i"},
    {"percent_chr", "i>s"}, {"pow_mod", "iii>i"}, {"put_aside", ">b"}, {"put_back", "b>b"}, {"range_count", "iii>i"},
    {"range_last", "iii>i"}, {"round", "f>i"}, {"round_f_digits", "fi>f"}, {"round_i_digits", "ii>i"}, {"sorted_f", "F?b>F"},
    {"sorted_i", "J?b>J"}, {"sorted_s", "S?b>S"}, {"str.capitalize", "s>s"}, {"str.casefold", "s>s"}, {"str.center", "si?s>s"},
    {"str.chars", "s>S"}, {"str.count", "ss>i"}, {"str.count_at", "ssiii>i"}, {"str.digits_at", "sii>i"}, {"str.endswith", "ss>b"}, {"str.endswith_at", "ssiii>b"},
    {"str.expandtabs", "s?i>s"}, {"str.find", "ss>i"}, {"str.find_at", "ssiii>i"}, {"str.index", "ss>i"}, {"str.index_at", "ssiii>i"},
    {"str.isalnum", "s>b"}, {"str.isalpha", "s>b"}, {"str.isascii", "s>b"}, {"str.isdecimal", "s>b"}, {"str.isdigit", "s>b"},
    {"str.isidentifier", "s>b"}, {"str.islower", "s>b"}, {"str.isnumeric", "s>b"}, {"str.isprintable", "s>b"}, {"str.isspace", "s>b"},
    {"str.istitle", "s>b"}, {"str.isupper", "s>b"}, {"str.join", "sS>s"}, {"str.ljust", "si?s>s"}, {"str.lower", "s>s"},
    {"str.lstrip", "s?s>s"}, {"str.posix_normpath", "s>s"}, {"str.removeprefix", "ss>s"}, {"str.removesuffix", "ss>s"}, {"str.replace", "sss?i>s"},
    {"str.rfind", "ss>i"}, {"str.rfind_at", "ssiii>i"}, {"str.rindex", "ss>i"}, {"str.rindex_at", "ssiii>i"}, {"str.rjust", "si?s>s"},
    {"str.rsplit", "s?si>S"}, {"str.rstrip", "s?s>s"}, {"str.split", "s?si>S"}, {"str.split_whitespace", "si?b>S"},
    {"str.splitlines", "s?b>S"}, {"str.startswith", "ss>b"}, {"str.startswith_at", "ssiii>b"}, {"str.strip", "s?s>s"},
    {"str.swapcase", "s>s"}, {"str.title", "s>s"}, {"str.upper", "s>s"}, {"str.zfill", "si>s"}, {"sum_f", "F?f>f"}, {"sum_i", "J?i>i"},
    {"sys.argv", ">S"}, {"sys.getrecursionlimit", ">i"}, {"sys.setrecursionlimit", "i>n"}, {"tdesc.module", "T>s"}, {"tdesc.name", "T>s"},
    {"tdesc.qualname", "T>s"}, {"tdesc.repr", "T>s"}, {"tdesc.sub", "TT>b"}, {"time.perf_counter", ">f"}, {"time.perf_counter_ns", ">i"},
    {"time.sleep", "f>n"}, {"time.sleep_any", "a>n"}, {"time.time", ">f"}, {"time.time_ns", ">i"}, {"type.name", "o>s"},
    {"type.of", "o>T"}, {"undeclined", "b>b"},
    {"exc.group_begin", "es>n"}, {"exc.group_add", "ee>n"}, {"exc.group_size", "e>i"}, {"exc.group_item", "ei>e"}, {"exc.copy_metadata", "ee>n"},
    {"exc.same_metadata", "ee>b"}, {"exc.handle_now", "e>n"},
};

// The dynamic operation "builtin", by the function's name: how many arguments it takes at least and at most, and the
// kind of its result (as above; L a list[Any], D a dict[Any, Any], K the dict of a call's keyword arguments).
// Most count their arguments themselves, as Python's do.
struct BuiltinRule {
    std::string_view name;
    std::uint8_t least, most;
    char result;
};
constexpr std::uint8_t many = 255;
constexpr BuiltinRule builtin_rules[] = {
    {"__put__", 3, 3, 'a'}, {"abstract", 2, 2, 'a'}, {"copied", 2, 2, 'a'}, {"all", 0, many, 'a'}, {"any", 0, many, 'a'}, {"bin", 0, many, 'a'}, {"bound", 2, 2, 'a'}, {"bool", 0, many, 'a'}, {"bytearray", 0, many, 'a'},
    {"bytes", 0, many, 'a'}, {"bytes_like", 1, 1, 'a'}, {"callable", 1, 1, 'a'}, {"ceil", 1, 1, 'a'}, {"chr", 0, many, 'a'}, {"complex_zero", 1, 1, 'a'},
    {"dataclass_fields", 1, 1, 'a'}, {"declined", 0, 0, 'b'}, {"defined", 2, 2, 'a'}, {"delegates", 1, 1, 'b'}, {"delslice", 5, 5, 'a'},
    {"dict", 0, many, 'a'}, {"dict_of", 0, many, 'a'}, {"digits_of", 1, 1, 'a'}, {"divmod", 0, many, 'a'}, {"enumerate", 0, many, 'a'},
    {"exact", 2, 2, 'a'}, {"filter", 0, many, 'a'}, {"float", 0, many, 'a'}, {"float_result", 2, 2, 'a'}, {"floor", 1, 1, 'a'},
    {"format", 0, many, 'a'}, {"free", 2, 2, 'a'}, {"frozenset", 0, many, 'a'}, {"fspath", 1, 1, 'a'}, {"getattr", 0, many, 'a'},
    {"getslice", 5, 5, 'a'}, {"hasattr", 0, many, 'a'}, {"hash", 1, 1, 'a'}, {"hex", 0, many, 'a'}, {"id", 0, many, 'a'}, {"in_left", 1, 1, 's'},
    {"index_of", 1, 1, 'a'}, {"indexes", 1, 1, 'a'},
    {"int", 0, many, 'a'}, {"isinstance", 2, 2, 'b'}, {"isinstance_builtin", 2, 2, 'b'}, {"issubclass", 2, 2, 'b'}, {"iter", 0, many, 'a'}, {"list", 0, many, 'a'},
    {"map", 0, many, 'a'}, {"max", 0, many, 'a'}, {"method_held", 2, 2, 'a'}, {"method_there", 2, 2, 'a'}, {"min", 0, many, 'a'}, {"module_attribute", 2, 2, 'a'}, {"notimplemented", 0, 0, 'a'}, {"object", 0, many, 'a'},
    {"oct", 0, many, 'a'}, {"omitted", 0, 0, 'a'}, {"ord", 0, many, 'a'}, {"pow", 0, many, 'a'}, {"protocol", 4, 4, 'a'}, {"range", 0, many, 'a'}, {"real", 1, 1, 'a'}, {"reals", 1, 1, 'a'}, {"reversed", 0, many, 'a'},
    {"round", 0, many, 'a'}, {"seq_index", 2, 2, 'a'}, {"set", 0, many, 'a'}, {"set_of", 0, many, 'a'}, {"set_ofc", 0, many, 'a'},
    {"setattr", 0, many, 'a'}, {"setslice", 6, 6, 'a'}, {"slice_bound", 2, 2, 'a'}, {"sorted", 0, many, 'a'}, {"str", 0, many, 'a'}, {"sum", 0, many, 'a'}, {"to_cause", 1, 1, 'a'}, {"to_raise", 1, 1, 'a'}, {"trunc", 1, 1, 'a'}, {"tuple", 0, many, 'a'},
    {"tuple_of", 1, 1, 'a'},
    {"type", 0, many, 'a'}, {"typeis", 2, 2, 'b'}, {"typename", 1, 1, 's'}, {"typeobj", 1, 1, 'a'}, {"unbound", 0, 0, 'a'}, {"vars", 1, 2, 'a'},
    {"wraps", 2, 2, 'a'}, {"wrong_arguments", 1, many, 'a'},
    {"zip", 0, many, 'a'},
};

// (text that the runtime reads as UTF-8 without a check: whole sequences alone, a surrogate's too, which a str holds)
bool whole_utf8(std::string_view s)
{
    for (std::size_t i = 0; i < s.size();) {
        const auto c = static_cast<unsigned char>(s[i]);
        const std::size_t n = c < 0x80 ? 1 : c >= 0xc2 && c < 0xe0 ? 2 : c >= 0xe0 && c < 0xf0 ? 3 : c >= 0xf0 && c < 0xf5 ? 4 : 0;
        if (n == 0 || s.size() - i < n)
            return false;
        std::uint32_t code = n == 1 ? c : c & (0x7fu >> n);
        for (std::size_t k = 1; k < n; k++) {
            const auto d = static_cast<unsigned char>(s[i + k]);
            if ((d & 0xc0) != 0x80)
                return false;
            code = code << 6 | (d & 0x3fu);
        }
        if ((n == 3 && code < 0x800) || (n == 4 && (code < 0x10000 || code > 0x10ffff)))
            return false;
        i += n;
    }
    return true;
}

// The image's bytes, read in order; the first fault is kept in `error`
struct Reader {
    const std::uint8_t* p;
    const std::uint8_t* end;
    const char* error = nullptr;
    bool need(std::size_t n)
    {
        if (static_cast<std::size_t>(end - p) >= n)
            return true;
        if (error == nullptr)
            error = "the image is truncated";
        return false;
    }
    template <class T>
    T number()
    {
        T v = 0;
        if (need(sizeof(T))) {
            std::memcpy(&v, p, sizeof(T));
            p += sizeof(T);
        }
        return v;
    }
    std::uint8_t u8() { return number<std::uint8_t>(); }
    std::uint16_t u16() { return number<std::uint16_t>(); }
    std::uint32_t u32() { return number<std::uint32_t>(); }
    std::uint64_t u64() { return number<std::uint64_t>(); }
    std::string_view text()
    {
        const std::uint32_t n = u32();
        if (!need(n))
            return {};
        p += n;
        return {reinterpret_cast<const char*>(p) - n, n};
    }
    // (with a NUL after it, not counted)
    std::string_view ztext()
    {
        const std::string_view s = text();
        if (u8() != 0 && error == nullptr)
            error = "a text without its NUL";
        return s;
    }
};

struct Refused {
    std::string why;
};
[[noreturn]] void refuse(std::string why) { throw Refused{std::move(why)}; }

// A type of the image's table as the checks compare it: types of the same structure have the same number
struct Shape {
    std::uint8_t tag = 0;
    std::uint32_t a = 0, b = 0;
    std::vector<std::uint32_t> items;
    std::uint32_t depth = 0;
    bool operator==(const Shape& o) const { return tag == o.tag && a == o.a && b == o.b && items == o.items; }
};
constexpr std::uint32_t nothing = 0xffffffff;

inline std::uint32_t opA(std::uint32_t i) { return (i >> 8) & 0xff; }
inline std::uint32_t opB(std::uint32_t i) { return (i >> 16) & 0xff; }
inline std::uint32_t opC(std::uint32_t i) { return i >> 24; }
inline std::uint32_t opBx(std::uint32_t i) { return i >> 16; }
inline std::int32_t opsBx(std::uint32_t i) { return static_cast<std::int32_t>(i >> 16) - 32768; }

// What a register holds
enum ValKind : std::uint8_t {
    V_JUNK,    // no telling: not to be read
    V_ZERO,    // the word 0: None, 0, 0.0, false, no object
    V_BOOL,    // x: 1 + the register that JF and JT say something of (V_IS)
    V_INT,     // x: 1 + the value, where it is a constant from 0 on and below 2**31, or -value - 1 of one below 0
    V_FLOAT,
    V_RAW,     // a constant's bits that are a float's and an Any's too: no reference
    V_ANY,     // an Any; t: 1 + the type it is known to be a value of
    V_REF,     // an object of type t; x: 1 + the constant that a str is
    V_NREF,    // or None
    V_TYPE,    // a type object's address
    V_GEN,     // a generator; t: 1 + what it yields, x: 1 + what it returns
    V_FN,      // the function x as a value
    V_ITER,    // an iterator of dynamic code
    V_KWARGS,  // the dict of a call's keyword arguments, whose keys are strs
    V_LOOP     // what RESUME gave a for loop: t and x as V_GEN's, the flag in the next register (0 yielded, 1 at its end)
};
struct Val {
    ValKind k = V_JUNK;
    std::uint32_t t = 0;
    std::int64_t x = 0;
    bool operator==(const Val& o) const { return k == o.k && t == o.t && x == o.x; }
};

struct Verifier {
    const std::uint8_t* const start;
    Reader r;
    std::string own, apart;   // what the names that the image defines begin with: "NAME.", "NAME:"
    std::int64_t steps = 400'000'000;
    const Known& known_;
    Verifier(const std::uint8_t* bytes, std::size_t size, const Known& k) : start(bytes), r{bytes, bytes + size}, known_(k) {}
    const void* exception_named(std::string_view name) const
    {
        bool makes;
        return known_.exception(name, &makes);
    }

    struct Const {
        std::uint8_t tag;
        std::uint64_t bits = 0;
        std::string_view text;
    };
    struct Param {
        std::uint8_t kind = 0, dflt = 0;
        std::uint32_t global = 0, type = 0;
    };
    struct Fn {
        std::string_view name;
        std::uint32_t nparams = 0, nregs = 0;
        std::vector<std::uint32_t> ptypes;   // shapes, or `nothing`
        std::uint32_t rtype = nothing, ytype = nothing, gtype = nothing;
        std::vector<Param> params;
        const std::uint8_t* code = nullptr;
        std::uint32_t ncode = 0;
        struct Catch {
            std::uint32_t start, end, target;
            std::int32_t cls;
            std::uint32_t reg;
        };
        std::vector<Catch> handlers;
        std::vector<std::uint32_t> regtypes;   // by register, shapes or `nothing`
        std::int32_t captures = -1;            // how many, where a FUNC makes a value of it; -1: none does
        std::uint32_t word(std::uint32_t i) const
        {
            std::uint32_t v;
            std::memcpy(&v, code + std::size_t{i} * 4, 4);
            return v;
        }
        bool generator() const { return ncode > 0 && (word(0) & 0xff) == GEN; }
    };
    struct Cls {
        std::string_view link;
        const void* desc = nullptr;   // a built-in exception class's
        bool makes = false;                 // (one that can be made)
        bool tuple = false;                 // the class "tuple"
        std::uint32_t base = nothing;
        std::vector<std::string_view> fields;
        std::vector<std::uint32_t> types;
        bool recorded = false;   // its fields' writes are ("<set>")
        std::vector<std::uint32_t> vtable;
        std::vector<bool> loose;   // by slot: whether a class below has a method of another form there (an __init__), so that no CALLV may use it
        bool exception = false;
    };
    std::vector<Const> consts;
    std::vector<std::uint32_t> types;   // by the image's index: shapes
    std::vector<std::uint32_t> own_types;   // those of a class that a loaded module made for itself below another: an Any here (type_of_word)
    std::vector<Shape> shapes;
    std::vector<std::vector<std::uint32_t>> class_type_at;
    std::vector<Fn> fns;
    std::map<std::string_view, std::uint32_t> fn_named, class_named;
    std::vector<Cls> classes;   // the image's own, then the built-in ones it names
    std::vector<std::uint32_t> funcrefs, classrefs;
    struct Global {
        std::string_view name;
        std::uint32_t type;
    };
    std::vector<Global> globals;
    std::vector<std::string_view> natives;
    std::uint32_t s_any, s_str, s_bytes, s_bytearray, s_exc, s_list_any, s_list_str, s_list_int, s_list_float, s_dict_any, s_gen, s_fn;

    // -- reading ---------------------------------------------------------------------------

    void ok()
    {
        if (r.error != nullptr)
            refuse(r.error);
    }
    // how many records follow, each of at least `least` bytes
    std::uint32_t count(std::size_t least)
    {
        const std::uint32_t n = r.u32();
        ok();
        if (n > static_cast<std::size_t>(r.end - r.p) / least)
            refuse("a table longer than the image");
        return n;
    }
    std::string_view text()
    {
        const std::string_view s = r.text();
        ok();
        if (!whole_utf8(s))
            refuse("a text that is no UTF-8");
        return s;
    }
    std::string_view ztext()
    {
        const std::string_view s = r.ztext();
        ok();
        if (!whole_utf8(s) || s.find('\0') != std::string_view::npos)
            refuse("a name that is no text");
        return s;
    }
    bool ours(std::string_view name) const { return name.starts_with(own) || name.starts_with(apart); }

    std::uint32_t shape(Shape s)
    {
        for (std::uint32_t i = 0; i < shapes.size(); i++)
            if (shapes[i] == s)
                return i;
        for (const std::uint32_t i : {s.tag == T_CLASS ? nothing : s.a, s.tag == T_DICT ? s.b : nothing})
            if ((s.tag == T_LIST || s.tag == T_TUPOF || s.tag == T_OPT || s.tag == T_DICT) && i != nothing)
                s.depth = std::max(s.depth, shapes[i].depth + 1);
        for (const std::uint32_t i : s.items)
            s.depth = std::max(s.depth, shapes[i].depth + 1);
        if (s.depth > 40)
            refuse("a type nested too deeply");
        if (shapes.size() > 4000)
            refuse("too many types");
        shapes.push_back(std::move(s));
        return static_cast<std::uint32_t>(shapes.size() - 1);
    }
    const Shape& of(std::uint32_t t) const { return shapes[t]; }

    // a type by the image's index, 1 added (0: none)
    std::uint32_t type1(std::uint32_t t) const { return t == 0 ? nothing : type_at(t - 1); }
    std::uint32_t type_at(std::uint32_t t) const
    {
        if (t >= types.size())
            refuse("a type out of range");
        if (types[t] == nothing)
            refuse("a type that a loaded module may not use");
        return types[t];
    }

    struct RawType {
        std::uint8_t tag = 0;
        std::uint32_t a = 0, b = 0;
        std::vector<std::uint32_t> items;
    };
    std::vector<RawType> raw_types;

    void read_types()
    {
        const std::uint32_t n = count(1);
        for (std::uint32_t i = 0; i < n; i++) {
            RawType d;
            d.tag = r.u8();
            const auto inner = [&] {
                const std::uint32_t t = r.u32();
                if (t >= i)
                    refuse("a type made of a later one");
                return t;
            };
            const auto inners = [&] {
                const std::uint32_t k = count(4);
                for (std::uint32_t j = 0; j < k; j++)
                    d.items.push_back(inner());
            };
            switch (d.tag) {
            case T_INT: case T_FLOAT: case T_BOOL: case T_NONE: case T_STR: case T_EXC: case T_GEN: case T_FUNC: case T_ANY: case T_TYPE: break;
            case T_LIST:
                d.a = inner();
                d.b = r.u8();   // (a fixed-width type's: its ListKind)
                if (d.b != 0 && ((d.b < K_I8 || d.b > K_F32) || raw_types[d.a].tag != (d.b == K_F32 ? T_FLOAT : T_INT)))
                    refuse("a list's storage out of range");
                break;
            case T_TUPOF: case T_OPT: d.a = inner(); break;
            case 23: (void)r.u32(); d.tag = T_GEN; break;   // (what it yields, which the generator says itself)
            case T_CLASS: d.a = r.u32(); break;
            case T_DICT: d.a = inner(); d.b = inner(); break;
            case T_TUPLE: case 18: case T_UNION: inners(); break;
            case T_KIND: case 20:
                d.a = r.u8();
                if (d.a > 2 || (d.tag == 20 && d.a == 0))
                    refuse("a type of an unknown kind");
                break;
            default: refuse("a type that a loaded module may not use (" + std::to_string(d.tag) + ")");
            }
            ok();
            raw_types.push_back(std::move(d));
        }
    }
    // (once the classes are known)
    // Whether the class is one of which the VM makes another as the program runs, below one of the program's (Syntax.Loaded.derived,
    // derived.inc): its methods are given that one's objects, so a value of the type may be any
    static bool made_below(std::string_view link) { return link.substr(link.rfind('.') + 1).starts_with("_snk_own_"); }

    void settle_types()
    {
        const auto plain = [&](std::uint8_t tag, std::uint32_t a = 0) { return shape(Shape{tag, a, 0, {}, 0}); };
        s_any = plain(T_ANY);
        s_str = plain(T_STR);
        s_gen = plain(T_GEN);
        s_fn = plain(T_FUNC);
        s_bytes = plain(T_ANY, 1);
        s_bytearray = plain(T_ANY, 2);
        s_exc = plain(T_CLASS, builtin_class("BaseException"));
        s_list_any = shape(Shape{T_LIST, s_any, 0, {}, 0});
        s_list_str = shape(Shape{T_LIST, s_str, 0, {}, 0});
        s_list_int = shape(Shape{T_LIST, plain(T_INT), 0, {}, 0});
        s_list_float = shape(Shape{T_LIST, plain(T_FLOAT), 0, {}, 0});
        s_dict_any = shape(Shape{T_DICT, s_any, s_any, {}, 0});
        for (const RawType& d : raw_types) {
            Shape s{d.tag, d.a, d.b, {}, 0};
            bool usable = true;
            switch (d.tag) {
            case T_EXC: types.push_back(s_exc); continue;
            case T_CLASS:
                if (d.a >= classrefs.size())
                    refuse("a class out of range");
                s.a = classrefs[d.a];
                if (made_below(classes[s.a].link)) {
                    own_types.push_back(static_cast<std::uint32_t>(types.size()));
                    types.push_back(s_any);
                    continue;
                }
                break;
            case T_LIST: case T_TUPOF: case T_OPT: case T_DICT:
                s.a = types[d.a];
                usable = s.a != nothing;
                if (d.tag == T_DICT) {
                    s.b = types[d.b];
                    usable = usable && s.b != nothing;
                }
                if (usable && d.tag == T_OPT && (of(s.a).tag == T_OPT || of(s.a).tag == T_TYPE))
                    usable = false;
                break;
            case 20: s.tag = T_ANY; break;
            case T_TUPLE: case 18: case T_UNION:
                for (const std::uint32_t t : d.items) {
                    s.items.push_back(types[t]);
                    usable = usable && types[t] != nothing;
                }
                if (d.tag != T_TUPLE)   // (its value is an Any: only one of members that are Anys as they are)
                    for (const std::uint32_t t : s.items)
                        usable = usable && any_as_it_is(t);
                break;
            default: break;
            }
            // (and the type of what holds such values, which is read by what it is made of)
            const auto own = [&](std::uint32_t t) { return std::find(own_types.begin(), own_types.end(), t) != own_types.end(); };
            const bool one = d.tag == T_LIST || d.tag == T_TUPOF || d.tag == T_OPT || d.tag == T_DICT;
            if ((one && own(d.a)) || (d.tag == T_DICT && own(d.b)) || std::any_of(d.items.begin(), d.items.end(), own))
                own_types.push_back(static_cast<std::uint32_t>(types.size()));
            types.push_back(usable ? shape(std::move(s)) : nothing);
        }
    }
    // whether a value of the type (not of an int, a float or a bool) is a word of an Any
    bool any_as_it_is(std::uint32_t t) const
    {
        const Shape& s = of(t);
        switch (s.tag) {
        case T_LIST: return of(s.a).tag == T_ANY && of(s.a).items.empty() && of(s.a).a == 0;
        case T_DICT: return (s.a == s_any || s.a == s_str) && s.b == s_any;
        case T_TUPLE:
            for (const std::uint32_t i : s.items)
                if (i != s_any)
                    return false;
            return true;
        case T_TUPOF: case T_TYPE: case T_KIND: return false;
        case T_OPT: return any_as_it_is(s.a);
        default: return true;
        }
    }

    std::uint32_t builtin_class(std::string_view name)
    {
        if (const auto at = class_named.find(name); at != class_named.end())
            return at->second;
        Cls c;
        if (name == "tuple") {
            c.tuple = true;
        } else {
            c.desc = known_.exception(name, &c.makes);
            if (c.desc == nullptr)
                refuse("the class " + std::string(name) + " is none of the module's and no built-in exception");
            c.exception = true;
        }
        c.link = name;
        classes.push_back(std::move(c));
        class_named.emplace(name, static_cast<std::uint32_t>(classes.size() - 1));
        return static_cast<std::uint32_t>(classes.size() - 1);
    }
    // whether class c is d or below it
    bool below(std::uint32_t c, std::uint32_t d) const
    {
        for (; c != nothing; c = classes[c].base) {
            if (c == d)
                return true;
            if (classes[c].desc != nullptr)
                return classes[d].desc != nullptr && known_.subtype(classes[c].desc, classes[d].desc);
        }
        return false;
    }
    bool is_exception(std::uint32_t t) const { return of(t).tag == T_CLASS && classes[of(t).a].exception; }

    // -- values and types ------------------------------------------------------------------

    static Val ref(std::uint32_t t) { return {V_REF, t, 0}; }
    static Val any(std::uint32_t known = nothing) { return {V_ANY, known + 1, 0}; }
    // a value of type t as it is read (maybe: from where None may stand before anything is written)
    Val value_of(std::uint32_t t, bool maybe = false) const
    {
        const Shape& s = of(t);
        switch (s.tag) {
        case T_INT: return {V_INT, 0, 0};
        case T_BOOL: return {V_BOOL, 0, 0};
        case T_FLOAT: return {V_FLOAT, 0, 0};
        case T_NONE: return {V_ZERO, 0, 0};
        case T_TYPE: return maybe ? Val{} : Val{V_TYPE, 0, 0};
        case T_ANY: return maybe || (s.a == 0 && s.items.empty()) ? any() : any(t);
        case 18: case T_UNION: return maybe || s.tag == T_UNION ? any() : any(t);
        case T_KIND: return {};
        case T_OPT: {
            const Shape& e = of(s.a);
            if (e.tag == T_INT || e.tag == T_BOOL || e.tag == T_FLOAT || e.tag == T_ANY || e.tag == 18 || e.tag == T_NONE)
                return maybe ? any() : any(t);
            return {V_NREF, s.a, 0};
        }
        default: return {maybe ? V_NREF : V_REF, t, 0};
        }
    }
    // whether an object of type t is one of type u
    bool is_a(std::uint32_t t, std::uint32_t u) const
    {
        return t == u || (of(t).tag == T_CLASS && of(u).tag == T_CLASS && below(of(t).a, of(u).a));
    }
    bool is_any(const Val& v) const
    {
        switch (v.k) {
        case V_ZERO: case V_RAW: case V_ANY: case V_FN: case V_ITER: case V_KWARGS: case V_GEN: return true;
        case V_REF: case V_NREF: return any_as_it_is(v.t);
        default: return false;
        }
    }
    // whether v may stand where a value of type t does (maybe: None too, where nothing reads it as more)
    bool fits(const Val& v, std::uint32_t t, bool maybe = false) const
    {
        const Shape& s = of(t);
        switch (s.tag) {
        case T_INT: return v.k == V_INT || v.k == V_BOOL || v.k == V_ZERO;
        case T_BOOL: return v.k == V_BOOL || v.k == V_ZERO;
        case T_FLOAT: return v.k == V_FLOAT || v.k == V_RAW || v.k == V_ZERO;
        case T_NONE: return v.k == V_ZERO;
        case T_TYPE: return v.k == V_TYPE || (maybe && v.k == V_ZERO);
        case T_KIND: return false;
        case T_UNION: return is_any(v);
        case T_ANY:
            if (s.a == 0)
                return is_any(v);
            return (maybe && v.k == V_ZERO) || (v.k == V_ANY && v.t == t + 1);
        case 18: {
            if (v.k == V_ANY && v.t == t + 1)
                return true;
            for (const std::uint32_t i : s.items)
                if (v.k == V_ANY ? i == s_any || v.t == i + 1 : v.k != V_INT && v.k != V_BOOL && v.k != V_FLOAT && fits(v, i))
                    return true;
            return maybe && v.k == V_ZERO;
        }
        case T_OPT: {
            if (v.k == V_ZERO)
                return true;
            const std::uint8_t e = of(s.a).tag;
            if (e == T_INT || e == T_FLOAT || e == T_BOOL)
                return v.k == V_ANY && (v.t == t + 1 || v.t == s.a + 1);
            return (v.k == V_ANY && v.t == t + 1) || fits(v.k == V_NREF ? ref(v.t) : v, s.a);
        }
        case T_GEN: return v.k == V_GEN || (v.k == V_REF && v.t == t) || (maybe && (v.k == V_ZERO || (v.k == V_NREF && v.t == t)));
        case T_FUNC: return v.k == V_FN || (v.k == V_REF && v.t == t) || (maybe && (v.k == V_ZERO || (v.k == V_NREF && v.t == t)));
        case T_DICT:
            if (v.k == V_KWARGS)
                return t == s_dict_any;
            [[fallthrough]];
        default:
            return (v.k == V_REF && is_a(v.t, t)) || (maybe && (v.k == V_ZERO || (v.k == V_NREF && is_a(v.t, t))));
        }
    }
    // the kind of list that holds elements of type t (vmgen's list_kind)
    std::uint32_t kind_of(std::uint32_t t) const
    {
        const Shape& s = of(t);
        switch (s.tag) {
        case T_INT: return K_I;
        case T_FLOAT: return K_F;
        case T_BOOL: return K_B;
        case T_NONE: case T_ANY: case 18: return K_W;
        case T_OPT: return kind_of(s.a) == K_R ? K_R : K_W;
        case T_STR: case T_LIST: case T_TUPOF: case T_DICT: case T_TUPLE: case T_CLASS: case T_GEN: case T_FUNC: return K_R;
        default: refuse("a container of values that a loaded module may not keep in one");
        }
    }

    std::uint32_t list_kind(std::uint32_t t) const { return of(t).b != 0 ? of(t).b : kind_of(of(t).a); }

    Val join(const Val& a, const Val& b) const
    {
        if (a == b)
            return a;
        if (a.k == V_LOOP || b.k == V_LOOP) {
            const auto open = [&](const Val& v) { return v.k == V_LOOP ? join(yielded(v), ended(v)) : v; };
            return join(open(a), open(b));
        }
        if (a.k == V_JUNK || b.k == V_JUNK)
            return {};
        if (b.k == V_ZERO || (b.k == V_RAW && a.k != V_ZERO) || (b.k == V_BOOL && a.k == V_INT))
            return join_ordered(b, a);
        return join_ordered(a, b);
    }
    Val join_ordered(const Val& a, const Val& b) const
    {
        if (a.k == V_ZERO || a.k == V_RAW || a.k == V_BOOL)
            switch (b.k) {
            case V_INT: case V_BOOL: return a.k == V_RAW ? Val{} : Val{b.k, 0, 0};
            case V_FLOAT: case V_RAW: return a.k == V_BOOL ? Val{} : Val{b.k, 0, 0};
            case V_REF: case V_NREF: if (a.k == V_ZERO) return {V_NREF, b.t, 0}; break;
            case V_TYPE: return {};
            default: break;
            }
        if (a.k == V_INT && b.k == V_INT)
            return {V_INT, 0, 0};
        const auto object = [](const Val& v) { return v.k == V_REF || v.k == V_NREF; };
        if (object(a) && object(b)) {
            const ValKind k = a.k == V_REF && b.k == V_REF ? V_REF : V_NREF;
            if (is_a(a.t, b.t))
                return {k, b.t, 0};
            if (is_a(b.t, a.t))
                return {k, a.t, 0};
            if (of(a.t).tag == T_CLASS && of(b.t).tag == T_CLASS) {
                for (std::uint32_t c = classes[of(a.t).a].base; c != nothing; c = classes[c].base)
                    if (classes[c].desc == nullptr && below(of(b.t).a, c))
                        for (std::uint32_t t = 0; t < shapes.size(); t++)
                            if (shapes[t].tag == T_CLASS && shapes[t].a == c)
                                return {k, t, 0};
                if (is_exception(a.t) && is_exception(b.t))
                    return {k, s_exc, 0};
            }
        }
        if (a.k == V_ANY && b.k == V_ANY)
            return any();
        const auto as = [](const Val& v, ValKind k, std::uint32_t t) { return v.k == k || (v.k == V_REF && v.t == t); };
        if (as(a, V_GEN, s_gen) && as(b, V_GEN, s_gen))
            return ref(s_gen);
        if (as(a, V_FN, s_fn) && as(b, V_FN, s_fn))
            return ref(s_fn);
        return is_any(a) && is_any(b) ? any() : Val{};
    }
    Val yielded(const Val& v) const { return v.t == 0 ? Val{} : value_of(v.t - 1); }
    // (an iterator's end that is a StopIteration out of map()'s function leaves None there)
    Val ended(const Val& v) const { return v.x == 0 ? Val{} : join(Val{V_ZERO, 0, 0}, value_of(static_cast<std::uint32_t>(v.x - 1))); }

    // -- the image --------------------------------------------------------------------------

    void read_consts()
    {
        const std::uint32_t n = count(5);
        for (std::uint32_t i = 0; i < n; i++) {
            Const c{r.u8(), 0, {}};
            if (c.tag <= 1)
                c.bits = r.u64();
            else if (c.tag == 2)
                c.text = text();
            else if (c.tag == 3)
                c.text = r.text();
            else
                refuse("a constant of an unknown kind");
            ok();
            consts.push_back(c);
        }
    }
    Val constant(std::uint32_t k) const
    {
        if (k >= consts.size())
            refuse("a constant out of range");
        const Const& c = consts[k];
        switch (c.tag) {
        case 0: return integer(static_cast<std::int64_t>(c.bits));
        case 1: return c.bits > 7 && c.bits < std::uint64_t{1} << 48 ? Val{V_FLOAT, 0, 0} : Val{V_RAW, 0, 0};
        case 2: return {V_REF, s_str, std::int64_t{k} + 1};
        default: return any(s_bytes);
        }
    }
    // the constant [kc] - 1 (0: the word 0) as a value of type [t]: a bool is the int 0 or 1 there
    bool constant_fits(std::uint32_t kc, std::uint32_t t) const
    {
        const Val v = kc == 0 ? Val{V_ZERO, 0, 0} : constant(kc - 1);
        return fits(v, t) || (of(t).tag == T_BOOL && v.k == V_INT && (v.x == 1 || v.x == 2));
    }
    static Val integer(std::int64_t v)
    {
        return {V_INT, 0, v >= 0 ? (v < std::int64_t{1} << 31 ? v + 1 : 0) : (v > -(std::int64_t{1} << 31) ? v : 0)};
    }
    // the constant that a V_INT is, or a refusal
    static std::int64_t known(const Val& v)
    {
        if (v.k == V_ZERO)
            return 0;
        if (v.k != V_INT || v.x == 0)
            refuse("a number that must be a constant is not");
        return v.x > 0 ? v.x - 1 : v.x;
    }
    std::string_view const_text(std::uint32_t k) const
    {
        if (k >= consts.size() || consts[k].tag != 2)
            refuse("a name that is no str constant");
        return consts[k].text;
    }

    struct RawFn {
        std::vector<std::uint32_t> ptypes;
        std::uint32_t rtype, ytype, gtype;
        std::vector<std::pair<std::uint32_t, std::uint32_t>> regs;
    };
    std::vector<RawFn> raw_fns;

    void read_functions()
    {
        const std::uint32_t n = count(40);
        for (std::uint32_t i = 0; i < n; i++) {
            Fn f;
            RawFn raw;
            f.name = ztext();
            if (!ours(f.name))
                refuse("it defines " + std::string(f.name) + ", a name that is not the module's");
            for (int k = 0; k < 3; k++)
                (void)ztext();
            (void)r.u32();
            f.nparams = r.u16();
            f.nregs = r.u16();
            ok();
            if (f.nregs > 256 || f.nparams > f.nregs)
                refuse(std::string(f.name) + ": more registers than a function has");
            for (std::uint32_t j = 0; j < f.nparams; j++)
                raw.ptypes.push_back(r.u32());
            raw.rtype = r.u32();
            raw.ytype = r.u32();
            raw.gtype = r.u32();
            for (std::uint32_t j = 0; j < f.nparams; j++) {
                Param p;
                (void)text();
                p.kind = r.u8();
                p.dflt = r.u8();
                if ((p.kind & 15) > 4 || (p.kind >> 4) > static_cast<int>(given_ways - 1) || p.dflt > 9)
                    refuse(std::string(f.name) + ": a parameter of an unknown kind");
                if (p.dflt == 4 || p.dflt == 5)
                    (void)r.u64();
                else if (p.dflt == 6)
                    (void)text();
                else if (p.dflt == 9) {
                    p.global = r.u32();
                    p.type = r.u32();
                }
                ok();
                f.params.push_back(p);
            }
            f.ncode = r.u32();
            while (((r.p - start) & 3) != 0 && r.need(1))
                r.p++;
            if (!r.need(std::size_t{f.ncode} * 4))
                ok();
            f.code = r.p;
            r.p += std::size_t{f.ncode} * 4;
            const std::uint32_t lines = count(8);
            for (std::uint32_t j = 0; j < lines; j++) {
                (void)r.u32();
                // (vm.cpp, Func::taken_in: the compiler takes no function into another in what is loaded)
                if ((r.u32() >> 31) != 0)
                    refuse(std::string(f.name) + ": a line out of range");
            }
            const std::uint32_t nh = count(20);
            for (std::uint32_t j = 0; j < nh; j++) {
                Fn::Catch h;
                h.start = r.u32();
                h.end = r.u32();
                h.target = r.u32();
                h.cls = static_cast<std::int32_t>(r.u32());
                h.reg = r.u16();
                (void)r.u16();
                if (h.start > h.end || h.end > f.ncode || h.target >= f.ncode || (h.reg >= f.nregs && h.reg != 0xffff) || h.cls < -2)
                    refuse(std::string(f.name) + ": a handler out of range");
                f.handlers.push_back(h);
            }
            const std::uint32_t nr = count(8);
            for (std::uint32_t j = 0; j < nr; j++) {
                const std::uint32_t reg = r.u16();
                (void)r.u16();
                const std::uint32_t t = r.u32();
                if (reg >= f.nregs || t == 0 || (j > 0 && reg <= raw.regs.back().first))
                    refuse(std::string(f.name) + ": a register's type out of range");
                raw.regs.emplace_back(reg, t);
            }
            ok();
            if (!fn_named.emplace(f.name, static_cast<std::uint32_t>(fns.size())).second)
                refuse("two functions named " + std::string(f.name));
            fns.push_back(std::move(f));
            raw_fns.push_back(std::move(raw));
        }
    }

    struct RawClass {
        std::uint8_t flags = 0;
        std::vector<std::uint32_t> types;
        std::vector<std::pair<std::string_view, std::uint8_t>> members;
        std::vector<std::pair<std::uint32_t, std::uint32_t>> defaults, default_types, member_values;
        std::string_view repr, str_;
        std::vector<std::string_view> vtable;
    };
    std::vector<RawClass> raw_classes;

    void read_classes()
    {
        const std::uint32_t n = count(40);
        for (std::uint32_t i = 0; i < n; i++) {
            Cls c;
            RawClass raw;
            c.link = text();
            if (!ours(c.link))
                refuse("it defines the class " + std::string(c.link) + ", a name that is not the module's");
            for (int k = 0; k < 3; k++)
                (void)text();
            const std::string_view base = text();
            if (!base.empty()) {
                c.base = ours(base) ? (class_named.contains(base) ? class_named.at(base) : nothing) : builtin_class(base);
                if (c.base == nothing || classes[c.base].tuple)
                    refuse("the class " + std::string(c.link) + " has a base that is not there: " + std::string(base));
                c.exception = classes[c.base].exception;
                // (its objects are the runtime's Exception with the fields after it)
                if (classes[c.base].desc != nullptr && known_.subtype(classes[c.base].desc, exception_named("UnicodeError")))
                    refuse("the class " + std::string(c.link) + " derives from " + std::string(base) + ", which a loaded module's may not");
            }
            const std::uint32_t nf = count(9);
            std::uint32_t set = nothing, order = nothing;
            for (std::uint32_t j = 0; j < nf; j++) {
                const std::string_view name = ztext();
                if (name == "<set>" && set == nothing)
                    set = j;
                else if (name == "<order>")
                    order = j;
                else if (name == "<keys>")
                    refuse("a TypedDict, which a loaded module may not define");
                c.fields.push_back(name);
                raw.types.push_back(r.u32());
            }
            ok();
            if (nf > 255)
                refuse("a class with too many fields");
            if ((set == nothing) != (order == nothing) || (set != nothing && (order > set || set + (set + 59) / 60 != nf)))
                refuse("a class's record of set fields is malformed");
            c.recorded = set != nothing;
            raw.flags = r.u8();
            const auto listed = [&](std::uint32_t k) {
                for (std::uint32_t j = 0; j < k; j++)
                    if (r.u32() >= nf)
                        refuse("a dataclass's field out of range");
                ok();
            };
            for (int which = 0; which < 2; which++)
                if ((raw.flags & (1 << which)) != 0) {
                    const std::uint32_t k = r.u32() & (which == 1 ? ~(7u << 28) : ~0u);
                    if (k > nf)
                        refuse("a dataclass with more fields than its class");
                    listed(k);
                }
            if ((raw.flags & 16) != 0)
                listed(count(4));
            if ((raw.flags & 128) != 0) {   // (a dataclass's fields; no other of reflection's facts)
                if (r.u32() != nf)
                    refuse("reflection's field facts of another length");
                for (std::uint32_t j = 0; j < nf; j++) {
                    const std::uint8_t width = r.u8(), annotated = r.u8();
                    (void)r.u8();
                    if (width != 255 || annotated > 1 || r.u8() != 0 || r.u32() != nothing)
                        refuse("a class with reflection's facts, which a loaded module may not have");
                    ok();
                }
                if (r.u8() != 1)
                    refuse("reflection's facts of a class that is no dataclass");
                const std::uint32_t k = count(13);
                for (std::uint32_t j = 0; j < k; j++) {
                    if (r.u32() >= nf)
                        refuse("a dataclass's field out of range");
                    (void)r.u8();
                    if (r.u32() != 0 || r.u32() != 0)
                        refuse("a dataclass's field with extras or metadata, which a loaded module may not have");
                }
                ok();
            }
            const std::uint32_t nm = count(5);
            for (std::uint32_t j = 0; j < nm; j++) {
                const std::string_view name = text();
                const std::uint8_t k = r.u8();
                if (k == 2 || k == 3) {
                    const std::uint32_t kc = r.u32(), kt = r.u32();
                    raw.member_values.emplace_back(kc, kt);
                }
                raw.members.emplace_back(name, k);
            }
            const std::uint32_t nd = count(12);
            for (std::uint32_t j = 0; j < nd; j++) {
                const std::uint32_t k = r.u32(), kc = r.u32(), kt = r.u32();
                raw.defaults.emplace_back(k, kc);
                raw.default_types.emplace_back(k, kt);
            }
            const std::uint32_t nv = count(4);
            for (std::uint32_t j = 0; j < nv; j++)
                raw.vtable.push_back(text());
            raw.repr = text();
            raw.str_ = text();
            ok();
            if (classes.size() != 0 && class_named.contains(c.link))
                refuse("two classes named " + std::string(c.link));
            class_named.emplace(c.link, static_cast<std::uint32_t>(classes.size()));
            own_classes.push_back(static_cast<std::uint32_t>(classes.size()));
            classes.push_back(std::move(c));
            raw_classes.push_back(std::move(raw));
        }
    }
    std::vector<std::uint32_t> own_classes;

    void read_references()
    {
        const std::uint32_t nf = count(4);
        for (std::uint32_t i = 0; i < nf; i++) {
            const std::string_view n = text();
            const auto at = fn_named.find(n);
            if (at == fn_named.end())
                refuse("the function " + std::string(n) + " is not in it");
            funcrefs.push_back(at->second);
        }
        const std::uint32_t nc = count(4);
        for (std::uint32_t i = 0; i < nc; i++) {
            const std::string_view n = text();
            classrefs.push_back(builtin_class(n));   // (or its own: found by name)
        }
        const std::uint32_t ng = count(8);
        for (std::uint32_t i = 0; i < ng; i++) {
            const std::string_view n = text();
            if (!ours(n))
                refuse("it has the variable " + std::string(n) + ", a name that is not the module's");
            globals.push_back({n, r.u32()});
        }
        const std::uint32_t nn = count(4);
        for (std::uint32_t i = 0; i < nn; i++)
            natives.push_back(text());
        (void)text();
        const std::uint32_t ns = count(12);
        for (std::uint32_t i = 0; i < ns; i++) {
            (void)text();
            (void)r.u32();
            (void)text();
        }
        const std::uint32_t nm = count(8);
        for (std::uint32_t i = 0; i < nm; i++) {
            const std::string_view module = text(), mode = text();
            if (!known_mode(mode))
                refuse("the module " + std::string(module) + " is in a mode that is not known: " + std::string(mode));
        }
        ok();
    }

    // Whether the function is a method of such a class (made_below)
    bool takes_any(std::string_view name) const
    {
        const std::size_t dot = name.rfind('.');
        return dot != std::string_view::npos && class_named.find(name.substr(0, dot)) != class_named.end() && made_below(name.substr(0, dot));
    }

    void settle_functions()
    {
        for (std::size_t i = 0; i < fns.size(); i++) {
            Fn& f = fns[i];
            const RawFn& raw = raw_fns[i];
            f.regtypes.assign(f.nregs, nothing);
            for (const auto& [reg, t] : raw.regs)
                f.regtypes[reg] = type1(t);
            for (std::uint32_t j = 0; j < f.nparams; j++) {
                f.ptypes.push_back(type1(raw.ptypes[j]));
                if (j == 0 && takes_any(f.name)) {
                    f.ptypes.back() = f.regtypes[0] = s_any;
                    continue;
                }
                if (f.ptypes.back() == nothing)   // (dynamic code cannot pass it: only what the registers say)
                    f.ptypes.back() = f.regtypes[j];
                if (f.ptypes.back() == nothing && j == 0)   // (a method's object, as its name says: settle_classes looks at the others)
                    if (const std::size_t dot = f.name.rfind('.'); dot != std::string_view::npos)
                        if (const auto c = class_named.find(f.name.substr(0, dot)); c != class_named.end())
                            f.ptypes.back() = shape(Shape{T_CLASS, c->second, 0, {}, 0});
            }
            f.rtype = type1(raw.rtype);
            f.ytype = type1(raw.ytype);
            f.gtype = type1(raw.gtype);
            if (f.generator() && f.ytype == nothing)
                refuse(std::string(f.name) + ": a generator that says not what it yields");
            for (const Param& p : f.params)
                if (p.dflt == 9 && (p.global >= globals.size() || type_at(p.type) != globals[p.global].type))
                    refuse(std::string(f.name) + ": a default out of range");
        }
    }
    const Fn* function(std::string_view name) const
    {
        const auto at = fn_named.find(name);
        return at == fn_named.end() ? nullptr : &fns[at->second];
    }
    // f called with an object of class c first
    void check_self(const Fn& f, std::uint32_t c)
    {
        if (f.nparams == 0 || f.ptypes[0] == nothing)
            return;
        const Shape self{T_CLASS, c, 0, {}, 0};
        if (!fits(ref(shape(self)), f.ptypes[0]))
            refuse(std::string(f.name) + ": a method of another class's objects");
    }
    void check_text_method(std::string_view name, std::uint32_t c)
    {
        if (name.empty())
            return;
        const Fn* f = function(name);
        if (f == nullptr)
            refuse("the method " + std::string(name) + " is not in it");
        if (f->nparams != 1 || f->rtype != s_str || f->generator())
            refuse(std::string(f->name) + ": a __repr__ or __str__ of another form");
        check_self(*f, c);
        no_captures(*f);
    }
    std::vector<const Fn*> plain;   // functions called with their parameters alone
    void no_captures(const Fn& f) { plain.push_back(&f); }

    void settle_classes()
    {
        for (std::size_t i = 0; i < raw_classes.size(); i++) {
            const std::uint32_t at = own_classes[i];
            Cls& c = classes[at];
            const RawClass& raw = raw_classes[i];
            const std::string name(c.link);
            for (const std::uint32_t t : raw.types)
                c.types.push_back(type_at(t));
            const bool compared = (raw.flags & 3) != 0;
            for (std::size_t j = 0; j < c.fields.size(); j++) {
                const Shape& s = of(c.types[j]);
                if (c.fields[j].starts_with("<")) {
                    const bool right = c.fields[j] == "<attrs>" ? c.types[j] == s_any : c.fields[j] == "<order>" ? s.tag == T_LIST && of(s.a).tag == T_INT : s.tag == T_INT;
                    if (!right)
                        refuse(name + ": the field " + std::string(c.fields[j]) + " of another type");
                } else if (s.tag == T_TYPE || s.tag == T_KIND || s.tag == T_UNION || s.tag == T_GEN) {
                    refuse(name + ": a field of a type that a loaded module's may not have");
                } else if (compared && s.tag != T_ANY && s.tag != T_OPT && s.tag != T_INT && s.tag != T_FLOAT && s.tag != T_BOOL && s.tag != T_NONE) {
                    refuse(name + ": a dataclass's field whose type is not Any");
                }
            }
            if (c.base != nothing && classes[c.base].desc == nullptr) {
                const Cls& b = classes[c.base];
                std::size_t shared = 0;
                for (; shared < b.fields.size() && !b.fields[shared].starts_with("<"); shared++)   // (no code reads the others by their place)
                    if (shared >= c.fields.size() || c.fields[shared] != b.fields[shared] || c.types[shared] != b.types[shared])
                        refuse(name + ": its fields do not begin with its base's");
            }
            for (std::size_t j = 0; j < raw.defaults.size(); j++) {
                const auto& [k, kc] = raw.defaults[j];
                const std::uint32_t kt = raw.default_types[j].second;   // (the constant's, for a field that holds an Any)
                if (k >= c.types.size() || c.fields[k].starts_with("<") || (kt != nothing && of(c.types[k]).tag != T_ANY)
                    || !constant_fits(kc, kt == nothing ? c.types[k] : type_at(kt)))
                    refuse(name + ": a field's default of another type");
            }
            for (const auto& [kc, kt] : raw.member_values)
                if (kt == nothing ? kc != 0 && kc - 1 >= consts.size() : !constant_fits(kc, type_at(kt)))
                    refuse(name + ": a class attribute of another type");
            for (const std::string_view v : raw.vtable) {
                const auto f = fn_named.find(v);
                if (f == fn_named.end())
                    refuse("the method " + std::string(v) + " is not in it");
                c.vtable.push_back(f->second);
                check_self(fns[f->second], at);
                no_captures(fns[f->second]);
            }
            c.loose.assign(c.vtable.size(), false);
            if (c.base != nothing) {
                const Cls& b = classes[c.base];
                if (c.vtable.size() < b.vtable.size())
                    refuse(name + ": fewer methods than its base");
                for (std::size_t j = 0; j < b.vtable.size(); j++) {
                    const Fn &f = fns[c.vtable[j]], &g = fns[b.vtable[j]];
                    bool same = f.nparams == g.nparams && f.rtype == g.rtype && f.ytype == g.ytype && f.gtype == g.gtype && f.generator() == g.generator();
                    for (std::uint32_t k = 1; same && k < f.nparams; k++)
                        same = f.ptypes[k] == g.ptypes[k];
                    if (!same)
                        for (std::uint32_t k = c.base; k != nothing && j < classes[k].loose.size(); k = classes[k].base)
                            classes[k].loose[j] = true;
                }
            }
            check_text_method(raw.repr, at);
            check_text_method(raw.str_, at);
            // the methods that dynamic code finds by name (load_image: the functions named link.m)
            const std::string prefix = name + ".";
            for (auto f = fn_named.lower_bound(prefix); f != fn_named.end() && f->first.starts_with(prefix); ++f) {
                const std::string_view m = f->first.substr(prefix.size());
                if (m.find_first_of(".@") != std::string_view::npos)
                    continue;
                const Fn& fn = fns[f->second];
                check_self(fn, at);
                no_captures(fn);
                static constexpr std::string_view compares[] = {"__eq__", "__ne__", "__lt__", "__le__", "__gt__", "__ge__", "$eq_object"};
                if (std::find(std::begin(compares), std::end(compares), m) != std::end(compares)
                    && (fn.nparams != 2 || fn.ptypes[1] == nothing || (fn.ptypes[1] != s_any && of(fn.ptypes[1]).tag != T_CLASS && of(fn.ptypes[1]).tag != T_UNION) || fn.rtype == nothing || (of(fn.rtype).tag != T_BOOL && fn.rtype != s_any)))
                    refuse(std::string(fn.name) + ": a comparison that takes no Any");
            }
        }
    }

    // -- a function ------------------------------------------------------------------------

    using State = std::vector<Val>;
    const Fn* fn = nullptr;
    std::map<std::uint32_t, State> states;   // at the start of the function and wherever a jump goes
    std::vector<std::uint32_t> todo;
    std::size_t held = 0;
    State now;
    std::uint32_t pc = 0;   // the instruction that is looked at

    [[noreturn]] void bad(const std::string& what) const
    {
        refuse(std::string(fn->name) + ", instruction " + std::to_string(pc) + " (" + op_name(static_cast<Op>(fn->word(pc) & 0xff)) + "): " + what);
    }
    void reaches(std::uint32_t target, const State& s)
    {
        steps -= static_cast<std::int64_t>(s.size()) + 8;
        if (steps < 0)
            refuse("too much code to check");
        const auto [at, fresh] = states.try_emplace(target);
        if (fresh) {
            held += s.size();
            if (held > 4'000'000)
                refuse("too much code to check");
            at->second = s;
            todo.push_back(target);
            return;
        }
        bool changed = false;
        for (std::size_t i = 0; i < s.size(); i++)
            if (const Val v = join(at->second[i], s[i]); !(v == at->second[i])) {
                at->second[i] = v;
                changed = true;
            }
        if (changed)
            todo.push_back(target);
    }
    const Val& at(std::uint32_t reg) const
    {
        if (reg >= fn->nregs)
            bad("a register out of range");
        return now[reg];
    }
    void write(std::uint32_t reg, Val v)
    {
        if (reg >= fn->nregs)
            bad("a register out of range");
        if (const std::uint32_t t = fn->regtypes[reg]; t != nothing && !fits(v, t, true))
            bad("register " + std::to_string(reg) + " of type " + shown_type(t) + " is given " + shown(v));
        for (std::uint32_t i = 0; i < fn->nregs; i++)   // (what a test said of the register's last value)
            if (now[i].k == V_BOOL && (now[i].x >> 1) == static_cast<std::int64_t>(reg) + 1)
                now[i].x = 0;
        untested(reg);
        now[reg] = v;
    }
    // register `reg` is about to hold something else than the flag of the loop before it
    void untested(std::uint32_t reg)
    {
        if (reg > 0 && now[reg - 1].k == V_LOOP)
            now[reg - 1] = join(yielded(now[reg - 1]), ended(now[reg - 1]));
    }
    // the registers from `reg` on are another frame's while the call runs
    void window(std::uint32_t reg)
    {
        untested(reg);
        for (std::uint32_t i = reg; i < fn->nregs; i++) {
            if (fn->regtypes[i] != nothing)
                bad("a call over the variable in register " + std::to_string(i));
            now[i] = Val{};
        }
        for (Val& v : now)
            if (v.k == V_BOOL)
                v.x = 0;
        disturb();
    }
    // what a value is, for a refusal
    std::string shown(const Val& v) const
    {
        static const char* const kinds[] = {"nothing known", "None or 0", "a bool", "an int", "a float", "a constant", "an Any", "an object", "an object or None",
                                            "a type", "a generator", "a function", "an iterator", "a call's keywords", "a loop's value"};
        std::string s = kinds[v.k];
        if (v.k == V_REF || v.k == V_NREF)
            s += " of type " + shown_type(v.t);
        return s;
    }
    std::string shown_type(std::uint32_t t) const
    {
        static const char* const names[] = {"int", "float", "bool", "None", "str", "list", "dict", "class", "Optional", "tuple", "exception", "generator", "function",
                                            "Any", "tuple of any length", "enum", "view", "type", "union", "kind", "bytes", "union", "Protocol"};
        const Shape& s = of(t);
        if (s.tag == T_CLASS)
            return std::string(classes[s.a].link);
        std::string out = names[s.tag];
        if (s.tag == T_LIST || s.tag == T_OPT || s.tag == T_TUPOF)
            out += "[" + shown_type(s.a) + "]";
        for (const std::uint32_t i : s.items)
            out += (&i == s.items.data() ? "[" : ", ") + shown_type(i);
        return s.items.empty() ? out : out + "]";
    }
    [[noreturn]] void wrong(std::uint32_t reg, const std::string& wanted) const
    {
        bad("register " + std::to_string(reg) + " holds " + shown(now[reg]) + ", not " + wanted);
    }
    void need(bool good, const char* what) const
    {
        if (!good)
            bad(what);
    }
    void want(std::uint32_t reg, std::uint8_t tag) const
    {
        const Val& v = at(reg);
        const bool good = tag == T_INT ? v.k == V_INT || v.k == V_BOOL || v.k == V_ZERO
                          : tag == T_FLOAT ? v.k == V_FLOAT || v.k == V_RAW || v.k == V_ZERO
                                           : v.k == V_REF && of(v.t).tag == tag;
        if (!good)
            wrong(reg, tag == T_INT ? "an int" : tag == T_FLOAT ? "a float" : tag == T_STR ? "a str" : tag == T_LIST ? "a list" : tag == T_DICT ? "a dict" : "a tuple");
    }
    void want_type(std::uint32_t reg, std::uint32_t t, bool maybe = false) const
    {
        if (!fits(at(reg), t, maybe))
            wrong(reg, "a value of type " + shown_type(t));
    }
    void want_any(std::uint32_t reg) const
    {
        if (!is_any(at(reg)))
            wrong(reg, "an Any");
    }
    std::uint32_t elements(std::uint32_t reg, std::uint32_t kind) const   // of the list there (a tuple[T, ...] is one)
    {
        if (at(reg).k != V_REF || of(at(reg).t).tag != T_TUPOF)
            want(reg, T_LIST);
        const std::uint32_t e = of(at(reg).t).a;
        if (kind != nothing && list_kind(at(reg).t) != kind)
            bad("a list of another kind");
        return e;
    }
    // ... of one of a fixed width, whose kind the instruction names (a tuple's type says none)
    // (LGETV's and LSETV's of an Any)
    // (numbers, strs and None, each as an Any has it: a register holds any Any then)
    bool plain_union(std::uint32_t t) const
    {
        const Shape& s = of(t);
        return s.tag == T_UNION && !s.items.empty() && std::all_of(s.items.begin(), s.items.end(), [&](std::uint32_t m) {
            const std::uint8_t k = of(m).tag;
            return k == T_INT || k == T_FLOAT || k == T_BOOL || k == T_STR || k == T_NONE;
        });
    }
    std::uint32_t number_item(std::uint32_t word, bool read = false) const
    {
        const std::uint32_t t = type_of_word(word & ~any_list);
        if (read && plain_union(t))
            return t;   // (an `int | None`)
        need(of(t).tag == T_INT || of(t).tag == T_FLOAT, "an item of another type than an int or a float");
        return t;
    }
    std::uint32_t narrow_elements(std::uint32_t reg, std::uint32_t kind) const
    {
        const std::uint32_t e = elements(reg, nothing);
        need(kind >= K_I8 && kind <= K_F32 && (of(at(reg).t).tag == T_TUPOF || list_kind(at(reg).t) == kind), "a list of another kind than its type's");
        return e;
    }
    const Cls& class_at(std::uint32_t reg) const
    {
        const Val& v = at(reg);
        if (v.k != V_REF || of(v.t).tag != T_CLASS || classes[of(v.t).a].desc != nullptr || classes[of(v.t).a].tuple)
            wrong(reg, "an object of a class of the module's");
        return classes[of(v.t).a];
    }
    // field i of the object, or the item of the tuple (a cell), in the register
    std::uint32_t field(std::uint32_t reg, std::uint32_t i) const
    {
        if (const Val& v = at(reg); v.k == V_REF && of(v.t).tag == T_TUPLE) {
            need(i < of(v.t).items.size(), "an item out of range");
            return of(v.t).items[i];
        }
        const Cls& c = class_at(reg);
        need(i < c.fields.size() && !c.fields[i].starts_with("<"), "a field out of range");
        return c.types[i];
    }
    std::uint32_t function_at(std::uint32_t w) const
    {
        need(w < funcrefs.size(), "a function out of range");
        return funcrefs[w];
    }
    std::uint32_t class_ref(std::uint32_t w) const
    {
        need(w < classrefs.size(), "a class out of range");
        return classrefs[w];
    }
    std::uint32_t class_type(std::uint32_t c) { return shape(Shape{T_CLASS, c, 0, {}, 0}); }
    std::uint32_t global_type(std::uint32_t w) const
    {
        need(w < globals.size(), "a variable out of range");
        return globals[w].type;
    }
    std::uint32_t type_of_word(std::uint32_t w) const
    {
        need(w < types.size(), "a type out of range");
        // (a value of it is an Any here, but the instruction would read it as an object of the class)
        need(std::find(own_types.begin(), own_types.end(), w) == own_types.end(), "the type of a class that a loaded module made for itself");
        return type_at(w);
    }
    // the arguments of a call of f, from register `first` on
    void arguments(const Fn& f, std::uint32_t first)
    {
        need(first + f.nparams <= fn->nregs, "arguments out of range");
        for (std::uint32_t i = 0; i < f.nparams; i++)
            if (f.ptypes[i] != nothing)
                want_type(first + i, f.ptypes[i]);
    }
    Val result(const Fn& f)
    {
        if (f.generator() || (f.rtype != nothing && of(f.rtype).tag == T_GEN && f.ytype != nothing))
            return {V_GEN, f.ytype + 1, f.gtype == nothing ? 0 : std::int64_t{f.gtype} + 1};
        return f.rtype == nothing ? Val{} : value_of(f.rtype);
    }

    // an Any that dynamic code can take apart: no dict of unboxed values anywhere in it
    bool boxes(std::uint32_t t) const
    {
        const Shape& s = of(t);
        switch (s.tag) {
        case T_LIST: case T_TUPOF: case T_OPT: return boxes(s.a);
        case T_TUPLE: return std::all_of(s.items.begin(), s.items.end(), [&](std::uint32_t i) { return boxes(i); });
        case T_DICT: return any_as_it_is(t);
        case T_KIND: case T_UNION: return false;
        default: return true;
        }
    }
    // a type that a conversion of an Any proves all of
    bool converts(std::uint32_t t) const
    {
        const Shape& s = of(t);
        switch (s.tag) {
        case T_LIST: return s.b == 0 && kind_of(s.a) != K_R && of(s.a).tag != T_OPT && of(s.a).tag != T_NONE && of(s.a).a == 0 && of(s.a).items.empty();
        case T_DICT: return s.a == s_str && s.b == s_any;
        case T_OPT: case T_TUPOF: return converts(s.a);
        case T_TUPLE: return std::all_of(s.items.begin(), s.items.end(), [&](std::uint32_t i) { return converts(i); });
        case T_TYPE: case T_KIND: case T_UNION: case 18: return false;
        default: return true;
        }
    }
    bool ordered(std::uint32_t t) const
    {
        const Shape& s = of(t);
        switch (s.tag) {
        case T_INT: case T_FLOAT: case T_BOOL: case T_STR: return true;
        case T_LIST: case T_TUPOF: return ordered(s.a);
        case T_TUPLE: return std::all_of(s.items.begin(), s.items.end(), [&](std::uint32_t i) { return ordered(i); });
        default: return false;
        }
    }
    bool compared(std::uint32_t t) const
    {
        const Shape& s = of(t);
        switch (s.tag) {
        case T_LIST: case T_TUPOF: case T_OPT: return compared(s.a);
        case T_DICT: return (of(s.a).tag == T_STR || of(s.a).tag == T_INT) && compared(s.b);
        case T_TUPLE: return std::all_of(s.items.begin(), s.items.end(), [&](std::uint32_t i) { return compared(i); });
        case T_GEN: case T_KIND: case T_UNION: case 18: return false;
        default: return true;
        }
    }
    void want_equal(std::uint32_t reg, std::uint32_t t)
    {
        need(compared(t), "a comparison of values that a loaded module may not compare so");
        want_type(reg, t, of(t).tag == T_CLASS);
    }

    Val of_letter(char c)
    {
        switch (c) {
        case 'i': return {V_INT, 0, 0};
        case 'b': return {V_BOOL, 0, 0};
        case 'f': return {V_FLOAT, 0, 0};
        case 's': return ref(s_str);
        case 'e': return ref(s_exc);
        case 'E': return {V_NREF, s_exc, 0};
        case 'n': return {V_ZERO, 0, 0};
        case 'T': return {V_TYPE, 0, 0};
        case 'S': return ref(s_list_str);
        case 'J': return ref(s_list_int);
        case 'F': return ref(s_list_float);
        case 'M': return any(s_bytes);
        case 'A': return any(s_bytearray);
        default: return any();
        }
    }
    bool is_bytes(const Val& v) const { return v.k == V_ANY && (v.t == s_bytes + 1 || v.t == s_bytearray + 1); }
    void letter(std::uint32_t reg, char c) const
    {
        const Val& v = at(reg);
        const auto exception = [&] { return (v.k == V_REF || (c == 'E' && v.k == V_NREF)) && is_exception(v.t); };
        const bool good = c == 'i' || c == 'b' ? v.k == V_INT || v.k == V_BOOL || v.k == V_ZERO
                          : c == 'f'           ? v.k == V_FLOAT || v.k == V_RAW || v.k == V_ZERO
                          : c == 's'           ? v.k == V_REF && v.t == s_str
                          : c == 'e'           ? exception()
                          : c == 'E'           ? v.k == V_ZERO || exception()
                          : c == 'B'           ? is_bytes(v)
                          : c == 'T'           ? v.k == V_TYPE
                          : c == 'S'           ? v.k == V_REF && v.t == s_list_str
                          : c == 'J'           ? v.k == V_REF && v.t == s_list_int
                          : c == 'F'           ? v.k == V_REF && v.t == s_list_float
                          : c == 'o'           ? v.k == V_REF || v.k == V_NREF || v.k == V_ZERO || v.k == V_GEN || v.k == V_FN || v.k == V_ITER
                                               : is_any(v);
        if (!good)
            wrong(reg, std::string("what the native takes (") + c + ")");
    }

    Val native(std::string_view name, std::uint32_t a, std::uint32_t n)
    {
        need(a + n <= fn->nregs && a < fn->nregs, "arguments out of range");
        const auto takes = [&](std::uint32_t least, std::uint32_t most) { need(n >= least && n <= most, "a native with another number of arguments"); };
        const auto same_list = [&] {
            need(at(a).k == V_REF && (of(at(a).t).tag == T_LIST || of(at(a).t).tag == T_TUPOF), "a list's native without a list");
            return of(at(a).t).a;
        };
        const Val zero{V_ZERO, 0, 0};
        if (name == "list.copy") { takes(1, 1); (void)same_list(); return at(a); }
        if (name == "list.repeat") { takes(2, 2); (void)same_list(); letter(a + 1, 'i'); return at(a); }
        if (name == "list.fill") { takes(3, 3); want_type(a + 1, same_list()); letter(a + 2, 'i'); return zero; }
        if (name == "list.extend") { takes(2, 2); want_type(a + 1, shape(Shape{T_LIST, same_list(), 0, {}, 0})); return zero; }
        if (name == "list.irepeat" || name == "list.erase") { takes(2, 2); (void)same_list(); letter(a + 1, 'i'); return zero; }
        if (name == "list.own") { takes(1, 1); (void)same_list(); return zero; }
        if (name == "list.clear" || name == "list.reverse") { takes(1, 1); (void)same_list(); return zero; }
        if (name == "list.insert") { takes(3, 3); letter(a + 1, 'i'); want_type(a + 2, same_list()); return zero; }
        if (name == "list.pop") {
            takes(1, 2);
            if (n > 1)
                letter(a + 1, 'i');
            return value_of(same_list());
        }
        if (name == "str.partition" || name == "str.rpartition") {
            takes(3, 3);
            letter(a, 's');
            letter(a + 1, 's');
            const std::uint32_t t = type_of_word(static_cast<std::uint32_t>(known(at(a + 2))));
            need(of(t).tag == T_TUPLE && of(t).items == std::vector<std::uint32_t>(3, s_str), "a partition of another type");
            return ref(t);
        }
        if (name == "reflected_first") {
            takes(2, 2);
            need(at(a).k == V_REF && at(a + 1).k == V_REF, "a comparison of what is no object");
            return {V_BOOL, 0, 0};
        }
        if (name.starts_with("dict.")) {
            want(a, T_DICT);
            const std::uint32_t d = at(a).t, value = of(d).b;
            const std::uint8_t k = of(of(d).a).tag;
            need(k == T_STR || k == T_INT, "a dict whose keys are not ints or strs");
            if (name == "dict.copy") { takes(1, 1); return ref(d); }
            if (name == "dict.clear") { takes(1, 1); return zero; }
            if (name == "dict.update" || name == "dict.merge") { takes(2, 2); want_type(a + 1, d); return name == "dict.merge" ? ref(d) : zero; }
            if (name == "dict.get" || name == "dict.pop" || name == "dict.setdefault") {
                takes(name == "dict.pop" ? 2 : 3, 3);
                letter(a + 1, k == T_STR ? 's' : 'i');
                if (n > 2)
                    want_type(a + 2, value);
                return value_of(value);
            }
        }
        if (name == "tupleof.get") { takes(2, 2); letter(a + 1, 'i'); return value_of(same_list()); }
        if (name == "list.erase_slice") {
            takes(6, 6);
            (void)same_list();
            for (const std::uint32_t i : {1u, 2u, 3u, 5u})
                letter(a + i, 'i');
            return zero;
        }
        if (name == "slice3") {
            takes(5, 5);
            for (std::uint32_t i = 1; i < 5; i++)
                letter(a + i, 'i');
            if (!(at(a).k == V_REF && at(a).t == s_str))
                (void)same_list();
            return ref(at(a).t);
        }
        if (name == "math.vector_norm") {
            takes(3, 3);
            need(at(a).k == V_REF && of(same_list()).tag == T_FLOAT, "a list of floats is wanted");
            letter(a + 1, 'f');
            letter(a + 2, 'b');
            return {V_FLOAT, 0, 0};
        }
        if (name == "exc.setargs" || name == "exc.with_cause") {
            const bool args = name == "exc.setargs";
            takes(args ? 1 : 2, args ? 255 : 2);
            letter(a, 'e');
            for (std::uint32_t i = 1; i < n; i++)
                letter(a + i, args ? 'a' : 'E');
            return ref(at(a).t);
        }
        if (name == "narrowed") {   // (an exception; one of another class raises)
            takes(5, 5);
            letter(a, 'E');
            const std::uint32_t k = class_ref(static_cast<std::uint32_t>(known(at(a + 1))));
            letter(a + 2, 'i');
            letter(a + 3, 's');
            letter(a + 4, 's');
            return ref(class_type(k));
        }
        if (name == "type.ref") {
            takes(1, 1);
            const std::int64_t k = known(at(a));
            need(k >= -11 && k < static_cast<std::int64_t>(classrefs.size()), "a type out of range");
            return {V_TYPE, 0, 0};
        }
        if (name == "ose.errno" || name == "ue.decode_object" || name == "ue.encode_object" || name == "ue.encoding" || name == "ue.end" || name == "ue.reason"
            || name == "ue.start") {
            takes(1, 1);
            const void* const needed = exception_named(name == "ose.errno" ? "OSError" : "UnicodeError");
            bool right = false;
            if (at(a).k == V_REF && of(at(a).t).tag == T_CLASS)
                for (std::uint32_t c = of(at(a).t).a; c != nothing; c = classes[c].base)
                    right = right || (classes[c].desc != nullptr && known_.subtype(classes[c].desc, needed));
            need(right, "an exception of another class");
            return name == "ose.errno" ? any() : name == "ue.decode_object" ? any(s_bytes) : name == "ue.end" || name == "ue.start" ? Val{V_INT, 0, 0} : ref(s_str);
        }
        const auto* rule = std::find_if(std::begin(native_rules), std::end(native_rules), [&](const NativeRule& k) { return k.name == name; });
        if (rule == std::end(native_rules))
            refuse(std::string(fn->name) + " calls " + std::string(name) + ", which a loaded module may not");
        std::uint32_t given = 0;
        bool optional = false;
        for (const char c : rule->rule.substr(0, rule->rule.find('>'))) {
            if (c == '?') {
                optional = true;
                continue;
            }
            if (given == n && optional)
                break;
            need(given < n, "a native with too few arguments");
            letter(a + given++, c);
        }
        need(given == n, "a native with too many arguments");
        return of_letter(rule->rule.back() == 'B' ? (is_bytes(at(a)) && at(a).t == s_bytearray + 1 ? 'A' : 'M') : rule->rule.back());
    }

    // "name/k1,k2": the keywords, as many as there are arguments for
    void keywords(std::string_view spec, std::uint32_t args) const
    {
        const auto slash = spec.find('/');
        if (slash == std::string_view::npos || slash + 1 == spec.size())
            return;
        const auto commas = std::count(spec.begin() + static_cast<std::ptrdiff_t>(slash), spec.end(), ',');
        need(static_cast<std::uint32_t>(commas) + 1 <= args, "more keywords than arguments");
        need(spec.back() != ',', "a keyword without a name");
    }
    void spread(std::uint32_t reg) const
    {
        want_any(reg);   // (the positional ones' list, or f(*xs, k=v)'s xs, which spread_args takes the items of)
        need(at(reg + 1).k == V_KWARGS, "a spread call without its dict");
    }

    Val dynamic(std::uint32_t w, std::uint32_t b, std::uint32_t c, bool two)
    {
        const auto op = static_cast<DOp>(w & 0xff);
        need((w & 0xff) < static_cast<std::uint32_t>(DOp::Count), "an unknown operation");
        const std::string_view name = (w >> 8) == 0 ? std::string_view() : const_text((w >> 8) - 1);
        const std::uint32_t n = two ? 2 : c;
        if (!two)
            need(b + n <= fn->nregs, "operands out of range");
        const auto operand = [&](std::uint32_t i) { return two ? (i == 0 ? b : c) : b + i; };
        const auto takes = [&](std::uint32_t least, std::uint32_t most) { need(n >= least && n <= most, "an operation with another number of operands"); };
        const Val yes{V_BOOL, 0, 0};
        const auto anys = [&] {
            for (std::uint32_t i = 0; i < n; i++)
                want_any(operand(i));
        };
        switch (op) {
        case DOp::CallMethod: case DOp::Call: {
            need(!two, "a call without its window");
            takes(1, 255);
            want_any(b);
            if (name.ends_with("/*")) {
                takes(3, 3);
                spread(b + 1);
            } else {
                if (op == DOp::Call)
                    need(name.empty() || name.starts_with("/") || name.find('/') != std::string_view::npos, "a call with a name");
                else
                    need(!name.empty(), "a method without a name");
                anys();
                keywords(name, n - 1);
            }
            const bool joins = op == DOp::CallMethod && name == "join" && at(b).k == V_REF && at(b).t == s_str;
            window(b);
            return joins ? ref(s_str) : any();   // (str.join)
        }
        case DOp::Builtin: {
            if (two)
                bad("a built-in function without its window");
            if (name.ends_with("/*")) {
                takes(2, 2);
                spread(b);
                const std::string_view f = name.substr(0, name.size() - 2);
                const auto* rule = std::find_if(std::begin(builtin_rules), std::end(builtin_rules), [&](const BuiltinRule& k) { return k.name == f; });
                need(rule != std::end(builtin_rules) && rule->least == 0 && rule->most == many && rule->result == 'a', "a built-in function that is not called so");
                return any();
            }
            anys();
            Val out = any();
            if (const auto star = name.find('*'); star != std::string_view::npos) {
                const std::string_view what = name.substr(0, star), mask = name.substr(star + 1);
                std::uint32_t used = 0;
                const bool pairs = what == "dict" || what == "kwargs";
                need(pairs || what == "list" || what == "args" || what == "tuple" || what == "set", "an unknown display");
                for (const char m : mask) {
                    need(m == '0' || m == '1', "a display's items are marked wrongly");
                    used += pairs && m == '0' ? 2 : 1;
                }
                need(used == n, "a display with another number of items");
                out = what == "kwargs" ? Val{V_KWARGS, 0, 0} : what == "list" || what == "args" ? ref(s_list_any) : any();
            } else {
                const std::string_view f = name.substr(0, name.find('/'));
                const auto* rule = std::find_if(std::begin(builtin_rules), std::end(builtin_rules), [&](const BuiltinRule& k) { return k.name == f; });
                if (rule == std::end(builtin_rules))
                    refuse(std::string(fn->name) + " calls the built-in " + std::string(f) + "(), which a loaded module may not");
                takes(rule->least, rule->most);
                if (name.size() != f.size())
                    need(rule->most == many && f != "dict_of" && f != "set_of" && f != "set_ofc", "a built-in function without keywords");
                keywords(name, n);
                if (f == "dict_of")
                    need(n % 2 == 0, "a key without a value");
                if (f == "bound" || f == "defined" || f == "free" || f == "method_held" || f == "method_there" || f == "seq_index" || f == "typeis" || f == "isinstance_builtin")
                    letter(b + 1, 's');
                if (f == "vars" && n == 2)
                    letter(b + 1, 's');
                if (f == "abstract" || f == "copied")   // (the engine looks whether the first is a class)
                    letter(b + 1, 's');
                if (f == "wrong_arguments")
                    letter(b, 's');
                if (f == "protocol") {   // (the engine looks whether the first is a class)
                    letter(b + 1, 's');
                    letter(b + 2, 's');
                }
                if (f == "typeobj") {
                    letter(b, 's');
                    need(at(b).x != 0 && known_.type(consts[static_cast<std::size_t>(at(b).x - 1)].text), "an unknown type");
                }
                out = of_letter(rule->result);
            }
            for (std::uint32_t i = 0; i < n; i++)   // (it may put another value in its arguments' place)
                if (!(now[b + i] == any()))
                    write(b + i, any());
            disturb();
            return out;
        }
        case DOp::BoxList: {
            takes(1, 1);
            const std::uint32_t e = elements(operand(0), nothing);
            const std::uint8_t k = of(e).tag;
            need(k == T_INT || k == T_FLOAT || k == T_BOOL || any_as_it_is(e), "a list whose items are no Anys");
            return ref(s_list_any);
        }
        default: break;
        }
        anys();
        const bool named = op == DOp::GetAttr || op == DOp::SetAttr || op == DOp::Unpack || op == DOp::Format;
        need(name.empty() || named, "an operation with a name");
        switch (op) {
        case DOp::Eq: case DOp::Ne: case DOp::Lt: case DOp::Le: case DOp::Gt: case DOp::Ge: case DOp::Contains: case DOp::NotContains: case DOp::Is: case DOp::IsNot:
            takes(2, 2);
            return yes;
        case DOp::Neg: case DOp::Pos: case DOp::Invert: case DOp::Abs: takes(1, 1); return any();
        case DOp::Truth: takes(1, 1); return yes;
        case DOp::Len: case DOp::Int: takes(1, 1); return {V_INT, 0, 0};
        case DOp::Float: takes(1, 1); return {V_FLOAT, 0, 0};
        case DOp::Str: case DOp::Repr: takes(1, 1); return ref(s_str);
        case DOp::Format: takes(1, 1); return ref(s_str);
        case DOp::GetAttr: takes(1, 1); need(!name.empty(), "an attribute without a name"); return any();
        case DOp::SetAttr: takes(2, 2); need(!name.empty(), "an attribute without a name"); return {V_ZERO, 0, 0};
        case DOp::GetItem: takes(2, 2); return any();
        case DOp::SetItem: takes(3, 3); return {V_ZERO, 0, 0};
        case DOp::DelItem: takes(2, 2); return {V_ZERO, 0, 0};
        case DOp::GetSlice: takes(4, 4); return any();
        case DOp::SetSlice: takes(5, 5); return {V_ZERO, 0, 0};
        case DOp::DelSlice: takes(4, 4); return {V_ZERO, 0, 0};
        case DOp::Next: takes(1, 2); return any();
        case DOp::Iter: takes(1, 1); return {V_ITER, 0, 0};
        case DOp::Unpack: {
            takes(1, 1);
            const auto star = name.find('*');
            const auto number = [&](std::string_view s) { return !s.empty() && s.size() <= 3 && s.find_first_not_of("0123456789") == std::string_view::npos; };
            need(star == std::string_view::npos ? number(name) : number(name.substr(0, star)) && number(name.substr(star + 1)), "an unpacking of an unknown number");
            const auto whole = [](std::string_view s) { return static_cast<std::uint32_t>(std::stoi(std::string(s))); };
            const std::uint32_t items = star == std::string_view::npos ? whole(name) : whole(name.substr(0, star)) + whole(name.substr(star + 1)) + 1;
            need(items <= 255, "an unpacking of too many");
            return ref(shape(Shape{T_TUPLE, 0, 0, std::vector<std::uint32_t>(items, s_any), 0}));
        }
        case DOp::AsList: bad("an operation that a loaded module may not use");
        default:
            need(op <= DOp::Xor || (op >= DOp::IAdd && op <= DOp::IXor), "an operation that a loaded module may not use");
            takes(2, 2);
            return any();
        }
    }

    // the type that the NOP after a new list or dict names (vmgen's compile_loaded writes it)
    std::uint32_t noted(std::uint32_t next, std::uint8_t tag) const
    {
        need(next < fn->ncode && (fn->word(next) & 0xff) == NOP, "a container whose type is not said");
        const std::uint32_t t = type_of_word(fn->word(next) >> 16);
        need(of(t).tag == tag || (tag == T_LIST && of(t).tag == T_TUPOF), "a container of another type than is said");
        return t;
    }

    void check(const Fn& f)
    {
        fn = &f;
        states.clear();
        todo.clear();
        held = 0;
        pc = 0;
        checked.assign(f.ncode, false);
        // where each instruction starts
        std::vector<bool> starts(f.ncode, false);
        for (std::uint32_t i = 0; i < f.ncode;) {
            pc = i;
            if ((f.word(i) & 0xff) >= op_count)
                refuse(std::string(f.name) + ": an unknown opcode");
            starts[i] = true;
            i += 1 + words_after(static_cast<Op>(f.word(i) & 0xff));
            if (i > f.ncode)
                bad("an instruction cut off at the end of its function");
        }
        // (a generator that goes on after an exception, map()'s: resumed at the handler, and nothing is sent to it)
        const bool goes = std::any_of(f.handlers.begin(), f.handlers.end(), [](const Fn::Catch& h) { return h.cls == -2; });
        for (std::uint32_t i = 0; goes && i < f.ncode; i++)
            if (!f.generator() || (starts[i] && (f.word(i) & 0xff) == YIELD && opC(f.word(i)) != 0))
                refuse(std::string(f.name) + ": a handler of another kind of function");
        for (const Fn::Catch& h : f.handlers)
            if (!starts[h.target] || (h.cls >= 0 && static_cast<std::size_t>(h.cls) >= classrefs.size()))
                refuse(std::string(f.name) + ": a handler out of range");
        State first(f.nregs, Val{V_ZERO, 0, 0});
        const std::uint32_t captures = f.captures > 0 ? static_cast<std::uint32_t>(f.captures) : 0;
        for (std::uint32_t i = 0; i < f.nparams + captures; i++) {
            const std::uint32_t t = i < f.nparams ? f.ptypes[i] : f.regtypes[i];
            first[i] = t == nothing ? Val{} : value_of(t);
            if (t != nothing && f.regtypes[i] != nothing && !fits(first[i], f.regtypes[i], true))
                refuse(std::string(f.name) + ": a parameter of another type than its register");
        }
        if (f.ncode == 0)
            refuse(std::string(f.name) + ": no code");
        reaches(0, first);
        while (!todo.empty()) {
            const std::uint32_t from = todo.back();
            todo.pop_back();
            now = states.at(from);
            run(f, from, starts);
        }
        for (std::uint32_t i = 0; i < f.ncode; i++)
            if (starts[i] && !checked[i]) {
                pc = i;
                jump = nothing;
                unreached(f.word(i), i, i + 1 + words_after(static_cast<Op>(f.word(i) & 0xff)));
                if (jump != nothing && !starts[jump])
                    bad("a jump to no instruction");
            }
    }

    // what is read of an instruction without running it
    void unreached(std::uint32_t ins, std::uint32_t here, std::uint32_t next)
    {
        const std::uint32_t c = ins >> 24, bx = ins >> 16;
        const std::uint32_t w = next > here + 1 ? fn->word(here + 1) : 0;
        const auto named = [&](std::uint32_t k) { need(k == 0 || k - 1 < consts.size(), "a name that is no constant"); };
        switch (static_cast<Op>(ins & 0xff)) {
        case LOADK: (void)constant(bx); break;
        case GETG: case SETG: (void)global_type(bx); break;
        case NEW: (void)class_ref(bx); break;
        case JMP: case JT: case JF: case LOOP: goes(std::int64_t{next} + opsBx(ins)); break;
        case JFEQI: case JFNEI: case JFLTI: case JFLEI: case JFGTI: case JFGEI:
        case JFEQF: case JFNEF: case JFLTF: case JFLEF: case JFGTF: case JFGEF:
        case FORLT: case FORGT: goes(std::int64_t{next} + static_cast<std::int32_t>(w)); break;
        case CALL: case FUNC: case BIND: (void)function_at(w); break;
        case CALLN: need(w < natives.size(), "a native out of range"); break;
        case EQT: (void)type_of_word(w & 0x3fffffffu); break;
        case ORD: (void)type_of_word(w & 0x1fffffffu); break;
        case LFIND: (void)type_of_word(w & 0x3fffffffu); break;
        case LIN: case TOSTR: case REPR: case TRUTH: case ECHO: case BOX: case DYNTO: (void)type_of_word(w); break;
        case NEWEXC: case ISINST: (void)class_ref(w); break;
        case ANYIS: case UNBOX:
            if ((c & 1) != 0)
                (void)class_ref(w);
            else
                (void)type_of_word(w);
            if (next > here + 2)
                named(fn->word(here + 2));
            break;
        case NOTNONE: case CALLM: (void)constant(w); break;
        case CMPIF: need((w & 7) < 6, "a comparison of an unknown kind"); break;
        case DYN: case DYN2:
            need((w & 0xff) < static_cast<std::uint32_t>(DOp::Count), "an unknown operation");
            if ((w >> 8) != 0)
                (void)const_text((w >> 8) - 1);
            break;
        default: break;
        }
    }

    // from a place that is jumped to, until the next one or the end of what runs on
    void run(const Fn& f, std::uint32_t from, const std::vector<bool>& starts)
    {
        for (std::uint32_t i = from;;) {
            if (i >= f.ncode)
                refuse(std::string(f.name) + ": its code runs past its end");
            if (i != from && states.contains(i))
                return reaches(i, now);
            pc = i;
            steps -= 4 + static_cast<std::int64_t>(f.handlers.size()) + f.nregs / 8;
            if (steps < 0)
                refuse("too much code to check");
            const std::uint32_t size = 1 + words_after(static_cast<Op>(f.word(i) & 0xff));
            checked[i] = true;
            const State before = f.handlers.empty() ? State() : now;
            jump = nothing;
            disturbed = false;
            const bool on = step(f.word(i), i, i + size);
            // what a handler finds: the registers as they were, but for the window of a call
            for (const Fn::Catch& h : f.handlers)
                if (h.start < i + size && h.end > i) {
                    State caught = disturbed ? at_raise : before;
                    if (h.cls == -2) {
                        reaches(h.target, caught);
                        continue;
                    }
                    const Val e = ref(h.cls < 0 ? s_exc : class_type(classrefs[static_cast<std::size_t>(h.cls)]));
                    if (h.cls >= 0 && !is_exception(e.t))
                        refuse(std::string(f.name) + ": a handler of a class that is no exception");
                    if (const std::uint32_t t = h.reg == 0xffff ? nothing : f.regtypes[h.reg]; t != nothing && !fits(e, t))
                        refuse(std::string(f.name) + ": a handler's register of another type");
                    if (h.reg != 0xffff)
                        caught[h.reg] = e;
                    for (Val& v : caught)
                        if (v.k == V_BOOL)
                            v.x = 0;
                    reaches(h.target, caught);
                }
            if (jump != nothing) {
                if (jump >= f.ncode || !starts[jump])
                    bad("a jump to no instruction");
                reaches(jump, jumped);
            }
            if (!on)
                return;
            i += size;
        }
    }
    std::vector<bool> checked;      // the instructions that `run` came to
    std::uint32_t jump = nothing;   // where the instruction may go but on, and the registers there
    State jumped;
    State at_raise;   // the registers where an instruction that changed its operands' raises
    bool disturbed = false;
    void disturb()
    {
        at_raise = now;
        disturbed = true;
    }

    void goes(std::int64_t to)
    {
        if (to < 0 || to >= fn->ncode)
            bad("a jump out of the function");
        jump = static_cast<std::uint32_t>(to);
        jumped = now;
    }
    // what the outcome of a test in `reg` says, on the way where it is `yes`
    void learn(State& s, std::uint32_t reg, bool yes)
    {
        const Val v = s[reg];
        if (reg > 0 && s[reg - 1].k == V_LOOP) {
            Val& x = s[reg - 1];
            x = yes ? ended(x) : yielded(x);
        }
        if (v.k == V_BOOL && v.x != 0) {   // `x is None` (1 where its low bit is 0), of register (x >> 1) - 1
            const auto of_reg = static_cast<std::uint32_t>((v.x >> 1) - 1);
            const bool none = yes == ((v.x & 1) == 0);
            if (Val& x = s[of_reg]; x.k == V_NREF)
                x = none ? Val{V_ZERO, 0, 0} : ref(x.t);
        }
    }

    // One instruction: `now` as it is after it; whether the code runs on to the next
    bool step(std::uint32_t ins, std::uint32_t here, std::uint32_t next);

    void run()
    {
        if (r.u32() != 0x43424853)
            refuse("it is no image (it has no SHBC header)");
        if (const std::uint32_t version = r.u16(); version != image_version)
            refuse("it is an image of version " + std::to_string(version) + ", where this program runs version " + std::to_string(image_version));
        if (r.u16() != 1)
            refuse("it is a program, not a module (snakehead build --lib --vm makes one)");
        read_consts();
        read_types();
        read_functions();
        read_classes();
        read_references();
        settle_types();
        for (Global& g : globals) {
            g.type = type_at(g.type);
            // (not mod.$set__dyncls_C$_x, whether it is set. What reads one by its name takes it as an Any, which an object of a
            // class of the image's own is as it stands: an Enum's member. Nothing is stored over one so, linker.members)
            if (g.name.find("._dyncls_") != std::string_view::npos && g.type != s_any
                && !(of(g.type).tag == T_CLASS && classes[of(g.type).a].desc == nullptr && !classes[of(g.type).a].tuple))
                refuse("the class attribute " + std::string(g.name) + " is no Any");
        }
        settle_functions();
        settle_classes();
        read_table();
        count_captures();
        for (const Fn& f : fns)
            check(f);
    }
    // The table of its modules (vmgen.ml, exports_table), which loading.inc reads
    void read_table()
    {
        std::uint32_t hash = 2166136261u;
        for (std::uint32_t op = 0; op < op_count; op++) {
            for (const char* c = op_name(static_cast<Op>(op)); *c != 0; c++)
                hash = (hash ^ static_cast<unsigned char>(*c)) * 16777619u;
            hash = (hash ^ ' ') * 16777619u;
        }
        if (r.u32() != hash)
            refuse("it is made for another set of instructions (compile the module again, with this program's Snakehead)");
        const std::string name = own.substr(0, own.size() - 1);
        if (const std::string_view n = text(); n != name)
            refuse("it is the image of the module '" + std::string(n) + "'");
        (void)text();   // (its sources' digest: loading.inc)
        std::vector<std::string_view> seen;
        const std::uint32_t modules = count(13);
        for (std::uint32_t i = 0; i < modules; i++) {
            const std::string_view module = text();
            if ((module != name && !module.starts_with(own)) || std::find(seen.begin(), seen.end(), module) != seen.end())
                refuse("its table of modules is malformed");
            seen.push_back(module);
            const std::uint32_t init = r.u32();
            if (init > funcrefs.size() || r.u8() != 1)
                refuse("its table of modules is malformed");
            if (init != 0) {
                const Fn& f = fns[funcrefs[init - 1]];
                if (f.nparams != 0 || f.generator())
                    refuse("its table of modules is malformed");
                no_captures(f);
            }
            const std::uint32_t names = count(13);
            for (std::uint32_t k = 0; k < names; k++) {
                const std::string_view what = text();
                const std::uint8_t kind = r.u8();
                const std::uint32_t at_ = r.u32(), type = r.u32();
                ok();
                const bool good = kind == 0   ? at_ < globals.size() && boxes(globals[at_].type)
                                  : kind == 1 ? at_ < funcrefs.size()
                                  : kind == 2 ? at_ < classrefs.size()
                                  : kind == 3 ? at_ < consts.size() && consts[at_].tag == 2
                                  : kind == 4 ? at_ < consts.size() && of(type_at(type)).tag <= T_STR && fits(constant(at_), type_at(type))
                                              : kind == 5;
                if (!good)
                    refuse("its table of modules has '" + std::string(what) + "' wrong");
                if (kind == 1)
                    no_captures(fns[funcrefs[at_]]);
            }
        }
        ok();
        if (std::find(seen.begin(), seen.end(), name) == seen.end() || r.p != r.end)
            refuse("its table of modules is malformed");
    }
    // how many values each function that is a closure is made with
    void count_captures()
    {
        for (const Fn& f : fns)
            for (std::uint32_t i = 0; i < f.ncode;) {
                const auto op = static_cast<Op>(f.word(i) & 0xff);
                if ((f.word(i) & 0xff) >= op_count)
                    break;
                if (op == FUNC && i + 1 < f.ncode) {
                    fn = &f;
                    pc = i;
                    Fn& g = fns[function_at(f.word(i + 1))];
                    const auto n = static_cast<std::int32_t>(opC(f.word(i)));
                    if ((g.captures >= 0 && g.captures != n) || g.nparams + static_cast<std::uint32_t>(n) > g.nregs)
                        bad("a closure made with another number of values");
                    g.captures = n;
                }
                i += 1 + words_after(op);
            }
        for (const Fn* f : plain)
            if (f->captures > 0)
                refuse(std::string(f->name) + ": a method that is a closure");
    }
};

bool Verifier::step(std::uint32_t ins, std::uint32_t here, std::uint32_t next)
{
    const Fn& f = *fn;
    const auto op = static_cast<Op>(ins & 0xff);
    const std::uint32_t a = opA(ins), b = opB(ins), c = opC(ins), bx = opBx(ins);
    const std::uint32_t w = next - here > 1 ? f.word(here + 1) : 0;
    const Val integer_{V_INT, 0, 0}, bool_{V_BOOL, 0, 0}, float_{V_FLOAT, 0, 0}, zero{V_ZERO, 0, 0};
    const auto text_ = ref(s_str);
    const auto ints = [&] { want(b, T_INT); want(c, T_INT); };
    const auto floats = [&] { want(b, T_FLOAT); want(c, T_FLOAT); };
    const auto strs = [&] { want(b, T_STR); want(c, T_STR); };
    const auto key = [&](std::uint32_t dict_, std::uint32_t reg) {
        want(dict_, T_DICT);
        const std::uint8_t k = of(of(at(dict_).t).a).tag;
        need(k == T_STR || k == T_INT || k == T_BOOL, "a dict whose keys are not ints or strs");
        want(reg, k == T_STR ? T_STR : T_INT);
        return of(at(dict_).t).b;
    };
    const auto jumps = [&](std::int32_t off) { goes(std::int64_t{next} + off); };
    switch (op) {
    case NOP: return true;
    case MOV: {
        Val v = at(b);
        if (v.k == V_LOOP)
            v = join(yielded(v), ended(v));
        if (v.k == V_BOOL && (v.x >> 1) == std::int64_t{a} + 1)
            v.x = 0;
        write(a, v);
        return true;
    }
    case LOADK: write(a, constant(bx)); return true;
    case LOADI: write(a, integer(opsBx(ins))); return true;
    case LOADNIL: write(a, zero); return true;
    case LOADB: write(a, bool_); return true;
    case GETG: write(a, value_of(global_type(bx), true)); return true;
    case SETG: want_type(a, global_type(bx), true); return true;
    case ADDI: case SUBI: case MULI: case FDIVI: case MODI: case POWI: case SHL: case SHR: ints(); write(a, integer_); return true;
    case BAND: case BOR: case BXOR: {   // (of two bools: a bool)
        ints();
        const bool bools = at(b).k == V_BOOL && at(c).k == V_BOOL;
        write(a, bools ? bool_ : integer_);
        return true;
    }
    case NEGI: case ABSI: case INVI: {
        want(b, T_INT);
        const Val& v = at(b);
        write(a, op == NEGI && v.k == V_INT && v.x != 0 ? integer(-known(v)) : integer_);
        return true;
    }
    case ADDF: case SUBF: case MULF: case DIVF: case FDIVF: case MODF: case POWF: floats(); write(a, float_); return true;
    case NEGF: case ABSF: want(b, T_FLOAT); write(a, float_); return true;
    case I2F: want(b, T_INT); write(a, float_); return true;
    case DIVI: ints(); write(a, float_); return true;
    case EQI: case NEI: case LTI: case LEI: case GTI: case GEI: ints(); write(a, bool_); return true;
    case EQF: case NEF: case LTF: case LEF: case GTF: case GEF: floats(); write(a, bool_); return true;
    case EQS: case NES: case LTS: case LES: case GTS: case GES: strs(); write(a, bool_); return true;
    case CMPIF:
        need((w & 7) < 6, "a comparison of an unknown kind");   // (the JIT's code for it is of a table)
        want((w & 8) != 0 ? c : b, T_INT);
        want((w & 8) != 0 ? b : c, T_FLOAT);
        write(a, bool_);
        return true;
    case EQT: {
        const std::uint32_t t = type_of_word(w & 0x3fffffffu);
        want_equal(b, t);
        want_equal(c, t);
        write(a, bool_);
        return true;
    }
    case ORD: {
        const std::uint32_t t = type_of_word(w & 0x1fffffffu);
        need(ordered(t), "values that have no order");
        want_type(b, t);
        want_type(c, t);
        write(a, (w >> 29) == 0 ? integer_ : bool_);
        return true;
    }
    case IS: {
        const Val x = at(b), y = at(c);
        for (const Val& v : {x, y})   // (a word that is taken for a reference where it looks like one)
            need(is_any(v) || v.k == V_REF || v.k == V_NREF || v.k == V_TYPE || v.k == V_BOOL, "an identity of what is no object");
        Val out = bool_;
        if (y.k == V_ZERO && x.k == V_NREF && a != b)
            out.x = (std::int64_t{b} + 1) << 1;
        else if (x.k == V_ZERO && y.k == V_NREF && a != c)
            out.x = (std::int64_t{c} + 1) << 1;
        write(a, out);
        return true;
    }
    case NOT: {
        const Val v = at(b);
        need(v.k != V_JUNK, "a register that holds nothing");
        write(a, v.k == V_BOOL && v.x != 0 && (v.x >> 1) != std::int64_t{a} + 1 ? Val{V_BOOL, 0, v.x ^ 1} : bool_);
        return true;
    }
    case JMP: case LOOP:
        jumps(opsBx(ins));
        return false;
    case JT: case JF:
        (void)at(a);
        jumps(opsBx(ins));
        learn(jumped, a, op == JT);
        learn(now, a, op == JF);
        return true;
    case JFEQI: case JFNEI: case JFLTI: case JFLEI: case JFGTI: case JFGEI:
        want(a, T_INT);
        want(b, T_INT);
        jumps(static_cast<std::int32_t>(w));
        return true;
    case JFEQF: case JFNEF: case JFLTF: case JFLEF: case JFGTF: case JFGEF:
        want(a, T_FLOAT);
        want(b, T_FLOAT);
        jumps(static_cast<std::int32_t>(w));
        return true;
    case FORLT: case FORGT:
        want(a, T_INT);
        ints();
        write(a, integer_);
        jumps(static_cast<std::int32_t>(w));
        return true;
    case CALL: {
        const Fn& g = fns[function_at(w)];
        need(b == g.nparams, "a call with another number of arguments");
        need(g.captures <= 0, "a closure called without its values");
        arguments(g, a);
        window(a);
        write(a, result(g));
        return true;
    }
    case CALLV: {
        const Cls& k = class_at(a);
        need(w < k.vtable.size() && !k.loose[w], "a method out of range, or of one form here and another below");
        const Fn& g = fns[k.vtable[w]];
        need(b == g.nparams && b > 0, "a call with another number of arguments");
        need(a + b <= f.nregs, "arguments out of range");
        for (std::uint32_t i = 1; i < b; i++)
            if (g.ptypes[i] != nothing)
                want_type(a + i, g.ptypes[i]);
        window(a);
        write(a, result(g));
        return true;
    }
    case CALLF: {
        const Val v = at(a);
        need(v.k == V_FN, "a call of a value that is not known to be one function");
        const Fn& g = fns[static_cast<std::size_t>(v.x)];
        need(b == g.nparams, "a call with another number of arguments");
        arguments(g, a + 1);
        window(a);
        write(a, result(g));
        return true;
    }
    case CALLN: {
        need(w < natives.size(), "a native out of range");
        const Val out = native(natives[w], a, b);
        write(a, out);
        return true;
    }
    case RET: case RET0: {
        const Val v = op == RET0 ? zero : at(a);
        const std::uint32_t t = f.generator() ? f.gtype : f.rtype;
        if (!f.generator() && t != nothing && of(t).tag == T_GEN && f.ytype != nothing) {   // (one that another function made)
            need(v == result(f), "a result that yields other values");
            return false;
        }
        if (op == RET0 ? t != nothing && of(t).tag != T_OPT && !fits(zero, t) : t == nothing ? !is_any(v) : !fits(v, t))
            bad("a result of another type");
        return false;
    }
    case NEW: {
        const std::uint32_t k = class_ref(bx);
        need(classes[k].desc == nullptr && !classes[k].tuple, "a new object of a class that is not the module's");
        write(a, ref(class_type(k)));
        return true;
    }
    case GETF: write(a, value_of(field(b, c), !(at(b).k == V_REF && of(at(b).t).tag == T_TUPLE))); return true;
    case GETFC:
        (void)class_at(b);
        write(a, value_of(field(b, c), true));
        return true;
    case SETF: want_type(c, field(a, b), of(at(a).t).tag == T_CLASS); return true;
    case SETFS:
        (void)class_at(a);
        want_type(c, field(a, b), true);
        return true;
    case NEWLIST: {
        const std::uint32_t t = noted(next, T_LIST), e = of(t).a;
        need(w == list_kind(t), "a list of another kind than its type's");
        need(b + c <= f.nregs, "items out of range");
        for (std::uint32_t i = 0; i < c; i++)
            want_type(b + i, e);
        write(a, ref(t));
        return true;
    }
    case LGET: case LGETI: case LGETF: case LGETB: case LGETR: {
        const std::uint32_t e = elements(b, op == LGET ? K_W : op == LGETI ? K_I : op == LGETF ? K_F : op == LGETB ? K_B : K_R);
        want(c, T_INT);
        write(a, value_of(e));
        return true;
    }
    case FIX:
        want(b, T_INT);
        want(c, T_INT);
        need((w & 15) < 7 && (w >> 4 <= 2 || (w >> 4 >= 5 && w >> 4 <= 7) || w >> 4 == 11), "an operation of an unknown width");
        write(a, integer_);
        return true;
    case LGETV:
        want(c, T_INT);
        if ((w & any_list) != 0) {
            want_any(b);
            write(a, value_of(number_item(w, true)));
            return true;
        }
        write(a, value_of(narrow_elements(b, w)));
        return true;
    case LSETV:
        want(b, T_INT);
        if ((w & any_list) != 0) {
            want_any(a);
            want_type(c, number_item(w));
            return true;
        }
        want_type(c, narrow_elements(a, w));
        return true;
    case LAPPENDV: want_type(b, narrow_elements(a, w)); return true;
    case LSET: case LSETI: case LSETF: case LSETB: case LSETR: {
        const std::uint32_t e = elements(a, op == LSET ? K_W : op == LSETI ? K_I : op == LSETF ? K_F : op == LSETB ? K_B : K_R);
        want(b, T_INT);
        want_type(c, e);
        return true;
    }
    case LAPPEND: case LAPPENDI: case LAPPENDF: case LAPPENDB: case LAPPENDR: {
        const std::uint32_t e = elements(a, op == LAPPEND ? K_W : op == LAPPENDI ? K_I : op == LAPPENDF ? K_F : op == LAPPENDB ? K_B : K_R);
        want_type(b, e);
        return true;
    }
    case LLEN:
        need(at(b).k == V_REF && (of(at(b).t).tag == T_LIST || of(at(b).t).tag == T_TUPOF), "the length of what is no list");
        write(a, integer_);
        return true;
    case LIN: case LFIND: {
        const std::uint32_t t = type_of_word(op == LIN ? w : w & 0x3fffffffu);
        need(op == LIN || (w >> 30) < 3, "a search of an unknown kind");
        need(at(c).k == V_REF && (of(at(c).t).tag == T_LIST || of(at(c).t).tag == T_TUPOF) && of(at(c).t).a == t, "a search in a list of another type");
        want_equal(b, t);
        write(a, op == LIN ? bool_ : (w >> 30) == 2 ? zero : integer_);
        return true;
    }
    case LSLICE:
        need(at(b).k == V_REF && (of(at(b).t).tag == T_LIST || of(at(b).t).tag == T_TUPOF), "a slice of what is no list");
        want(c, T_INT);
        want(c + 1, T_INT);
        write(a, ref(at(b).t));
        return true;
    case NEWDICT: {
        const std::uint32_t t = noted(next, T_DICT);
        const std::uint8_t k = of(of(t).a).tag;
        need((b & 1) != 0 ? k == T_STR : k == T_INT || k == T_BOOL, "a dict of another kind than its type's");
        need(b >> 1 <= 2 && (c == 0 || c == kind_of(of(t).b) + 1), "a dict of another kind than its type's");
        write(a, ref(t));
        return true;
    }
    case DGET: write(a, value_of(key(b, c))); return true;
    case DSET: {
        const std::uint32_t v = key(a, b);
        want_type(c, v);
        return true;
    }
    case DIN: (void)key(c, b); write(a, bool_); return true;
    case DDEL: (void)key(a, b); return true;
    case DLEN: want(b, T_DICT); write(a, integer_); return true;
    case DKEYS: case DVALUES: {
        want(b, T_DICT);
        const std::uint32_t e = op == DKEYS ? of(at(b).t).a : of(at(b).t).b;
        const std::uint8_t k = of(of(at(b).t).a).tag;
        need(c == kind_of(e) && (k == T_STR || k == T_INT), "a dict's keys or values of another kind");
        write(a, ref(shape(Shape{T_LIST, e, 0, {}, 0})));
        return true;
    }
    case DITEMS: {
        want(b, T_DICT);
        const std::uint32_t d = at(b).t, t = type_of_word(w);
        const std::uint8_t k = of(of(d).a).tag;
        need((k == T_STR || k == T_INT) && of(t).tag == T_TUPLE && of(t).items == std::vector<std::uint32_t>{of(d).a, of(d).b}, "a dict's items of another type");
        write(a, ref(shape(Shape{T_LIST, t, 0, {}, 0})));
        return true;
    }
    case NEWTUP: {
        const std::uint32_t t = type_of_word(w);
        need(of(t).tag == T_TUPLE && of(t).items.size() == c && b + c <= f.nregs, "a tuple of another length than its type's");
        for (std::uint32_t i = 0; i < c; i++)
            want_type(b + i, of(t).items[i]);
        write(a, ref(t));
        return true;
    }
    case TGET:
        want(b, T_TUPLE);
        need(c < of(at(b).t).items.size(), "an item out of range");
        write(a, value_of(of(at(b).t).items[c]));
        return true;
    case STRLEN: want(b, T_STR); write(a, integer_); return true;
    case SGET: want(b, T_STR); want(c, T_INT); write(a, text_); return true;
    case CONCAT: strs(); write(a, text_); return true;
    case STRMUL: want(b, T_STR); want(c, T_INT); write(a, text_); return true;
    case SLICE: want(b, T_STR); want(c, T_INT); want(c + 1, T_INT); write(a, text_); return true;
    case SIN: strs(); write(a, bool_); return true;
    case JOIN:
        for (std::uint32_t i = 0; i < c; i++)
            want(b + i, T_STR);
        write(a, text_);
        return true;
    case TOSTR: case REPR: case TRUTH: {
        const std::uint32_t t = type_of_word(w);
        need((compared(t) && of(t).tag != T_TYPE) || of(t).tag == 18, "a value that a loaded module may not show so");
        want_type(b, t);
        write(a, op == TRUTH ? bool_ : text_);
        return true;
    }
    case FIXED: want(b, T_FLOAT); write(a, text_); return true;
    case PRINT:
        need(c < 4, "a print of an unknown kind");
        for (std::uint32_t i = 0; i < b + ((c & 2) != 0 ? 2 : 0); i++)
            want(a + i, T_STR);
        return true;
    case RAISE: case RERAISE: letter(a, 'e'); return false;
    case NEWEXC: {
        const std::uint32_t k = class_ref(w);
        need(classes[k].exception && (classes[k].desc == nullptr || classes[k].makes), "a new exception of a class that is none");
        if (c != 0)
            want(b, T_STR);
        write(a, ref(class_type(k)));
        return true;
    }
    case EXCSTR: letter(b, 'e'); write(a, text_); return true;
    case F2I: want(b, T_FLOAT); write(a, integer_); return true;
    case PARSEI: want(b, T_STR); write(a, integer_); return true;
    case PARSEF: want(b, T_STR); write(a, float_); return true;
    case ISINST:
        (void)class_ref(w);
        need(at(b).k == V_REF || at(b).k == V_NREF || at(b).k == V_ZERO, "an instance test of what is no object");
        write(a, bool_);
        return true;
    case CHECK:
        (void)at(a);
        if (c != 0)
            want(b, T_STR);
        return true;
    case NOTNONE: {
        const Val v = at(a);
        need(b <= 4 && (b != 0 || const_text(w).find('|') != std::string_view::npos), "a test for None of an unknown kind");
        (void)const_text(w);
        need(is_any(v) || v.k == V_REF || v.k == V_NREF, "a test for None of what is no object");
        if (v.k == V_ZERO)
            return false;   // (always an error)
        if (v.k == V_NREF)
            write(a, ref(v.t));
        return true;
    }
    case GEN:
        need(here == 0 && f.rtype != nothing && (of(f.rtype).tag == T_GEN || f.rtype == s_any), "a generator that begins elsewhere");
        return true;
    case YIELD:
        need(f.generator(), "a yield outside a generator");
        want_type(a, f.ytype);
        if (c != 0)
            write(b, any());
        return true;
    case RESUME: {
        const Val g = at(b);
        const std::uint32_t mode = w & 0x7f;
        need(g.k == V_ITER || g.k == V_GEN || (g.k == V_REF && g.t == s_gen), "a resumption of what is no generator");
        need(mode <= M_FORTHROW, "a resumption of an unknown kind");
        need(a + 1 < f.nregs || (g.k != V_ITER && mode != M_FOR && mode != M_FORANY && mode != M_FORTHROW), "a resumption's result out of range");
        const bool throwing = mode == M_THROW || mode == M_FORTHROW, closing = mode == M_CLOSE || mode == M_DROP;
        if (throwing)
            letter(c, 'e');
        else if (!closing)
            want_any(c);
        const bool loops = mode == M_FOR || mode == M_FORANY || mode == M_FORTHROW, boxed = g.k == V_ITER || mode == M_FORANY;
        need(closing || g.k != V_REF || mode == M_FORANY, "a resumption of a generator whose values' type is not known");
        need(g.k != V_ITER || loops || closing, "an iterator resumed as a generator");
        if (closing) {
            write(a, zero);
            if (g.k == V_ITER)
                write(a + 1, bool_);
        } else if (loops) {
            // (what an iterator of dynamic code ends with is the generator's own: of no known type)
            write(a, Val{V_LOOP, boxed ? s_any + 1 : g.t, boxed ? 0 : g.x});
            need(f.regtypes[a + 1] == nothing || of(f.regtypes[a + 1]).tag == T_BOOL || of(f.regtypes[a + 1]).tag == T_INT, "a loop's flag over a variable");
            for (Val& v : now)
                if (v.k == V_BOOL && (v.x >> 1) == std::int64_t{a} + 2)
                    v.x = 0;
            now[a + 1] = bool_;
        } else {
            write(a, value_of(g.t - 1));
        }
        return true;
    }
    case FUNC: {
        const std::uint32_t k = function_at(w);
        const Fn& g = fns[k];
        if (!(c == 0 && b == 1)) {
            need(b + c <= f.nregs, "a closure's values out of range");
            for (std::uint32_t i = 0; i < c; i++)
                if (const std::uint32_t t = g.regtypes[g.nparams + i]; t != nothing)
                    want_type(b + i, t);
        }
        write(a, Val{V_FN, 0, k});
        return true;
    }
    case BIND: {
        const Fn& g = fns[function_at(w)];
        need(g.nparams > 0 && g.captures <= 0 && at(b).k == V_REF, "a method that cannot be bound");
        if (g.ptypes[0] != nothing)
            want_type(b, g.ptypes[0]);
        write(a, ref(s_fn));
        return true;
    }
    case BINDV:
        need(w < class_at(b).vtable.size(), "a method out of range");
        write(a, ref(s_fn));
        return true;
    case BOX: {
        const std::uint32_t t = type_of_word(w);
        need(c == 0 || c == 2 || (c == 1 && any_as_it_is(t)) || (c == 1 && (of(t).tag == T_INT || of(t).tag == T_FLOAT || of(t).tag == T_BOOL)), "a box of an unknown kind");
        need(boxes(t), "a value that is no Any");
        want_type(b, t);
        const std::uint8_t k = of(t).tag;
        write(a, k == T_INT || k == T_FLOAT || k == T_BOOL ? any(t) : any());
        return true;
    }
    case ANYIS:
        want_any(b);
        if ((c & 1) != 0)
            (void)class_ref(w);
        else
            need(of(type_of_word(w)).tag == T_KIND || converts(type_of_word(w)) || of(type_of_word(w)).tag == T_LIST || of(type_of_word(w)).tag == T_DICT, "a test of an unknown kind");
        write(a, bool_);
        return true;
    case UNBOX: {
        want_any(b);
        if (const std::uint32_t where = f.word(here + 2); where != 0)
            (void)const_text(where - 1);
        if ((c & 1) != 0) {
            write(a, ref(class_type(class_ref(w))));
            return true;
        }
        const std::uint32_t t = type_of_word(w);
        const std::uint8_t k = of(t).tag;
        need(converts(t) && k != T_NONE && k != T_OPT && k != T_GEN && k != T_CLASS && (k != T_LIST || of(t).a == s_any), "an Any read as a type that proves too little");
        write(a, value_of(t));
        return true;
    }
    case DYNTO: {
        want_any(b);
        const std::uint32_t t = type_of_word(w);
        need((converts(t) || plain_union(t)) && c <= given_ways,   // (the last: a loop's)
             "an Any read as a type that proves too little");
        // (a loaded module's conversion takes no generator but one whose values are Anys: dynamic.inc, dyn_to)
        write(a, of(t).tag == T_GEN ? Val{V_GEN, s_any + 1, std::int64_t{s_any} + 1} : value_of(t));
        return true;
    }
    case DYN: write(a, dynamic(w, b, c, false)); return true;
    case DYN2: write(a, dynamic(w, b, c, true)); return true;
    default: bad("an instruction that a loaded module may not have");
    }
}

}  // namespace

std::string verify_image(const std::uint8_t* bytes, std::size_t size, const std::string& name, const Known& known)
{
    try {
        Verifier v(bytes, size, known);
        v.own = name + ".";
        v.apart = name + ":";
        v.run();
    } catch (const Refused& e) {
        return e.why;
    } catch (const std::bad_alloc&) {
        return "there is no memory to check it";
    }
    return {};
}

}  // namespace snakehead::vm

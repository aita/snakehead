// snakehead::bigint (docs/design/integers.md, task I1) against CPython: every line of
// int_big_cases.txt beside this file (int_big_cases.py writes it with CPython), then what the file
// cannot say: the words of bools, one form per value (a result in the small range is a small
// word), the collector keeping a Big that is reached and freeing one that is not, and division
// checked by q * b + r over divisors drawn to hit the rare correction step. Built and run by
// tests/runtime_test.py; exits 0 when every check holds.
#include "snakehead/snakehead.hpp"

#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <random>
#include <sstream>
#include <string>
#include <vector>

using namespace snakehead;
namespace bi = snakehead::bigint;

namespace {

int failures = 0;
int checked = 0;

void expect(bool ok, const std::string& what)
{
    ++checked;
    if (!ok) {
        if (++failures <= 40)
            std::fprintf(stderr, "FAIL: %s\n", what.c_str());
    }
}

// "-0x1f" (Python's hex()) as a word
bi::word hex_word(const std::string& s)
{
    const bool negative = s[0] == '-';
    const std::string digits = s.substr(negative ? 3 : 2);
    return bi::from_digits(digits, 16, negative);
}

// An exception as "!Class:message"
std::string text_of(BaseException* e)
{
    std::string text = "!";
    text += type_short_name(descriptor_of(e));
    text += ":";
    if (e->args_ != nullptr) {
        list<Any> args = list<Any>::of_object(static_cast<ListObject<Any>*>(e->args_));
        if (args.size().value() > 0)
            text += std::string(unbox_str(args.unchecked(0)).view());
    }
    return text;
}

// The pending exception, taken; "" when nothing is pending.
std::string taken() { return raised() ? text_of(take_raised()) : ""; }

// The operations whose errors are faults (to_double, truediv, to_decimal): f's text, or the fault's
template <class F>
std::string or_fault(F f)
{
    std::string out;
    try_([&] { f(out); }, except<BaseException>([&](BaseException* e) { out = text_of(e); }));
    return out;
}

std::string hex_of(bi::word w) { return bi::to_base(w, 16, true); }

// a word's result, or the exception it left pending
std::string result(bi::word w)
{
    const std::string e = taken();
    return e.empty() ? hex_of(w) : e;
}

template <class F>
std::string float_result(F f)
{
    return or_fault([&](std::string& out) {
        const double x = f();
        char buf[64];
        std::snprintf(buf, sizeof buf, "%a", x);
        out = buf;
    });
}

std::string float_of_repr(const std::string& r)
{
    if (r[0] == '!')
        return r;
    char buf[64];
    std::snprintf(buf, sizeof buf, "%a", std::strtod(r.c_str(), nullptr));
    return buf;
}

std::string text_of_int(std::int64_t v)
{
    return hex_of(bi::from_i64(v));
}

// what the line expects: its last field, or the rest of the line from " !" (a message has spaces)
std::string expected_of(const std::string& line, const std::string& last)
{
    const std::size_t bang = line.find(" !");
    return bang != std::string::npos ? line.substr(bang + 1) : last;
}

void run_line(const std::string& line)
{
    std::istringstream in(line);
    std::vector<std::string> f;
    for (std::string part; in >> part;)
        f.push_back(part);
    if (f.empty())
        return;
    const std::string& op = f[0];
    const std::string want = expected_of(line, f.back());
    std::string got;
    if (op == "add" || op == "sub" || op == "mul" || op == "fdiv" || op == "fmod" || op == "and" || op == "or"
        || op == "xor" || op == "cmp" || op == "tdiv") {
        const bi::word a = hex_word(f[1]), b = hex_word(f[2]);
        if (op == "add")
            got = result(bi::add(a, b));
        else if (op == "sub")
            got = result(bi::sub(a, b));
        else if (op == "mul")
            got = result(bi::mul(a, b));
        else if (op == "fdiv")
            got = result(bi::floordiv(a, b));
        else if (op == "fmod")
            got = result(bi::mod(a, b));
        else if (op == "and")
            got = result(bi::and_(a, b));
        else if (op == "or")
            got = result(bi::or_(a, b));
        else if (op == "xor")
            got = result(bi::xor_(a, b));
        else if (op == "cmp")
            got = text_of_int(bi::compare(a, b));
        else {
            got = float_result([&] { return bi::truediv(a, b); });
            expect(got == float_of_repr(want), line + " (got " + got + ")");
            return;
        }
        if (op == "fdiv" || op == "fmod") {
            // divmod gives both at once
            bi::word r = 0;
            const bi::word q = bi::divmod(a, b, &r);
            const std::string e = taken();
            const std::string both = e.empty() ? (op == "fdiv" ? hex_of(q) : hex_of(r)) : e;
            expect(both == want, "divmod: " + line.substr(0, 200) + " (got " + both + ")");
        }
    } else if (op == "shl" || op == "shr") {
        const bi::word a = hex_word(f[1]), k = hex_word(f[2]);
        got = result(op == "shl" ? bi::lshift(a, k) : bi::rshift(a, k));
    } else if (op == "pow") {
        got = result(bi::pow(hex_word(f[1]), hex_word(f[2])));
    } else if (op == "powm") {
        got = result(bi::pow_mod(hex_word(f[1]), hex_word(f[2]), hex_word(f[3])));
    } else if (op == "cmpf") {
        got = text_of_int(bi::compare_double(hex_word(f[1]), std::strtod(f[2].c_str(), nullptr)));
    } else if (op == "fromf") {
        got = result(bi::from_double(std::strtod(f[1].c_str(), nullptr)));
    } else if (op == "fromstr") {
        const int base = static_cast<int>(std::strtol(f[1].c_str() + 2, nullptr, 16));
        got = result(bi::from_digits(f[2].substr(1), base, f[2][0] == '-'));
    } else if (op == "str") {
        const bi::word a = hex_word(f[1]);
        got = or_fault([&](std::string& out) { out = bi::to_decimal(a); });
    } else {
        const bi::word a = hex_word(f[1]);
        if (op == "neg")
            got = result(bi::neg(a));
        else if (op == "abs")
            got = result(bi::abs(a));
        else if (op == "invert")
            got = result(bi::invert(a));
        else if (op == "hash")
            got = text_of_int(bi::hash(a));
        else if (op == "bitlen")
            got = text_of_int(bi::bit_length(a));
        else if (op == "float") {
            got = float_result([&] { return bi::to_double(a); });
            expect(got == float_of_repr(want), line + " (got " + got + ")");
            return;
        } else if (op == "hex")
            got = bi::to_base(a, 16, true);
        else if (op == "oct")
            got = bi::to_base(a, 8, true);
        else if (op == "bin")
            got = bi::to_base(a, 2, true);
        else if (op == "i64") {
            std::int64_t v = 0;
            got = bi::to_i64(a, v) ? text_of_int(v) : "none";
        } else if (op == "u64") {
            std::uint64_t v = 0;
            got = bi::to_u64(a, v) ? hex_of(bi::from_u64(v)) : "none";
        } else if (op == "low64")
            got = hex_of(bi::from_u64(bi::low_bits(a)));
        else if (op == "index") {
            const std::int64_t v = bi::as_index(a);
            const std::string e = taken();
            got = e.empty() ? text_of_int(v) : e;
        } else {
            expect(false, "unknown operation " + op);
            return;
        }
    }
    expect(got == want, line.substr(0, 200) + " (got " + got.substr(0, 200) + ")");
}

void cases()
{
    std::string path = __FILE__;
    path = path.substr(0, path.find_last_of("/\\") + 1) + "int_big_cases.txt";
    std::ifstream in(path);
    expect(static_cast<bool>(in), "cannot read " + path);
    for (std::string line; std::getline(in, line);)
        run_line(line);
}

void words()
{
    const bi::word t = bi::true_word, f = bi::false_word;
    expect(bi::and_(t, t) == t && bi::or_(f, f) == f && bi::xor_(t, t) == f, "& | ^ of two bools give a bool");
    expect(bi::add(t, t) == bi::from_small(2) && bi::mul(t, bi::from_small(5)) == bi::from_small(5), "a bool in arithmetic is 0 or 1");
    expect(bi::and_(t, bi::from_small(3)) == bi::from_small(1), "a bool with an int gives an int");
    expect(bi::neg(t) == bi::from_small(-1) && bi::abs(f) == bi::from_small(0) && bi::invert(t) == bi::from_small(-2), "unary operators read a bool");
    expect(bi::compare(t, bi::from_small(1)) == 0 && bi::hash(t) == 1, "True == 1, hash(True) == 1");
    expect(bi::as_index(t) == 1, "xs[True] is xs[1]");
    expect(bi::to_decimal(t) == "1", "the library's text of a bool is its int's (the caller prints True)");
    // one form per value
    const bi::word big = bi::from_i64(std::int64_t{1} << 62);
    expect(bi::is_big(big), "2**62 is a big integer");
    expect(bi::sub(big, bi::from_small(1)) == bi::from_small(bi::small_max), "2**62 - 1 is the small word");
    expect(bi::add(bi::neg(big), big) == bi::from_small(0), "a sum that cancels is the small zero");
    expect(bi::is_big(bi::neg(bi::from_small(bi::small_min))) && bi::compare(bi::neg(bi::from_small(bi::small_min)), big) == 0,
           "-(-2**62) leaves the small range");
    expect(bi::from_i64(bi::small_min) == bi::from_small(bi::small_min), "-2**62 is small");
    expect(bi::compare(bi::floordiv(bi::from_small(bi::small_min), bi::from_small(-1)), big) == 0,
           "-2**62 // -1 is 2**62");
    const bi::word p = bi::mul(big, big);
    expect(bi::floordiv(p, big) != big && bi::compare(bi::floordiv(p, big), big) == 0, "equal big integers are separate objects");
    expect(bi::is_small(bi::floordiv(p, p)) && bi::floordiv(p, p) == bi::from_small(1), "p // p is the small 1");
    // (the word needs its low two bits: 16-aligned under the precise collector, 8 under the mini one)
    expect((reinterpret_cast<std::uintptr_t>(bi::big_of(big)) & 3) == 0, "a Big leaves the low two bits clear: its word's tag is 01");
}

void division()
{
    std::mt19937_64 rng(20261217);
    const auto edgy = [&](int k) {
        std::vector<bi::digit> d(static_cast<std::size_t>(k));
        for (bi::digit& x : d) {
            switch (rng() % 6) {
            case 0: x = 0; break;
            case 1: x = 1; break;
            case 2: x = bi::digit_mask; break;
            case 3: x = bi::digit_base / 2; break;
            case 4: x = bi::digit_base / 2 - 1; break;
            default: x = static_cast<bi::digit>(rng()) & bi::digit_mask; break;
            }
        }
        bi::word w = bi::from_small(0);
        for (std::size_t i = d.size(); i-- > 0;)
            w = bi::add(bi::lshift(w, bi::from_small(bi::shift)), bi::from_small(d[i]));
        return rng() % 2 ? bi::neg(w) : w;
    };
    int bad = 0;
    for (int i = 0; i < 20000; ++i) {
        const bi::word a = edgy(1 + static_cast<int>(rng() % 12)), b = edgy(1 + static_cast<int>(rng() % 6));
        if (bi::sign(b) == 0)
            continue;
        bi::word r = 0;
        const bi::word q = bi::divmod(a, b, &r);
        const bool in_range = bi::sign(r) == 0 || (bi::sign(r) == bi::sign(b) && bi::compare(bi::abs(r), bi::abs(b)) < 0);
        if (bi::compare(bi::add(bi::mul(q, b), r), a) != 0 || !in_range)
            ++bad;
    }
    expect(bad == 0, "q * b + r == a with 0 <= r < |b| (the divisor's sign), " + std::to_string(bad) + " wrong");
    // around the 64 digits up to which operations compute on the stack: the quotient and the
    // remainder made alone are divmod's, a product divides back, sums and differences undo each
    // other, into a new cell and into the first operand's
    bad = 0;
    for (int i = 0; i < 4000; ++i) {
        const bi::word a = edgy(58 + static_cast<int>(rng() % 90)), b = edgy(1 + static_cast<int>(rng() % 80));
        if (bi::sign(b) == 0)
            continue;
        bi::word r = 0;
        const bi::word q = bi::divmod(a, b, &r);
        const bool in_range = bi::sign(r) == 0 || (bi::sign(r) == bi::sign(b) && bi::compare(bi::abs(r), bi::abs(b)) < 0);
        const bi::word p = bi::mul(a, b), s = bi::add(a, b), d = bi::sub(a, b);
        bad += !in_range || bi::compare(bi::add(bi::mul(q, b), r), a) != 0
            || bi::compare(bi::floordiv(a, b), q) != 0 || bi::compare(bi::mod(a, b), r) != 0
            || bi::compare(bi::floordiv(p, b), a) != 0 || bi::sign(bi::mod(p, b)) != 0
            || bi::compare(bi::sub(s, b), a) != 0 || bi::compare(bi::add(d, b), a) != 0
            || bi::compare(bi::sub(s, a), b) != 0   // (the top digits cancel)
            || bi::compare(bi::add_into(bi::copy(a), b), s) != 0 || bi::compare(bi::sub_into(bi::copy(a), b), d) != 0
            || bi::compare(bi::sub_into(bi::copy(s), a), b) != 0 || bi::compare(bi::mul_into(bi::copy(a), b), p) != 0
            || bi::sub(a, bi::copy(a)) != bi::from_small(0) || bi::sub_into(bi::copy(a), a) != bi::from_small(0);
    }
    expect(bad == 0, "operations around 64 digits agree with one another, " + std::to_string(bad) + " wrong");
    // multiplication past Karatsuba's cut-off against (a + b)**2 = a*a + 2*a*b + b*b
    const bi::word a = bi::sub(bi::pow(bi::from_small(3), bi::from_small(9000)), bi::from_small(1));
    const bi::word b = bi::add(bi::pow(bi::from_small(7), bi::from_small(5000)), bi::from_small(12345));
    const bi::word s = bi::add(a, b);
    const bi::word lhs = bi::mul(s, s);
    const bi::word rhs = bi::add(bi::add(bi::mul(a, a), bi::mul(bi::from_small(2), bi::mul(a, b))), bi::mul(b, b));
    expect(bi::compare(lhs, rhs) == 0, "Karatsuba, squaring and the lopsided product agree");
}

// Operands of hundreds and thousands of digits: Karatsuba's products (balanced, lopsided, of
// round numbers) and the recursive division, whose scratch is laid out by hand. A product is
// checked modulo 2**61 - 1, which the hash gives; a quotient and a remainder by q * b + r.
void large()
{
    std::mt19937_64 rng(20261223);
    // n digits of 30 bits, six characters each in base 32, in runs of the values that make
    // carries, zeros on top of halves and quotient digits estimated too large
    const auto patterned = [&](std::size_t n) {
        static const char* const runs[] = {"000000", "vvvvvv", "g00000", "fvvvvv", "000001"};
        std::string text;
        while (text.size() < 6 * n) {
            const std::uint64_t kind = rng() % 7;
            const std::size_t length = kind < 5 ? 1 + rng() % (rng() % 4 == 0 ? n : 8) : 1 + rng() % 12;
            for (std::size_t i = 0; i < length && text.size() < 6 * n; ++i) {
                if (kind < 5)
                    text += runs[kind];
                else
                    for (int k = 0; k < 6; ++k)
                        text += "0123456789abcdefghijklmnopqrstuv"[rng() % 32];
            }
        }
        text[0] = '1';   // the size asked for
        return bi::from_digits(text, 32, rng() % 2 != 0);
    };
    constexpr std::uint64_t prime = (std::uint64_t{1} << 61) - 1;
    const auto residue = [](bi::word w) {   // of |w|
        return static_cast<std::uint64_t>(bi::hash(bi::abs(w)));
    };
    const auto times = [](std::uint64_t x, std::uint64_t y) {
        std::uint64_t z = 0;
        for (; y != 0; y >>= 1) {
            if (y & 1)
                z = (z + x) % prime;
            x = (x + x) % prime;
        }
        return z;
    };
    static const std::size_t sizes[] = {63, 64, 69, 70, 71, 72, 139, 140, 141, 142, 143, 150, 283, 300, 301, 302, 451, 452,
                                        536, 537, 600, 700, 1100, 1500};
    constexpr std::size_t count = sizeof sizes / sizeof sizes[0];
    int bad = 0;
    for (int i = 0; i < 700; ++i) {
        const bi::word a = patterned(sizes[rng() % count] + rng() % 3), b = patterned(sizes[rng() % count] + rng() % 3);
        const bi::word p = bi::mul(a, b), sq = bi::mul(a, a);
        bad += residue(p) != times(residue(a), residue(b)) || bi::sign(p) != bi::sign(a) * bi::sign(b)
            || residue(sq) != times(residue(a), residue(a)) || bi::compare(bi::mul_into(bi::copy(a), b), p) != 0;
        // a quotient of many digits: a product and a part of b more, and any dividend
        const bi::word n = bi::add(p, bi::floordiv(b, bi::from_small(static_cast<std::int64_t>(2 + rng() % 5))));
        for (const bi::word x : {n, a, p, sq}) {
            bi::word r = 0;
            const bi::word q = bi::divmod(x, b, &r);
            const bool in_range = bi::sign(r) == 0 || (bi::sign(r) == bi::sign(b) && bi::compare(bi::abs(r), bi::abs(b)) < 0);
            bad += !in_range || bi::compare(bi::add(bi::mul(q, b), r), x) != 0 || bi::compare(bi::floordiv(x, b), q) != 0
                || bi::compare(bi::mod(x, b), r) != 0;
        }
        // a ^ b = (a | b) - (a & b), a + b = (a | b) + (a & b): two's complements of these sizes
        const bi::word both = bi::and_(a, b), either = bi::or_(a, b);
        bad += bi::compare(bi::add(both, either), bi::add(a, b)) != 0 || bi::compare(bi::sub(either, both), bi::xor_(a, b)) != 0;
        const bi::word k = bi::from_small(static_cast<std::int64_t>(rng() % 5000));
        bad += bi::compare(bi::rshift(bi::lshift(a, k), k), a) != 0
            || bi::compare(bi::rshift(a, k), bi::floordiv(a, bi::lshift(bi::from_small(1), k))) != 0;
        if (i % 20 == 0) {   // gcd(a * g, b * g) is a multiple of g, and divides both
            const bi::word g = bi::gcd(p, sq);
            bad += bi::sign(bi::mod(g, a)) != 0 || bi::sign(bi::mod(p, g)) != 0 || bi::sign(bi::mod(sq, g)) != 0;
        }
    }
    expect(bad == 0, "products, divisions and bit operations of large operands, " + std::to_string(bad) + " wrong");
}

// The words a test keeps, traced as the design's trace of an int is: a big one's Big is marked
// (word & 3 == 1: the address is word - 1), a small one or a bool is no reference.
void trace_words(Tracer& t, void* data) noexcept
{
    for (const bi::word w : *static_cast<std::vector<bi::word>*>(data))
        if (bi::is_big(w))
            t.mark(bi::big_of(w));
}

// At an idle point (outside an entry): a Big reached from a root survives full collections with
// its digits, and the ones nothing reaches are freed.
void collected()
{
    std::vector<bi::word> kept;
    expect(snakehead::gc::add_root_tracer(trace_words, &kept) == snakehead::gc::Status::ok, "the root tracer is added");
    std::string before;
    std::uint64_t live_kept = 0;
    Outcome o = enter([&] {
        kept.push_back(bi::pow(bi::from_small(10), bi::from_small(100)));
        kept.push_back(bi::neg(bi::pow(bi::from_small(3), bi::from_small(1000))));
        kept.push_back(bi::from_small(5));
        before = bi::to_decimal(kept[0]) + bi::to_decimal(kept[1]);
    });
    expect(static_cast<bool>(o), "the kept values were made");
    expect(snakehead::gc::collect() == snakehead::gc::Status::ok, "a collection");
    live_kept = snakehead::gc::stats().live_bytes;
    o = enter([&] {
        for (int i = 0; i < 2000; ++i)
            (void)bi::mul(bi::pow(bi::from_small(3), bi::from_small(300)), bi::from_small(i + 1));
    });
    expect(static_cast<bool>(o), "the garbage was made");
    expect(snakehead::gc::collect() == snakehead::gc::Status::ok, "a second collection");
    expect(snakehead::gc::stats().live_bytes <= live_kept, "the Bigs nothing reaches are freed");
    o = enter([&] { expect(bi::to_decimal(kept[0]) + bi::to_decimal(kept[1]) == before, "a rooted Big keeps its digits"); });
    expect(static_cast<bool>(o), "the kept values were read");
    snakehead::gc::remove_root_tracer(trace_words, &kept);
}

// A small value made in a cell of large operands' size does not keep that cell: 500 values of 7
// digits from operands of 3,000 (12 KB each) hold less than 100 KB, whether the operation made its
// own cell or built in an operand's.
void exact_cells()
{
    std::vector<bi::word> kept;
    expect(snakehead::gc::add_root_tracer(trace_words, &kept) == snakehead::gc::Status::ok, "the root tracer is added");
    expect(snakehead::gc::collect() == snakehead::gc::Status::ok, "a collection before the small values");
    const std::uint64_t before = snakehead::gc::stats().live_bytes;
    Outcome o = enter([&] {
        const bi::word low = bi::pow(bi::from_small(2), bi::from_small(200));
        const bi::word big = bi::pow(bi::from_small(2), bi::from_small(90000)), sum = bi::add(big, low);
        // (negative has every bit from the 90,000th on and the 200th)
        const bi::word negative = bi::sub(low, big), half = bi::add(bi::pow(bi::from_small(2), bi::from_small(89999)), low);
        const std::string zeros = std::string(22500, '0') + "1" + std::string(50, '0');
        bool equal = true;
        for (int i = 0; i < 100; ++i) {
            kept.push_back(bi::sub(sum, big));
            kept.push_back(bi::sub_into(bi::copy(sum), big));
            kept.push_back(bi::xor_(sum, big));
            kept.push_back(bi::and_(negative, half));
            kept.push_back(bi::from_digits(zeros, 16, false));
        }
        for (const bi::word w : kept)
            equal = equal && bi::compare(w, low) == 0;
        expect(equal, "the small values are right");
    });
    expect(static_cast<bool>(o), "the small values were made");
    expect(snakehead::gc::collect() == snakehead::gc::Status::ok, "a collection after them");
    expect(snakehead::gc::stats().live_bytes - before < 100000, "small values keep cells of their own size");
    snakehead::gc::remove_root_tracer(trace_words, &kept);
}

}  // namespace

int main()
{
    snakehead::gc::set_test_mode(true);
    Outcome o = enter([] {
        cases();
        words();
        division();
        large();
    });
    expect(static_cast<bool>(o) && o.raised == nullptr, "the checks ran in one entry and left nothing pending");
    collected();
    exact_cells();
    std::printf("bigint: %d of %d checks failed\n", failures, checked);
    return failures == 0 ? 0 : 1;
}

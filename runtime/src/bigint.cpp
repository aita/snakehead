// SPDX-License-Identifier: MIT
// Snakehead runtime, bigint: the C++ side of Python's int of any size (bigint.hpp). The
// arithmetic is the core's (snakehead/core/bigint.hpp, runtime/src/core_bigint.cpp); here are the
// cells it asks the collector for, the exceptions its statuses become, and the texts it writes as
// std::strings.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/snakehead.hpp"
#include "snakehead/core/bigint.hpp"
#endif

namespace snakehead::bigint {

const GcType Big::gc_type = heap_type<Big>();
const Descriptor Big::descriptor = detail::runtime_descriptor<Big>("int", Kind::Int);

namespace {

// The core's view of a Big is the Big
static_assert(shift == snk_digit_bits && std::is_same_v<digit, snk_digit> && std::is_same_v<word, snk_word>);
static_assert(sizeof(Big) == snk_big_header && offsetof(Constant<1>, digits) == snk_big_header);
static_assert(offsetof(Constant<1>, capacity) == offsetof(snk_big, capacity) && offsetof(Constant<1>, size) == offsetof(snk_big, size));

Big* big(snk_big* b) { return reinterpret_cast<Big*>(b); }
const Big* big(const snk_big* b) { return reinterpret_cast<const Big*>(b); }

// The exception of a status, with CPython's text, left pending. (The headers' macros, SNAKEHEAD_COLD
// among them, do not reach a unit of the module.)
#if defined(__GNUC__) || defined(__clang__)
[[gnu::cold]] [[gnu::noinline]]
#endif
void raise_status(snk_status status)
{
    switch (status) {
    case SNK_ERR_ZERO_DIVISION: raise_zero_division(); break;
    case SNK_ERR_NEGATIVE_SHIFT: raise_kind(FaultKind::ValueError, "negative shift count"); break;
    case SNK_ERR_SHIFT_TOO_LARGE: raise_kind(FaultKind::OverflowError, "too many digits in integer"); break;
    case SNK_ERR_ZERO_MODULUS: raise_kind(FaultKind::ValueError, "pow() 3rd argument cannot be 0"); break;
    case SNK_ERR_NOT_INVERTIBLE: raise_kind(FaultKind::ValueError, "base is not invertible for the given modulus"); break;
    case SNK_ERR_INFINITY: raise_kind(FaultKind::OverflowError, "cannot convert float infinity to integer"); break;
    case SNK_ERR_NAN: raise_kind(FaultKind::ValueError, "cannot convert float NaN to integer"); break;
    default: fatal(Fatal::host_contract, "an integer operation failed with an unknown status");
    }
}

// A result with its status, the exception raised for an error (the result is then 0)
template <class R>
inline auto checked(const R& r)
{
    if (r.status != SNK_OK) [[unlikely]]
        raise_status(r.status);
    return r.value;
}

std::string exceeds_to_str()
{
    return "Exceeds the limit (" + std::to_string(snk_int_max_str_digits)
         + " digits) for integer string conversion; use sys.set_int_max_str_digits() to increase the limit";
}

}  // namespace

// -- making and reading words ------------------------------------------------------------

word from_digits(std::string_view text, int base, bool negative)
{
    const snk_int_result r = snk_int_from_digits(text.data(), text.size(), base, negative);
    if (r.status != SNK_OK) [[unlikely]] {
        const std::string message = "Exceeds the limit (" + std::to_string(snk_int_max_str_digits)
            + " digits) for integer string conversion: value has " + std::to_string(text.size())
            + " digits; use sys.set_int_max_str_digits() to increase the limit";
        raise_kind(FaultKind::ValueError, message.c_str());
    }
    return r.value;
}

word from_double(double x) { return checked(snk_int_from_double(x)); }

std::int64_t as_index(word w)
{
    std::int64_t v = 0;
    if (!to_i64(w, v))
        raise_kind(FaultKind::IndexError, "cannot fit 'int' into an index-sized integer");
    return v;
}

std::int64_t as_count(word w)
{
    std::int64_t v = 0;
    if (!to_i64(w, v))
        raise_kind(FaultKind::OverflowError, "cannot fit 'int' into an index-sized integer");
    return v;
}

// -- arithmetic --------------------------------------------------------------------------

word divmod(word a, word b, word* rem)
{
    const snk_int_division d = snk_int_divmod(a, b);
    if (d.status != SNK_OK) [[unlikely]]
        raise_status(d.status);
    *rem = d.rem;
    return d.quo;
}

word floordiv(word a, word b) { return checked(snk_int_floordiv(a, b)); }
word mod(word a, word b) { return checked(snk_int_mod(a, b)); }
word lshift(word a, word n) { return checked(snk_int_lshift(a, n)); }
word rshift(word a, word n) { return checked(snk_int_rshift(a, n)); }
word pow_mod(word a, word n, word m) { return checked(snk_int_pow_mod(a, n, m)); }

int compare_i64(word a, std::int64_t b) { return compare(a, from_i64(b)); }
int compare_u64(word a, std::uint64_t b) { return compare(a, from_u64(b)); }

// -- float -------------------------------------------------------------------------------

bool fits_double(word a, double& out)
{
    const snk_int_float r = snk_int_to_double(a);
    if (r.status != SNK_OK) [[unlikely]]
        return false;
    out = r.value;
    return true;
}

double to_double(word a)
{
    double r = 0.0;
    if (!fits_double(a, r))
        fault(FaultKind::OverflowError, "int too large to convert to float");
    return r;
}

double truediv(word a, word b)
{
    const snk_int_float r = snk_int_truediv(a, b);
    if (r.status == SNK_ERR_FLOAT_OVERFLOW) [[unlikely]]
        fault(FaultKind::OverflowError, "integer division result too large for a float");
    return checked(r);
}

// -- text --------------------------------------------------------------------------------

std::string to_decimal(word w)
{
    if (!is_big(w))
        return std::to_string(is_bool(w) ? (w == true_word) : small_value(w));
    snk_int_decimal d;
    if (snk_int_decimal_begin(&d, w) != SNK_OK) [[unlikely]]   // (it holds nothing then: a fault jumps over the destructors)
        fault_built(FaultKind::ValueError, exceeds_to_str);
    std::string out(d.length, '0');
    snk_int_decimal_finish(&d, out.data());
    return out;
}

std::string to_base(word w, int base, bool prefix)
{
    std::string out(snk_int_base_length(w, base, prefix), '0');
    snk_int_base_write(w, base, prefix, out.data());
    return out;
}

}  // namespace snakehead::bigint

// -- what the core asks of the runtime (snakehead/core/base.hpp, bigint.hpp) ----------------

extern "C" {

void snk_rt_out_of_memory() { snakehead::gc_failed(snakehead::gc::Status::out_of_memory); }

snk_big* snk_rt_big_new(std::size_t digits)
{
    using namespace snakehead;
    snakehead::gc::Heap& heap = snakehead::gc::current_heap();
    void* p = allocate(heap, sizeof(bigint::Big) + digits * sizeof(bigint::digit));
    Object* base = detail::typed_cell<bigint::Big>(p);
    detail::adopt(heap, p, base);
    bigint::Big* b = detail::construct_typed<bigint::Big>(heap, p);
    b->capacity = static_cast<std::uint32_t>(digits);
    b->size = 0;
    return reinterpret_cast<snk_big*>(b);
}

void snk_rt_big_release(snk_big* b) { snakehead::gc::release(snakehead::bigint::big(b)); }

bool snk_rt_big_owned(const snk_big* b) { return snakehead::gc::contains(snakehead::gc::current_heap(), snakehead::bigint::big(b)); }

}  // extern "C"

namespace snakehead::detail {

std::int64_t big_to_i64(bigint::word w)
{
    std::int64_t v = 0;
    if (bigint::to_i64(w, v))
        return v;
    fault(FaultKind::OverflowError, "Python int too large to convert to C ssize_t");
}

double big_to_float(bigint::word w)
{
    double r = 0.0;
    if (!bigint::fits_double(w, r)) [[unlikely]]
        fault(FaultKind::OverflowError, "int too large to convert to float");
    return r;
}

std::int64_t big_to_index(bigint::word w)
{
    std::int64_t v = 0;
    if (bigint::to_i64(w, v))
        return v;
    fault(FaultKind::IndexError, "cannot fit 'int' into an index-sized integer");
}

std::int64_t big_to_count(bigint::word w)
{
    std::int64_t v = 0;
    if (bigint::to_i64(w, v))
        return v;
    fault(FaultKind::OverflowError, "cannot fit 'int' into an index-sized integer");
}

bigint::word big_lshift(bigint::word a, bigint::word n)
{
    const bigint::word r = bigint::lshift(a, n);
    onward_if_raised();
    return r;
}

double big_truediv(bigint::word a, bigint::word b)
{
    const double r = bigint::truediv(a, b);
    onward_if_raised();
    return r;
}

void range_unsound(Int v, std::int64_t lo, std::int64_t hi, int line)
{
    std::string text = "a range the compiler proved does not hold (--assert-ranges): line " + std::to_string(line) + ", ";
    std::int64_t x = 0;
#if SNAKEHEAD_BIGINT
    const bool fits = v.is_small() ? (x = v.value(), true) : bigint::to_i64(v.word(), x);
#else
    const bool fits = (x = v.value(), true);
#endif
    text += fits ? std::to_string(x) : std::string("a value past 64 bits");
    text += " is not in [" + std::to_string(lo) + ", " + std::to_string(hi) + "]";
    fatal(Fatal::host_contract, text.c_str());   // the runtime's (the compiler's) invariant broke
}

#if SNAKEHEAD_BIGINT
// A big integer nothing holds any more, given back to the collector at once (int.hpp drop()).
void release_big(bigint::word w) noexcept { snakehead::gc::release(bigint::big_of(w)); }

bigint::word own_op(bigint::word a, bigint::word b, OwnOp op, unsigned owned) noexcept
{
    const bool into = (owned & 1) != 0 && bigint::is_big(a);   // the result in a's cell where it fits
    bigint::word r = 0;
    switch (op) {
    case OwnOp::Add: r = into ? bigint::add_into(a, b) : bigint::add(a, b); break;
    case OwnOp::Sub: r = into ? bigint::sub_into(a, b) : bigint::sub(a, b); break;
    case OwnOp::Mul: r = into ? bigint::mul_into(a, b) : bigint::mul(a, b); break;
    case OwnOp::Or: r = into ? bigint::or_into(a, b) : bigint::or_(a, b); break;
    case OwnOp::And: r = bigint::and_(a, b); break;
    case OwnOp::Xor: r = bigint::xor_(a, b); break;
    }
    if ((owned & 1) != 0)
        drop(Int::of_word(a), Int::of_word(r));
    if ((owned & 2) != 0)
        drop(Int::of_word(b), Int::of_word(r));
    return r;
}
#endif

}  // namespace snakehead::detail

// SPDX-License-Identifier: MIT
#include <chrono>
#include <cstdio>
#include <vector>
#define NI __attribute__((noinline))
namespace designs {
using namespace snakehead;
using L = list<Any>;
enum K : unsigned char { Empty, AllInt, AllFloat, AllStr, Mixed };
static K kind_of(const Any& a) {
    if (a.type() == &int_type) return (a.int_value().word() & 1) == 0 ? AllInt : Mixed;
    if (a.type() == &float_type) return AllFloat;
    if (a.type() == &StrObject::descriptor) return AllStr;
    return Mixed;
}
// B: the test at each item ------------------------------------------------
NI bool sum_i_item(const L& xs, std::int64_t& out) {
    std::int64_t t = 0; const Any* p = xs.object()->items.begin(); std::size_t n = xs.object()->items.size();
    for (std::size_t i = 0; i < n; i++) {
        std::int64_t v, r;
        if (!dyn::quick_small(p[i], v) || !quick_add(t, v, r)) return false;
        t = r; }
    out = t; return true; }
NI bool sum_f_item(const L& xs, double& out) {
    double t = 0; const Any* p = xs.object()->items.begin(); std::size_t n = xs.object()->items.size();
    for (std::size_t i = 0; i < n; i++) { double v; if (!dyn::quick_float(p[i], v)) return false; t += v; }
    out = t; return true; }
NI bool count_item(const L& xs, std::int64_t k, std::int64_t& out) {
    std::int64_t t = 0; const Any* p = xs.object()->items.begin(); std::size_t n = xs.object()->items.size();
    for (std::size_t i = 0; i < n; i++) { std::int64_t v; if (!dyn::quick_small(p[i], v)) return false; t += v < k; }
    out = t; return true; }
NI bool store_item(const L& xs) {
    Any* p = const_cast<Any*>(xs.object()->items.begin()); std::size_t n = xs.object()->items.size();
    for (std::size_t i = 0; i < n; i++) { std::int64_t v, r; if (!dyn::quick_small(p[i], v) || !quick_add(v, 1, r)) return false; p[i] = Any::of_int(Int(r)); }
    return true; }
// C: a summary says all are of the kind: no tag is read; D: 8 bytes an item -------
template <std::size_t Stride> NI bool sum_i_known(const char* p, std::size_t n, std::int64_t& out) {
    std::int64_t t = 0;
    for (std::size_t i = 0; i < n; i++) { std::int64_t w, r; std::memcpy(&w, p + i * Stride, 8); if (__builtin_add_overflow(t, w, &r)) return false; t = r; }
    out = t; return true; }
template <std::size_t Stride> NI double sum_f_known(const char* p, std::size_t n) { asm volatile("" : "+r"(p));
    double t = 0; for (std::size_t i = 0; i < n; i++) { double w; std::memcpy(&w, p + i * Stride, 8); t += w; } return t; }
template <std::size_t Stride> NI std::int64_t count_known(const char* p, std::size_t n, std::int64_t k) { asm volatile("" : "+r"(p));
    k *= 2; std::int64_t t = 0; for (std::size_t i = 0; i < n; i++) { std::int64_t w; std::memcpy(&w, p + i * Stride, 8); t += w < k; } return t; }
template <std::size_t Stride> NI bool store_known(char* p, std::size_t n) {
    for (std::size_t i = 0; i < n; i++) { std::int64_t w, r; std::memcpy(&w, p + i * Stride, 8); if (__builtin_add_overflow(w, 2, &r)) return false; std::memcpy(p + i * Stride, &r, 8); }
    return true; }
// the kinds that the list itself keeps, asked once
NI bool sum_i_kept(const L& xs, std::int64_t& out) {
    if (xs.object()->items.kinds_now() != Any::small_ints) return false;
    return sum_i_known<16>((const char*)xs.object()->items.begin() + 8, xs.object()->items.size(), out); }
// ... in a loop whose body calls what may write: the kinds, the length and the place are asked again after each call
NI __attribute__((weak)) void unknown_call(const L&) { asm volatile("" ::: "memory"); }
NI bool sum_i_kept_calls(const L& xs, std::int64_t& out) {
    std::int64_t t = 0;
    for (std::size_t i = 0; i < xs.object()->items.size(); i++) {
        if (xs.object()->items.kinds_now() != Any::small_ints) return false;
        std::int64_t w, r; std::memcpy(&w, (const char*)(xs.object()->items.begin() + i) + 8, 8);
        if (__builtin_add_overflow(t, w, &r)) return false; t = r; unknown_call(xs); }
    out = t; return true; }
NI bool sum_i_item_calls(const L& xs, std::int64_t& out) {
    std::int64_t t = 0;
    for (std::size_t i = 0; i < xs.object()->items.size(); i++) {
        std::int64_t v, r; if (!dyn::quick_small(xs.object()->items.begin()[i], v) || !quick_add(t, v, r)) return false; t = r; unknown_call(xs); }
    out = t; return true; }
// the test at each item, the int kept as its tagged word: one branch for the kind and the size
NI bool sum_i_word(const L& xs, std::int64_t& out) {
    std::int64_t t = 0; const Any* p = xs.object()->items.begin(); std::size_t n = xs.object()->items.size();
    for (std::size_t i = 0; i < n; i++) {
        std::int64_t w, r; std::memcpy(&w, (const char*)(p + i) + 8, 8);
        if (((reinterpret_cast<std::uintptr_t>(p[i].type()) ^ reinterpret_cast<std::uintptr_t>(&int_type)) | (w & 1)) != 0) [[unlikely]] return false;
        if (__builtin_add_overflow(t, w, &r)) [[unlikely]] return false; t = r; }
    out = t; return true; }
// the scan before a loop
NI K scan(const L& xs) {
    const Any* p = xs.object()->items.begin(); std::size_t n = xs.object()->items.size();
    if (n == 0) return Empty;
    const Descriptor* t = p[0].type(); std::uintptr_t other = 0; std::uint64_t bits = 0;
    for (std::size_t i = 0; i < n; i++) { std::uint64_t w; std::memcpy(&w, reinterpret_cast<const char*>(p + i) + 8, 8);
        other |= reinterpret_cast<std::uintptr_t>(p[i].type()) ^ reinterpret_cast<std::uintptr_t>(t); bits |= w; }
    return other ? Mixed : t == &float_type ? AllFloat : t == &int_type && !(bits & 1) ? AllInt : t == &StrObject::descriptor ? AllStr : Mixed; }
// writes ----------------------------------------------------------------------
NI void put_now(const L& xs, const Any* v, std::size_t n) { for (std::size_t i = 0; i < n; i++) (void)xs.store_element((std::int64_t)i, v[i]); }
struct Sum { K k = Empty; };
SNAKEHEAD_INLINE void note(Sum& s, const Any& v) {   // the summary kept at a write
    const Descriptor* t = v.type();
    const bool fits = s.k == AllInt ? t == &int_type && (v.int_value().word() & 1) == 0 : s.k == AllFloat ? t == &float_type : s.k == Mixed;
    if (!fits) [[unlikely]] s.k = s.k == Empty ? kind_of(v) : s.k == AllStr && kind_of(v) == AllStr ? AllStr : Mixed; }
NI void put_sum(const L& xs, Sum& s, const Any* v, std::size_t n) { for (std::size_t i = 0; i < n; i++) { note(s, v[i]); (void)xs.store_element((std::int64_t)i, v[i]); } }
NI void append_now(const L& xs, const Any* v, std::size_t n) { for (std::size_t i = 0; i < n; i++) xs.append(v[i]); }
NI void append_sum(const L& xs, Sum& s, const Any* v, std::size_t n) { for (std::size_t i = 0; i < n; i++) { note(s, v[i]); xs.append(v[i]); } }
// D: the form in which the items are kept: 8 bytes of one kind, or the Anys
struct Packed { K k = Empty; std::int64_t* w = nullptr; Any* a = nullptr; std::size_t n = 0, cap = 0;
    NI void grow() { cap = cap ? cap * 2 : 8; if (k == Mixed) a = (Any*)std::realloc((void*)a, cap * 16); else w = (std::int64_t*)std::realloc(w, cap * 8); }
    NI void widen() { a = (Any*)std::malloc((cap ? cap : 8) * 16); if (!cap) cap = 8; for (std::size_t i = 0; i < n; i++) a[i] = get(i); std::free(w); w = nullptr; k = Mixed; }
    SNAKEHEAD_INLINE Any get(std::size_t i) const {
        if (k == AllInt) return Any::of_int(Int::of_word(w[i]));
        if (k == AllFloat) { double d; std::memcpy(&d, w + i, 8); return Any::of_float(d); }
        return a[i]; }
    SNAKEHEAD_INLINE bool fits(const Any& v) const { return k == AllInt ? v.type() == &int_type && (v.int_value().word() & 1) == 0 : k == AllFloat && v.type() == &float_type; }
    SNAKEHEAD_INLINE void set(std::size_t i, const Any& v) {
        if (fits(v)) [[likely]] { std::memcpy(w + i, reinterpret_cast<const char*>(&v) + 8, 8); return; }
        if (k != Mixed) [[unlikely]] widen();
        a[i] = v; }
    SNAKEHEAD_INLINE void append(const Any& v) {
        if (n == 0) { K q = kind_of(v); if (q != k) { if (q == AllInt || q == AllFloat) { if (k == Mixed) { std::free(a); a = nullptr; cap = 0; } k = q; } else if (k != Mixed) widen(); } }
        if (n == cap) [[unlikely]] grow();
        if (fits(v)) [[likely]] { std::memcpy(w + n++, reinterpret_cast<const char*>(&v) + 8, 8); return; }
        if (k != Mixed) [[unlikely]] { widen(); }
        a[n++] = v; } };
NI void append_packed(Packed& x, const Any* v, std::size_t n) { for (std::size_t i = 0; i < n; i++) x.append(v[i]); }
NI void put_packed(Packed& x, const Any* v, std::size_t n) { for (std::size_t i = 0; i < n; i++) x.set(i, v[i]); }
// generic code that reads a list: an Any out of it, added
NI Any generic_now(const L& xs) { Any t = Any::of_int(0); const auto n = (std::int64_t)xs.object()->items.size(); for (std::int64_t i = 0; i < n; i++) t = dyn::iadd(t, xs.object()->items.begin()[i]); return t; }
NI Any generic_packed(const Packed& x) { Any t = Any::of_int(0); for (std::size_t i = 0; i < x.n; i++) t = dyn::iadd(t, x.get(i)); return t; }
NI const Any* gc_past(const L& xs) { const Any* p = xs.object()->items.begin(); return Any::past_numbers(p, p + xs.object()->items.size()); }

static volatile std::int64_t sink; static volatile double fsink;
template <class F> double ns(std::size_t n, F f) {
    double best = 1e18; const std::size_t rounds = std::max<std::size_t>(1, 3000000 / n);
    for (int k = 0; k < 15; k++) { const auto a = std::chrono::steady_clock::now(); for (std::size_t r = 0; r < rounds; r++) { asm volatile("" ::: "memory"); f(); }
        best = std::min(best, std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - a).count() / rounds / n); }
    return best; }
#define ROW(name, ...) std::printf("  %-34s %7.3f\n", name, ns(n, [&] { __VA_ARGS__; }))
void run() {
  for (std::size_t n : {std::size_t(8), std::size_t(1000), std::size_t(4000000)}) {
    L xi, xf, xm; std::vector<std::int64_t> pi(n); std::vector<double> pf(n);
    std::vector<Any> vi(n), vf(n), vm(n);
    for (std::size_t i = 0; i < n; i++) { std::int64_t v = (std::int64_t)((i * 7919) % 997); vi[i] = Any::of_int(Int(v)); vf[i] = Any::of_float(v * .5); vm[i] = i & 1 ? vf[i] : vi[i];
        xi.append(vi[i]); xf.append(vf[i]); xm.append(vm[i]); pi[i] = v * 2; pf[i] = v * .5; }
    Packed qi, qf, qm; append_packed(qi, vi.data(), n); append_packed(qf, vf.data(), n); append_packed(qm, vm.data(), n);
    const char* ci = (const char*)xi.object()->items.begin() + 8; const char* cf = (const char*)xf.object()->items.begin() + 8;
    std::printf("n = %zu (ns an item)\n", n);
    std::int64_t o; double d;
    ROW("scan before the loop", sink = scan(xi));
    ROW("sum int  item test", sink = sum_i_item(xi, o)); ROW("sum int  summary, 16B", sink = sum_i_known<16>(ci, n, o)); ROW("sum int  packed 8B", sink = sum_i_known<8>((char*)pi.data(), n, o));
    ROW("sum int  item test, word kept", sink = sum_i_word(xi, o)); ROW("sum int  kinds kept by the list", sink = sum_i_kept(xi, o));
    ROW("... item test, a call a round", sink = sum_i_item_calls(xi, o)); ROW("... kinds kept, a call a round", sink = sum_i_kept_calls(xi, o));
    ROW("sum float item test", sink = sum_f_item(xf, d)); ROW("sum float summary, 16B", fsink = sum_f_known<16>(cf, n)); ROW("sum float packed 8B", fsink = sum_f_known<8>((char*)pf.data(), n));
    ROW("count< item test", sink = count_item(xi, 50, o); sink = o); ROW("count< summary, 16B", sink = count_known<16>(ci, n, 50)); ROW("count< packed 8B", sink = count_known<8>((char*)pi.data(), n, 50));
    ROW("x+=1 item test", sink = store_item(xi)); ROW("x+=1 summary, 16B", sink = store_known<16>((char*)ci, n)); ROW("x+=1 packed 8B", sink = store_known<8>((char*)pi.data(), n));
    Sum si{AllInt}, sm{Mixed};
    ROW("set int now", put_now(xi, vi.data(), n)); ROW("set int + summary", put_sum(xi, si, vi.data(), n)); ROW("set int packed", put_packed(qi, vi.data(), n));
    ROW("set mixed now", put_now(xm, vm.data(), n)); ROW("set mixed + summary", put_sum(xm, sm, vm.data(), n)); ROW("set mixed packed", put_packed(qm, vm.data(), n));
    ROW("append int now", xi.clear(); append_now(xi, vi.data(), n)); ROW("append int + summary", xi.clear(); Sum s; append_sum(xi, s, vi.data(), n)); ROW("append int packed", qi.n = 0; append_packed(qi, vi.data(), n));
    ROW("append mixed now", xm.clear(); append_now(xm, vm.data(), n)); ROW("append mixed + summary", xm.clear(); Sum s; append_sum(xm, s, vm.data(), n)); ROW("append mixed packed", qm.n = 0; append_packed(qm, vm.data(), n));
    ROW("generic sum int now", sink = generic_now(xi).kind() == Kind::Int); ROW("generic sum int of packed", sink = generic_packed(qi).kind() == Kind::Int);
    ROW("generic sum mixed now", sink = generic_now(xm).kind() == Kind::Int); ROW("generic sum mixed of packed", sink = generic_packed(qm).kind() == Kind::Int);
    ROW("gc: past_numbers", sink = gc_past(xi) != nullptr);
  }
}
}  // namespace designs

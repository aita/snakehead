// SPDX-License-Identifier: MIT AND PSF-2.0
// snakehead::detail::listsort: CPython's list sort (Timsort with the powersort merge policy), so
// that list.sort(), sorted(), and both with key= and reverse=True, make the comparisons CPython
// makes, in the same order and with the same operands. Where `<` is not a total order (a float
// nan) the order that comes out is then CPython's too.
//
// Adapted from CPython 3.14.0's Objects/listobject.c (binarysort, count_run, gallop_left,
// gallop_right, merge_lo, merge_hi, merge_at, powerloop, found_new_run, merge_force_collapse,
// merge_compute_minrun and the run loop of list_sort_impl): Copyright (c) 2001 Python Software
// Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
// CPython's LICENSE (snakehead/runtime/LICENSE-CPYTHON). Changes: C++ templates over the key
// type, an optional value type and a "less than" callable, in place of PyObject* arrays and the
// pre-sort choice of a compare function (the caller's `less` is that choice); elements are
// moved, not copied as pointers; the merge area is a std::vector instead of a fixed array grown
// with PyMem; a comparison cannot fail, so there are no error paths; the list emptied during
// the sort, the keys computed and the reversals for reverse=True are list.hpp's (list::sort,
// list::sort_by).
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <iterator>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>
#endif

SNAKEHEAD_EXPORT namespace snakehead {
namespace detail {

// No values beside the keys (a sort without key=).
struct NoSortValues {};

template <class K, class V, class Less>
class ListSort {
    static constexpr bool has_values = !std::is_same_v<V, NoSortValues>;
    // CPython's MAX_MERGE_PENDING, MIN_GALLOP and MAX_MINRUN
    static constexpr int max_merge_pending = static_cast<int>(sizeof(std::size_t) * 8);
    static constexpr std::ptrdiff_t min_gallop_init = 7;
    static constexpr std::ptrdiff_t max_minrun = 64;

    // CPython's sortslice: keys, and the values permuted in lockstep with them (when there are)
    struct Slice {
        K* keys;
        V* values;
        void advance(std::ptrdiff_t n)
        {
            keys += n;
            if constexpr (has_values)
                values += n;
        }
    };
    struct Run {
        Slice base;
        std::ptrdiff_t len;
        int power;
    };

    Less& less_;
    std::ptrdiff_t min_gallop_ = min_gallop_init;
    std::ptrdiff_t listlen_;
    K* basekeys_;
    // ms->a: the merge area. It is malloc'd (std::vector), outside the collector's heap, so
    // its size is not counted in the collector's pacing. Growing it past what memory holds
    // stops the program (std::bad_alloc under -fno-exceptions aborts): a fatal error, as
    // running out of memory is (SPEC.md 8.1 item 2).
    std::vector<K> tmp_keys_;
    std::vector<V> tmp_values_;
    int n_ = 0;
    Run pending_[max_merge_pending];

    bool lt(const K& x, const K& y) { return less_(x, y); }

    // sortslice_copy, _copy_incr, _copy_decr, _memcpy and _memmove, moving elements
    static void copy(Slice& d, std::ptrdiff_t i, Slice& s, std::ptrdiff_t j)
    {
        d.keys[i] = std::move(s.keys[j]);
        if constexpr (has_values)
            d.values[i] = std::move(s.values[j]);
    }
    static void copy_incr(Slice& d, Slice& s)
    {
        *d.keys++ = std::move(*s.keys++);
        if constexpr (has_values)
            *d.values++ = std::move(*s.values++);
    }
    static void copy_decr(Slice& d, Slice& s)
    {
        *d.keys-- = std::move(*s.keys--);
        if constexpr (has_values)
            *d.values-- = std::move(*s.values--);
    }
    template <class X>
    static void move_range(X* d, X* s, std::ptrdiff_t n)
    {
        if (d < s)
            std::move(s, s + n, d);
        else if (d > s)
            std::move_backward(s, s + n, d + n);
    }
    static void move_slice(Slice& d, std::ptrdiff_t i, Slice& s, std::ptrdiff_t j, std::ptrdiff_t n)
    {
        move_range(d.keys + i, s.keys + j, n);
        if constexpr (has_values)
            move_range(d.values + i, s.values + j, n);
    }
    static void reverse(Slice s, std::ptrdiff_t n)
    {
        std::reverse(s.keys, s.keys + n);
        if constexpr (has_values)
            std::reverse(s.values, s.values + n);
    }

    template <class X>
    static SNAKEHEAD_INLINE void moved_to(std::vector<X>& area, X* from, std::ptrdiff_t n)
    {
        area.clear();
#if defined(_MSC_VER) && !defined(__clang__)   // (MSVC's module form does not find std::move_iterator's operator-)
        area.reserve(static_cast<std::size_t>(n));
        for (std::ptrdiff_t i = 0; i < n; ++i)
            area.push_back(std::move(from[i]));
#else
        area.insert(area.end(), std::make_move_iterator(from), std::make_move_iterator(from + n));
#endif
    }

    // The n elements at s moved into the merge area (MERGE_GETMEM and the sortslice_memcpy into
    // ms->a): the area as a slice
    Slice to_area(Slice s, std::ptrdiff_t n)
    {
        moved_to(tmp_keys_, s.keys, n);
        Slice a{tmp_keys_.data(), nullptr};
        if constexpr (has_values) {
            moved_to(tmp_values_, s.values, n);
            a.values = tmp_values_.data();
        }
        return a;
    }

    // binarysort: a[:n] sorted by stable binary insertion, a[:ok] already sorted
    void binarysort(Slice ss, std::ptrdiff_t n, std::ptrdiff_t ok)
    {
        K* const a = ss.keys;
        if (!ok)
            ++ok;
        for (; ok < n; ++ok) {
            std::ptrdiff_t L = 0, R = ok, M;
            K pivot = std::move(a[ok]);
            do {
                M = (L + R) >> 1;
                if (lt(pivot, a[M]))
                    R = M;
                else
                    L = M + 1;
            } while (L < R);
            for (M = ok; M > L; --M)
                a[M] = std::move(a[M - 1]);
            a[L] = std::move(pivot);
            if constexpr (has_values) {
                V* const v = ss.values;
                V vpivot = std::move(v[ok]);
                for (M = ok; M > L; --M)
                    v[M] = std::move(v[M - 1]);
                v[L] = std::move(vpivot);
            }
        }
    }

    // count_run: the length of the run at slo (at most nremaining), a descending one reversed in
    // place, its all-equal stretches reversed first so that the reversal keeps their order
    std::ptrdiff_t count_run(Slice slo, std::ptrdiff_t nremaining)
    {
        K* const lo = slo.keys;
        std::ptrdiff_t n;
        std::ptrdiff_t neq = 0;
        auto reverse_last_neq = [&] {   // REVERSE_LAST_NEQ
            if (neq) {
                Slice slice = slo;
                ++neq;
                slice.advance(n - neq);
                reverse(slice, neq);
                neq = 0;
            }
        };
        auto next_larger = [&] { return lt(lo[n - 1], lo[n]); };    // IF_NEXT_LARGER
        auto next_smaller = [&] { return lt(lo[n], lo[n - 1]); };   // IF_NEXT_SMALLER

        // an ascending run first
        for (n = 1; n < nremaining; ++n)
            if (next_smaller())
                break;
        if (n == nremaining)
            return n;
        // lo[n] is strictly less: with n > 1 a descending run only if the prefix is all equal
        if (n > 1) {
            if (lt(lo[0], lo[n - 1]))
                return n;
            reverse(slo, n);
        }
        ++n;
        // the descending run, its all-equal stretches reversed as they end
        for (; n < nremaining; ++n) {
            if (next_smaller()) {
                reverse_last_neq();
            } else {
                if (next_larger())
                    break;
                ++neq;
            }
        }
        reverse_last_neq();
        reverse(slo, n);
        // extended by an ascending suffix
        for (; n < nremaining; ++n)
            if (next_smaller())
                break;
        return n;
    }

    // gallop_left: k in 0..n with a[k-1] < key <= a[k], searched from a[hint]
    std::ptrdiff_t gallop_left(const K& key, K* a, std::ptrdiff_t n, std::ptrdiff_t hint)
    {
        std::ptrdiff_t ofs, lastofs, k;
        a += hint;
        lastofs = 0;
        ofs = 1;
        if (lt(*a, key)) {
            // a[hint] < key: gallop right until a[hint + lastofs] < key <= a[hint + ofs]
            const std::ptrdiff_t maxofs = n - hint;
            while (ofs < maxofs) {
                if (lt(a[ofs], key)) {
                    lastofs = ofs;
                    ofs = (ofs << 1) + 1;
                } else {
                    break;
                }
            }
            if (ofs > maxofs)
                ofs = maxofs;
            lastofs += hint;
            ofs += hint;
        } else {
            // key <= a[hint]: gallop left until a[hint - ofs] < key <= a[hint - lastofs]
            const std::ptrdiff_t maxofs = hint + 1;
            while (ofs < maxofs) {
                if (lt(*(a - ofs), key))
                    break;
                lastofs = ofs;
                ofs = (ofs << 1) + 1;
            }
            if (ofs > maxofs)
                ofs = maxofs;
            k = lastofs;
            lastofs = hint - ofs;
            ofs = hint - k;
        }
        a -= hint;
        // a[lastofs] < key <= a[ofs]: a binary search between
        ++lastofs;
        while (lastofs < ofs) {
            const std::ptrdiff_t m = lastofs + ((ofs - lastofs) >> 1);
            if (lt(a[m], key))
                lastofs = m + 1;
            else
                ofs = m;
        }
        return ofs;
    }

    // gallop_right: k in 0..n with a[k-1] <= key < a[k], searched from a[hint]
    std::ptrdiff_t gallop_right(const K& key, K* a, std::ptrdiff_t n, std::ptrdiff_t hint)
    {
        std::ptrdiff_t ofs, lastofs, k;
        a += hint;
        lastofs = 0;
        ofs = 1;
        if (lt(key, *a)) {
            // key < a[hint]: gallop left until a[hint - ofs] <= key < a[hint - lastofs]
            const std::ptrdiff_t maxofs = hint + 1;
            while (ofs < maxofs) {
                if (lt(key, *(a - ofs))) {
                    lastofs = ofs;
                    ofs = (ofs << 1) + 1;
                } else {
                    break;
                }
            }
            if (ofs > maxofs)
                ofs = maxofs;
            k = lastofs;
            lastofs = hint - ofs;
            ofs = hint - k;
        } else {
            // a[hint] <= key: gallop right until a[hint + lastofs] <= key < a[hint + ofs]
            const std::ptrdiff_t maxofs = n - hint;
            while (ofs < maxofs) {
                if (lt(key, a[ofs]))
                    break;
                lastofs = ofs;
                ofs = (ofs << 1) + 1;
            }
            if (ofs > maxofs)
                ofs = maxofs;
            lastofs += hint;
            ofs += hint;
        }
        a -= hint;
        // a[lastofs] <= key < a[ofs]: a binary search between
        ++lastofs;
        while (lastofs < ofs) {
            const std::ptrdiff_t m = lastofs + ((ofs - lastofs) >> 1);
            if (lt(key, a[m]))
                ofs = m;
            else
                lastofs = m + 1;
        }
        return ofs;
    }

    // merge_lo: the na elements at ssa merged with the nb after them, na <= nb, through the
    // merge area holding the first run
    void merge_lo(Slice ssa, std::ptrdiff_t na, Slice ssb, std::ptrdiff_t nb)
    {
        std::ptrdiff_t k;
        Slice dest = ssa;
        ssa = to_area(ssa, na);
        copy_incr(dest, ssb);
        --nb;
        if (nb == 0)
            goto Succeed;
        if (na == 1)
            goto CopyB;
        {
            std::ptrdiff_t min_gallop = min_gallop_;
            for (;;) {
                std::ptrdiff_t acount = 0;   // times A won in a row
                std::ptrdiff_t bcount = 0;   // times B won in a row
                // one at a time, until one run seems to win consistently
                for (;;) {
                    if (lt(ssb.keys[0], ssa.keys[0])) {
                        copy_incr(dest, ssb);
                        ++bcount;
                        acount = 0;
                        --nb;
                        if (nb == 0)
                            goto Succeed;
                        if (bcount >= min_gallop)
                            break;
                    } else {
                        copy_incr(dest, ssa);
                        ++acount;
                        bcount = 0;
                        --na;
                        if (na == 1)
                            goto CopyB;
                        if (acount >= min_gallop)
                            break;
                    }
                }
                // galloping, until neither run seems to win consistently
                ++min_gallop;
                do {
                    min_gallop -= min_gallop > 1;
                    min_gallop_ = min_gallop;
                    k = gallop_right(ssb.keys[0], ssa.keys, na, 0);
                    acount = k;
                    if (k) {
                        move_slice(dest, 0, ssa, 0, k);
                        dest.advance(k);
                        ssa.advance(k);
                        na -= k;
                        if (na == 1)
                            goto CopyB;
                        // na == 0 only with an inconsistent comparison
                        if (na == 0)
                            goto Succeed;
                    }
                    copy_incr(dest, ssb);
                    --nb;
                    if (nb == 0)
                        goto Succeed;
                    k = gallop_left(ssa.keys[0], ssb.keys, nb, 0);
                    bcount = k;
                    if (k) {
                        move_slice(dest, 0, ssb, 0, k);
                        dest.advance(k);
                        ssb.advance(k);
                        nb -= k;
                        if (nb == 0)
                            goto Succeed;
                    }
                    copy_incr(dest, ssa);
                    --na;
                    if (na == 1)
                        goto CopyB;
                } while (acount >= min_gallop_init || bcount >= min_gallop_init);
                ++min_gallop;   // penalised for leaving galloping
                min_gallop_ = min_gallop;
            }
        }
    Succeed:
        if (na)
            move_slice(dest, 0, ssa, 0, na);
        return;
    CopyB:
        // the last element of ssa belongs at the end of the merge
        move_slice(dest, 0, ssb, 0, nb);
        copy(dest, nb, ssa, 0);
    }

    // merge_hi: as merge_lo for na >= nb, from the right, the merge area holding the second run
    void merge_hi(Slice ssa, std::ptrdiff_t na, Slice ssb, std::ptrdiff_t nb)
    {
        std::ptrdiff_t k;
        Slice dest = ssb;
        dest.advance(nb - 1);
        Slice baseb = to_area(ssb, nb);
        Slice basea = ssa;
        ssb = baseb;
        ssb.advance(nb - 1);
        ssa.advance(na - 1);
        copy_decr(dest, ssa);
        --na;
        if (na == 0)
            goto Succeed;
        if (nb == 1)
            goto CopyA;
        {
            std::ptrdiff_t min_gallop = min_gallop_;
            for (;;) {
                std::ptrdiff_t acount = 0;
                std::ptrdiff_t bcount = 0;
                for (;;) {
                    if (lt(ssb.keys[0], ssa.keys[0])) {
                        copy_decr(dest, ssa);
                        ++acount;
                        bcount = 0;
                        --na;
                        if (na == 0)
                            goto Succeed;
                        if (acount >= min_gallop)
                            break;
                    } else {
                        copy_decr(dest, ssb);
                        ++bcount;
                        acount = 0;
                        --nb;
                        if (nb == 1)
                            goto CopyA;
                        if (bcount >= min_gallop)
                            break;
                    }
                }
                ++min_gallop;
                do {
                    min_gallop -= min_gallop > 1;
                    min_gallop_ = min_gallop;
                    k = gallop_right(ssb.keys[0], basea.keys, na, na - 1);
                    k = na - k;
                    acount = k;
                    if (k) {
                        dest.advance(-k);
                        ssa.advance(-k);
                        move_slice(dest, 1, ssa, 1, k);
                        na -= k;
                        if (na == 0)
                            goto Succeed;
                    }
                    copy_decr(dest, ssb);
                    --nb;
                    if (nb == 1)
                        goto CopyA;
                    k = gallop_left(ssa.keys[0], baseb.keys, nb, nb - 1);
                    k = nb - k;
                    bcount = k;
                    if (k) {
                        dest.advance(-k);
                        ssb.advance(-k);
                        move_slice(dest, 1, ssb, 1, k);
                        nb -= k;
                        if (nb == 1)
                            goto CopyA;
                        // nb == 0 only with an inconsistent comparison
                        if (nb == 0)
                            goto Succeed;
                    }
                    copy_decr(dest, ssa);
                    --na;
                    if (na == 0)
                        goto Succeed;
                } while (acount >= min_gallop_init || bcount >= min_gallop_init);
                ++min_gallop;
                min_gallop_ = min_gallop;
            }
        }
    Succeed:
        if (nb)
            move_slice(dest, -(nb - 1), baseb, 0, nb);
        return;
    CopyA:
        // the first element of ssb belongs at the front of the merge
        move_slice(dest, 1 - na, ssa, 1 - na, na);
        dest.advance(-na);
        ssa.advance(-na);
        copy(dest, 0, ssb, 0);
    }

    // merge_at: the runs at stack indices i and i + 1 merged
    void merge_at(int i)
    {
        Slice ssa = pending_[i].base;
        std::ptrdiff_t na = pending_[i].len;
        Slice ssb = pending_[i + 1].base;
        std::ptrdiff_t nb = pending_[i + 1].len;
        pending_[i].len = na + nb;
        if (i == n_ - 3)
            pending_[i + 1] = pending_[i + 2];
        --n_;
        // where b starts in a: the elements of a before are in place
        const std::ptrdiff_t k = gallop_right(*ssb.keys, ssa.keys, na, 0);
        ssa.advance(k);
        na -= k;
        if (na == 0)
            return;
        // where a ends in b: the elements of b after are in place
        nb = gallop_left(ssa.keys[na - 1], ssb.keys, nb, nb - 1);
        if (nb <= 0)
            return;
        if (na <= nb)
            merge_lo(ssa, na, ssb, nb);
        else
            merge_hi(ssa, na, ssb, nb);
    }

    // powerloop: the power of the run of n1 at s1 followed by one of n2, in a list of n
    static int powerloop(std::ptrdiff_t s1, std::ptrdiff_t n1, std::ptrdiff_t n2, std::ptrdiff_t n)
    {
        int result = 0;
        std::ptrdiff_t a = 2 * s1 + n1;   // 2 * the first run's midpoint
        std::ptrdiff_t b = a + n1 + n2;   // 2 * the second's
        for (;;) {
            ++result;
            if (a >= n) {   // both quotient bits 1
                a -= n;
                b -= n;
            } else if (b >= n) {   // they differ
                break;
            }
            a <<= 1;
            b <<= 1;
        }
        return result;
    }

    // found_new_run: the runs on the stack of a greater power than the topmost's merged, before a
    // run of n2 is pushed
    void found_new_run(std::ptrdiff_t n2)
    {
        if (n_) {
            Run* p = pending_;
            const std::ptrdiff_t s1 = p[n_ - 1].base.keys - basekeys_;
            const std::ptrdiff_t n1 = p[n_ - 1].len;
            const int power = powerloop(s1, n1, n2, listlen_);
            while (n_ > 1 && p[n_ - 2].power > power)
                merge_at(n_ - 2);
            p[n_ - 1].power = power;
        }
    }

    // merge_force_collapse: every run on the stack merged, at the end
    void merge_force_collapse()
    {
        Run* p = pending_;
        while (n_ > 1) {
            int n = n_ - 2;
            if (n > 0 && p[n - 1].len < p[n + 1].len)
                --n;
            merge_at(n);
        }
    }

    // merge_compute_minrun
    static std::ptrdiff_t compute_minrun(std::ptrdiff_t n)
    {
        std::ptrdiff_t r = 0;
        while (n >= max_minrun) {
            r |= n & 1;
            n >>= 1;
        }
        return n + r;
    }

public:
    ListSort(Less& less, K* keys, std::ptrdiff_t n) : less_(less), listlen_(n), basekeys_(keys) {}

    // list_sort_impl's run loop: the natural runs found left to right, a short one extended to
    // minrun by binarysort, the stack merged by powersort's rule, then collapsed
    void run(Slice lo)
    {
        std::ptrdiff_t nremaining = listlen_;
        if (nremaining < 2)
            return;
        const std::ptrdiff_t minrun = compute_minrun(nremaining);
        do {
            std::ptrdiff_t n = count_run(lo, nremaining);
            if (n < minrun) {
                const std::ptrdiff_t force = nremaining <= minrun ? nremaining : minrun;
                binarysort(lo, force, n);
                n = force;
            }
            found_new_run(n);
            pending_[n_].base = lo;
            pending_[n_].len = n;
            ++n_;
            lo.advance(n);
            nremaining -= n;
        } while (nremaining);
        merge_force_collapse();
    }

    static void sort(K* keys, V* values, std::ptrdiff_t n, Less& less)
    {
        ListSort s(less, keys, n);
        s.run(Slice{keys, values});
    }
};

// The n keys sorted in place, in CPython's order, by less(a, b) (CPython's `<`): stable.
template <class K, class Less>
void listsort(K* keys, std::ptrdiff_t n, Less less)
{
    ListSort<K, NoSortValues, Less>::sort(keys, nullptr, n, less);
}

// The same, the n values permuted in lockstep with their keys (a sort with key=).
template <class K, class V, class Less>
void listsort(K* keys, V* values, std::ptrdiff_t n, Less less)
{
    ListSort<K, V, Less>::sort(keys, values, n, less);
}

// A str as a sort's key: its first bytes, as one number that is ordered as they are, and the text, which decides where those are the same
struct TextKey {
    std::uint64_t head = 0;
    const char* text = nullptr;
    std::size_t size = 0;
    TextKey() = default;
    inline explicit TextKey(std::string_view s) : text(s.data()), size(s.size())
    {
        for (std::size_t i = 0; i < 8; i++)
            head = head << 8 | (i < size ? static_cast<unsigned char>(text[i]) : 0u);
    }
    friend inline bool operator<(const TextKey& a, const TextKey& b)
    {
        if (a.head != b.head) [[likely]]
            return a.head < b.head;
        if (a.size <= 8 || b.size <= 8)   // (one is the other's start, but for the zeros of either)
            return a.size < b.size;
        return std::string_view(a.text + 8, a.size - 8) < std::string_view(b.text + 8, b.size - 8);
    }
};

// The places of the keys, key(place) each, sorted by the keys themselves where all are of one plain type, which get() tells and reads:
// the comparisons are those of the general sort, without a call for each. false, with nothing changed: another type.
template <class K, class Key, class Get>
bool sort_plain(std::vector<std::int64_t>& places, Key key, Get get)
{
    const std::size_t n = places.size();
    K first;
    if (!get(key(places[0]), first))
        return false;
    std::vector<K> of(n);
    for (std::size_t i = 0; i < n; i++)
        if (!get(key(places[i]), of[i]))
            return false;
    if constexpr (std::is_same_v<K, std::int64_t>) {
        // ints of a small range: counted, in their order where they are equal
        const auto [lo, hi] = std::minmax_element(of.begin(), of.end());
        const std::int64_t least = *lo;
        const std::uint64_t range = static_cast<std::uint64_t>(*hi) - static_cast<std::uint64_t>(least);
        if (n >= 32 && range < n) {
            std::vector<std::size_t> at(static_cast<std::size_t>(range) + 2);
            for (const std::int64_t k : of)
                at[static_cast<std::size_t>(k - least) + 1]++;
            for (std::size_t i = 1; i < at.size(); i++)
                at[i] += at[i - 1];
            const std::vector<std::int64_t> before = places;
            for (std::size_t i = 0; i < n; i++)
                places[at[static_cast<std::size_t>(of[i] - least)]++] = before[i];
            return true;
        }
    }
    listsort(of.data(), places.data(), static_cast<std::ptrdiff_t>(n), [](const K& x, const K& y) { return x < y; });
    return true;
}

}  // namespace detail
}  // namespace snakehead

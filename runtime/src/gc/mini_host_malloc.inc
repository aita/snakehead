// SPDX-License-Identifier: MIT
/*
 * (mini.cpp, on a desktop) The C heap of a program built with the mini collector:
 * over one region, so that the collector scans the C heap conservatively as it does
 * on a microcontroller (there the C heap is a range the port names); the VM needs
 * it, whose tables (a loaded image's constants, say) are std::vectors with
 * references. Power-of-two blocks with a 16-byte header, a free list per size, a
 * spin lock.
 *
 * On Linux it is malloc and its family. Elsewhere a program cannot replace the C
 * library's malloc, but it can replace operator new and delete: what the C++ library
 * holds is scanned, a block of std::malloc is not (the runtime keeps no reference in
 * one that is not a root by itself).
 *
 * The region is a range of addresses reserved from the system at the first block, more
 * than a program's lists fill (their items are here), which takes memory only as it is
 * used; under AddressSanitizer on Linux, whose shadow memory malloc runs before, a
 * static one of 1 GiB.
 */
#include <cerrno>
#include <new>

namespace snakehead::gc::hostmalloc {

#if defined(SNAKEHEAD_MINI_ASAN) && !defined(SNAKEHEAD_GC_MINI_OPERATOR_NEW)
#define SNAKEHEAD_GC_MINI_STATIC_REGION 1
#endif
#ifndef SNAKEHEAD_GC_MINI_HOST_MALLOC_BYTES
#if defined(SNAKEHEAD_GC_MINI_STATIC_REGION)
#define SNAKEHEAD_GC_MINI_HOST_MALLOC_BYTES (std::size_t{1} << 30)
#else
#define SNAKEHEAD_GC_MINI_HOST_MALLOC_BYTES (std::size_t{1} << (UINTPTR_MAX > 0xffffffffu ? 37 : 30))
#endif
#endif

constexpr std::size_t header = 16;
constexpr std::size_t plain_mark = 0x5afe;
constexpr std::size_t aligned_mark = 0xa119;

#if defined(SNAKEHEAD_GC_MINI_STATIC_REGION)
alignas(64) std::uint8_t region[SNAKEHEAD_GC_MINI_HOST_MALLOC_BYTES];
constexpr std::size_t region_bytes = SNAKEHEAD_GC_MINI_HOST_MALLOC_BYTES;
constexpr bool room(std::size_t end) noexcept { return end <= region_bytes; }
#else
std::uint8_t *region = nullptr;   /* reserved at the first block */
std::size_t region_bytes = 0;

/* n bytes of addresses, or null */
std::uint8_t *reserve(std::size_t n) noexcept
{
#if defined(_WIN32)
    return static_cast<std::uint8_t *>(VirtualAlloc(nullptr, n, MEM_RESERVE, PAGE_READWRITE));
#else
    void *m = mmap(nullptr, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
    return m == MAP_FAILED ? nullptr : static_cast<std::uint8_t *>(m);
#endif
}

/* (the lock held) The region usable up to `end`: false where the system gives no memory */
bool room(std::size_t end) noexcept
{
    /* (less where the system has a limit on a process's addresses) */
    for (std::size_t n = SNAKEHEAD_GC_MINI_HOST_MALLOC_BYTES; region == nullptr && n >= (std::size_t{1} << 26); n /= 2)
        if ((region = reserve(n)) != nullptr)
            region_bytes = n;
    if (end > region_bytes)
        return false;
#if defined(_WIN32)
    constexpr std::size_t step = std::size_t{1} << 20;
    static std::size_t committed = 0;
    if (end > committed) {
        const std::size_t to = (end + step - 1) & ~(step - 1);
        if (VirtualAlloc(region + committed, to - committed, MEM_COMMIT, PAGE_READWRITE) == nullptr)
            return false;
        committed = to;
    }
#endif
    return true;
}
#endif
std::size_t top = 0;
void *free_lists[64];
bool busy = false;

struct Hold {
    Hold() noexcept
    {
        while (__atomic_test_and_set(&busy, __ATOMIC_ACQUIRE)) {
        }
    }
    ~Hold() noexcept { __atomic_clear(&busy, __ATOMIC_RELEASE); }
};

/* AddressSanitizer: malloc runs before the sanitizer has mapped its shadow memory (which is why
   nothing here is instrumented: no std:: function either, whose out-of-line copy would be); from
   the constructors on, what of a block the program did not ask for is poisoned. */
#if defined(SNAKEHEAD_MINI_ASAN)
volatile bool shadow_ready = false;   /* (volatile: the optimizer runs such a constructor at compile time) */
__attribute__((constructor)) void shadow_is_ready() noexcept
{
    shadow_ready = true;
    SNAKEHEAD_MINI_POISON(region + top, sizeof region - top);
}
#endif

/* n bytes from p on are the program's; the rest of the usable ones is not, nor is the header */
inline void given(void *p, std::size_t n, std::size_t usable) noexcept
{
#if defined(SNAKEHEAD_MINI_ASAN)
    if (shadow_ready) {
        SNAKEHEAD_MINI_UNPOISON(p, n);
        SNAKEHEAD_MINI_POISON(static_cast<std::uint8_t *>(p) + n, usable - n);
    }
#else
    (void)p, (void)n, (void)usable;
#endif
}

inline unsigned class_of(std::size_t n) noexcept
{
    unsigned k = 5;
    while ((std::size_t{1} << k) < n + header)
        k++;
    return k;
}

void *take(std::size_t n) noexcept
{
    if (n > SNAKEHEAD_GC_MINI_HOST_MALLOC_BYTES / 2)
        return nullptr;
    const unsigned k = class_of(n);
    std::uint8_t *b;
    {
        Hold h;
        if (free_lists[k] != nullptr) {
            b = static_cast<std::uint8_t *>(free_lists[k]);
            free_lists[k] = *reinterpret_cast<void **>(b);
        } else {
            const std::size_t size = std::size_t{1} << k;
            if (!room(top + size))
                return nullptr;
            b = region + top;
            top += size;
        }
    }
    given(b, 0, header);
    auto *w = reinterpret_cast<std::size_t *>(b);
    w[0] = k;
    w[1] = plain_mark;
    given(b + header, n, (std::size_t{1} << k) - header);
    return b + header;
}

/* The block's start and its usable bytes from p (as malloc or an aligned form gave it). */
std::uint8_t *block_of(void *p, std::size_t *usable) noexcept
{
    auto *q = static_cast<std::uint8_t *>(p);
    auto *w = reinterpret_cast<std::size_t *>(q - header);
    std::uint8_t *b = q - header;
    if (w[1] == aligned_mark)
        b = q - w[0];
    const unsigned k = static_cast<unsigned>(reinterpret_cast<std::size_t *>(b)[0]);
    if (usable != nullptr)
        *usable = (std::size_t{1} << k) - static_cast<std::size_t>(q - b);
    return b;
}

/* Zeros. A large block's pages go back to the system, which gives zeros for them (Linux): blocks of
   another size cannot use them, and a list that grows leaves one of each size behind. */
void clear(std::uint8_t *b, std::size_t n) noexcept
{
#if defined(__linux__) && !defined(SNAKEHEAD_MINI_ASAN)
    constexpr std::size_t page = std::size_t{1} << 16;   /* (the largest page of Linux's processors) */
    if (n >= (std::size_t{1} << 20)) {
        const std::size_t before = (page - reinterpret_cast<std::uintptr_t>(b) % page) % page;
        const std::size_t whole = (n - before) / page * page;
        if (madvise(b + before, whole, MADV_DONTNEED) == 0) {
            std::memset(b, 0, before);
            std::memset(b + before + whole, 0, n - before - whole);
            return;
        }
    }
#endif
    std::memset(b, 0, n);
}

void give(void *p) noexcept
{
    if (p == nullptr)
        return;
    std::uint8_t *b = block_of(p, nullptr);
    const unsigned k = static_cast<unsigned>(reinterpret_cast<std::size_t *>(b)[0]);
    /* cleared: a freed block's old words would keep what they pointed at from the collector */
    given(b, std::size_t{1} << k, std::size_t{1} << k);
    clear(b, std::size_t{1} << k);
    given(b, 0, std::size_t{1} << k);
    Hold h;
    *reinterpret_cast<void **>(b) = free_lists[k];
    free_lists[k] = b;
}

void *take_aligned(std::size_t align, std::size_t n) noexcept
{
    if (align <= header)
        return take(n);
    auto *p = static_cast<std::uint8_t *>(take(n + align + header));
    if (p == nullptr)
        return nullptr;
    std::uint8_t *b = p - header;
    auto q = (reinterpret_cast<std::uintptr_t>(p) + header + align - 1) & ~(std::uintptr_t{align} - 1);
    auto *w = reinterpret_cast<std::size_t *>(q - header);
    w[0] = static_cast<std::size_t>(reinterpret_cast<std::uint8_t *>(q) - b);
    w[1] = aligned_mark;
    return reinterpret_cast<void *>(q);
}

/* The part of the region in use: what the collector scans of it. */
void used(const void **lo, const void **hi, const void **end) noexcept
{
    *lo = region;
    *hi = region + top;
    *end = region + region_bytes;
}

}  // namespace snakehead::gc::hostmalloc

#if !defined(SNAKEHEAD_GC_MINI_OPERATOR_NEW)
extern "C" {
void *malloc(std::size_t n) noexcept { return snakehead::gc::hostmalloc::take(n); }
void free(void *p) noexcept { snakehead::gc::hostmalloc::give(p); }
void *calloc(std::size_t a, std::size_t b) noexcept
{
    if (b != 0 && a > ~std::size_t{0} / b)
        return nullptr;
    void *p = snakehead::gc::hostmalloc::take(a * b);
    if (p != nullptr)
        std::memset(p, 0, a * b);
    return p;
}
void *realloc(void *p, std::size_t n) noexcept
{
    if (p == nullptr)
        return snakehead::gc::hostmalloc::take(n);
    std::size_t usable;
    snakehead::gc::hostmalloc::block_of(p, &usable);
    if (n <= usable) {
        snakehead::gc::hostmalloc::given(p, n, usable);
        return p;
    }
    void *q = snakehead::gc::hostmalloc::take(n);
    if (q == nullptr)
        return nullptr;
    snakehead::gc::hostmalloc::given(p, usable, usable);
    std::memcpy(q, p, usable);
    snakehead::gc::hostmalloc::give(p);
    return q;
}
int posix_memalign(void **out, std::size_t align, std::size_t n) noexcept
{
    void *p = snakehead::gc::hostmalloc::take_aligned(align, n);
    if (p == nullptr)
        return ENOMEM;
    *out = p;
    return 0;
}
void *aligned_alloc(std::size_t align, std::size_t n) noexcept { return snakehead::gc::hostmalloc::take_aligned(align, n); }
void *memalign(std::size_t align, std::size_t n) noexcept { return snakehead::gc::hostmalloc::take_aligned(align, n); }
void *valloc(std::size_t n) noexcept { return snakehead::gc::hostmalloc::take_aligned(4096, n); }
void *pvalloc(std::size_t n) noexcept { return snakehead::gc::hostmalloc::take_aligned(4096, (n + 4095) & ~std::size_t{4095}); }
std::size_t malloc_usable_size(void *p) noexcept
{
    std::size_t usable = 0;
    if (p != nullptr)
        snakehead::gc::hostmalloc::block_of(p, &usable);
    snakehead::gc::hostmalloc::given(p, usable, usable);   /* (which the caller may use now) */
    return usable;
}
}

#if defined(SNAKEHEAD_MINI_ASAN)
/* (the sanitizer's own operators take memory of its heap, which the collector does not scan) */
void *operator new(std::size_t n)
{
    void *p = malloc(n);
    if (p == nullptr)
        std::abort();
    return p;
}
void *operator new[](std::size_t n) { return operator new(n); }
void *operator new(std::size_t n, const std::nothrow_t &) noexcept { return malloc(n); }
void *operator new[](std::size_t n, const std::nothrow_t &) noexcept { return malloc(n); }
void *operator new(std::size_t n, std::align_val_t a)
{
    void *p = memalign(static_cast<std::size_t>(a), n);
    if (p == nullptr)
        std::abort();
    return p;
}
void *operator new[](std::size_t n, std::align_val_t a) { return operator new(n, a); }
void operator delete(void *p) noexcept { free(p); }
void operator delete[](void *p) noexcept { free(p); }
void operator delete(void *p, std::size_t) noexcept { free(p); }
void operator delete[](void *p, std::size_t) noexcept { free(p); }
void operator delete(void *p, std::align_val_t) noexcept { free(p); }
void operator delete[](void *p, std::align_val_t) noexcept { free(p); }
void operator delete(void *p, std::size_t, std::align_val_t) noexcept { free(p); }
void operator delete[](void *p, std::size_t, std::align_val_t) noexcept { free(p); }
#endif
#else

namespace snakehead::gc::hostmalloc {
void *take_or_end(std::size_t n) noexcept
{
    void *p = take(n);
    if (p == nullptr) {
        std::fputs("out of memory (operator new)\n", stderr);
        std::abort();
    }
    return p;
}
void *take_aligned_or_end(std::size_t align, std::size_t n) noexcept
{
    void *p = take_aligned(align, n);
    if (p == nullptr) {
        std::fputs("out of memory (operator new)\n", stderr);
        std::abort();
    }
    return p;
}
}  // namespace snakehead::gc::hostmalloc

/* (every form: a library's default of one may call malloc by itself rather than another form) */
void *operator new(std::size_t n) { return snakehead::gc::hostmalloc::take_or_end(n); }
void *operator new[](std::size_t n) { return snakehead::gc::hostmalloc::take_or_end(n); }
void *operator new(std::size_t n, const std::nothrow_t &) noexcept { return snakehead::gc::hostmalloc::take(n); }
void *operator new[](std::size_t n, const std::nothrow_t &) noexcept { return snakehead::gc::hostmalloc::take(n); }
void *operator new(std::size_t n, std::align_val_t a) { return snakehead::gc::hostmalloc::take_aligned_or_end(static_cast<std::size_t>(a), n); }
void *operator new[](std::size_t n, std::align_val_t a) { return snakehead::gc::hostmalloc::take_aligned_or_end(static_cast<std::size_t>(a), n); }
void *operator new(std::size_t n, std::align_val_t a, const std::nothrow_t &) noexcept { return snakehead::gc::hostmalloc::take_aligned(static_cast<std::size_t>(a), n); }
void *operator new[](std::size_t n, std::align_val_t a, const std::nothrow_t &) noexcept { return snakehead::gc::hostmalloc::take_aligned(static_cast<std::size_t>(a), n); }
void operator delete(void *p) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete[](void *p) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete(void *p, std::size_t) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete[](void *p, std::size_t) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete(void *p, const std::nothrow_t &) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete[](void *p, const std::nothrow_t &) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete(void *p, std::align_val_t) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete[](void *p, std::align_val_t) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete(void *p, std::size_t, std::align_val_t) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete[](void *p, std::size_t, std::align_val_t) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete(void *p, std::align_val_t, const std::nothrow_t &) noexcept { snakehead::gc::hostmalloc::give(p); }
void operator delete[](void *p, std::align_val_t, const std::nothrow_t &) noexcept { snakehead::gc::hostmalloc::give(p); }
#endif

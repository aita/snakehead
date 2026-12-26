// SPDX-License-Identifier: MIT
// An experiment (docs/design/mobile.md): what this system does with the calls the runtime makes.
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <pthread.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <mach-o/dyld.h>
#include <sys/random.h>
#endif

static char* pages(std::size_t n)
{
    void* p = mmap(nullptr, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    return p == MAP_FAILED ? nullptr : static_cast<char*>(p);
}
static void advise(const char* name, int advice)
{
    const std::size_t n = 1 << 20;
    char* p = pages(n);
    std::memset(p, 0xab, n);
    const int r = madvise(p, n, advice), e = errno;
    std::size_t left = 0;
    for (std::size_t i = 0; i < n; i++)
        left += p[i] != 0;
    std::printf("madvise %s: %s, bytes not zero after it: %zu of %zu\n", name, r == 0 ? "ok" : std::strerror(e), left, n);
}
static void* stack_of(void*)
{
#if defined(__APPLE__)
    return reinterpret_cast<void*>(pthread_get_stacksize_np(pthread_self()));
#else
    pthread_attr_t a;
    void* low;
    std::size_t n = 0;
    pthread_getattr_np(pthread_self(), &a);
    pthread_attr_getstack(&a, &low, &n);
    return reinterpret_cast<void*>(n);
#endif
}

int main()
{
    std::printf("page %ld\n", sysconf(_SC_PAGESIZE));
    for (std::uint64_t gib = 1024; gib >= 1; gib /= 2) {
        void* p = mmap(nullptr, gib << 30, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
        if (p == MAP_FAILED)
            continue;
        std::printf("reserved at once: %llu GiB; a part made writable: %s\n", static_cast<unsigned long long>(gib),
                    mprotect(static_cast<char*>(p) + (1 << 20), 4 << 20, PROT_READ | PROT_WRITE) == 0 ? "ok" : std::strerror(errno));
        munmap(p, gib << 30);
        break;
    }
    advise("DONTNEED", MADV_DONTNEED);
#if defined(__APPLE__)
    advise("FREE", MADV_FREE);
    advise("FREE_REUSABLE", MADV_FREE_REUSABLE);
#if defined(MADV_ZERO)
    advise("ZERO", MADV_ZERO);
#endif
    char* q = pages(1 << 20);
    std::memset(q, 1, 1 << 20);
    void* again = mmap(q, 1 << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
    std::printf("mmap over it: %s, first byte %d\n", again == q ? "ok" : "moved", q[0]);
#endif
    char* p = pages(1 << 20);
    std::printf("madvise at 4 KiB: %s\n", madvise(p + 4096, 8192, MADV_DONTNEED) == 0 ? "ok" : std::strerror(errno));
    pthread_t t;
    void* size = nullptr;
    pthread_create(&t, nullptr, stack_of, nullptr);
    pthread_join(t, &size);
    std::printf("a thread's stack by default: %zu KiB, the first thread's: %zu KiB\n", reinterpret_cast<std::size_t>(size) >> 10,
                reinterpret_cast<std::size_t>(stack_of(nullptr)) >> 10);
    rlimit r{};
    getrlimit(RLIMIT_STACK, &r);
    std::printf("RLIMIT_STACK %llu KiB\n", static_cast<unsigned long long>(r.rlim_cur) >> 10);
    getrlimit(RLIMIT_AS, &r);
    std::printf("RLIMIT_AS %llu\n", static_cast<unsigned long long>(r.rlim_cur));
    unsigned char b[8];
    std::printf("getentropy %d\n", getentropy(b, sizeof b));
    char at[1024] = "";
    std::printf("cwd %s, HOME %s, TMPDIR %s, TZ %s, LANG %s\n", getcwd(at, sizeof at) ? at : "?", std::getenv("HOME") ? std::getenv("HOME") : "-",
                std::getenv("TMPDIR") ? std::getenv("TMPDIR") : "-", std::getenv("TZ") ? std::getenv("TZ") : "-", std::getenv("LANG") ? std::getenv("LANG") : "-");
    const std::time_t now = std::time(nullptr);
    std::tm here{};
    localtime_r(&now, &here);
    std::printf("local zone %s\n", here.tm_zone);
    char exe[2048] = "";
#if defined(__APPLE__)
    std::uint32_t n = sizeof exe;
    _NSGetExecutablePath(exe, &n);
#else
    (void)!readlink("/proc/self/exe", exe, sizeof exe - 1);
#endif
    std::printf("exe %s, uid %d\n", exe, static_cast<int>(getuid()));
    std::printf("stdout is a terminal: %d\n", isatty(1));
    return 0;
}

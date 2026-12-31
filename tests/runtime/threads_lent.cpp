// SPDX-License-Identifier: MIT
// runtime_test: threads
// A lock lent to the thread that keeps using it, and taken back (lock.hpp, "Lent"; docs/design/threads-gc.md section 14): the
// two ends of an operation by themselves, on words that are no container's, with other threads coming in between as often as they
// can. Nothing is lost, nobody is forgotten asleep, and a read without the lock sees one moment.
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>

#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"

using namespace snakehead;

namespace {

#define CHECK(x)                                                              \
    do {                                                                      \
        if (!(x)) {                                                           \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x);         \
            std::exit(1);                                                     \
        }                                                                     \
    } while (0)

#if defined(__SANITIZE_THREAD__) || defined(__SANITIZE_ADDRESS__)
constexpr int rounds = 3000;
#elif defined(__has_feature)
#if __has_feature(thread_sanitizer) || __has_feature(address_sanitizer)
constexpr int rounds = 3000;
#else
constexpr int rounds = 20000;
#endif
#else
constexpr int rounds = 20000;
#endif
constexpr int workers = 4, places = 8;

// (as a container's: the word and its note side by side)
struct alignas(64) Guarded {
    std::atomic<detail::LockWord> word{0}, note{0};
    // (relaxed atomics that the lock guards, as a container's words are written: a read without the lock looks at them too)
    std::atomic<std::int64_t> a{0}, b{0};
};
Guarded all[places];
std::atomic<std::int64_t> lent_uses{0};

// (stay: how long it is in the middle, for others to come meanwhile, and to go to sleep over it)
void change(Guarded& g, int stay = 0)
{
    detail::HeldLock h{&g.word, nullptr, true};
    detail::lock_take(h);
    if (h.in != nullptr)
        lent_uses.fetch_add(1, std::memory_order_relaxed);
    const std::int64_t a = g.a.load(std::memory_order_relaxed), b = g.b.load(std::memory_order_relaxed);
    CHECK(a == b);
    g.a.store(a + 1, std::memory_order_release);
    if (stay != 0) [[unlikely]]
        std::this_thread::sleep_for(std::chrono::microseconds(stay));
    g.b.store(b + 1, std::memory_order_release);
    detail::lock_drop(h);
}

// Section 10's read: false, it does not count.
bool look(const Guarded& g)
{
    const detail::LockWord before = g.word.load(std::memory_order_acquire);
    if ((before & detail::lock_state) != detail::lock_free && !detail::lent_to_me(before))
        return false;
    const std::int64_t a = g.a.load(std::memory_order_acquire), b = g.b.load(std::memory_order_acquire);
    if (g.word.load(std::memory_order_relaxed) != before)
        return false;
    CHECK(a == b);
    return true;
}

void work(int me, std::int64_t& made, std::int64_t& seen)
{
    std::uint32_t random = 12345u + 777u * static_cast<std::uint32_t>(me);
    const auto next = [&random](std::uint32_t n) {
        random = random * 1103515245u + 12345u;
        return (random >> 16) % n;
    };
    for (int r = 0; r < rounds; ++r) {
        // long at one, where it is lent the lock; and once at each of some that others are at
        Guarded& mine = all[(static_cast<std::uint32_t>(me) * 5 + static_cast<std::uint32_t>(r) / 64) % places];
        for (std::uint32_t k = 80 + next(80); k != 0; --k, ++made)
            change(mine, k == 1 && r % 16 == 0 ? 1 + static_cast<int>(next(100)) : 0);
        for (std::uint32_t k = next(4); k != 0; --k, ++made)
            change(all[next(places)]);
        for (int k = 0; k < places; ++k)
            seen += look(all[k]) ? 1 : 0;
        // (lent again soon: it is the taking back that is tried here)
        Guarded& g = all[next(places)];
        detail::HeldLock h{&g.word, nullptr, false};
        detail::lock_take(h);
        if (h.in == nullptr)
            g.note.store(0, std::memory_order_relaxed);
        detail::lock_drop(h);
        detail::lent_here.locked += 1 << 20;
    }
}

}  // namespace

int main()
{
    snakehead::gc::several_threads_are(true);
    std::vector<std::thread> threads;
    std::int64_t made[workers] = {}, seen[workers] = {};
    for (int k = 0; k < workers; ++k)
        threads.emplace_back(work, k, std::ref(made[k]), std::ref(seen[k]));
    for (std::thread& t : threads)
        t.join();
    std::int64_t changes = 0, reads = 0, have = 0;
    for (int k = 0; k < workers; ++k) {
        changes += made[k];
        reads += seen[k];
    }
    for (Guarded& g : all) {
        CHECK(g.a.load() == g.b.load());
        have += g.a.load();
    }
    CHECK(have == changes);
    CHECK(reads > 0);
#if defined(SNAKEHEAD_LENDS_LOCKS)
    if (lent_uses.load() == 0)
        std::printf("threads_lent: nothing was lent (the system does not order the memory of all threads)\n");
#endif
    // One thread is left: what ended threads were lent is no longer.
    snakehead::gc::several_threads_are(false);
    for (Guarded& g : all) {
        detail::HeldLock h{&g.word, nullptr, true};
        detail::lock_take(h);
        CHECK(h.b == nullptr && look(g));
    }
    std::printf("threads_lent: %lld changes, %lld of them of what was lent, %lld reads\n", static_cast<long long>(changes),
                static_cast<long long>(lent_uses.load()), static_cast<long long>(reads));
    return 0;
}

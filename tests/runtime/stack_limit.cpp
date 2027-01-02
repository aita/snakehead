// SPDX-License-Identifier: MIT
// The recursion limit and the native stack (SPEC.md 4.3): the limit allows so many bytes of the stack, and one beyond what
// the stack holds ends in RecursionError all the same, on the first thread, on a thread with a small stack and on a stack
// the host made, whose bounds it gave (snakehead_set_stack) or did not; the limit is the process's; sys.setrecursionlimit's errors.
#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"
#include "snakehead/host.h"

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <vector>
#if !defined(_WIN32)
#include <pthread.h>
#endif
#if defined(__linux__)
#include <ucontext.h>
#endif

using namespace snakehead;

namespace {

#if defined(__SANITIZE_ADDRESS__)
constexpr bool address_sanitizer = true;
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
constexpr bool address_sanitizer = true;
#else
constexpr bool address_sanitizer = false;
#endif
#else
constexpr bool address_sanitizer = false;
#endif

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::printf("FAIL: %s\n", what);
        failures++;
    }
}

int deepest = 0;

// An activation of about a kilobyte; n is how many are around it
Int down(Int n)
{
    static constexpr Function fn_{"down", "rec.py", 1};
    SNK_FRAME(Int);
    SNK_ENTER();
    volatile char room[1024];
    const auto at = static_cast<std::size_t>(n.value() % 1024);   // (so that all of it is kept)
    room[at] = 1;
    deepest = static_cast<int>(n.value()) + 1;
    Int r = down(n + Int(room[at]));
    SNK_CHECK(3);
    return r;
}

// Whether e of the entry is a RecursionError; the depth it came at
int recursion_error()
{
    deepest = 0;
    Outcome o = enter([] { (void)down(Int(0)); });
    const BaseException* e = o.raised;
    return e != nullptr && descriptor_of(e) == &RecursionError::descriptor ? deepest : -1;
}

// Whether a recursion of so many activations is what the limit n allows: n of them at the least, and no more of the stack than
// n times stack_per_activation. (AddressSanitizer keeps `room` in a stack of its own: one takes far less of the real one.)
bool allowed(int depth, int n)
{
    return depth > n && (address_sanitizer || static_cast<std::uintptr_t>(depth) * 1024 <= static_cast<std::uintptr_t>(n) * stack_per_activation);
}

template <class E>
bool refused(Int n, const char* message)
{
    Outcome o = enter([&] { sys::setrecursionlimit(n); });
    return o.raised != nullptr && descriptor_of(o.raised) == &E::descriptor && exception_str(o.raised).text() == message;
}

// A limit of 1 set under activations that take more than it allows
Int under(Int n)
{
    static constexpr Function fn_{"under", "rec.py", 1};
    SNK_FRAME(Int);
    SNK_ENTER();
    volatile char room[1024];
    room[static_cast<std::size_t>(n.value())] = 1;
    if (n.value() == 0) {
        sys::setrecursionlimit(Int(1));
        SNK_PASS();
        return Int(0);
    }
    Int r = under(n - Int(room[static_cast<std::size_t>(n.value())]));
    SNK_PASS();
    return r;
}
bool refused_deep()
{
    Outcome o = enter([] { (void)under(Int(address_sanitizer ? 90 : 20)); });
    return o.raised != nullptr && descriptor_of(o.raised) == &RecursionError::descriptor && sys::getrecursionlimit().value() == 100;
}

void first_thread()
{
    expect(allowed(recursion_error(), static_cast<int>(default_depth_limit)), "the default limit");
    expect(refused<ValueError>(Int(0), "recursion limit must be greater or equal than 1"), "a limit of 0");
    expect(refused<OverflowError>(Int(std::int64_t{1} << 31), "Python int too large to convert to C int"), "past a C int");
    expect(sys::getrecursionlimit().value() == static_cast<std::int64_t>(default_depth_limit), "a refused limit changes nothing");
    expect(static_cast<bool>(enter([] { sys::setrecursionlimit(Int(100)); })), "a limit of 100");
    expect(allowed(recursion_error(), 100), "a lower limit");
    expect(refused_deep(), "a limit that the stack in use passes already");
    (void)enter([] { sys::setrecursionlimit(Int(2000000000)); });
    expect(sys::getrecursionlimit().value() == 2000000000, "getrecursionlimit() gives what was set");
    const int once = recursion_error(), again = recursion_error();
    expect(once > 1000, "the stack holds more than 1000 activations");
    expect(once == again, "and as many again after a RecursionError");
}

#if !defined(_WIN32)
int thread_depth = 0;
std::int64_t thread_limit = 0;

void small_thread()
{
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 512 << 10);
    pthread_t t;
    const int bad = pthread_create(&t, &attr, [](void*) -> void* {
        thread_limit = sys::getrecursionlimit().value();
        thread_depth = recursion_error();
        return nullptr;
    }, nullptr);
    expect(bad == 0, "a thread with a stack of 512 KiB");
    if (bad == 0)
        pthread_join(t, nullptr);
    expect(thread_limit == 2000000000, "the limit is the process's");
    // (AddressSanitizer keeps `room` in a stack of its own, to find uses after a return: an activation
    // takes far less than a kilobyte of the real one, and more than 512 fit)
    expect(thread_depth > 20 && (address_sanitizer || thread_depth < 512), "RecursionError before 512 KiB are used");
}

// A limit another thread sets while this one is inside an entry: the next activation follows it
std::atomic<int> turn{0};
int inside[3];

int raised_at()
{
    deepest = 0;
    (void)down(Int(0));
    ctx().raised = nullptr;
    return deepest;
}

void limit_set_meanwhile()
{
    (void)enter([] { sys::setrecursionlimit(Int(100)); });
    std::thread other([] {
        (void)enter([] {
            const auto wait_for = [](int n) { while (turn.load() != n) std::this_thread::yield(); };
            inside[0] = raised_at();
            turn = 1;
            wait_for(2);
            inside[1] = raised_at();   // lower
            turn = 3;
            wait_for(4);
            inside[2] = raised_at();   // higher
        });
    });
    while (turn.load() != 1)
        std::this_thread::yield();
    (void)enter([] { sys::setrecursionlimit(Int(40)); });
    turn = 2;
    while (turn.load() != 3)
        std::this_thread::yield();
    (void)enter([] { sys::setrecursionlimit(Int(150)); });
    turn = 4;
    other.join();
    expect(allowed(inside[0], 100) && allowed(inside[1], 40) && allowed(inside[2], 150) && inside[1] < inside[0] && inside[0] < inside[2],
           "a limit set by another thread meanwhile");
    // the thread is gone: nothing of it is left to reach
    (void)enter([] { sys::setrecursionlimit(Int(2000000000)); });
}
#endif

#if defined(__linux__) && !defined(__SANITIZE_ADDRESS__)
#if defined(__has_feature)
#if __has_feature(address_sanitizer) || __has_feature(thread_sanitizer)
#define NO_FIBER 1   // (they follow a switch of stacks only when told)
#endif
#endif
#endif
#if defined(__linux__) && !defined(NO_FIBER) && !defined(__SANITIZE_ADDRESS__) && !defined(__SANITIZE_THREAD__)
ucontext_t host_side, fiber_side;
int fiber_depth = 0;

void in_fiber()
{
    fiber_depth = recursion_error();
    snakehead_set_stack(nullptr, 0);
}

// On a stack whose bounds nobody gave, which is taken to have 512 KiB below the entry; an entry inside another has what is
// left of them
int nested_depth = 0;
Int through_entries(Int n)
{
    static constexpr Function fn_{"through_entries", "rec.py", 1};
    SNK_FRAME(Int);
    SNK_ENTER();
    volatile char room[1024];
    room[static_cast<std::size_t>(n.value() % 1024)] = 1;
    nested_depth = static_cast<int>(n.value()) + 1;
    Outcome o = enter([&] { (void)through_entries(n + Int(room[static_cast<std::size_t>(n.value() % 1024)])); });
    if (o.raised != nullptr) {
        raise(o.raised);
        SNK_PASS();
    }
    return Int(0);
}
bool through_entries_raises(std::size_t down)
{
    Outcome o = enter([&] {
        volatile char* const some = static_cast<volatile char*>(__builtin_alloca(down));
        some[0] = 1;
        (void)through_entries(Int(0));
        some[0] = 2;
    });
    return o.raised != nullptr && descriptor_of(o.raised) == &RecursionError::descriptor && nested_depth > 20 && nested_depth <= 512;
}
int unknown_depth = 0;
void in_unknown()
{
    unknown_depth = recursion_error();
    // (each time from some bytes further below the outermost entry: the last one there is room for may begin above or under what that
    // one allowed)
    int errors = 0;
    for (std::size_t down = 16; down <= 2048; down += 16)
        errors += through_entries_raises(down) ? 1 : 0;
    expect(errors == 128, "RecursionError through entries on a stack not known");
}

void own_stack()
{
#if defined(SNAKEHEAD_GC_MINI)
    // The mini collector's Linux port scans from the stack pointer to the top of the thread's own
    // stack: a collection on another stack reads what lies between. Without the stress mode none
    // comes here.
    if (std::getenv("SNAKEHEAD_GC_MINI_STRESS") != nullptr) {
        std::printf("skipped: a stack the host made, where the mini collector cannot collect on Linux\n");
        return;
    }
#endif
    std::vector<char> stack(512 << 10);
    const auto run = [&](void (*f)()) {
        getcontext(&fiber_side);
        fiber_side.uc_stack.ss_sp = stack.data();
        fiber_side.uc_stack.ss_size = stack.size();
        fiber_side.uc_link = &host_side;
        makecontext(&fiber_side, f, 0);
        swapcontext(&host_side, &fiber_side);
    };
    snakehead_set_stack(stack.data(), stack.size());
    run(&in_fiber);
    expect(fiber_depth > 20 && fiber_depth < 512, "RecursionError before the host's own stack is used");
    stack.resize(4 << 20);
    run(&in_unknown);
    expect(unknown_depth > 20 && unknown_depth <= 512, "without snakehead_set_stack 512 KiB are used");
    expect(nested_depth > 20 && nested_depth <= 512, "and no more by entries inside one another");
    expect(recursion_error() > 1000, "the thread's own stack again");
}
#else
void own_stack() {}
#endif

}  // namespace

int main()
{
    first_thread();
#if !defined(_WIN32)
    small_thread();
    limit_set_meanwhile();
#endif
    own_stack();
    if (failures == 0)
        std::printf("ok\n");
    return failures == 0 ? 0 : 1;
}

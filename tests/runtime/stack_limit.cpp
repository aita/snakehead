// SPDX-License-Identifier: MIT
// The recursion limit and the native stack (SPEC.md 4.3): a limit beyond what the stack holds ends
// in RecursionError, on the first thread, on a thread with a small stack and on a stack the host
// made (snakehead_set_stack); the limit is the process's; sys.setrecursionlimit's errors.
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

// An activation of about a kilobyte
Int down(Int n)
{
    static constexpr Function fn_{"down", "rec.py", 1};
    SNK_FRAME(Int);
    SNK_ENTER();
    volatile char room[1024];
    const auto at = static_cast<std::size_t>(n.value() % 1024);   // (so that all of it is kept)
    room[at] = 1;
    deepest = static_cast<int>(depth_of(ctx()));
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

template <class E>
bool refused(Int n, const char* message)
{
    Outcome o = enter([&] { sys::setrecursionlimit(n); });
    return o.raised != nullptr && descriptor_of(o.raised) == &E::descriptor && exception_str(o.raised).text() == message;
}

void first_thread()
{
    expect(recursion_error() == static_cast<int>(default_depth_limit), "the default limit");
    expect(refused<ValueError>(Int(0), "recursion limit must be greater or equal than 1"), "a limit of 0");
    expect(refused<OverflowError>(Int(std::int64_t{1} << 31), "Python int too large to convert to C int"), "past a C int");
    expect(sys::getrecursionlimit().value() == static_cast<std::int64_t>(default_depth_limit), "a refused limit changes nothing");
    expect(static_cast<bool>(enter([] { sys::setrecursionlimit(Int(100)); })), "a limit of 100");
    expect(recursion_error() == 100, "a lower limit");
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
    expect(inside[0] == 100 && inside[1] == 40 && inside[2] == 150, "a limit set by another thread meanwhile");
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
bool unguarded = false;

void in_fiber()
{
    fiber_depth = recursion_error();
    snakehead_set_stack(nullptr, 0);
    Outcome o = enter([] { unguarded = ctx().stack_low == 0; });
    expect(static_cast<bool>(o), "an entry on a stack whose bounds are not known");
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
    getcontext(&fiber_side);
    fiber_side.uc_stack.ss_sp = stack.data();
    fiber_side.uc_stack.ss_size = stack.size();
    fiber_side.uc_link = &host_side;
    makecontext(&fiber_side, &in_fiber, 0);
    snakehead_set_stack(stack.data(), stack.size());
    swapcontext(&host_side, &fiber_side);
    expect(fiber_depth > 20 && fiber_depth < 512, "RecursionError before the host's own stack is used");
    expect(unguarded, "without snakehead_set_stack the depth alone is tested there");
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

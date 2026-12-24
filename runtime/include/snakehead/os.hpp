// SPDX-License-Identifier: MIT
// What the runtime takes from the system that a microcontroller's C++ library lacks: a mutex.
// With SNAKEHEAD_MCU (a bare-metal target: FreeRTOS on a microcontroller,
// docs/design/microcontroller.md) it is the board port's, through the C hooks below (none
// defined: one task runs script code, and it does nothing); elsewhere it is std::mutex.
#ifndef SNAKEHEAD_OS_HPP
#define SNAKEHEAD_OS_HPP

#include <mutex>

#if defined(SNAKEHEAD_MCU)
extern "C" {
// The board port's mutexes (FreeRTOS: xSemaphoreCreateMutex). Weak: a port without tasks
// defines none.
void* snakehead_mcu_mutex_new(void) __attribute__((weak));
void snakehead_mcu_mutex_lock(void* m) __attribute__((weak));
void snakehead_mcu_mutex_unlock(void* m) __attribute__((weak));
}
#endif

namespace snakehead::os {

#if defined(SNAKEHEAD_MCU)
// Made at its first lock (a static one is constant-initialized, with no constructor to run).
class mutex {
public:
    constexpr mutex() noexcept = default;
    mutex(const mutex&) = delete;
    mutex& operator=(const mutex&) = delete;
    void lock() noexcept
    {
        if (snakehead_mcu_mutex_new == nullptr)
            return;
        if (h_ == nullptr)
            h_ = snakehead_mcu_mutex_new();
        snakehead_mcu_mutex_lock(h_);
    }
    bool try_lock() noexcept   // (the port has none that does not wait)
    {
        lock();
        return true;
    }
    void unlock() noexcept
    {
        if (h_ != nullptr)
            snakehead_mcu_mutex_unlock(h_);
    }

private:
    void* h_ = nullptr;
};
#else
using mutex = std::mutex;
#endif

}  // namespace snakehead::os

#endif

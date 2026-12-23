// SPDX-License-Identifier: MIT
// The runtime and the mini collector over FreeRTOS (snakehead_freertos.h).
#include "snakehead_freertos.h"

#include "FreeRTOS.h"
#include "semphr.h"
#include "task.h"

#include "snakehead/gc/mini.hpp"
#include "snakehead/snakehead.hpp"

// The program's entry: the generated main, renamed (-Dmain=snakehead_program_main), a C++ function.
int snakehead_program_main(int argc, char **argv);

namespace {

bool scheduler_running() { return xTaskGetSchedulerState() != taskSCHEDULER_NOT_STARTED; }

// The collector's lock: allocations and collections of the program's tasks, one at a time.
SemaphoreHandle_t gc_lock = nullptr;

void gc_lock_take() noexcept
{
    if (gc_lock != nullptr && scheduler_running())
        xSemaphoreTakeRecursive(gc_lock, portMAX_DELAY);
}

void gc_lock_give() noexcept
{
    if (gc_lock != nullptr && scheduler_running())
        xSemaphoreGiveRecursive(gc_lock);
}

// A collection runs with the scheduler suspended: no other task runs until it ends, and every
// other task's registers are on its stack, which the board's ranges hold. With FreeRTOS's SMP
// (RP2040's two cores) that stops only this core's tasks: the program's tasks stay on one core
// (docs/design/microcontroller.md, "Two cores").
void stop_world() noexcept
{
    if (scheduler_running())
        vTaskSuspendAll();
}

void start_world() noexcept
{
    if (scheduler_running())
        xTaskResumeAll();
}

std::uint64_t micros() noexcept { return snakehead_board_micros(); }

// The program task's stack, as far as the program may use it: its lowest address, taken from
// the task function's own frame (near the top) less the task's size, and a little above it for
// what is above that frame (snakehead_stack_left)
std::size_t program_stack_bytes = 0;
char *program_stack_floor = nullptr;
char *program_stack_top = nullptr;

void program_task(void *)
{
    char top;
    program_stack_top = &top;
    program_stack_floor = &top - program_stack_bytes + 256;
#if !defined(__linux__)   // (the POSIX simulator's tasks are threads, whose stacks the runtime finds)
    // the recursion guard tests this stack: a RecursionError before its last quarter is used
    snakehead::set_stack(program_stack_floor, static_cast<std::size_t>(&top - program_stack_floor));
#endif
    static char name[] = "main";
    static char *argv[] = {name, nullptr};
    const int status = snakehead_program_main(1, argv);
    snakehead_board_exit(status);
    vTaskDelete(nullptr);
}

}  // namespace

extern "C" {

// The runtime's mutexes (snakehead/os.hpp).
void *snakehead_mcu_mutex_new(void) { return xSemaphoreCreateRecursiveMutex(); }

void snakehead_mcu_mutex_lock(void *m)
{
    if (scheduler_running())
        xSemaphoreTakeRecursive(static_cast<SemaphoreHandle_t>(m), portMAX_DELAY);
}

void snakehead_mcu_mutex_unlock(void *m)
{
    if (scheduler_running())
        xSemaphoreGiveRecursive(static_cast<SemaphoreHandle_t>(m));
}

size_t snakehead_stack_left(void)
{
    char here;
    if (program_stack_floor == nullptr || &here < program_stack_floor - 256 || &here > program_stack_top)
        return SIZE_MAX;   // another task's stack (or the POSIX simulator's threads): not known
    return &here > program_stack_floor ? static_cast<size_t>(&here - program_stack_floor) : 0;
}

void snakehead_freertos_main(uint32_t stack_words)
{
    program_stack_bytes = static_cast<std::size_t>(stack_words) * sizeof(StackType_t);
    gc_lock = xSemaphoreCreateRecursiveMutex();
    snakehead::gc::mini::Port port;
    port.lock = gc_lock_take;
    port.unlock = gc_lock_give;
    port.stop_world = stop_world;
    port.start_world = start_world;
#if !defined(__linux__)
    port.add_ranges = [](void (*add)(const void *, const void *)) noexcept { snakehead_board_ranges(add); };
#endif   // (the POSIX simulator: the collector scans a Linux host's ranges itself)
    port.micros = micros;
    snakehead::gc::mini::set_port(port);
    xTaskCreate(program_task, "snakehead", stack_words, nullptr, tskIDLE_PRIORITY + 1, nullptr);
    vTaskStartScheduler();
    for (;;) {
    }
}

void vApplicationMallocFailedHook(void)
{
    static const char text[] = "fatal: FreeRTOS's heap is exhausted\n";
    snakehead_board_write(text, sizeof text - 1);
    snakehead_board_exit(1);
}

void vApplicationStackOverflowHook(TaskHandle_t, char *task)
{
    static const char text[] = "fatal: a task's stack overflowed: ";
    snakehead_board_write(text, sizeof text - 1);
    size_t n = 0;
    while (task[n] != '\0')
        n++;
    snakehead_board_write(task, n);
    snakehead_board_write("\n", 1);
    snakehead_board_exit(1);
}

}  // extern "C"

extern "C" void snakehead_os_sleep_micros(uint64_t us)
{
    const uint64_t until = snakehead_board_micros() + us;
    const uint64_t tick_us = 1000000u / configTICK_RATE_HZ;
    if (us >= tick_us && xTaskGetSchedulerState() == taskSCHEDULER_RUNNING)
        vTaskDelay(static_cast<TickType_t>(us / tick_us));
    while (snakehead_board_micros() < until) {
    }
}

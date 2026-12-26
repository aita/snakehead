// SPDX-License-Identifier: MIT
// An experiment (docs/design/mobile.md): a program's main() on an app's first thread, its output in the log.
#include <android/log.h>
#include <android/native_activity.h>
#include <pthread.h>
#include <stdlib.h>
#include <string>
#include <unistd.h>

extern "C" int program_main(int argc, char** argv) __asm__("main");

static int from_program = -1;
static void* to_log(void*)
{
    std::string line;
    char part[512];
    for (ssize_t n; (n = read(from_program, part, sizeof part)) > 0;)
        for (ssize_t i = 0; i < n; i++)
            if (part[i] != '\n')
                line += part[i];
            else {
                __android_log_write(ANDROID_LOG_INFO, "snakehead", line.c_str());
                line.clear();
            }
    return nullptr;
}

extern "C" __attribute__((visibility("default"))) void ANativeActivity_onCreate(ANativeActivity* activity, void*, size_t)
{
    int ends[2];
    if (pipe(ends) != 0)
        return;
    from_program = ends[0];
    dup2(ends[1], 1);
    dup2(ends[1], 2);
    pthread_t t;
    pthread_create(&t, nullptr, to_log, nullptr);
    if (activity->internalDataPath != nullptr) {
        (void)!chdir(activity->internalDataPath);
        setenv("HOME", activity->internalDataPath, 1);
    }
    char name[] = "app";
    char* argv[] = {name, nullptr};
    const int status = program_main(1, argv);
    usleep(200000);
    __android_log_print(ANDROID_LOG_INFO, "snakehead", "main returned %d", status);
}

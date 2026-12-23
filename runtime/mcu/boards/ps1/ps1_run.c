// SPDX-License-Identifier: MIT
// Runs a PS-X EXE in a PlayStation emulator given as a libretro core, without a window: the
// program's output, from its mailbox in RAM (ps1.h), on stdout, and its exit status as this
// process's.
//
//     ps1_run CORE.so SYSTEM_DIR PROGRAM.exe [--frames N] [--keys FILE] [--shot FRAME FILE.ppm]... [--stats]
//
// SYSTEM_DIR holds the system ROM under the names the core looks for (scph5500.bin, scph5501.bin,
// scph5502.bin): OpenBIOS, never a console's own. --frames: stops after N frames with status 124
// (default 36000). --keys: lines "FRAME MASK", the buttons held from that frame on, in the pad's
// own order (snakehead_console_buttons). --shot: the screen after that frame.
#include <libretro.h>

#include <dlfcn.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ps1.h"

enum { SHOTS = 32, KEYS = 4096 };

static const char *system_dir;
static uint32_t held;
static const void *picture;
static unsigned picture_width, picture_height;
static size_t picture_pitch;
static enum retro_pixel_format format = RETRO_PIXEL_FORMAT_0RGB1555;

static void on_log(enum retro_log_level level, const char *text, ...)
{
    if (level < RETRO_LOG_ERROR)
        return;
    va_list args;
    va_start(args, text);
    vfprintf(stderr, text, args);
    va_end(args);
}

static bool on_environment(unsigned command, void *data)
{
    switch (command) {
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
        *(const char **)data = system_dir;
        return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
        format = *(const enum retro_pixel_format *)data;
        return true;
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
        ((struct retro_log_callback *)data)->log = on_log;
        return true;
    case RETRO_ENVIRONMENT_GET_CAN_DUPE:
        *(bool *)data = true;
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
        *(bool *)data = false;
        return true;
    default:
        return false;
    }
}

static void on_picture(const void *data, unsigned width, unsigned height, size_t pitch)
{
    if (data != NULL)
        picture = data, picture_width = width, picture_height = height, picture_pitch = pitch;
}

static void on_sample(int16_t left, int16_t right) { (void)left, (void)right; }
static size_t on_samples(const int16_t *data, size_t frames) { return (void)data, frames; }
static void on_poll(void) {}

static int16_t on_input(unsigned port, unsigned device, unsigned index, unsigned id)
{
    /* libretro's buttons, by the pad's bits */
    static const int8_t bit[16] = {14, 15, 0, 3, 4, 6, 7, 5, 13, 12, 10, 11, 8, 9, 1, 2};
    (void)index;
    if (port != 0 || (device & RETRO_DEVICE_MASK) != RETRO_DEVICE_JOYPAD || id > 15)
        return 0;
    return (int16_t)(held >> bit[id] & 1u);
}

static void shot(const char *path)
{
    FILE *f = picture != NULL ? fopen(path, "wb") : NULL;
    if (f == NULL)
        return;
    fprintf(f, "P6\n%u %u\n255\n", picture_width, picture_height);
    for (unsigned y = 0; y < picture_height; y++) {
        const uint8_t *row = (const uint8_t *)picture + y * picture_pitch;
        for (unsigned x = 0; x < picture_width; x++) {
            uint32_t c;
            if (format == RETRO_PIXEL_FORMAT_XRGB8888) {
                c = ((const uint32_t *)row)[x];
            } else {
                const uint16_t v = ((const uint16_t *)row)[x];
                c = format == RETRO_PIXEL_FORMAT_RGB565
                        ? (uint32_t)(v >> 11) << 19 | (uint32_t)(v >> 5 & 63) << 10 | (uint32_t)(v & 31) << 3
                        : (uint32_t)(v >> 10 & 31) << 19 | (uint32_t)(v >> 5 & 31) << 11 | (uint32_t)(v & 31) << 3;
            }
            const unsigned char rgb[3] = {(unsigned char)(c >> 16), (unsigned char)(c >> 8), (unsigned char)c};
            fwrite(rgb, 1, 3, f);
        }
    }
    fclose(f);
}

/* The running program's mailbox in a range of memory, or null. */
static struct ps1_mailbox *find_mailbox(uint8_t *from, size_t size)
{
    static const uint32_t magic[4] = PS1_MAILBOX_MAGIC;
    for (size_t i = 0; i + sizeof(struct ps1_mailbox) <= size; i += 4) {
        struct ps1_mailbox *m = (struct ps1_mailbox *)(from + i);
        if (m->magic[0] == magic[0] && memcmp(m->magic, magic, sizeof magic) == 0 && m->started == PS1_MAILBOX_STARTED &&
            m->room == sizeof m->ring)
            return m;
    }
    return NULL;
}

/* The same in all this process may write, for a core that does not say where the console's RAM is. */
static struct ps1_mailbox *find_in_process(void)
{
    struct ps1_mailbox *m = NULL;
    char row[512];
    FILE *f = fopen("/proc/self/maps", "r");
    while (f != NULL && m == NULL && fgets(row, sizeof row, f) != NULL) {
        unsigned long lo, hi;
        char mode[5];
        if (sscanf(row, "%lx-%lx %4s", &lo, &hi, mode) == 3 && mode[0] == 'r' && mode[1] == 'w' && strstr(row, "[stack]") == NULL)
            m = find_mailbox((uint8_t *)lo, hi - lo);
    }
    if (f != NULL)
        fclose(f);
    return m;
}

static void drain(struct ps1_mailbox *m)
{
    m->attached = 1;
    while (m->read != m->written) {
        fputc(m->ring[m->read % m->room], stdout);
        m->read++;
    }
    fflush(stdout);
}

int main(int argc, char **argv)
{
    unsigned long frames = 36000, shot_at[SHOTS];
    const char *shot_to[SHOTS], *files[3] = {0};
    static struct { unsigned long frame; unsigned mask; } keys[KEYS];
    int shots = 0, nkeys = 0, next_key = 0, stats = 0, nfiles = 0;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--frames") == 0 && i + 1 < argc)
            frames = strtoul(argv[++i], NULL, 0);
        else if (strcmp(argv[i], "--shot") == 0 && i + 2 < argc && shots < SHOTS) {
            shot_at[shots] = strtoul(argv[++i], NULL, 0);
            shot_to[shots++] = argv[++i];
        } else if (strcmp(argv[i], "--keys") == 0 && i + 1 < argc) {
            FILE *f = fopen(argv[++i], "r");
            if (f == NULL) {
                perror(argv[i]);
                return 2;
            }
            while (nkeys < KEYS && fscanf(f, "%lu %i", &keys[nkeys].frame, (int *)&keys[nkeys].mask) == 2)
                nkeys++;
            fclose(f);
        } else if (strcmp(argv[i], "--stats") == 0)
            stats = 1;
        else if (nfiles < 3)
            files[nfiles++] = argv[i];
    }
    if (nfiles != 3) {
        fprintf(stderr, "usage: ps1_run CORE.so SYSTEM_DIR PROGRAM.exe [--frames N] [--keys FILE] [--shot FRAME FILE.ppm] [--stats]\n");
        return 2;
    }
    system_dir = files[1];
    void *core = dlopen(files[0], RTLD_NOW);
    if (core == NULL) {
        fprintf(stderr, "ps1_run: %s\n", dlerror());
        return 2;
    }
#define CORE(name) __typeof__(&retro_##name) name = (__typeof__(&retro_##name))dlsym(core, "retro_" #name)
    CORE(set_environment);
    CORE(set_video_refresh);
    CORE(set_audio_sample);
    CORE(set_audio_sample_batch);
    CORE(set_input_poll);
    CORE(set_input_state);
    CORE(init);
    CORE(load_game);
    CORE(run);
    CORE(get_memory_data);
    CORE(get_memory_size);
    CORE(set_controller_port_device);
    set_environment(on_environment);
    set_video_refresh(on_picture);
    set_audio_sample(on_sample);
    set_audio_sample_batch(on_samples);
    set_input_poll(on_poll);
    set_input_state(on_input);
    init();
    struct retro_game_info game = {.path = files[2]};
    if (!load_game(&game)) {
        fprintf(stderr, "ps1_run: the core does not load %s\n", files[2]);
        return 2;
    }
    set_controller_port_device(0, RETRO_DEVICE_JOYPAD);
    uint8_t *ram = get_memory_data(RETRO_MEMORY_SYSTEM_RAM);
    const size_t size = get_memory_size(RETRO_MEMORY_SYSTEM_RAM);
    struct ps1_mailbox *m = NULL;
    unsigned long n = 0;
    int status = 124;
    while (n < frames) {
        while (next_key < nkeys && keys[next_key].frame <= n)
            held = keys[next_key++].mask;
        run();
        n++;
        for (int i = 0; i < shots; i++)
            if (shot_at[i] == n)
                shot(shot_to[i]);
        if (m == NULL)
            m = ram != NULL ? find_mailbox(ram, size) : n % 10 == 0 ? find_in_process() : NULL;
        if (m == NULL)
            continue;
        drain(m);
        if (m->ended != 0) {
            status = (int)m->status;
            break;
        }
    }
    if (m == NULL)
        fprintf(stderr, "ps1_run: the program did not start\n");
    if (stats)
        fprintf(stderr, "ps1_run: %lu frames\n", n);
    fflush(stdout);
    _Exit(status);   /* (the core's own end is not needed) */
}

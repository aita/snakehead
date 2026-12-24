// SPDX-License-Identifier: MIT
// Runs a cartridge in mGBA's core (libmgba) without a window: the program's output, from the
// debug log, on stdout, and its exit status as this process's.
//
//     gba_run ROM.gba [--frames N] [--keys FILE] [--shot FRAME FILE.ppm]... [--stats] [--profile FILE]
//
// --frames: stops after N frames with status 124 (default 36000, ten minutes of the console).
// --keys: lines "FRAME MASK", the buttons held from that frame on (bits as the console's register
// numbers them, 1 for held). --shot: the screen after that frame. --stats: the frames run, on
// stderr. --profile: runs an instruction at a time (slower) and writes the cycles each address
// took, "ADDRESS CYCLES" a line, for runtime/mcu/cycles.py. The system ROM is mGBA's own replacement; no file of a console is read.
#include <mgba/core/config.h>
#include <mgba/core/core.h>
#include <mgba/core/log.h>
#include <mgba/core/timing.h>
#include <mgba/gba/core.h>
#include <mgba/internal/arm/arm.h>
#include <mgba-util/vfs.h>

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { WIDTH = 240, HEIGHT = 160, SHOTS = 32, KEYS = 4096 };

static int status = -1, errors;

static void on_log(struct mLogger *logger, int category, enum mLogLevel level, const char *format, va_list args)
{
    (void)logger;
    char text[1024];
    const char *id = mLogCategoryId(category);
    vsnprintf(text, sizeof text, format, args);
    if (id != NULL && strcmp(id, "gba.debug") == 0) {
        if (level == mLOG_WARN && strncmp(text, "exit ", 5) == 0) {
            status = atoi(text + 5);
            return;
        }
        fputs(text, stdout);
        if (level != mLOG_DEBUG)
            fputc('\n', stdout);
        fflush(stdout);
        return;
    }
    /* the program jumped where there is no code: it is lost, and would go on reporting it */
    if (level == mLOG_FATAL && status < 0) {
        fprintf(stderr, "gba_run: the program crashed: %s\n", text);
        status = 1;
    } else if ((level & (mLOG_ERROR | mLOG_GAME_ERROR)) && status < 0 && errors++ < 20) {
        fprintf(stderr, "mgba: %s\n", text);
    }
}

static void shot(const char *path, const color_t *pixels)
{
    FILE *f = fopen(path, "wb");
    if (f == NULL) {
        perror(path);
        return;
    }
    fprintf(f, "P6\n%d %d\n255\n", WIDTH, HEIGHT);
    for (int i = 0; i < WIDTH * HEIGHT; i++) {
        const uint32_t c = pixels[i];
        const unsigned char rgb[3] = {(unsigned char)c, (unsigned char)(c >> 8), (unsigned char)(c >> 16)};
        fwrite(rgb, 1, 3, f);
    }
    fclose(f);
}

/* the cycles by address: the cartridge's first 2 MiB and the fast RAM, by halfword; the rest */
static uint64_t in_rom[1u << 20], in_ram[1u << 14], elsewhere;

static void profile_frame(struct mCore *core)
{
    const struct ARMCore *cpu = core->cpu;
    const uint32_t frame = core->frameCounter(core);
    while (core->frameCounter(core) == frame && status < 0) {
        /* the program counter is two instructions ahead of the one to run next */
        const uint32_t pc = (uint32_t)cpu->gprs[15] - (cpu->executionMode == MODE_THUMB ? 2u : 4u);
        const uint32_t before = (uint32_t)mTimingCurrentTime(core->timing);
        core->step(core);
        const uint32_t took = (uint32_t)mTimingCurrentTime(core->timing) - before;
        if (pc - 0x08000000u < sizeof in_rom / sizeof *in_rom * 2)
            in_rom[(pc - 0x08000000u) / 2] += took;
        else if (pc - 0x03000000u < 0x8000u)
            in_ram[(pc - 0x03000000u) / 2] += took;
        else
            elsewhere += took;
    }
}

static void write_profile(const char *path)
{
    FILE *f = fopen(path, "w");
    if (f == NULL) {
        perror(path);
        return;
    }
    for (uint32_t i = 0; i < sizeof in_rom / sizeof *in_rom; i++)
        if (in_rom[i] != 0)
            fprintf(f, "%x %llu\n", 0x08000000u + 2 * i, (unsigned long long)in_rom[i]);
    for (uint32_t i = 0; i < sizeof in_ram / sizeof *in_ram; i++)
        if (in_ram[i] != 0)
            fprintf(f, "%x %llu\n", 0x03000000u + 2 * i, (unsigned long long)in_ram[i]);
    fprintf(f, "0 %llu\n", (unsigned long long)elsewhere);
    fclose(f);
}

int main(int argc, char **argv)
{
    const char *rom = NULL, *profile = NULL;
    unsigned long frames = 36000, shot_at[SHOTS];
    const char *shot_to[SHOTS];
    static struct { unsigned long frame; unsigned mask; } keys[KEYS];
    int shots = 0, nkeys = 0, next_key = 0, stats = 0;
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
        else if (strcmp(argv[i], "--profile") == 0 && i + 1 < argc)
            profile = argv[++i];
        else
            rom = argv[i];
    }
    if (rom == NULL) {
        fprintf(stderr, "usage: gba_run ROM.gba [--frames N] [--keys FILE] [--shot FRAME FILE.ppm] [--stats] [--profile FILE]\n");
        return 2;
    }
    static struct mLogger logger = {.log = on_log};
    mLogSetDefaultLogger(&logger);
    struct mCore *core = GBACoreCreate();
    if (core == NULL || !core->init(core))
        return 2;
    mCoreInitConfig(core, NULL);
    static color_t pixels[WIDTH * HEIGHT];
    core->setVideoBuffer(core, pixels, WIDTH);
    struct VFile *vf = VFileOpen(rom, O_RDONLY);
    if (vf == NULL || !core->loadROM(core, vf)) {
        fprintf(stderr, "gba_run: cannot load %s\n", rom);
        return 2;
    }
    core->reset(core);
    unsigned long n = 0;
    while (status < 0 && n < frames) {
        while (next_key < nkeys && keys[next_key].frame <= n)
            core->setKeys(core, keys[next_key++].mask);
        if (profile != NULL)
            profile_frame(core);
        else
            core->runFrame(core);
        n++;
        for (int i = 0; i < shots; i++)
            if (shot_at[i] == n)
                shot(shot_to[i], pixels);
    }
    if (profile != NULL)
        write_profile(profile);
    if (stats)
        fprintf(stderr, "gba_run: %lu frames\n", n);
    fflush(stdout);
    core->deinit(core);
    return status < 0 ? 124 : status;
}

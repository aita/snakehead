# The Raspberry Pi Pico (RP2040)

FreeRTOS (its RP2040 port, one core), the runtime with the mini collector, and either the
register VM's REPL or a program compiled to C++. docs/design/microcontroller.md has the design.

You need the Pico SDK (2.x) and the FreeRTOS kernel (V11, with `portable/ThirdParty/GCC/RP2040`),
`arm-none-eabi-gcc`, CMake and Ninja.

## The VM's REPL (the default)

```bash
cmake -S runtime/mcu/boards/pico -B build/pico -G Ninja -DPICO_SDK_PATH=$PICO_SDK_PATH -DFREERTOS_KERNEL_PATH=$FREERTOS_KERNEL_PATH -DPICO_SNAKEHEAD_UF2=ON
```

```bash
cmake --build build/pico
```

Copy `build/pico/snakehead_pico.uf2` to the Pico in BOOTSEL mode (or flash the `.elf` with a
debug probe). Without `-DPICO_SNAKEHEAD_UF2=ON` only the `.elf` is made: the `.uf2` needs
picotool, which the SDK fetches or finds.

stdio is UART0: GP0 (TX) and GP1 (RX), 115200 baud, 8N1, no CR/LF translation (the REPL's
protocol is binary). With a USB serial adapter or the Debug Probe's UART on /dev/ttyACM0:

```bash
stty -F /dev/ttyACM0 115200 raw -echo
```

```bash
snakehead repl --device "socat - /dev/ttyACM0,raw,echo=0"
```

The device prints `snakehead vm: 512 registers` when it starts; each chunk you type is compiled
on the host and runs on the Pico, which keeps the definitions and the globals.

### The VM's options

`-DSNAKEHEAD_VM_PROFILE=mcu` (the default) reads an image where it is, keeps no caches and runs
the dispatch loop from SRAM (24 KiB of it, out of the 16 KiB XIP cache's way);
`-DSNAKEHEAD_VM_PROFILE=mcu-fast` copies each image into RAM and quickens it. More options go in
`-DSNAKEHEAD_VM_OPTIONS="--caches on --hot-sram off"` (runtime/vm/profiles.py; docs/build.md,
"The register VM's options"). The REPL's chunks arrive in RAM either way.

## A compiled program

```bash
snakehead emit cpp prog.py -o build/prog-gen
```

```bash
cmake -S runtime/mcu/boards/pico -B build/pico-prog -G Ninja -DSNAKEHEAD_GEN=$PWD/build/prog-gen -DPICO_SDK_PATH=$PICO_SDK_PATH -DFREERTOS_KERNEL_PATH=$FREERTOS_KERNEL_PATH
```

```bash
cmake --build build/pico-prog
```

The program's output goes to UART0; at its end the board prints `[exit STATUS]` and idles.

## Sizes (SDK 2.3, FreeRTOS V11, gcc 13.2, -Os)

| build | flash (text) | RAM (data + bss) |
|---|---|---|
| the VM's REPL | 351 KB | 183 KB: the collector's arena 128 KB, FreeRTOS's heap 40 KB |
| tests/vm/cases/classes.py compiled to C++ | 293 KB | 178 KB |

Of the RP2040's 264 KB of RAM about 80 KB stays free for the main stack, the C heap and the SDK.
`-DSNAKEHEAD_ARENA=BYTES` sets the arena. Both builds link; they have not been run on a Pico
here (no RP2040 emulator); the same code runs on QEMU's Cortex-M3 board (runtime/mcu/build.py).

## The RP2040's particulars

- The M0+ has no atomic read-modify-write: `pico_atomic` gives the `__atomic_*` functions the
  runtime's `std::atomic` calls.
- `thread_local` is the SDK's `global` mode: one task runs script code.
- The collector scans data and bss (FreeRTOS's heap, with the tasks' stacks), the C heap as far as
  `_sbrk(0)` and the main stack (board.c).

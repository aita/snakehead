# The PlayStation

A program compiled to C++, or the register VM with a program's image, as a PS-X EXE without an
operating system: one thread over [bare](../../bare). [docs/design/consoles.md](../../../../docs/design/consoles.md)
has the design and the measurements. An experiment: it has run in an emulator only.

## Building

The compiler is `mipsel-none-elf-g++` (MIPS I, software floats) with newlib, on `PATH`:
[toolchain.sh](toolchain.sh) builds one from Ubuntu's source packages.

```bash
python runtime/mcu/build.py prog.py --board ps1
```

writes `program.exe`. The header's text for a console's region is blank: a console checks a disc's
licence data, which is not here either.

## Running it

`--run` needs a libretro core of a PlayStation emulator (Ubuntu's `libretro-beetle-psx`, or the
one `SNAKEHEAD_PS1_CORE` names), libretro's header (`retroarch-dev`), and OpenBIOS, the open
source system ROM of the pcsx-redux project, in the directory `SNAKEHEAD_PS1_ROM` names, as
`scph5500.bin`, `scph5501.bin` and `scph5502.bin` (the names the core asks for). Never use a
console's own ROM. OpenBIOS is built outside this repository:

```bash
git clone https://github.com/pcsx-redux/nugget
```

```bash
make -C nugget/openbios BOOT_MODE=fast FORMAT=elf32-tradlittlemips ASFLAGS="-Wa,-I$PWD/nugget"
```

That core starts an executable by a jump it writes into the console's own ROM, at a place that
means nothing in OpenBIOS. Its loader is at 0xBF001000, in the expansion memory, so OpenBIOS is
changed before it is built: `runExp1PostHook()` (`openbios/pio/pio.c`) calls that address when the
word there is neither 0 nor 0xFFFFFFFF, and `boot()` (`openbios/main/main.c`) calls
`runExp1PostHook()` before `startShell(7)`.

The program's output goes to the ROM's TTY and to a ring in RAM (`ps1.h`), which `ps1_run` reads.
`ps1_run --keys FILE --shot FRAME FILE.ppm` holds buttons and takes pictures.

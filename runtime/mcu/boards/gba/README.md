# The Game Boy Advance

A program compiled to C++, or the register VM with a program's image, as a cartridge without an
operating system: one thread over [bare](../../bare). [docs/design/consoles.md](../../../../docs/design/consoles.md)
has the design and the measurements. An experiment: it has run in an emulator only.

It needs `arm-none-eabi-gcc` with newlib and libstdc++, and to run it libmgba's headers
(Ubuntu: `gcc-arm-none-eabi`, `libnewlib-arm-none-eabi`, `libstdc++-arm-none-eabi-newlib`,
`libmgba-dev`).

```bash
python runtime/mcu/build.py prog.py --board gba --run
```

writes `program.gba` and runs it in mGBA's core with mGBA's own replacement of the system ROM; no
console's ROM is needed or used. The header's logo area is blank: a console's own system ROM
refuses such a cartridge, so one for a console needs the logo filled by a tool from elsewhere.

`gba_run --keys FILE --shot FRAME FILE.ppm` holds buttons and takes pictures;
`gba_run --profile FILE` writes the cycles each address took, which
`python runtime/mcu/cycles.py program.elf FILE` shows by function.

A game: [games/gba/shooter.py](../../games/gba/shooter.py), against the host APIs `console` and
`gba` (runtime/mcu/host).

```bash
python runtime/mcu/build.py runtime/mcu/games/gba/shooter.py --board gba --arena 65536 --run
```

# A deferred renderer in typed Python

Some ten thousand objects, each a Python object that moves itself every frame, drawn by a modern
deferred renderer. All of it is typed Python compiled by Snakehead, on SDL 3's GPU API (Vulkan,
Direct3D 12, Metal) through `snakehead.ffi`; there is no C or C++ of the demo's own. The same
files run under CPython 3.14 with cffi and write the same picture. Everything on the screen is
made by code: no asset is loaded.

## Running it

It needs Snakehead ([docs/usage.md](../../docs/usage.md)), SDL 3.4 and a GPU with a current driver.

```bash
cd demos/deferred
python get_sdl.py                      # SDL into sdl3/: built (Linux, macOS) or downloaded (Windows)
snakehead build main.py --release
build/clang-18-linux-release/main.exe  # `build` prints the path; run it in this directory
```

On Ubuntu, `get_sdl.py` wants `git cmake build-essential libx11-dev libxext-dev libxrandr-dev
libxcursor-dev libxi-dev libxfixes-dev libxss-dev libxtst-dev libxkbcommon-dev`, and
`libwayland-dev` for Wayland. The program reads `shaders/` in the current directory
(`--shaders DIR` for another).

| Keys | |
|---|---|
| Space | the camera flies by itself, or is yours |
| W A S D, Q E, Shift | fly, down and up, faster |
| mouse, left button held | look round |
| 1 to 9, 0 | show albedo, normal, roughness and metal, emissive, distance, occlusion, motion, lights in each cluster, shadow maps; the picture again |
| F1 to F5 | shadows, occlusion, reflections, bloom, antialiasing: on and off |
| , . | lower or raise the sun |
| - = | darker, brighter |
| V, H, Escape | wait for the screen or not; the display; quit |

`--out DIR --frames N` renders without a window and writes the last frame as a PNG (`--every K`:
each K-th too); `--bench --frames N` prints the times below. `--size 1920x1080`, `--objects`,
`--lamps`, `--start SECONDS`, `--sun DEGREES`, `--exposure`, `--inspect 1..9`, `--off sorbt`,
`--hud` and `--debug` (SDL's checks and Vulkan's validation layers) go with either.

Under CPython: `pip install cffi setuptools`, `python sdl_build.py`, then
`LD_LIBRARY_PATH=sdl3/lib python main.py`.

## How a frame is made

| Pass | Draws | Format |
|---|---|---|
| shadow maps | four cascades of 2048 x 2048 | D32F array |
| G-buffer | albedo, metallic | RGBA8 sRGB |
| | normal (octahedral), roughness | RGBA16F |
| | emissive | R11G11B10F |
| | motion since the last frame | RG16F |
| | depth, reversed: 1 near, 0 infinitely far | D32F |
| occlusion, blur | from depth and normals | R8 |
| clusters (compute) | the lights that reach each of 16 x 9 x 24 blocks of the view | buffer |
| lighting | GGX sun and lamps, light of the sky, screen-space reflections, haze | RGBA16F |
| antialiasing | blended with the last frames along the motion | RGBA16F, two in turn |
| bloom | six sizes down, then up | R11G11B10F |
| tone mapping, display | a film-like curve, sRGB, dither | RGBA8 |

The sky is computed (single scattering in air, haze and ozone) into a cube map when the sun
moves, with the mirrored and matt versions the lighting reads.

**From Python to the GPU.** `Buffer.floats()` gives the memory SDL maps for the GPU to copy from,
as a `float *`. `Scene.write_transforms` writes each object's position, scale and quaternion
there: 32 bytes an object, no list and no struct in between, and one upload. Culling writes the
numbers of the objects each view draws, the nearest first, into a second mapped buffer; it is a
per-instance vertex attribute, so each mesh is one instanced draw. The last frame's transforms
stay bound beside this frame's, which gives the motion of every object at no further cost.

| File | |
|---|---|
| `scene.py` | the objects and how they move, the lamps, what is written for the GPU |
| `renderer.py` | the passes in order, culling, the cascades |
| `environment.py`, `passes.py` | the sky's cube maps; one full-screen pass, one mesh pass |
| `gpu.py`, `sdl_build.py` | the layer over SDL; the C declarations |
| `vecmath.py`, `mesh.py`, `camera.py`, `hud.py`, `times.py` | the maths, the meshes, the camera, the display, the clock |
| `main.py` | the command line, the window, the keys |

## The Python of a frame, timed

`--bench --size 64x36 --off s`, 10,001 objects and 401 lamps, in milliseconds, medians (the
slowest frame in brackets). A virtual machine of 4 cores without a GPU, where a software Vulkan
shares the caches, so the ratios say more than the numbers. Animation, writing, culling for five
views and sorting, and recording the commands:

| | animate | write | cull | record | frame |
|---|---|---|---|---|---|
| Snakehead, release (clang 18) | 1.55 | 0.46 | 1.38 | 0.18 | **3.6** (5.2) |
| Snakehead, dev | 2.33 | 2.31 | 8.17 | 0.22 | **13.1** (20.0) |
| CPython 3.14.6, cffi 2.1 | 25.6 | 5.1 | 21.8 | 0.25 | **53.7** (87.4) |

`Scene.update` allocates nothing (`snakehead check main.py --report=effects`). A whole frame allocates
about 140 KiB; the collector's steps took 0.1 ms at the median and 0.48 ms at the longest, 0.07 ms
a frame on average, timed in a changed copy of the runtime. The register VM does not support
`snakehead.ffi`; `Scene.update` without it took 12.9 ms there and 18.4 ms on CPython.

## The shaders

`shaders/*.vert`, `*.frag` and `*.comp` are GLSL. `python build_shaders.py` compiles them with
glslang to SPIR-V and, through [SDL_shadercross](https://github.com/libsdl-org/SDL_shadercross)
and DXC, to MSL and DXIL; the results are committed, so running the demo needs none of these.

## What has been tested

Linux with Mesa's software Vulkan (lavapipe), in a window and without, Vulkan's validation layers
silent. Not yet: a real GPU, Windows (Direct3D 12) and macOS (Metal). Their shaders compile, and
have never run.

## Licence

MIT, as Snakehead; no engine's code is in it. SDL is under the zlib licence and is fetched, not
kept here. The constants of the tone curve were published by Krzysztof Narkowicz.

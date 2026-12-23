# SPDX-License-Identifier: MIT
"""A deferred renderer in typed Python, on SDL's GPU API (README.md)."""

import sys
import time

from _sdl import ffi, lib
from camera import Camera
from gpu import Gpu
from renderer import Renderer, Settings
from scene import Scene


class Options:
    """The command line."""

    def __init__(self, arguments: list[str]) -> None:
        self.frames = 0  # 0: until the window is closed
        self.out = ""  # a directory for pictures: no window
        self.every = 0  # a picture every so many frames (0: the last only)
        self.start = 0.0  # the scene's time at the first frame
        self.width = 1280
        self.height = 720
        self.objects = 10000
        self.lamps = 400
        self.shaders = "shaders"
        self.debug = False
        i = 0
        while i < len(arguments):
            name = arguments[i]
            if name == "--debug":
                self.debug = True
                i += 1
                continue
            if i + 1 == len(arguments):
                raise ValueError(f"{name}: unknown, or its value is missing")
            value = arguments[i + 1]
            if name == "--frames":
                self.frames = int(value)
            elif name == "--out":
                self.out = value
            elif name == "--every":
                self.every = int(value)
            elif name == "--start":
                self.start = float(value)
            elif name == "--size":
                sides = value.split("x")
                self.width, self.height = int(sides[0]), int(sides[1])
            elif name == "--objects":
                self.objects = int(value)
            elif name == "--lamps":
                self.lamps = int(value)
            elif name == "--shaders":
                self.shaders = value
            else:
                raise ValueError(f"{name}: unknown option")
            i += 2


def render_pictures(gpu: Gpu, options: Options, scene: Scene, renderer: Renderer) -> None:
    """The headless mode: frames 1/60 s apart, written as PNG files."""
    lib.SDL_CreateDirectory(options.out.encode())
    camera, settings = Camera(), Settings()
    count = max(options.frames, 1)
    for i in range(count):
        t = options.start + i / 60.0
        scene.update(t)
        camera.fly(t)
        gpu.finish(renderer.render(camera, settings, t))
        if i == count - 1 or (options.every > 0 and i % options.every == 0):
            path = f"{options.out}/frame{i:04}.png"
            gpu.save(renderer.targets.picture, path)
            print("wrote", path)


def run_window(gpu: Gpu, options: Options, scene: Scene, renderer: Renderer) -> None:
    camera, settings = Camera(), Settings()
    event = ffi.new("SDL_Event *")
    begin = time.perf_counter()
    frame = 0
    running = True
    while running:
        while lib.SDL_PollEvent(event):
            if event.type == lib.SDL_EVENT_QUIT:
                running = False
        t = options.start + time.perf_counter() - begin
        scene.update(t)
        camera.fly(t)
        commands = renderer.render(camera, settings, t)
        gpu.present(commands, renderer.targets.picture)
        gpu.submit(commands)
        frame += 1
        if frame == options.frames:
            running = False


def main() -> None:
    options = Options(sys.argv[1:])
    gpu = Gpu(options.width, options.height, options.out != "", options.debug)
    gpu.shader_dir = options.shaders
    scene = Scene(options.objects, options.lamps)
    renderer = Renderer(gpu, scene, options.width, options.height)
    print(f"{gpu.driver}: {len(scene.things)} objects, {len(scene.lamps)} lamps")
    if options.out:
        render_pictures(gpu, options, scene, renderer)
    else:
        run_window(gpu, options, scene, renderer)
    gpu.close()


if __name__ == "__main__":
    main()

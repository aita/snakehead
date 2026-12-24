# SPDX-License-Identifier: MIT
"""A deferred renderer in typed Python, on SDL's GPU API (README.md)."""

import sys
import time

from _sdl import ffi, lib
from camera import Camera
from gpu import Gpu
from hud import ACCENT, DIM, SHADE, WHITE, Hud
from renderer import Renderer, Settings
from scene import Scene
from times import PARTS, Times

INSPECT = [
    "", "albedo", "normal", "roughness, metal", "emissive", "distance", "occlusion", "motion",
    "lights a cluster", "shadow maps",
]  # fmt: skip
FLIGHT = [ord(c) for c in "wasdqe"]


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
        self.sun = 4.0  # degrees above the horizon
        self.inspect = 0
        self.off = ""
        self.exposure = 0.55
        self.shaders = "shaders"
        self.debug = False  # SDL's checks, and Vulkan's validation layers if installed
        self.bench = False  # headless: print the times of each frame's Python
        self.show = False  # the display in headless pictures
        i = 0
        while i < len(arguments):
            name = arguments[i]
            if name in ("--debug", "--bench", "--hud"):
                self.debug = self.debug or name == "--debug"
                self.bench = self.bench or name == "--bench"
                self.show = self.show or name == "--hud"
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
            elif name == "--sun":
                self.sun = float(value)
            elif name == "--inspect":
                self.inspect = int(value)
            elif name == "--off":
                self.off = value  # letters: s, o, r, b, t, as the keys
            elif name == "--exposure":
                self.exposure = float(value)
            elif name == "--shaders":
                self.shaders = value
            else:
                raise ValueError(f"{name}: unknown option")
            i += 2

    def apply(self, settings: Settings) -> None:
        settings.exposure = self.exposure
        settings.inspect = self.inspect
        for letter in self.off:
            switch(settings, letter)


def switch(settings: Settings, letter: str) -> None:
    """Turns one of the effects on or off."""
    if letter == "s":
        settings.shadows = not settings.shadows
    elif letter == "o":
        settings.occlusion = not settings.occlusion
    elif letter == "r":
        settings.reflections = not settings.reflections
    elif letter == "b":
        settings.bloom = not settings.bloom
    elif letter == "t":
        settings.antialiasing = not settings.antialiasing


class Show:
    """The picture's display: the times and the settings."""

    def __init__(self, hud: Hud) -> None:
        self.hud = hud
        self.on = True
        self.frames: list[float] = [0.0] * 120  # the last frames' lengths, in milliseconds
        self.next = 0

    def frame(self, milliseconds: float) -> None:
        self.frames[self.next] = milliseconds
        self.next = (self.next + 1) % len(self.frames)

    def write(self, gpu: Gpu, renderer: Renderer, settings: Settings, times: Times) -> None:
        hud = self.hud
        hud.begin()
        if not self.on:
            return
        s = float(hud.size)
        line = 10.0 * s
        x, y = 8.0 * s, 8.0 * s
        timed = [f for f in self.frames if f > 0.0]
        mean = sum(timed, 0.0) / max(len(timed), 1)
        hud.bar(x - 4.0 * s, y - 4.0 * s, 252.0 * s, 9.0 * line + 2.0 * s, SHADE)
        rate = 1000.0 / mean if mean > 0.0 else 0.0
        hud.text(x, y, f"Snakehead / {gpu.driver}", ACCENT)
        hud.text(x, y + line, f"{mean:.1f} ms a frame = {rate:.0f} a second")
        hud.text(x, y + 2.0 * line, f"Python {times.total():.2f} ms", ACCENT)
        for i, part in enumerate(PARTS):
            column = x + 126.0 * s * (i % 2)
            hud.text(column, y + (3.0 + i // 2) * line, f"{part} {times.now[part]:.2f}", DIM)
        drawn = renderer.views[0].total
        hud.text(x, y + 5.0 * line, f"{drawn} of {len(renderer.scene.things)} objects seen", DIM)
        effects = [
            ("shadow", settings.shadows),
            ("occl", settings.occlusion),
            ("refl", settings.reflections),
            ("bloom", settings.bloom),
            ("taa", settings.antialiasing),
        ]
        column = x
        for name, on in effects:
            hud.text(column, y + 6.0 * line, name, WHITE if on else 0xFF605850)
            column += (len(name) + 1) * 6.0 * s
        if settings.inspect > 0:
            hud.text(x + 126.0 * s, y, INSPECT[settings.inspect])
        for i in range(len(self.frames)):  # the last two seconds, 20 ms to the top
            tall = min(self.frames[(self.next + i) % len(self.frames)], 20.0) * 0.75 * s
            hud.bar(x + i * 2.0 * s, y + 8.7 * line - tall, 1.5 * s, tall, ACCENT)


class Pilot:
    """Turns the events of the mouse and the keys into the camera's flight and the settings."""

    def __init__(self, camera: Camera, settings: Settings, show: Show, sun: float) -> None:
        self.camera = camera
        self.settings = settings
        self.show = show
        self.held: set[int] = set()
        self.by_hand = False
        self.vsync = True
        self.sun = sun
        self.quit = False

    def key(self, key: int, renderer: Renderer) -> None:
        settings = self.settings
        if key == lib.SDLK_ESCAPE:
            self.quit = True
        elif key == lib.SDLK_SPACE:
            self.by_hand = not self.by_hand
        elif ord("0") <= key <= ord("9"):
            settings.inspect = key - ord("0")
        elif key == ord("h"):
            self.show.on = not self.show.on
        elif key == ord("v"):
            self.vsync = not self.vsync
            renderer.gpu.set_vsync(self.vsync)
        elif key == ord("-"):
            settings.exposure *= 0.9
        elif key == ord("="):
            settings.exposure /= 0.9
        elif key == ord(",") or key == ord("."):
            self.sun = max(0.5, min(80.0, self.sun * (1.15 if key == ord(".") else 1.0 / 1.15)))
            renderer.set_sun(self.sun)
        elif lib.SDLK_F1 <= key <= lib.SDLK_F5:
            switch(settings, "sorbt"[key - lib.SDLK_F1])
        elif key in FLIGHT:
            self.by_hand = True

    def fly(self, t: float, dt: float) -> None:
        if not self.by_hand:
            self.camera.fly(t)
            return
        speed = 12.0 * dt * (4.0 if lib.SDLK_LSHIFT in self.held else 1.0)
        self.camera.move(
            self.axis("d", "a") * speed, self.axis("e", "q") * speed, self.axis("w", "s") * speed
        )

    def axis(self, more: str, less: str) -> float:
        return float(ord(more) in self.held) - float(ord(less) in self.held)


def render_pictures(gpu: Gpu, options: Options, scene: Scene, renderer: Renderer) -> None:
    """The headless mode: frames 1/60 s apart, written as PNG files or only timed."""
    if options.out:
        lib.SDL_CreateDirectory(options.out.encode())
    camera, settings, times = Camera(), Settings(), Times()
    options.apply(settings)
    show = Show(Hud(gpu, renderer.targets.picture))
    show.on = options.show
    times.keep = options.bench
    count = max(options.frames, 1)
    last = time.perf_counter()
    for i in range(count):
        t = options.start + i / 60.0
        camera.fly(t)
        show.write(gpu, renderer, settings, times)
        times.start()
        scene.update(t)
        times.lap("animate")
        gpu.finish(renderer.render(camera, settings, t, show.hud, times))
        times.done()
        now = time.perf_counter()
        show.frame((now - last) * 1000.0)
        last = now
        if options.out and (i == count - 1 or (options.every > 0 and i % options.every == 0)):
            path = f"{options.out}/frame{i:04}.png"
            gpu.save(renderer.targets.picture, path)
            print("wrote", path)
    if options.bench:
        times.report(min(count // 10, 20))


def run_window(gpu: Gpu, options: Options, scene: Scene, renderer: Renderer) -> None:
    camera, settings, times = Camera(), Settings(), Times()
    options.apply(settings)
    show = Show(Hud(gpu, renderer.targets.picture))
    pilot = Pilot(camera, settings, show, options.sun)
    event = ffi.new("SDL_Event *")
    last = time.perf_counter()
    t = options.start
    frame = 0
    while not pilot.quit:
        while lib.SDL_PollEvent(event):
            kind = event.type
            if kind == lib.SDL_EVENT_QUIT:
                pilot.quit = True
            elif kind == lib.SDL_EVENT_KEY_DOWN:
                if not event.key.repeat:
                    pilot.held.add(event.key.key)
                    pilot.key(event.key.key, renderer)
            elif kind == lib.SDL_EVENT_KEY_UP:
                pilot.held.discard(event.key.key)
            elif kind == lib.SDL_EVENT_MOUSE_MOTION:
                if event.motion.state & lib.SDL_BUTTON_LMASK:
                    pilot.by_hand = True
                    lib.SDL_SetWindowRelativeMouseMode(gpu.window, True)
                    camera.turn(event.motion.xrel, event.motion.yrel)
            elif kind == lib.SDL_EVENT_MOUSE_BUTTON_UP:
                lib.SDL_SetWindowRelativeMouseMode(gpu.window, False)
        now = time.perf_counter()
        dt = now - last
        last = now
        t += dt
        show.frame(dt * 1000.0)
        pilot.fly(t, min(dt, 0.1))
        show.write(gpu, renderer, settings, times)
        times.start()
        scene.update(t)
        times.lap("animate")
        commands = renderer.render(camera, settings, t, show.hud, times)
        gpu.present(commands, renderer.targets.picture)
        gpu.submit(commands)
        frame += 1
        if frame == options.frames:
            pilot.quit = True


def main() -> None:
    options = Options(sys.argv[1:])
    headless = options.out != "" or options.bench
    gpu = Gpu(options.width, options.height, headless, options.debug)
    gpu.shader_dir = options.shaders
    scene = Scene(options.objects, options.lamps)
    renderer = Renderer(gpu, scene, options.width, options.height)
    renderer.set_sun(options.sun)
    print(f"{gpu.driver}: {len(scene.things)} objects, {len(scene.lamps)} lamps")
    if headless:
        render_pictures(gpu, options, scene, renderer)
    else:
        run_window(gpu, options, scene, renderer)
    gpu.close()


if __name__ == "__main__":
    main()

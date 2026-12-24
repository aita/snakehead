# SPDX-License-Identifier: MIT
"""The frame: what each pass reads and draws, and the culling that feeds them.

shadow maps -> G-buffer -> ambient occlusion -> clusters (compute) -> lighting
-> temporal antialiasing -> bloom -> tone mapping
"""

import math
from typing import Final

from _sdl import ffi, lib
from camera import FIELD_OF_VIEW, NEAR, Camera
from environment import Environment, sunlight
from gpu import (
    Commands,
    CopyPass,
    Floats,
    Gpu,
    PipelineOptions,
    RenderPass,
    Words,
    buffer_list,
)
from hud import Hud
from mesh import FLOATS_PER_VERTEX
from passes import MeshPass, ScreenPass, screen_pipeline
from scene import FLOATS_PER_LIGHT, FLOATS_PER_MATERIAL, FLOATS_PER_TRANSFORM, GROUND, Scene
from times import Times
from vecmath import Basis, Mat4, Vec3, Vec4, inverse_view, looking, perspective, view_matrix

FRAME_FLOATS: Final = 9 * 16 + 9 * 4  # shaders/frame.glsl
CLUSTERS_SIZE: Final = 16 * 9 * 24 * 64 * 4
CASCADE_ENDS = [11.0, 27.0, 62.0, 150.0]
VIEWS: Final = 1 + len(CASCADE_ENDS)  # the camera's, then each cascade's
SHADOW_SIZE: Final = 2048
SHADOW_BACK: Final = 40.0  # how far behind a cascade's sphere its depths begin
BLOOM_LEVELS: Final = 6


class Settings:
    """What the keys switch."""

    def __init__(self) -> None:
        self.exposure = 1.0
        self.shadows = True
        self.occlusion = True
        self.reflections = True
        self.bloom = True
        self.antialiasing = True
        self.inspect = 0  # a target shown instead of the picture (shaders/inspect.frag)


class View:
    """Which objects one view draws: a run of the index buffer for each mesh."""

    def __init__(self, base: int, meshes: int) -> None:
        self.base = base  # where the view's part of the index buffer begins
        self.first: list[int] = [0] * meshes
        self.count: list[int] = [0] * meshes
        self.total = 0


class Cascade:
    """The part of the view between two distances, as the sun sees it: a square map that covers
    the sphere round that part. The sphere's size never changes and its middle moves by whole
    texels, so the shadows' edges stand still while the camera moves."""

    def __init__(self, near: float, far: float, slope: float) -> None:
        """slope: how far a corner of the view leaves its axis, for each unit along it."""
        self.along = min((near + far) * 0.5 * (1.0 + slope * slope), far)
        self.radius = math.hypot(far - self.along, far * slope)
        self.far = far
        self.x = 0.0  # the middle, along the axes of the sun's view
        self.y = 0.0
        self.z = 0.0
        self.matrix = Mat4.identity()

    def texel(self) -> float:
        return 2.0 * self.radius / SHADOW_SIZE

    def follow(self, eye: Vec3, forward: Vec3, sun: Basis) -> None:
        middle = eye + forward * self.along
        step = self.texel()
        self.x = math.floor(middle.dot(sun.right) / step) * step
        self.y = math.floor(middle.dot(sun.up) / step) * step
        self.z = middle.dot(sun.forward)
        r, u, f = sun.right, sun.up, sun.forward
        k = 1.0 / self.radius
        depth = 1.0 / (2.0 * self.radius + SHADOW_BACK)
        start = self.z - self.radius - SHADOW_BACK
        self.matrix = Mat4(
            Vec4(r.x * k, u.x * k, f.x * depth, 0.0),
            Vec4(r.y * k, u.y * k, f.y * depth, 0.0),
            Vec4(r.z * k, u.z * k, f.z * depth, 0.0),
            Vec4(-self.x * k, -self.y * k, -start * depth, 1.0),
        )


class Targets:
    """The textures the passes draw to and read."""

    def __init__(self, gpu: Gpu, w: int, h: int) -> None:
        # the G-buffer
        self.albedo = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM_SRGB, w, h)
        self.normal = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT, w, h)
        self.emissive = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R11G11B10_UFLOAT, w, h)
        self.motion = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R16G16_FLOAT, w, h)
        self.depth = gpu.texture(
            lib.SDL_GPU_TEXTUREFORMAT_D32_FLOAT,
            w,
            h,
            lib.SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET | lib.SDL_GPU_TEXTUREUSAGE_SAMPLER,
        )
        self.light = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT, w, h)
        # the antialiased light of this frame and the last take turns
        half = lib.SDL_GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT
        self.history = [gpu.target(half, w, h), gpu.target(half, w, h)]
        self.occlusion = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R8_UNORM, w, h)
        self.open = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R8_UNORM, w, h)
        self.bloom = [
            gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R11G11B10_UFLOAT, max(w >> i, 1), max(h >> i, 1))
            for i in range(1, BLOOM_LEVELS + 1)
        ]
        self.shadows = gpu.texture(
            lib.SDL_GPU_TEXTUREFORMAT_D32_FLOAT,
            SHADOW_SIZE,
            SHADOW_SIZE,
            lib.SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET | lib.SDL_GPU_TEXTUREUSAGE_SAMPLER,
            lib.SDL_GPU_TEXTURETYPE_2D_ARRAY,
            layers=len(CASCADE_ENDS),
        )
        self.picture = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM, w, h)


class SceneBuffers:
    """The scene in the GPU's memory."""

    def __init__(self, gpu: Gpu, scene: Scene, views: int) -> None:
        n = len(scene.things)
        drawn = lib.SDL_GPU_BUFFERUSAGE_GRAPHICS_STORAGE_READ
        computed = lib.SDL_GPU_BUFFERUSAGE_COMPUTE_STORAGE_READ
        # this frame's transforms and the last one's take turns
        size = n * FLOATS_PER_TRANSFORM * 4
        self.transforms = [gpu.buffer(drawn, size), gpu.buffer(drawn, size)]
        self.materials = gpu.buffer(drawn, n * FLOATS_PER_MATERIAL * 4)
        self.lights = gpu.buffer(drawn | computed, len(scene.lamps) * FLOATS_PER_LIGHT * 4)
        self.clusters = gpu.buffer(
            drawn | lib.SDL_GPU_BUFFERUSAGE_COMPUTE_STORAGE_WRITE, CLUSTERS_SIZE
        )
        # the objects each view draws, and the meshes one after another
        self.visible = gpu.buffer(lib.SDL_GPU_BUFFERUSAGE_VERTEX, n * views * 4)
        floats = sum([len(m.vertices) for m in scene.meshes])
        self.vertices = gpu.buffer(lib.SDL_GPU_BUFFERUSAGE_VERTEX, floats * 4)
        corners = sum([len(m.indices) for m in scene.meshes])
        self.indices = gpu.buffer(lib.SDL_GPU_BUFFERUSAGE_INDEX, corners * 4)
        self.first_index: list[int] = []
        self.first_vertex: list[int] = []
        self.fill(gpu, scene)

    def fill(self, gpu: Gpu, scene: Scene) -> None:
        """What never changes: the meshes and the materials."""
        vertices, indices = self.vertices.floats(), self.indices.words()
        v = i = 0
        for mesh in scene.meshes:
            self.first_vertex.append(v // FLOATS_PER_VERTEX)
            self.first_index.append(i)
            for x in mesh.vertices:
                vertices[v] = x
                v += 1
            for k in mesh.indices:
                indices[i] = k
                i += 1
        scene.write_materials(self.materials.floats())
        commands = gpu.commands()
        copy = lib.SDL_BeginGPUCopyPass(commands)
        for buffer in [self.vertices, self.indices, self.materials]:
            buffer.upload(copy, buffer.size)
        lib.SDL_EndGPUCopyPass(copy)
        gpu.submit(commands)


class Renderer:
    def __init__(self, gpu: Gpu, scene: Scene, width: int, height: int) -> None:
        self.gpu = gpu
        self.scene = scene
        self.width = width
        self.height = height
        self.frame = 0
        self.scale_y = 1.0 / math.tan(FIELD_OF_VIEW * 0.5)
        self.scale_x = self.scale_y * height / width
        self.last_view_proj = Mat4.identity()
        self.sun = Vec3(0.0, 0.0, 0.0)
        self.sun_moved = True
        self.sun_color = Vec3(0.0, 0.0, 0.0)
        self.uniforms = ffi.new("float[]", FRAME_FLOATS)
        self.cascade_uniform = ffi.new("float[16]")
        slope = math.hypot(1.0 / self.scale_x, 1.0 / self.scale_y)
        starts = [NEAR] + CASCADE_ENDS[:-1]
        self.cascades = [Cascade(a, b, slope) for a, b in zip(starts, CASCADE_ENDS)]
        n = len(scene.things)
        self.views = [View(i * n, len(scene.meshes)) for i in range(VIEWS)]
        self.targets = Targets(gpu, width, height)
        self.buffers = SceneBuffers(gpu, scene, VIEWS)
        self.environment = Environment(gpu)

        t, sky = self.targets, self.environment
        nearest, linear = gpu.sampler(False), gpu.sampler(True)
        compare = gpu.sampler(True, compare=True)

        options = PipelineOptions([])
        options.meshes = options.depth = options.shadow = True
        shadow = gpu.pipeline(
            gpu.shader("shadow.vert", 0, 1, 1), gpu.shader("shadow.frag", 0, 0, 0), options
        )
        self.shadow_passes = [
            MeshPass(shadow, [], t.shadows, i, 1.0) for i in range(len(CASCADE_ENDS))
        ]

        surfaces = [t.albedo, t.normal, t.emissive, t.motion]
        options = PipelineOptions([x.form for x in surfaces])
        options.meshes = options.depth = True
        mesh = gpu.pipeline(
            gpu.shader("mesh.vert", 0, 2, 1), gpu.shader("mesh.frag", 0, 1, 1), options
        )
        self.mesh_pass = MeshPass(mesh, surfaces, t.depth, 0, 0.0)

        self.occlusion = ScreenPass(
            screen_pipeline(gpu, "occlusion.frag", t.occlusion.form, 2),
            [(t.normal, nearest), (t.depth, nearest)],
            [],
            t.occlusion,
        )
        self.occlusion_blur = ScreenPass(
            screen_pipeline(gpu, "occlusion_blur.frag", t.open.form, 2),
            [(t.occlusion, nearest), (t.depth, nearest)],
            [],
            t.open,
        )
        self.cluster_pipeline = gpu.compute("clusters.comp", 1, 1, 1, 16, 9, 1)

        # what reads or draws the history comes twice, for the even frames and the odd ones
        light = screen_pipeline(gpu, "lighting.frag", t.light.form, 11, 2)
        blend = screen_pipeline(gpu, "taa.frag", t.light.form, 4)
        down = screen_pipeline(gpu, "bloom_down.frag", t.bloom[0].form, 1)
        up = screen_pipeline(gpu, "bloom_up.frag", t.bloom[0].form, 1, blend="add")
        tone = screen_pipeline(gpu, "tone.frag", t.picture.form, 2)
        self.lighting: list[ScreenPass] = []
        self.antialiasing: list[ScreenPass] = []
        self.bloom_first: list[ScreenPass] = []
        self.tone: list[ScreenPass] = []
        for i in range(2):
            now, last = t.history[i], t.history[1 - i]
            reads = [(x, nearest) for x in [t.albedo, t.normal, t.emissive, t.depth, t.open]]
            reads.append((t.shadows, compare))
            for x in [sky.sky, sky.mirror, sky.matt, sky.reflectance, last]:
                reads.append((x, linear))
            buffers = [self.buffers.lights, self.buffers.clusters]
            self.lighting.append(ScreenPass(light, reads, buffers, t.light))
            reads = [(t.light, nearest), (last, linear), (t.motion, nearest), (t.depth, nearest)]
            self.antialiasing.append(ScreenPass(blend, reads, [], now))
            first = ScreenPass(down, [(now, linear)], [], t.bloom[0])
            first.values[0] = 1.0
            self.bloom_first.append(first)
            reads = [(now, linear), (t.bloom[0], linear)]
            self.tone.append(ScreenPass(tone, reads, [], t.picture))
        reads = [(x, nearest) for x in [t.albedo, t.normal, t.emissive, t.depth, t.open]]
        reads += [(t.motion, nearest), (t.shadows, nearest)]
        self.inspect = ScreenPass(
            screen_pipeline(gpu, "inspect.frag", t.picture.form, len(reads), 1),
            reads,
            [self.buffers.clusters],
            t.picture,
        )
        self.bloom_rest = [
            ScreenPass(down, [(t.bloom[i], linear)], [], t.bloom[i + 1])
            for i in range(BLOOM_LEVELS - 1)
        ]
        for i in range(BLOOM_LEVELS - 2, -1, -1):
            self.bloom_rest.append(
                ScreenPass(up, [(t.bloom[i + 1], linear)], [], t.bloom[i], keep=True)
            )

    def set_sun(self, elevation: float) -> None:
        """Puts the sun so many degrees above the horizon."""
        a = math.radians(elevation)
        self.sun = Vec3(-0.65 * math.cos(a), math.sin(a), -0.76 * math.cos(a)).normalized()
        self.sun_moved = True

    # --- each frame

    def cull(self, camera: Camera, out: Words) -> None:
        """Lists the objects the camera may see, the nearest first within each mesh, so that what
        they hide is not shaded."""
        scene, view = self.scene, self.views[0]
        things = scene.things
        basis = camera.basis()
        eye, right, up, forward = camera.eye, basis.right, basis.up, basis.forward
        sx, sy = self.scale_x, self.scale_y
        slack_x, slack_y = math.hypot(sx, 1.0), math.hypot(sy, 1.0)
        view.total = 0
        order: list[int] = []
        for mesh in range(len(scene.meshes)):
            size = scene.meshes[mesh].radius
            order.clear()
            for i in range(scene.first[mesh], scene.first[mesh + 1]):
                thing = things[i]
                d = thing.position - eye
                r = size * thing.scale
                along = d.dot(forward)
                if (
                    along > -r
                    and abs(d.dot(right)) * sx - along < r * slack_x
                    and abs(d.dot(up)) * sy - along < r * slack_y
                ):
                    # the distance in 1/16 units above, the object's number in the 20 bits below
                    order.append((int(max(along - r, 0.0) * 16.0) << 20) | i)
            order.sort()
            view.first[mesh] = view.base + view.total
            view.count[mesh] = len(order)
            for key in order:
                out[view.base + view.total] = key & 0xFFFFF
                view.total += 1

    def cull_shadows(self, out: Words) -> None:
        """Lists the objects whose shadow may fall into each cascade."""
        scene = self.scene
        sun = looking(self.sun * -1.0)
        things = scene.things
        right, up, forward = sun.right, sun.up, sun.forward
        for view in self.views[1:]:
            view.total = 0
        for mesh in range(len(scene.meshes)):
            size = scene.meshes[mesh].radius
            for view in self.views[1:]:
                view.first[mesh] = view.base + view.total
            if mesh != GROUND:
                for i in range(scene.first[mesh], scene.first[mesh + 1]):
                    thing = things[i]
                    p = thing.position
                    r = size * thing.scale
                    x, y, z = p.dot(right), p.dot(up), p.dot(forward)
                    for c in range(len(self.cascades)):
                        cascade = self.cascades[c]
                        reach = cascade.radius + r
                        if (
                            abs(x - cascade.x) < reach
                            and abs(y - cascade.y) < reach
                            and z - cascade.z < reach
                        ):
                            view = self.views[c + 1]
                            out[view.base + view.total] = i
                            view.total += 1
            for view in self.views[1:]:
                view.count[mesh] = view.base + view.total - view.first[mesh]

    def write_frame(self, camera: Camera, settings: Settings, t: float) -> None:
        """Fills the block that shaders/frame.glsl declares."""
        basis = camera.basis()
        view = view_matrix(camera.eye, basis)
        jitter_x = jitter_y = 0.0
        if settings.antialiasing:  # another point of the pixel each frame, sixteen in turn
            jitter_x = (halton(self.frame % 16 + 1, 2) * 2.0 - 1.0) / self.width
            jitter_y = (halton(self.frame % 16 + 1, 3) * 2.0 - 1.0) / self.height
        steady = perspective(self.scale_x, self.scale_y, NEAR, 0.0, 0.0) * view
        out = FrameWriter(self.uniforms)
        out.matrix(perspective(self.scale_x, self.scale_y, NEAR, jitter_x, jitter_y) * view)
        out.matrix(view)
        out.matrix(inverse_view(camera.eye, basis))
        out.matrix(steady)
        out.matrix(self.last_view_proj if self.frame > 0 else steady)
        c = self.cascades
        for cascade in c:
            cascade.follow(camera.eye, basis.forward, looking(self.sun * -1.0))
            out.matrix(cascade.matrix)
        out.row(c[0].far, c[1].far, c[2].far, c[3].far)
        out.row(c[0].texel(), c[1].texel(), c[2].texel(), c[3].texel())
        out.vector(camera.eye, NEAR)
        out.vector(self.sun, t)
        out.vector(self.sun_color, 0.0)
        out.row(float(self.width), float(self.height), 1.0 / self.width, 1.0 / self.height)
        out.row(self.scale_x, self.scale_y, jitter_x, jitter_y)
        history = 0.0 if self.frame == 0 else 2.0 if settings.antialiasing else 1.0
        out.row(float(len(self.scene.lamps)), float(self.frame), settings.exposure, history)
        out.row(
            1.0 if settings.shadows else 0.0,
            1.0 if settings.occlusion else 0.0,
            1.0 if settings.reflections else 0.0,
            1.0 if settings.bloom else 0.0,
        )
        self.last_view_proj = steady

    def upload(self, copy: CopyPass, camera: Camera, times: Times) -> None:
        """Culls and writes this frame's transforms, lights and lists into mapped memory."""
        scene = self.scene
        transforms = self.buffers.transforms[self.frame % 2]
        scene.write_transforms(transforms.floats())
        transforms.upload(copy, transforms.size)
        if self.frame == 0:  # (no last frame: everything stands still)
            last = self.buffers.transforms[1]
            scene.write_transforms(last.floats())
            last.upload(copy, last.size)
        scene.write_lights(self.buffers.lights.floats())
        self.buffers.lights.upload(copy, self.buffers.lights.size)
        times.lap("write")
        visible = self.buffers.visible.words()
        self.cull(camera, visible)
        self.cull_shadows(visible)
        last_view = self.views[len(self.views) - 1]
        self.buffers.visible.upload(copy, (last_view.base + last_view.total) * 4)
        times.lap("cull")

    def draw_meshes(self, p: RenderPass, view: View) -> None:
        lib.SDL_BindGPUVertexBuffers(
            p,
            0,
            ffi.new(
                "SDL_GPUBufferBinding[2]",
                [{"buffer": self.buffers.vertices.handle}, {"buffer": self.buffers.visible.handle}],
            ),
            2,
        )
        lib.SDL_BindGPUIndexBuffer(
            p,
            ffi.new("SDL_GPUBufferBinding *", {"buffer": self.buffers.indices.handle}),
            lib.SDL_GPU_INDEXELEMENTSIZE_32BIT,
        )
        now = self.frame % 2
        buffers = buffer_list([self.buffers.transforms[now], self.buffers.transforms[1 - now]])
        lib.SDL_BindGPUVertexStorageBuffers(p, 0, buffers, 2)
        for i, mesh in enumerate(self.scene.meshes):
            if view.count[i] > 0:
                lib.SDL_DrawGPUIndexedPrimitives(
                    p,
                    len(mesh.indices),
                    view.count[i],
                    self.buffers.first_index[i],
                    self.buffers.first_vertex[i],
                    view.first[i],
                )

    def draw_shadows(self, commands: Commands) -> None:
        for i, cascade in enumerate(self.cascades):
            FrameWriter(self.cascade_uniform).matrix(cascade.matrix)
            lib.SDL_PushGPUVertexUniformData(commands, 0, self.cascade_uniform, 64)
            p = self.shadow_passes[i].begin(commands)
            self.draw_meshes(p, self.views[i + 1])
            lib.SDL_EndGPURenderPass(p)

    def draw_gbuffer(self, commands: Commands) -> None:
        p = self.mesh_pass.begin(commands)
        lib.SDL_BindGPUFragmentStorageBuffers(p, 0, buffer_list([self.buffers.materials]), 1)
        self.draw_meshes(p, self.views[0])
        lib.SDL_EndGPURenderPass(p)

    def fill_clusters(self, commands: Commands) -> None:
        writes = ffi.new(
            "SDL_GPUStorageBufferReadWriteBinding *",
            {"buffer": self.buffers.clusters.handle, "cycle": True},
        )
        p = lib.SDL_BeginGPUComputePass(commands, ffi.NULL, 0, writes, 1)
        lib.SDL_BindGPUComputePipeline(p, self.cluster_pipeline)
        lib.SDL_BindGPUComputeStorageBuffers(p, 0, buffer_list([self.buffers.lights]), 1)
        lib.SDL_DispatchGPUCompute(p, 1, 1, 24)
        lib.SDL_EndGPUComputePass(p)

    def render(
        self, camera: Camera, settings: Settings, t: float, hud: Hud, times: Times
    ) -> Commands:
        """Records the frame; the picture is ready once the commands are submitted."""
        if self.sun_moved:
            self.sun_color = sunlight(self.sun)
        self.write_frame(camera, settings, t)
        commands = self.gpu.commands()
        copy = lib.SDL_BeginGPUCopyPass(commands)
        self.upload(copy, camera, times)
        hud.upload(copy)
        lib.SDL_EndGPUCopyPass(copy)
        if self.sun_moved:
            self.environment.draw(commands, self.sun)
            self.sun_moved = False
        if settings.shadows:
            self.draw_shadows(commands)
        size = FRAME_FLOATS * 4
        lib.SDL_PushGPUVertexUniformData(commands, 0, self.uniforms, size)
        lib.SDL_PushGPUFragmentUniformData(commands, 0, self.uniforms, size)
        lib.SDL_PushGPUComputeUniformData(commands, 0, self.uniforms, size)
        self.draw_gbuffer(commands)
        self.occlusion.draw(commands)
        self.occlusion_blur.draw(commands)
        self.fill_clusters(commands)
        turn = self.frame % 2
        self.lighting[turn].draw(commands)
        self.antialiasing[turn].draw(commands)
        if settings.bloom:
            self.bloom_first[turn].draw(commands)
            for p in self.bloom_rest:
                p.draw(commands)
        if settings.inspect == 0:
            self.tone[turn].draw(commands)
        else:
            self.inspect.values[0] = float(settings.inspect)
            self.inspect.draw(commands)
        hud.draw(commands)
        times.lap("record")
        self.frame += 1
        return commands


def halton(i: int, base: int) -> float:
    """The i-th of a sequence that fills 0 to 1 evenly however many are taken."""
    f, r = 1.0, 0.0
    while i > 0:
        f /= base
        r += f * (i % base)
        i //= base
    return r


class FrameWriter:
    """Writes vectors and matrices one after another into a uniform block."""

    def __init__(self, out: Floats) -> None:
        self.out = out
        self.at = 0

    def row(self, x: float, y: float, z: float, w: float) -> None:
        k = self.at
        self.out[k] = x
        self.out[k + 1] = y
        self.out[k + 2] = z
        self.out[k + 3] = w
        self.at = k + 4

    def vector(self, v: Vec3, w: float) -> None:
        self.row(v.x, v.y, v.z, w)

    def matrix(self, m: Mat4) -> None:
        for v in [m.a, m.b, m.c, m.d]:
            self.row(v.x, v.y, v.z, v.w)

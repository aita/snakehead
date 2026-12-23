# SPDX-License-Identifier: MIT
"""The frame: what each pass reads and draws, and the culling that feeds them.

G-buffer -> clusters (compute) -> lighting -> tone mapping
"""

import math

from _sdl import ffi, lib
from camera import FIELD_OF_VIEW, NEAR, Camera
from gpu import (
    Buffer,
    BufferList,
    Commands,
    CopyPass,
    Floats,
    Gpu,
    Pipeline,
    PipelineOptions,
    RenderPass,
    Sampler,
    SamplerBindings,
    Texture,
    Words,
    buffer_list,
    sampler_bindings,
)
from mesh import FLOATS_PER_VERTEX
from scene import FLOATS_PER_LIGHT, FLOATS_PER_MATERIAL, FLOATS_PER_TRANSFORM, Scene
from vecmath import Mat4, Vec3, inverse_view, perspective, view_matrix

FRAME_FLOATS = 9 * 16 + 9 * 4  # shaders/frame.glsl
CLUSTERS_SIZE = 16 * 9 * 24 * 64 * 4
VIEWS = 1


class Settings:
    """What the keys switch."""

    def __init__(self) -> None:
        self.exposure = 1.0


class ScreenPass:
    """A pass that draws one triangle over a whole target: what it reads and where it draws."""

    def __init__(
        self,
        pipeline: Pipeline,
        reads: list[tuple[Texture, Sampler]],
        buffers: list[Buffer],
        target: Texture,
    ) -> None:
        self.pipeline = pipeline
        self.reads = len(reads)
        self.bindings: SamplerBindings = sampler_bindings(reads)
        self.buffer_count = len(buffers)
        self.buffers: BufferList = buffer_list(buffers)
        self.info = ffi.new("SDL_GPUColorTargetInfo *")
        self.info.texture = target.handle
        self.info.load_op = lib.SDL_GPU_LOADOP_DONT_CARE
        self.info.store_op = lib.SDL_GPU_STOREOP_STORE

    def draw(self, commands: Commands) -> None:
        p = lib.SDL_BeginGPURenderPass(commands, self.info, 1, ffi.NULL)
        lib.SDL_BindGPUGraphicsPipeline(p, self.pipeline)
        if self.reads > 0:
            lib.SDL_BindGPUFragmentSamplers(p, 0, self.bindings, self.reads)
        if self.buffer_count > 0:
            lib.SDL_BindGPUFragmentStorageBuffers(p, 0, self.buffers, self.buffer_count)
        lib.SDL_DrawGPUPrimitives(p, 3, 1, 0, 0)
        lib.SDL_EndGPURenderPass(p)


class View:
    """Which objects one view draws: a run of the index buffer for each mesh."""

    def __init__(self, base: int, meshes: int) -> None:
        self.base = base  # where the view's part of the index buffer begins
        self.first: list[int] = [0] * meshes
        self.count: list[int] = [0] * meshes
        self.total = 0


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


def screen_pipeline(
    gpu: Gpu, name: str, target: Texture, samplers: int, buffers: int = 0, blend: str = ""
) -> Pipeline:
    options = PipelineOptions([target.form])
    options.cull = False
    options.blend = blend
    return gpu.pipeline(
        gpu.shader("screen.vert", 0, 0, 0), gpu.shader(name, samplers, buffers, 2), options
    )


class MeshPass:
    """The G-buffer's pass."""

    def __init__(self, gpu: Gpu, colors: list[Texture], depth: Texture) -> None:
        options = PipelineOptions([t.form for t in colors])
        options.meshes = True
        options.depth = True
        self.pipeline = gpu.pipeline(
            gpu.shader("mesh.vert", 0, 2, 1), gpu.shader("mesh.frag", 0, 1, 1), options
        )
        self.count = len(colors)
        self.colors = ffi.new("SDL_GPUColorTargetInfo[]", len(colors))
        for i, t in enumerate(colors):
            self.colors[i] = {
                "texture": t.handle,
                "load_op": lib.SDL_GPU_LOADOP_CLEAR,
                "store_op": lib.SDL_GPU_STOREOP_STORE,
            }
        self.depth = ffi.new(
            "SDL_GPUDepthStencilTargetInfo *",
            {
                "texture": depth.handle,
                "load_op": lib.SDL_GPU_LOADOP_CLEAR,
                "store_op": lib.SDL_GPU_STOREOP_STORE,
            },
        )

    def begin(self, commands: Commands) -> RenderPass:
        p = lib.SDL_BeginGPURenderPass(commands, self.colors, self.count, self.depth)
        lib.SDL_BindGPUGraphicsPipeline(p, self.pipeline)
        return p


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
        self.sun = Vec3(-0.62, 0.36, -0.7).normalized()
        self.sun_color = Vec3(1.0, 0.72, 0.45) * 7.0
        self.uniforms = ffi.new("float[]", FRAME_FLOATS)
        n = len(scene.things)
        self.views = [View(i * n, len(scene.meshes)) for i in range(VIEWS)]
        self.targets = Targets(gpu, width, height)
        self.buffers = SceneBuffers(gpu, scene, VIEWS)

        t = self.targets
        nearest, linear = gpu.sampler(False), gpu.sampler(True)
        self.mesh_pass = MeshPass(gpu, [t.albedo, t.normal, t.emissive, t.motion], t.depth)
        self.cluster_pipeline = gpu.compute("clusters.comp", 1, 1, 1, 16, 9, 1)
        surfaces = [(x, nearest) for x in [t.albedo, t.normal, t.emissive, t.depth]]
        self.lighting = ScreenPass(
            screen_pipeline(gpu, "lighting.frag", t.light, len(surfaces), 2),
            surfaces,
            [self.buffers.lights, self.buffers.clusters],
            t.light,
        )
        self.tone = ScreenPass(
            screen_pipeline(gpu, "tone.frag", t.picture, 1), [(t.light, linear)], [], t.picture
        )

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

    def write_frame(self, camera: Camera, settings: Settings, t: float) -> None:
        """Fills the block that shaders/frame.glsl declares."""
        basis = camera.basis()
        view = view_matrix(camera.eye, basis)
        jitter_x = jitter_y = 0.0
        steady = perspective(self.scale_x, self.scale_y, NEAR, 0.0, 0.0) * view
        out = FrameWriter(self.uniforms)
        out.matrix(perspective(self.scale_x, self.scale_y, NEAR, jitter_x, jitter_y) * view)
        out.matrix(view)
        out.matrix(inverse_view(camera.eye, basis))
        out.matrix(steady)
        out.matrix(self.last_view_proj if self.frame > 0 else steady)
        for _ in range(4):
            out.matrix(steady)
        out.row(0.0, 0.0, 0.0, 0.0)
        out.row(0.0, 0.0, 0.0, 0.0)
        out.vector(camera.eye, NEAR)
        out.vector(self.sun, t)
        out.vector(self.sun_color, 0.0)
        out.row(float(self.width), float(self.height), 1.0 / self.width, 1.0 / self.height)
        out.row(self.scale_x, self.scale_y, jitter_x, jitter_y)
        out.row(float(len(self.scene.lamps)), float(self.frame), settings.exposure, 0.0)
        out.row(0.0, 0.0, 0.0, 0.0)
        self.last_view_proj = steady

    def upload(self, copy: CopyPass, camera: Camera) -> None:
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
        self.cull(camera, self.buffers.visible.words())
        last_view = self.views[len(self.views) - 1]
        self.buffers.visible.upload(copy, (last_view.base + last_view.total) * 4)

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

    def render(self, camera: Camera, settings: Settings, t: float) -> Commands:
        """Records the frame; the picture is ready once the commands are submitted."""
        self.write_frame(camera, settings, t)
        commands = self.gpu.commands()
        copy = lib.SDL_BeginGPUCopyPass(commands)
        self.upload(copy, camera)
        lib.SDL_EndGPUCopyPass(copy)
        size = FRAME_FLOATS * 4
        lib.SDL_PushGPUVertexUniformData(commands, 0, self.uniforms, size)
        lib.SDL_PushGPUFragmentUniformData(commands, 0, self.uniforms, size)
        lib.SDL_PushGPUComputeUniformData(commands, 0, self.uniforms, size)
        self.draw_gbuffer(commands)
        self.fill_clusters(commands)
        self.lighting.draw(commands)
        self.tone.draw(commands)
        self.frame += 1
        return commands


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

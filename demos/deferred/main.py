# SPDX-License-Identifier: MIT
"""Stage 1: two lit cubes with a depth buffer."""

import sys

from _sdl import ffi, lib
from gpu import Gpu, GpuError, PipelineOptions, check
from mesh import box
from vecmath import Mat4, UP, Vec3, looking, perspective, rotation, view_matrix
from gpu import Buffer


def put(out: "list[float]", m: Mat4) -> None:
    for v in [m.a, m.b, m.c, m.d]:
        out.extend([v.x, v.y, v.z, v.w])


def main() -> None:
    headless = "--out" in sys.argv
    gpu = Gpu(960, 540, headless, False)
    print(gpu.driver, gpu.shader_kind)
    color = gpu.target(lib.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM, 960, 540)
    depth = gpu.texture(
        lib.SDL_GPU_TEXTUREFORMAT_D32_FLOAT, 960, 540, lib.SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET
    )
    options = PipelineOptions([color.form])
    options.meshes = True
    options.depth = True
    pipeline = gpu.pipeline(
        gpu.shader("cube.vert", 0, 0, 1), gpu.shader("cube.frag", 0, 0, 0), options
    )
    mesh = box(Vec3(1.0, 1.0, 1.0), 0.12)
    vertices = Buffer(gpu.device, lib.SDL_GPU_BUFFERUSAGE_VERTEX, len(mesh.vertices) * 4)
    indices = Buffer(gpu.device, lib.SDL_GPU_BUFFERUSAGE_INDEX, len(mesh.indices) * 4)
    which = Buffer(gpu.device, lib.SDL_GPU_BUFFERUSAGE_VERTEX, 8)
    commands = gpu.commands()
    copy = lib.SDL_BeginGPUCopyPass(commands)
    f = vertices.floats()
    for i, x in enumerate(mesh.vertices):
        f[i] = x
    vertices.upload(copy, vertices.size)
    w = indices.words()
    for i, k in enumerate(mesh.indices):
        w[i] = k
    indices.upload(copy, indices.size)
    w = which.words()
    w[0], w[1] = 0, 1
    which.upload(copy, 8)
    lib.SDL_EndGPUCopyPass(copy)
    eye = Vec3(1.5, 2.2, 5.0)
    vp = perspective(1.7 * 540.0 / 960.0, 1.7, 0.1, 0.0, 0.0) * view_matrix(
        eye, looking(eye * -1.0)
    )
    turn = rotation(Vec3(0.3, 0.9, 0.3).normalized(), 0.8)
    values: list[float] = []
    put(values, vp)
    values.extend([turn.x, turn.y, turn.z, turn.w])
    data = ffi.new("float[]", values)
    lib.SDL_PushGPUVertexUniformData(commands, 0, data, len(values) * 4)
    target = ffi.new(
        "SDL_GPUColorTargetInfo *",
        {
            "texture": color.handle,
            "load_op": lib.SDL_GPU_LOADOP_CLEAR,
            "clear_color": [0.02, 0.03, 0.05, 1.0],
        },
    )
    ds = ffi.new(
        "SDL_GPUDepthStencilTargetInfo *",
        {"texture": depth.handle, "load_op": lib.SDL_GPU_LOADOP_CLEAR},
    )
    p = lib.SDL_BeginGPURenderPass(commands, target, 1, ds)
    lib.SDL_BindGPUGraphicsPipeline(p, pipeline)
    lib.SDL_BindGPUVertexBuffers(
        p,
        0,
        ffi.new("SDL_GPUBufferBinding[]", [{"buffer": vertices.handle}, {"buffer": which.handle}]),
        2,
    )
    lib.SDL_BindGPUIndexBuffer(
        p,
        ffi.new("SDL_GPUBufferBinding *", {"buffer": indices.handle}),
        lib.SDL_GPU_INDEXELEMENTSIZE_32BIT,
    )
    lib.SDL_DrawGPUIndexedPrimitives(p, len(mesh.indices), 2, 0, 0, 0)
    lib.SDL_EndGPURenderPass(p)
    gpu.submit(commands)
    gpu.save(color, "cube.png")
    gpu.close()


if __name__ == "__main__":
    main()

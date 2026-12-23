# SPDX-License-Identifier: MIT
"""The two kinds of render pass: one triangle over a whole target, and many meshes."""

from typing import Final

from _sdl import ffi, lib
from gpu import (
    Buffer,
    BufferList,
    Commands,
    Floats,
    Gpu,
    Pipeline,
    PipelineOptions,
    RenderPass,
    Sampler,
    SamplerBindings,
    Texture,
    buffer_list,
    sampler_bindings,
)

PASS_FLOATS: Final = 8  # a pass's own uniforms: two vectors


def screen_pipeline(
    gpu: Gpu, name: str, form: int, samplers: int, buffers: int = 0, blend: str = ""
) -> Pipeline:
    options = PipelineOptions([form])
    options.cull = False
    options.blend = blend
    return gpu.pipeline(
        gpu.shader("screen.vert", 0, 0, 0), gpu.shader(name, samplers, buffers, 2), options
    )


class ScreenPass:
    """A pass that draws one triangle over a whole target: what it reads and where it draws."""

    def __init__(
        self,
        pipeline: Pipeline,
        reads: list[tuple[Texture, Sampler]],
        buffers: list[Buffer],
        target: Texture,
        keep: bool = False,  # draw over what the target holds
        face: int = 0,
        level: int = 0,
    ) -> None:
        self.pipeline = pipeline
        self.reads = len(reads)
        self.bindings: SamplerBindings = sampler_bindings(reads)
        self.buffer_count = len(buffers)
        self.buffers: BufferList = buffer_list(buffers)
        self.info = ffi.new("SDL_GPUColorTargetInfo *")
        self.info.texture = target.handle
        self.info.layer_or_depth_plane = face
        self.info.mip_level = level
        self.info.load_op = lib.SDL_GPU_LOADOP_LOAD if keep else lib.SDL_GPU_LOADOP_DONT_CARE
        self.info.store_op = lib.SDL_GPU_STOREOP_STORE
        self.values: Floats = ffi.new("float[]", PASS_FLOATS)

    def draw(self, commands: Commands) -> None:
        lib.SDL_PushGPUFragmentUniformData(commands, 1, self.values, PASS_FLOATS * 4)
        p = lib.SDL_BeginGPURenderPass(commands, self.info, 1, ffi.NULL)
        lib.SDL_BindGPUGraphicsPipeline(p, self.pipeline)
        if self.reads > 0:
            lib.SDL_BindGPUFragmentSamplers(p, 0, self.bindings, self.reads)
        if self.buffer_count > 0:
            lib.SDL_BindGPUFragmentStorageBuffers(p, 0, self.buffers, self.buffer_count)
        lib.SDL_DrawGPUPrimitives(p, 3, 1, 0, 0)
        lib.SDL_EndGPURenderPass(p)


class MeshPass:
    """A pass that draws meshes to some colour targets and a depth buffer, both cleared."""

    def __init__(
        self, pipeline: Pipeline, colors: list[Texture], depth: Texture, layer: int, clear: float
    ) -> None:
        self.pipeline = pipeline
        self.count = len(colors)
        self.colors = ffi.new("SDL_GPUColorTargetInfo[]", max(len(colors), 1))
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
                "layer": layer,
                "clear_depth": clear,
                "load_op": lib.SDL_GPU_LOADOP_CLEAR,
                "store_op": lib.SDL_GPU_STOREOP_STORE,
            },
        )

    def begin(self, commands: Commands) -> RenderPass:
        p = lib.SDL_BeginGPURenderPass(commands, self.colors, self.count, self.depth)
        lib.SDL_BindGPUGraphicsPipeline(p, self.pipeline)
        return p

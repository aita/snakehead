# SPDX-License-Identifier: MIT
"""A thin typed layer over SDL's GPU API: the device, resources, pipelines, uploads, readback.

What SDL takes as a struct is written as a dict of its members where the call is, so the code
reads as SDL's own documentation does.
"""

from typing import Annotated, TypeAlias

from _sdl import ffi, lib

Window: TypeAlias = Annotated[ffi.CData, "SDL_Window *"]
Device: TypeAlias = Annotated[ffi.CData, "SDL_GPUDevice *"]
Commands: TypeAlias = Annotated[ffi.CData, "SDL_GPUCommandBuffer *"]
CopyPass: TypeAlias = Annotated[ffi.CData, "SDL_GPUCopyPass *"]
RenderPass: TypeAlias = Annotated[ffi.CData, "SDL_GPURenderPass *"]
TextureHandle: TypeAlias = Annotated[ffi.CData, "SDL_GPUTexture *"]
Sampler: TypeAlias = Annotated[ffi.CData, "SDL_GPUSampler *"]
BufferHandle: TypeAlias = Annotated[ffi.CData, "SDL_GPUBuffer *"]
TransferHandle: TypeAlias = Annotated[ffi.CData, "SDL_GPUTransferBuffer *"]
Pipeline: TypeAlias = Annotated[ffi.CData, "SDL_GPUGraphicsPipeline *"]
ComputePipeline: TypeAlias = Annotated[ffi.CData, "SDL_GPUComputePipeline *"]
Shader: TypeAlias = Annotated[ffi.CData, "SDL_GPUShader *"]
Floats: TypeAlias = Annotated[ffi.CData, "float *"]
Words: TypeAlias = Annotated[ffi.CData, "uint32_t *"]
SamplerBindings: TypeAlias = Annotated[ffi.CData, "SDL_GPUTextureSamplerBinding[]"]
BufferList: TypeAlias = Annotated[ffi.CData, "SDL_GPUBuffer *[]"]


class GpuError(Exception):
    pass


def check(ok: bool, what: str) -> None:
    if not ok:
        raise GpuError(f"{what}: {ffi.string(lib.SDL_GetError()).decode()}")


class Texture:
    def __init__(self, handle: TextureHandle, form: int, width: int, height: int) -> None:
        self.handle = handle
        self.form = form
        self.width = width
        self.height = height


class Buffer:
    """A GPU buffer and the memory the CPU writes it through.

    map() gives that memory itself, so a frame's data is written once, by the code that computes
    it; upload() then has the GPU copy the part that was written."""

    def __init__(self, device: Device, usage: int, size: int) -> None:
        self.device = device
        self.size = size
        self.handle: BufferHandle = lib.SDL_CreateGPUBuffer(
            device, ffi.new("SDL_GPUBufferCreateInfo *", {"usage": usage, "size": size})
        )
        check(self.handle != ffi.NULL, "SDL_CreateGPUBuffer")
        self.staging: TransferHandle = lib.SDL_CreateGPUTransferBuffer(
            device,
            ffi.new(
                "SDL_GPUTransferBufferCreateInfo *",
                {"usage": lib.SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD, "size": size},
            ),
        )
        check(self.staging != ffi.NULL, "SDL_CreateGPUTransferBuffer")

    def floats(self) -> Floats:
        """The staging memory. SDL gives fresh memory while the GPU still reads the last."""
        p = lib.SDL_MapGPUTransferBuffer(self.device, self.staging, True)
        check(p != ffi.NULL, "SDL_MapGPUTransferBuffer")
        return ffi.cast("float *", p)

    def words(self) -> Words:
        return ffi.cast("uint32_t *", self.floats())

    def upload(self, copy: CopyPass, size: int) -> None:
        """Ends the mapping and copies the first size bytes."""
        lib.SDL_UnmapGPUTransferBuffer(self.device, self.staging)
        if size > 0:
            lib.SDL_UploadToGPUBuffer(
                copy,
                ffi.new("SDL_GPUTransferBufferLocation *", {"transfer_buffer": self.staging}),
                ffi.new("SDL_GPUBufferRegion *", {"buffer": self.handle, "size": size}),
                True,
            )


def sampler_bindings(reads: list[tuple[Texture, Sampler]]) -> SamplerBindings:
    out = ffi.new("SDL_GPUTextureSamplerBinding[]", max(len(reads), 1))
    for i, (texture, sampler) in enumerate(reads):
        out[i] = {"texture": texture.handle, "sampler": sampler}
    return out


def buffer_list(buffers: list[Buffer]) -> BufferList:
    out = ffi.new("SDL_GPUBuffer *[]", max(len(buffers), 1))
    for i, buffer in enumerate(buffers):
        out[i] = buffer.handle
    return out


class PipelineOptions:
    """What the demo's pipelines differ in."""

    def __init__(self, targets: list[int]) -> None:
        self.targets = targets  # the colour targets' formats
        self.blend = ""  # "", "add" or "over"
        self.meshes = False  # a mesh's vertices and an index for each instance
        self.glyphs = False  # the vertices of hud.py
        self.cull = True
        self.depth = False
        self.shadow = False  # depth grows away from the light, with a slope bias


class Gpu:
    def __init__(self, width: int, height: int, headless: bool, debug: bool) -> None:
        if headless:
            lib.SDL_SetHint(b"SDL_VIDEO_DRIVER", b"offscreen")
        check(lib.SDL_Init(lib.SDL_INIT_VIDEO), "SDL_Init")
        formats = (
            lib.SDL_GPU_SHADERFORMAT_SPIRV
            | lib.SDL_GPU_SHADERFORMAT_DXIL
            | lib.SDL_GPU_SHADERFORMAT_MSL
        )
        self.device: Device = lib.SDL_CreateGPUDevice(formats, debug, ffi.NULL)
        check(self.device != ffi.NULL, "SDL_CreateGPUDevice")
        self.driver = ffi.string(lib.SDL_GetGPUDeviceDriver(self.device)).decode()
        self.headless = headless
        self.window: Window = ffi.NULL
        if not headless:
            flags = lib.SDL_WINDOW_RESIZABLE | lib.SDL_WINDOW_HIGH_PIXEL_DENSITY
            self.window = lib.SDL_CreateWindow(b"Snakehead", width, height, flags)
            check(self.window != ffi.NULL, "SDL_CreateWindow")
            check(
                lib.SDL_ClaimWindowForGPUDevice(self.device, self.window),
                "SDL_ClaimWindowForGPUDevice",
            )
        # the shaders' language: SPIR-V for Vulkan, DXIL for Direct3D 12, MSL for Metal
        given = lib.SDL_GetGPUShaderFormats(self.device)
        self.shader_format = lib.SDL_GPU_SHADERFORMAT_SPIRV
        self.shader_kind = "spv"
        self.entry = ffi.new("char[]", b"main")
        if given & lib.SDL_GPU_SHADERFORMAT_DXIL:
            self.shader_format = lib.SDL_GPU_SHADERFORMAT_DXIL
            self.shader_kind = "dxil"
        elif given & lib.SDL_GPU_SHADERFORMAT_MSL:
            self.shader_format = lib.SDL_GPU_SHADERFORMAT_MSL
            self.shader_kind = "msl"
            self.entry = ffi.new("char[]", b"main0")
        self.shader_dir = "shaders"
        # what close() releases
        self.textures: list[TextureHandle] = []
        self.samplers: list[Sampler] = []
        self.buffers: list[Buffer] = []
        self.pipelines: list[Pipeline] = []
        self.compute_pipelines: list[ComputePipeline] = []

    def buffer(self, usage: int, size: int) -> Buffer:
        buffer = Buffer(self.device, usage, size)
        self.buffers.append(buffer)
        return buffer

    # --- textures and samplers

    def texture(
        self,
        form: int,
        width: int,
        height: int,
        usage: int,
        shape: int = lib.SDL_GPU_TEXTURETYPE_2D,
        layers: int = 1,
        levels: int = 1,
    ) -> Texture:
        handle = lib.SDL_CreateGPUTexture(
            self.device,
            ffi.new(
                "SDL_GPUTextureCreateInfo *",
                {
                    "type": shape,
                    "format": form,
                    "usage": usage,
                    "width": width,
                    "height": height,
                    "layer_count_or_depth": layers,
                    "num_levels": levels,
                    "sample_count": lib.SDL_GPU_SAMPLECOUNT_1,
                },
            ),
        )
        check(handle != ffi.NULL, "SDL_CreateGPUTexture")
        self.textures.append(handle)
        return Texture(handle, form, width, height)

    def target(self, form: int, width: int, height: int) -> Texture:
        """A colour texture that passes draw to and read."""
        usage = lib.SDL_GPU_TEXTUREUSAGE_COLOR_TARGET | lib.SDL_GPU_TEXTUREUSAGE_SAMPLER
        return self.texture(form, width, height, usage)

    def cube(self, form: int, side: int, levels: int) -> Texture:
        """Six square faces that passes draw to and read as one cube."""
        usage = lib.SDL_GPU_TEXTUREUSAGE_COLOR_TARGET | lib.SDL_GPU_TEXTUREUSAGE_SAMPLER
        return self.texture(
            form, side, side, usage, lib.SDL_GPU_TEXTURETYPE_CUBE, layers=6, levels=levels
        )

    def picture(self, form: int, width: int, height: int, data: bytes) -> Texture:
        """A texture with these bytes, rows from the top."""
        texture = self.texture(form, width, height, lib.SDL_GPU_TEXTUREUSAGE_SAMPLER)
        staging = lib.SDL_CreateGPUTransferBuffer(
            self.device,
            ffi.new(
                "SDL_GPUTransferBufferCreateInfo *",
                {"usage": lib.SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD, "size": len(data)},
            ),
        )
        check(staging != ffi.NULL, "SDL_CreateGPUTransferBuffer")
        ffi.memmove(lib.SDL_MapGPUTransferBuffer(self.device, staging, False), data, len(data))
        lib.SDL_UnmapGPUTransferBuffer(self.device, staging)
        commands = self.commands()
        copy = lib.SDL_BeginGPUCopyPass(commands)
        lib.SDL_UploadToGPUTexture(
            copy,
            ffi.new("SDL_GPUTextureTransferInfo *", {"transfer_buffer": staging}),
            ffi.new(
                "SDL_GPUTextureRegion *",
                {"texture": texture.handle, "w": width, "h": height, "d": 1},
            ),
            False,
        )
        lib.SDL_EndGPUCopyPass(copy)
        self.submit(commands)
        lib.SDL_ReleaseGPUTransferBuffer(self.device, staging)
        return texture

    def sampler(self, linear: bool, repeat: bool = False, compare: bool = False) -> Sampler:
        smooth = lib.SDL_GPU_FILTER_LINEAR if linear else lib.SDL_GPU_FILTER_NEAREST
        mip = (
            lib.SDL_GPU_SAMPLERMIPMAPMODE_LINEAR
            if linear
            else lib.SDL_GPU_SAMPLERMIPMAPMODE_NEAREST
        )
        edge = (
            lib.SDL_GPU_SAMPLERADDRESSMODE_REPEAT
            if repeat
            else lib.SDL_GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE
        )
        handle = lib.SDL_CreateGPUSampler(
            self.device,
            ffi.new(
                "SDL_GPUSamplerCreateInfo *",
                {
                    "min_filter": smooth,
                    "mag_filter": smooth,
                    "mipmap_mode": mip,
                    "address_mode_u": edge,
                    "address_mode_v": edge,
                    "address_mode_w": edge,
                    "max_lod": 16.0,
                    "enable_compare": compare,
                    "compare_op": lib.SDL_GPU_COMPAREOP_LESS_OR_EQUAL,
                },
            ),
        )
        check(handle != ffi.NULL, "SDL_CreateGPUSampler")
        self.samplers.append(handle)
        return handle

    # --- shaders and pipelines

    def shader(self, name: str, samplers: int, buffers: int, uniforms: int) -> Shader:
        """The compiled shader of NAME.vert or NAME.frag, with the numbers of what it binds."""
        path = f"{self.shader_dir}/{self.shader_kind}/{name}.{self.shader_kind}"
        size = ffi.new("size_t *")
        code = lib.SDL_LoadFile(path.encode(), size)
        check(code != ffi.NULL, f"cannot read {path}")
        vertex = name.endswith(".vert")
        handle = lib.SDL_CreateGPUShader(
            self.device,
            ffi.new(
                "SDL_GPUShaderCreateInfo *",
                {
                    "code_size": size[0],
                    "code": ffi.cast("uint8_t *", code),
                    "entrypoint": self.entry,
                    "format": self.shader_format,
                    "stage": lib.SDL_GPU_SHADERSTAGE_VERTEX
                    if vertex
                    else lib.SDL_GPU_SHADERSTAGE_FRAGMENT,
                    "num_samplers": samplers,
                    "num_storage_buffers": buffers,
                    "num_uniform_buffers": uniforms,
                },
            ),
        )
        lib.SDL_free(code)
        check(handle != ffi.NULL, f"SDL_CreateGPUShader({name})")
        return handle

    def pipeline(self, vertex: Shader, fragment: Shader, options: PipelineOptions) -> Pipeline:
        n = len(options.targets)
        targets = ffi.new("SDL_GPUColorTargetDescription[]", max(n, 1))
        for i, form in enumerate(options.targets):
            targets[i].format = form
            if options.blend:
                over = options.blend == "over"
                targets[i].blend_state = {
                    "enable_blend": True,
                    "src_color_blendfactor": lib.SDL_GPU_BLENDFACTOR_SRC_ALPHA
                    if over
                    else lib.SDL_GPU_BLENDFACTOR_ONE,
                    "dst_color_blendfactor": lib.SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA
                    if over
                    else lib.SDL_GPU_BLENDFACTOR_ONE,
                    "color_blend_op": lib.SDL_GPU_BLENDOP_ADD,
                    "src_alpha_blendfactor": lib.SDL_GPU_BLENDFACTOR_ONE,
                    "dst_alpha_blendfactor": lib.SDL_GPU_BLENDFACTOR_ONE,
                    "alpha_blend_op": lib.SDL_GPU_BLENDOP_ADD,
                }
        slots = ffi.new("SDL_GPUVertexBufferDescription[2]")
        attributes = ffi.new("SDL_GPUVertexAttribute[3]")
        slot_count = 0
        attribute_count = 0
        if options.meshes:
            slots[0] = {"slot": 0, "pitch": 24, "input_rate": lib.SDL_GPU_VERTEXINPUTRATE_VERTEX}
            slots[1] = {"slot": 1, "pitch": 4, "input_rate": lib.SDL_GPU_VERTEXINPUTRATE_INSTANCE}
            f3 = lib.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3
            attributes[0] = {"location": 0, "buffer_slot": 0, "format": f3, "offset": 0}
            attributes[1] = {"location": 1, "buffer_slot": 0, "format": f3, "offset": 12}
            attributes[2] = {
                "location": 2,
                "buffer_slot": 1,
                "format": lib.SDL_GPU_VERTEXELEMENTFORMAT_UINT,
            }
            slot_count, attribute_count = 2, 3
        elif options.glyphs:
            slots[0] = {"slot": 0, "pitch": 20, "input_rate": lib.SDL_GPU_VERTEXINPUTRATE_VERTEX}
            f2 = lib.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2
            attributes[0] = {"location": 0, "buffer_slot": 0, "format": f2, "offset": 0}
            attributes[1] = {"location": 1, "buffer_slot": 0, "format": f2, "offset": 8}
            attributes[2] = {
                "location": 2,
                "buffer_slot": 0,
                "format": lib.SDL_GPU_VERTEXELEMENTFORMAT_UINT,
                "offset": 16,
            }
            slot_count, attribute_count = 1, 3
        info = ffi.new("SDL_GPUGraphicsPipelineCreateInfo *")
        info.vertex_shader = vertex
        info.fragment_shader = fragment
        info.vertex_input_state = {
            "vertex_buffer_descriptions": slots,
            "num_vertex_buffers": slot_count,
            "vertex_attributes": attributes,
            "num_vertex_attributes": attribute_count,
        }
        info.primitive_type = lib.SDL_GPU_PRIMITIVETYPE_TRIANGLELIST
        info.rasterizer_state = {
            "cull_mode": lib.SDL_GPU_CULLMODE_BACK if options.cull else lib.SDL_GPU_CULLMODE_NONE,
            "front_face": lib.SDL_GPU_FRONTFACE_COUNTER_CLOCKWISE,
            "enable_depth_clip": not options.shadow,  # (a caster before the near plane still casts)
            "enable_depth_bias": options.shadow,
            "depth_bias_constant_factor": 1.0,
            "depth_bias_slope_factor": 2.0,
        }
        if options.depth:
            info.depth_stencil_state = {
                "enable_depth_test": True,
                "enable_depth_write": True,
                "compare_op": lib.SDL_GPU_COMPAREOP_LESS_OR_EQUAL
                if options.shadow
                else lib.SDL_GPU_COMPAREOP_GREATER_OR_EQUAL,
            }
        info.target_info = {
            "color_target_descriptions": targets,
            "num_color_targets": n,
            "has_depth_stencil_target": options.depth,
            "depth_stencil_format": lib.SDL_GPU_TEXTUREFORMAT_D32_FLOAT
            if options.depth
            else lib.SDL_GPU_TEXTUREFORMAT_INVALID,
        }
        handle = lib.SDL_CreateGPUGraphicsPipeline(self.device, info)
        check(handle != ffi.NULL, "SDL_CreateGPUGraphicsPipeline")
        self.pipelines.append(handle)
        lib.SDL_ReleaseGPUShader(self.device, vertex)
        lib.SDL_ReleaseGPUShader(self.device, fragment)
        return handle

    def compute(
        self, name: str, reads: int, writes: int, uniforms: int, x: int, y: int, z: int
    ) -> ComputePipeline:
        """The compute shader of NAME.comp: the buffers it reads and writes, its group's size."""
        path = f"{self.shader_dir}/{self.shader_kind}/{name}.{self.shader_kind}"
        size = ffi.new("size_t *")
        code = lib.SDL_LoadFile(path.encode(), size)
        check(code != ffi.NULL, f"cannot read {path}")
        handle = lib.SDL_CreateGPUComputePipeline(
            self.device,
            ffi.new(
                "SDL_GPUComputePipelineCreateInfo *",
                {
                    "code_size": size[0],
                    "code": ffi.cast("uint8_t *", code),
                    "entrypoint": self.entry,
                    "format": self.shader_format,
                    "num_readonly_storage_buffers": reads,
                    "num_readwrite_storage_buffers": writes,
                    "num_uniform_buffers": uniforms,
                    "threadcount_x": x,
                    "threadcount_y": y,
                    "threadcount_z": z,
                },
            ),
        )
        lib.SDL_free(code)
        check(handle != ffi.NULL, f"SDL_CreateGPUComputePipeline({name})")
        self.compute_pipelines.append(handle)
        return handle

    # --- frames

    def commands(self) -> Commands:
        c = lib.SDL_AcquireGPUCommandBuffer(self.device)
        check(c != ffi.NULL, "SDL_AcquireGPUCommandBuffer")
        return c

    def submit(self, commands: Commands) -> None:
        check(lib.SDL_SubmitGPUCommandBuffer(commands), "SDL_SubmitGPUCommandBuffer")

    def finish(self, commands: Commands) -> None:
        """Submits and waits until the GPU is done."""
        fence = lib.SDL_SubmitGPUCommandBufferAndAcquireFence(commands)
        check(fence != ffi.NULL, "SDL_SubmitGPUCommandBufferAndAcquireFence")
        fences = ffi.new("SDL_GPUFence *[1]", [fence])
        check(lib.SDL_WaitForGPUFences(self.device, True, fences, 1), "SDL_WaitForGPUFences")
        lib.SDL_ReleaseGPUFence(self.device, fence)

    def present(self, commands: Commands, picture: Texture) -> None:
        """Copies the picture to the window, scaled to it (nothing while it is minimised)."""
        image = ffi.new("SDL_GPUTexture *[1]")
        width = ffi.new("uint32_t *")
        height = ffi.new("uint32_t *")
        check(
            lib.SDL_WaitAndAcquireGPUSwapchainTexture(commands, self.window, image, width, height),
            "SDL_WaitAndAcquireGPUSwapchainTexture",
        )
        if image[0] == ffi.NULL:
            return
        info = ffi.new("SDL_GPUBlitInfo *")
        info.source = {"texture": picture.handle, "w": picture.width, "h": picture.height}
        info.destination = {"texture": image[0], "w": width[0], "h": height[0]}
        info.load_op = lib.SDL_GPU_LOADOP_DONT_CARE
        info.filter = lib.SDL_GPU_FILTER_LINEAR
        lib.SDL_BlitGPUTexture(commands, info)

    def set_vsync(self, on: bool) -> None:
        """Whether a frame waits for the screen (it does at first)."""
        mode = lib.SDL_GPU_PRESENTMODE_VSYNC if on else lib.SDL_GPU_PRESENTMODE_IMMEDIATE
        if lib.SDL_WindowSupportsGPUPresentMode(self.device, self.window, mode):
            lib.SDL_SetGPUSwapchainParameters(
                self.device, self.window, lib.SDL_GPU_SWAPCHAINCOMPOSITION_SDR, mode
            )

    def save(self, picture: Texture, path: str) -> None:
        """Reads an RGBA8 texture back and writes it as a PNG."""
        w, h = picture.width, picture.height
        staging = lib.SDL_CreateGPUTransferBuffer(
            self.device,
            ffi.new(
                "SDL_GPUTransferBufferCreateInfo *",
                {"usage": lib.SDL_GPU_TRANSFERBUFFERUSAGE_DOWNLOAD, "size": w * h * 4},
            ),
        )
        check(staging != ffi.NULL, "SDL_CreateGPUTransferBuffer")
        commands = self.commands()
        copy = lib.SDL_BeginGPUCopyPass(commands)
        lib.SDL_DownloadFromGPUTexture(
            copy,
            ffi.new("SDL_GPUTextureRegion *", {"texture": picture.handle, "w": w, "h": h, "d": 1}),
            ffi.new("SDL_GPUTextureTransferInfo *", {"transfer_buffer": staging}),
        )
        lib.SDL_EndGPUCopyPass(copy)
        self.finish(commands)
        pixels = lib.SDL_MapGPUTransferBuffer(self.device, staging, False)
        check(pixels != ffi.NULL, "SDL_MapGPUTransferBuffer")
        surface = lib.SDL_CreateSurfaceFrom(w, h, lib.SDL_PIXELFORMAT_RGBA32, pixels, w * 4)
        check(surface != ffi.NULL, "SDL_CreateSurfaceFrom")
        check(lib.SDL_SavePNG(surface, path.encode()), f"cannot write {path}")
        lib.SDL_DestroySurface(surface)
        lib.SDL_UnmapGPUTransferBuffer(self.device, staging)
        lib.SDL_ReleaseGPUTransferBuffer(self.device, staging)

    def close(self) -> None:
        lib.SDL_WaitForGPUIdle(self.device)
        for texture in self.textures:
            lib.SDL_ReleaseGPUTexture(self.device, texture)
        for sampler in self.samplers:
            lib.SDL_ReleaseGPUSampler(self.device, sampler)
        for buffer in self.buffers:
            lib.SDL_ReleaseGPUBuffer(self.device, buffer.handle)
            lib.SDL_ReleaseGPUTransferBuffer(self.device, buffer.staging)
        for pipeline in self.pipelines:
            lib.SDL_ReleaseGPUGraphicsPipeline(self.device, pipeline)
        for compute in self.compute_pipelines:
            lib.SDL_ReleaseGPUComputePipeline(self.device, compute)
        if not self.headless:
            lib.SDL_ReleaseWindowFromGPUDevice(self.device, self.window)
            lib.SDL_DestroyWindow(self.window)
        lib.SDL_DestroyGPUDevice(self.device)
        lib.SDL_Quit()

# SPDX-License-Identifier: MIT
"""The SDL3 calls the demo makes, as the cffi module _sdl.

CPython builds the extension with the real cffi (`python sdl_build.py`, in this directory); the
compiler reads the same file and never runs it. The C source is the include alone: the demo has
no C of its own. `= ...` and `...` leave values and members to SDL's header.

sdl3/ is an installed SDL 3 (get_sdl.py puts it there).
"""

from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    /* handles */
    typedef struct SDL_Window SDL_Window;
    typedef struct SDL_Surface SDL_Surface;
    typedef struct SDL_GPUDevice SDL_GPUDevice;
    typedef struct SDL_GPUBuffer SDL_GPUBuffer;
    typedef struct SDL_GPUTransferBuffer SDL_GPUTransferBuffer;
    typedef struct SDL_GPUTexture SDL_GPUTexture;
    typedef struct SDL_GPUSampler SDL_GPUSampler;
    typedef struct SDL_GPUShader SDL_GPUShader;
    typedef struct SDL_GPUComputePipeline SDL_GPUComputePipeline;
    typedef struct SDL_GPUGraphicsPipeline SDL_GPUGraphicsPipeline;
    typedef struct SDL_GPUCommandBuffer SDL_GPUCommandBuffer;
    typedef struct SDL_GPURenderPass SDL_GPURenderPass;
    typedef struct SDL_GPUComputePass SDL_GPUComputePass;
    typedef struct SDL_GPUCopyPass SDL_GPUCopyPass;
    typedef struct SDL_GPUFence SDL_GPUFence;

    /* flags and enumerations: only the values the demo names; the header gives the numbers */
    typedef uint32_t SDL_InitFlags;
    typedef uint64_t SDL_WindowFlags;
    typedef uint32_t SDL_GPUTextureUsageFlags;
    typedef uint32_t SDL_GPUBufferUsageFlags;
    typedef uint32_t SDL_GPUShaderFormat;
    typedef uint8_t SDL_GPUColorComponentFlags;
    typedef uint32_t SDL_PropertiesID;
    typedef uint32_t SDL_WindowID;
    typedef uint32_t SDL_Keycode;
    typedef uint32_t SDL_MouseID;
    typedef uint32_t SDL_MouseButtonFlags;
    #define SDL_INIT_VIDEO ...
    #define SDL_WINDOW_RESIZABLE ...
    #define SDL_WINDOW_HIGH_PIXEL_DENSITY ...
    #define SDL_GPU_SHADERFORMAT_SPIRV ...
    #define SDL_GPU_SHADERFORMAT_DXIL ...
    #define SDL_GPU_SHADERFORMAT_MSL ...
    #define SDL_GPU_TEXTUREUSAGE_SAMPLER ...
    #define SDL_GPU_TEXTUREUSAGE_COLOR_TARGET ...
    #define SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET ...
    #define SDL_GPU_BUFFERUSAGE_VERTEX ...
    #define SDL_GPU_BUFFERUSAGE_INDEX ...
    #define SDL_GPU_BUFFERUSAGE_GRAPHICS_STORAGE_READ ...
    #define SDL_GPU_BUFFERUSAGE_COMPUTE_STORAGE_READ ...
    #define SDL_GPU_BUFFERUSAGE_COMPUTE_STORAGE_WRITE ...
    #define SDL_BUTTON_LEFT ...
    typedef enum {
        SDL_GPU_TEXTUREFORMAT_R8_UNORM = ...,
        SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM = ...,
        SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM_SRGB = ...,
        SDL_GPU_TEXTUREFORMAT_R16G16_FLOAT = ...,
        SDL_GPU_TEXTUREFORMAT_R16G16B16A16_FLOAT = ...,
        SDL_GPU_TEXTUREFORMAT_R11G11B10_UFLOAT = ...,
        SDL_GPU_TEXTUREFORMAT_D32_FLOAT = ...,
        SDL_GPU_TEXTUREFORMAT_INVALID = ...,
        ...
    } SDL_GPUTextureFormat;
    typedef enum {
        SDL_GPU_TEXTURETYPE_2D = ...,
        SDL_GPU_TEXTURETYPE_2D_ARRAY = ...,
        SDL_GPU_TEXTURETYPE_CUBE = ...,
        ...
    } SDL_GPUTextureType;
    typedef enum {
        SDL_GPU_SAMPLECOUNT_1 = ...,
        ...
    } SDL_GPUSampleCount;
    typedef enum {
        SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD = ...,
        SDL_GPU_TRANSFERBUFFERUSAGE_DOWNLOAD = ...,
        ...
    } SDL_GPUTransferBufferUsage;
    typedef enum {
        SDL_GPU_SHADERSTAGE_VERTEX = ...,
        SDL_GPU_SHADERSTAGE_FRAGMENT = ...,
        ...
    } SDL_GPUShaderStage;
    typedef enum {
        SDL_GPU_VERTEXELEMENTFORMAT_UINT = ...,
        SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2 = ...,
        SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3 = ...,
        ...
    } SDL_GPUVertexElementFormat;
    typedef enum {
        SDL_GPU_VERTEXINPUTRATE_VERTEX = ...,
        SDL_GPU_VERTEXINPUTRATE_INSTANCE = ...,
        ...
    } SDL_GPUVertexInputRate;
    typedef enum {
        SDL_GPU_PRIMITIVETYPE_TRIANGLELIST = ...,
        ...
    } SDL_GPUPrimitiveType;
    typedef enum {
        SDL_GPU_FILLMODE_FILL = ...,
        ...
    } SDL_GPUFillMode;
    typedef enum {
        SDL_GPU_CULLMODE_NONE = ...,
        SDL_GPU_CULLMODE_FRONT = ...,
        SDL_GPU_CULLMODE_BACK = ...,
        ...
    } SDL_GPUCullMode;
    typedef enum {
        SDL_GPU_FRONTFACE_COUNTER_CLOCKWISE = ...,
        ...
    } SDL_GPUFrontFace;
    typedef enum {
        SDL_GPU_COMPAREOP_LESS_OR_EQUAL = ...,
        SDL_GPU_COMPAREOP_GREATER = ...,
        SDL_GPU_COMPAREOP_GREATER_OR_EQUAL = ...,
        SDL_GPU_COMPAREOP_EQUAL = ...,
        SDL_GPU_COMPAREOP_ALWAYS = ...,
        ...
    } SDL_GPUCompareOp;
    typedef enum {
        SDL_GPU_STENCILOP_KEEP = ...,
        ...
    } SDL_GPUStencilOp;
    typedef enum {
        SDL_GPU_BLENDFACTOR_ZERO = ...,
        SDL_GPU_BLENDFACTOR_ONE = ...,
        SDL_GPU_BLENDFACTOR_SRC_ALPHA = ...,
        SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA = ...,
        ...
    } SDL_GPUBlendFactor;
    typedef enum {
        SDL_GPU_BLENDOP_ADD = ...,
        ...
    } SDL_GPUBlendOp;
    typedef enum {
        SDL_GPU_FILTER_NEAREST = ...,
        SDL_GPU_FILTER_LINEAR = ...,
        ...
    } SDL_GPUFilter;
    typedef enum {
        SDL_GPU_SAMPLERMIPMAPMODE_NEAREST = ...,
        SDL_GPU_SAMPLERMIPMAPMODE_LINEAR = ...,
        ...
    } SDL_GPUSamplerMipmapMode;
    typedef enum {
        SDL_GPU_SAMPLERADDRESSMODE_REPEAT = ...,
        SDL_GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE = ...,
        ...
    } SDL_GPUSamplerAddressMode;
    typedef enum {
        SDL_GPU_LOADOP_LOAD = ...,
        SDL_GPU_LOADOP_CLEAR = ...,
        SDL_GPU_LOADOP_DONT_CARE = ...,
        ...
    } SDL_GPULoadOp;
    typedef enum {
        SDL_GPU_STOREOP_STORE = ...,
        SDL_GPU_STOREOP_DONT_CARE = ...,
        ...
    } SDL_GPUStoreOp;
    typedef enum {
        SDL_GPU_INDEXELEMENTSIZE_16BIT = ...,
        SDL_GPU_INDEXELEMENTSIZE_32BIT = ...,
        ...
    } SDL_GPUIndexElementSize;
    typedef enum {
        SDL_FLIP_NONE = ...,
        ...
    } SDL_FlipMode;
    typedef enum {
        SDL_PIXELFORMAT_RGBA32 = ...,
        ...
    } SDL_PixelFormat;
    typedef enum {
        SDL_GPU_PRESENTMODE_VSYNC = ...,
        SDL_GPU_PRESENTMODE_IMMEDIATE = ...,
        SDL_GPU_PRESENTMODE_MAILBOX = ...,
        ...
    } SDL_GPUPresentMode;
    typedef enum {
        SDL_GPU_SWAPCHAINCOMPOSITION_SDR = ...,
        ...
    } SDL_GPUSwapchainComposition;

    /* what the creation functions and the passes take */
    typedef struct SDL_FColor { float r, g, b, a; } SDL_FColor;
    typedef struct SDL_GPUViewport {
        float x;
        float y;
        float w;
        float h;
        float min_depth;
        float max_depth;
    } SDL_GPUViewport;
    typedef struct SDL_GPUTextureTransferInfo {
        SDL_GPUTransferBuffer *transfer_buffer;
        uint32_t offset;
        uint32_t pixels_per_row;
        uint32_t rows_per_layer;
    } SDL_GPUTextureTransferInfo;
    typedef struct SDL_GPUTransferBufferLocation {
        SDL_GPUTransferBuffer *transfer_buffer;
        uint32_t offset;
    } SDL_GPUTransferBufferLocation;
    typedef struct SDL_GPUTextureRegion {
        SDL_GPUTexture *texture;
        uint32_t mip_level;
        uint32_t layer;
        uint32_t x;
        uint32_t y;
        uint32_t z;
        uint32_t w;
        uint32_t h;
        uint32_t d;
    } SDL_GPUTextureRegion;
    typedef struct SDL_GPUBlitRegion {
        SDL_GPUTexture *texture;
        uint32_t mip_level;
        uint32_t layer_or_depth_plane;
        uint32_t x;
        uint32_t y;
        uint32_t w;
        uint32_t h;
    } SDL_GPUBlitRegion;
    typedef struct SDL_GPUBufferRegion {
        SDL_GPUBuffer *buffer;
        uint32_t offset;
        uint32_t size;
    } SDL_GPUBufferRegion;
    typedef struct SDL_GPUSamplerCreateInfo {
        SDL_GPUFilter min_filter;
        SDL_GPUFilter mag_filter;
        SDL_GPUSamplerMipmapMode mipmap_mode;
        SDL_GPUSamplerAddressMode address_mode_u;
        SDL_GPUSamplerAddressMode address_mode_v;
        SDL_GPUSamplerAddressMode address_mode_w;
        float mip_lod_bias;
        float max_anisotropy;
        SDL_GPUCompareOp compare_op;
        float min_lod;
        float max_lod;
        bool enable_anisotropy;
        bool enable_compare;
        SDL_PropertiesID props;
        ...;
    } SDL_GPUSamplerCreateInfo;
    typedef struct SDL_GPUVertexBufferDescription {
        uint32_t slot;
        uint32_t pitch;
        SDL_GPUVertexInputRate input_rate;
        uint32_t instance_step_rate;
    } SDL_GPUVertexBufferDescription;
    typedef struct SDL_GPUVertexAttribute {
        uint32_t location;
        uint32_t buffer_slot;
        SDL_GPUVertexElementFormat format;
        uint32_t offset;
    } SDL_GPUVertexAttribute;
    typedef struct SDL_GPUVertexInputState {
        const SDL_GPUVertexBufferDescription *vertex_buffer_descriptions;
        uint32_t num_vertex_buffers;
        const SDL_GPUVertexAttribute *vertex_attributes;
        uint32_t num_vertex_attributes;
    } SDL_GPUVertexInputState;
    typedef struct SDL_GPUStencilOpState {
        SDL_GPUStencilOp fail_op;
        SDL_GPUStencilOp pass_op;
        SDL_GPUStencilOp depth_fail_op;
        SDL_GPUCompareOp compare_op;
    } SDL_GPUStencilOpState;
    typedef struct SDL_GPUColorTargetBlendState {
        SDL_GPUBlendFactor src_color_blendfactor;
        SDL_GPUBlendFactor dst_color_blendfactor;
        SDL_GPUBlendOp color_blend_op;
        SDL_GPUBlendFactor src_alpha_blendfactor;
        SDL_GPUBlendFactor dst_alpha_blendfactor;
        SDL_GPUBlendOp alpha_blend_op;
        SDL_GPUColorComponentFlags color_write_mask;
        bool enable_blend;
        bool enable_color_write_mask;
        ...;
    } SDL_GPUColorTargetBlendState;
    typedef struct SDL_GPUShaderCreateInfo {
        size_t code_size;
        const uint8_t *code;
        const char *entrypoint;
        SDL_GPUShaderFormat format;
        SDL_GPUShaderStage stage;
        uint32_t num_samplers;
        uint32_t num_storage_textures;
        uint32_t num_storage_buffers;
        uint32_t num_uniform_buffers;
        SDL_PropertiesID props;
    } SDL_GPUShaderCreateInfo;
    typedef struct SDL_GPUTextureCreateInfo {
        SDL_GPUTextureType type;
        SDL_GPUTextureFormat format;
        SDL_GPUTextureUsageFlags usage;
        uint32_t width;
        uint32_t height;
        uint32_t layer_count_or_depth;
        uint32_t num_levels;
        SDL_GPUSampleCount sample_count;
        SDL_PropertiesID props;
    } SDL_GPUTextureCreateInfo;
    typedef struct SDL_GPUBufferCreateInfo {
        SDL_GPUBufferUsageFlags usage;
        uint32_t size;
        SDL_PropertiesID props;
    } SDL_GPUBufferCreateInfo;
    typedef struct SDL_GPUTransferBufferCreateInfo {
        SDL_GPUTransferBufferUsage usage;
        uint32_t size;
        SDL_PropertiesID props;
    } SDL_GPUTransferBufferCreateInfo;
    typedef struct SDL_GPURasterizerState {
        SDL_GPUFillMode fill_mode;
        SDL_GPUCullMode cull_mode;
        SDL_GPUFrontFace front_face;
        float depth_bias_constant_factor;
        float depth_bias_clamp;
        float depth_bias_slope_factor;
        bool enable_depth_bias;
        bool enable_depth_clip;
        ...;
    } SDL_GPURasterizerState;
    typedef struct SDL_GPUMultisampleState {
        SDL_GPUSampleCount sample_count;
        uint32_t sample_mask;
        bool enable_mask;
        bool enable_alpha_to_coverage;
        ...;
    } SDL_GPUMultisampleState;
    typedef struct SDL_GPUDepthStencilState {
        SDL_GPUCompareOp compare_op;
        SDL_GPUStencilOpState back_stencil_state;
        SDL_GPUStencilOpState front_stencil_state;
        uint8_t compare_mask;
        uint8_t write_mask;
        bool enable_depth_test;
        bool enable_depth_write;
        bool enable_stencil_test;
        ...;
    } SDL_GPUDepthStencilState;
    typedef struct SDL_GPUColorTargetDescription {
        SDL_GPUTextureFormat format;
        SDL_GPUColorTargetBlendState blend_state;
    } SDL_GPUColorTargetDescription;
    typedef struct SDL_GPUGraphicsPipelineTargetInfo {
        const SDL_GPUColorTargetDescription *color_target_descriptions;
        uint32_t num_color_targets;
        SDL_GPUTextureFormat depth_stencil_format;
        bool has_depth_stencil_target;
        ...;
    } SDL_GPUGraphicsPipelineTargetInfo;
    typedef struct SDL_GPUGraphicsPipelineCreateInfo {
        SDL_GPUShader *vertex_shader;
        SDL_GPUShader *fragment_shader;
        SDL_GPUVertexInputState vertex_input_state;
        SDL_GPUPrimitiveType primitive_type;
        SDL_GPURasterizerState rasterizer_state;
        SDL_GPUMultisampleState multisample_state;
        SDL_GPUDepthStencilState depth_stencil_state;
        SDL_GPUGraphicsPipelineTargetInfo target_info;
        SDL_PropertiesID props;
    } SDL_GPUGraphicsPipelineCreateInfo;
    typedef struct SDL_GPUComputePipelineCreateInfo {
        size_t code_size;
        const uint8_t *code;
        const char *entrypoint;
        SDL_GPUShaderFormat format;
        uint32_t num_samplers;
        uint32_t num_readonly_storage_textures;
        uint32_t num_readonly_storage_buffers;
        uint32_t num_readwrite_storage_textures;
        uint32_t num_readwrite_storage_buffers;
        uint32_t num_uniform_buffers;
        uint32_t threadcount_x;
        uint32_t threadcount_y;
        uint32_t threadcount_z;
        SDL_PropertiesID props;
    } SDL_GPUComputePipelineCreateInfo;
    typedef struct SDL_GPUColorTargetInfo {
        SDL_GPUTexture *texture;
        uint32_t mip_level;
        uint32_t layer_or_depth_plane;
        SDL_FColor clear_color;
        SDL_GPULoadOp load_op;
        SDL_GPUStoreOp store_op;
        SDL_GPUTexture *resolve_texture;
        uint32_t resolve_mip_level;
        uint32_t resolve_layer;
        bool cycle;
        bool cycle_resolve_texture;
        ...;
    } SDL_GPUColorTargetInfo;
    typedef struct SDL_GPUDepthStencilTargetInfo {
        SDL_GPUTexture *texture;
        float clear_depth;
        SDL_GPULoadOp load_op;
        SDL_GPUStoreOp store_op;
        SDL_GPULoadOp stencil_load_op;
        SDL_GPUStoreOp stencil_store_op;
        bool cycle;
        uint8_t clear_stencil;
        uint8_t mip_level;
        uint8_t layer;
    } SDL_GPUDepthStencilTargetInfo;
    typedef struct SDL_GPUBlitInfo {
        SDL_GPUBlitRegion source;
        SDL_GPUBlitRegion destination;
        SDL_GPULoadOp load_op;
        SDL_FColor clear_color;
        SDL_FlipMode flip_mode;
        SDL_GPUFilter filter;
        bool cycle;
        ...;
    } SDL_GPUBlitInfo;
    typedef struct SDL_GPUBufferBinding {
        SDL_GPUBuffer *buffer;
        uint32_t offset;
    } SDL_GPUBufferBinding;
    typedef struct SDL_GPUTextureSamplerBinding {
        SDL_GPUTexture *texture;
        SDL_GPUSampler *sampler;
    } SDL_GPUTextureSamplerBinding;
    typedef struct SDL_GPUStorageBufferReadWriteBinding {
        SDL_GPUBuffer *buffer;
        bool cycle;
        ...;
    } SDL_GPUStorageBufferReadWriteBinding;
    typedef struct SDL_GPUStorageTextureReadWriteBinding {
        SDL_GPUTexture *texture;
        uint32_t mip_level;
        uint32_t layer;
        bool cycle;
        ...;
    } SDL_GPUStorageTextureReadWriteBinding;

    /* events: the members the demo reads */
    typedef enum {
        SDL_EVENT_QUIT = ...,
        SDL_EVENT_KEY_DOWN = ...,
        SDL_EVENT_KEY_UP = ...,
        SDL_EVENT_MOUSE_MOTION = ...,
        SDL_EVENT_MOUSE_BUTTON_DOWN = ...,
        ...
    } SDL_EventType;
    typedef struct SDL_KeyboardEvent { SDL_Keycode key; bool down; bool repeat; ...; } SDL_KeyboardEvent;
    typedef struct SDL_MouseMotionEvent { SDL_MouseButtonFlags state; float xrel; float yrel; ...; } SDL_MouseMotionEvent;
    typedef union SDL_Event { uint32_t type; SDL_KeyboardEvent key; SDL_MouseMotionEvent motion; ...; } SDL_Event;

    void *SDL_LoadFile(const char *file, size_t *datasize);
    void SDL_free(void *mem);
    bool SDL_CreateDirectory(const char *path);
    SDL_Surface *SDL_CreateSurfaceFrom(int width, int height, SDL_PixelFormat format, void *pixels, int pitch);
    bool SDL_SavePNG(SDL_Surface *surface, const char *file);
    void SDL_DestroySurface(SDL_Surface *surface);
    bool SDL_Init(SDL_InitFlags flags);
    void SDL_Quit(void);
    const char *SDL_GetError(void);
    bool SDL_SetHint(const char *name, const char *value);
    SDL_Window *SDL_CreateWindow(const char *title, int w, int h, SDL_WindowFlags flags);
    void SDL_DestroyWindow(SDL_Window *window);
    bool SDL_SetWindowTitle(SDL_Window *window, const char *title);
    bool SDL_SetWindowRelativeMouseMode(SDL_Window *window, bool enabled);
    bool SDL_PollEvent(SDL_Event *event);
    uint64_t SDL_GetTicksNS(void);
    SDL_GPUDevice *SDL_CreateGPUDevice(SDL_GPUShaderFormat format_flags, bool debug_mode, const char *name);
    void SDL_DestroyGPUDevice(SDL_GPUDevice *device);
    const char *SDL_GetGPUDeviceDriver(SDL_GPUDevice *device);
    SDL_GPUShaderFormat SDL_GetGPUShaderFormats(SDL_GPUDevice *device);
    SDL_GPUComputePipeline *SDL_CreateGPUComputePipeline(SDL_GPUDevice *device, const SDL_GPUComputePipelineCreateInfo *createinfo);
    SDL_GPUGraphicsPipeline *SDL_CreateGPUGraphicsPipeline(SDL_GPUDevice *device, const SDL_GPUGraphicsPipelineCreateInfo *createinfo);
    SDL_GPUSampler *SDL_CreateGPUSampler(SDL_GPUDevice *device, const SDL_GPUSamplerCreateInfo *createinfo);
    SDL_GPUShader *SDL_CreateGPUShader(SDL_GPUDevice *device, const SDL_GPUShaderCreateInfo *createinfo);
    SDL_GPUTexture *SDL_CreateGPUTexture(SDL_GPUDevice *device, const SDL_GPUTextureCreateInfo *createinfo);
    SDL_GPUBuffer *SDL_CreateGPUBuffer(SDL_GPUDevice *device, const SDL_GPUBufferCreateInfo *createinfo);
    SDL_GPUTransferBuffer *SDL_CreateGPUTransferBuffer(SDL_GPUDevice *device, const SDL_GPUTransferBufferCreateInfo *createinfo);
    void SDL_ReleaseGPUTexture(SDL_GPUDevice *device, SDL_GPUTexture *texture);
    void SDL_ReleaseGPUTransferBuffer(SDL_GPUDevice *device, SDL_GPUTransferBuffer *transfer_buffer);
    void SDL_ReleaseGPUBuffer(SDL_GPUDevice *device, SDL_GPUBuffer *buffer);
    void SDL_ReleaseGPUShader(SDL_GPUDevice *device, SDL_GPUShader *shader);
    void SDL_ReleaseGPUSampler(SDL_GPUDevice *device, SDL_GPUSampler *sampler);
    void SDL_ReleaseGPUComputePipeline(SDL_GPUDevice *device, SDL_GPUComputePipeline *compute_pipeline);
    void SDL_ReleaseGPUGraphicsPipeline(SDL_GPUDevice *device, SDL_GPUGraphicsPipeline *graphics_pipeline);
    SDL_GPUCommandBuffer *SDL_AcquireGPUCommandBuffer(SDL_GPUDevice *device);
    void SDL_PushGPUVertexUniformData(SDL_GPUCommandBuffer *command_buffer, uint32_t slot_index, const void *data, uint32_t length);
    void SDL_PushGPUFragmentUniformData(SDL_GPUCommandBuffer *command_buffer, uint32_t slot_index, const void *data, uint32_t length);
    void SDL_PushGPUComputeUniformData(SDL_GPUCommandBuffer *command_buffer, uint32_t slot_index, const void *data, uint32_t length);
    SDL_GPURenderPass *SDL_BeginGPURenderPass(SDL_GPUCommandBuffer *command_buffer, const SDL_GPUColorTargetInfo *color_target_infos, uint32_t num_color_targets, const SDL_GPUDepthStencilTargetInfo *depth_stencil_target_info);
    void SDL_BindGPUGraphicsPipeline(SDL_GPURenderPass *render_pass, SDL_GPUGraphicsPipeline *graphics_pipeline);
    void SDL_SetGPUViewport(SDL_GPURenderPass *render_pass, const SDL_GPUViewport *viewport);
    void SDL_BindGPUVertexBuffers(SDL_GPURenderPass *render_pass, uint32_t first_slot, const SDL_GPUBufferBinding *bindings, uint32_t num_bindings);
    void SDL_BindGPUIndexBuffer(SDL_GPURenderPass *render_pass, const SDL_GPUBufferBinding *binding, SDL_GPUIndexElementSize index_element_size);
    void SDL_BindGPUVertexStorageBuffers(SDL_GPURenderPass *render_pass, uint32_t first_slot, SDL_GPUBuffer *const *storage_buffers, uint32_t num_bindings);
    void SDL_BindGPUFragmentSamplers(SDL_GPURenderPass *render_pass, uint32_t first_slot, const SDL_GPUTextureSamplerBinding *texture_sampler_bindings, uint32_t num_bindings);
    void SDL_BindGPUFragmentStorageBuffers(SDL_GPURenderPass *render_pass, uint32_t first_slot, SDL_GPUBuffer *const *storage_buffers, uint32_t num_bindings);
    void SDL_DrawGPUIndexedPrimitives(SDL_GPURenderPass *render_pass, uint32_t num_indices, uint32_t num_instances, uint32_t first_index, int32_t vertex_offset, uint32_t first_instance);
    void SDL_DrawGPUPrimitives(SDL_GPURenderPass *render_pass, uint32_t num_vertices, uint32_t num_instances, uint32_t first_vertex, uint32_t first_instance);
    void SDL_EndGPURenderPass(SDL_GPURenderPass *render_pass);
    SDL_GPUComputePass *SDL_BeginGPUComputePass(SDL_GPUCommandBuffer *command_buffer, const SDL_GPUStorageTextureReadWriteBinding *storage_texture_bindings, uint32_t num_storage_texture_bindings, const SDL_GPUStorageBufferReadWriteBinding *storage_buffer_bindings, uint32_t num_storage_buffer_bindings);
    void SDL_BindGPUComputePipeline(SDL_GPUComputePass *compute_pass, SDL_GPUComputePipeline *compute_pipeline);
    void SDL_BindGPUComputeStorageBuffers(SDL_GPUComputePass *compute_pass, uint32_t first_slot, SDL_GPUBuffer *const *storage_buffers, uint32_t num_bindings);
    void SDL_DispatchGPUCompute(SDL_GPUComputePass *compute_pass, uint32_t groupcount_x, uint32_t groupcount_y, uint32_t groupcount_z);
    void SDL_EndGPUComputePass(SDL_GPUComputePass *compute_pass);
    void *SDL_MapGPUTransferBuffer(SDL_GPUDevice *device, SDL_GPUTransferBuffer *transfer_buffer, bool cycle);
    void SDL_UnmapGPUTransferBuffer(SDL_GPUDevice *device, SDL_GPUTransferBuffer *transfer_buffer);
    SDL_GPUCopyPass *SDL_BeginGPUCopyPass(SDL_GPUCommandBuffer *command_buffer);
    void SDL_UploadToGPUTexture(SDL_GPUCopyPass *copy_pass, const SDL_GPUTextureTransferInfo *source, const SDL_GPUTextureRegion *destination, bool cycle);
    void SDL_UploadToGPUBuffer(SDL_GPUCopyPass *copy_pass, const SDL_GPUTransferBufferLocation *source, const SDL_GPUBufferRegion *destination, bool cycle);
    void SDL_DownloadFromGPUTexture(SDL_GPUCopyPass *copy_pass, const SDL_GPUTextureRegion *source, const SDL_GPUTextureTransferInfo *destination);
    void SDL_EndGPUCopyPass(SDL_GPUCopyPass *copy_pass);
    void SDL_BlitGPUTexture(SDL_GPUCommandBuffer *command_buffer, const SDL_GPUBlitInfo *info);
    bool SDL_ClaimWindowForGPUDevice(SDL_GPUDevice *device, SDL_Window *window);
    void SDL_ReleaseWindowFromGPUDevice(SDL_GPUDevice *device, SDL_Window *window);
    bool SDL_WindowSupportsGPUPresentMode(SDL_GPUDevice *device, SDL_Window *window, SDL_GPUPresentMode present_mode);
    bool SDL_SetGPUSwapchainParameters(SDL_GPUDevice *device, SDL_Window *window, SDL_GPUSwapchainComposition swapchain_composition, SDL_GPUPresentMode present_mode);
    bool SDL_WaitAndAcquireGPUSwapchainTexture(SDL_GPUCommandBuffer *command_buffer, SDL_Window *window, SDL_GPUTexture **swapchain_texture, uint32_t *swapchain_texture_width, uint32_t *swapchain_texture_height);
    bool SDL_SubmitGPUCommandBuffer(SDL_GPUCommandBuffer *command_buffer);
    SDL_GPUFence *SDL_SubmitGPUCommandBufferAndAcquireFence(SDL_GPUCommandBuffer *command_buffer);
    bool SDL_WaitForGPUIdle(SDL_GPUDevice *device);
    bool SDL_WaitForGPUFences(SDL_GPUDevice *device, bool wait_all, SDL_GPUFence *const *fences, uint32_t num_fences);
    void SDL_ReleaseGPUFence(SDL_GPUDevice *device, SDL_GPUFence *fence);
""")
ffibuilder.set_source(
    "_sdl",
    "#include <SDL3/SDL.h>",
    libraries=["SDL3"],
    include_dirs=["sdl3/include"],
    library_dirs=["sdl3/lib"],
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)

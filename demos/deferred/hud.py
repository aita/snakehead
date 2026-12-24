# SPDX-License-Identifier: MIT
"""The display over the picture: text in a small font of its own, and bars."""

from typing import Final

from _sdl import ffi, lib
from gpu import Commands, CopyPass, Floats, Gpu, PipelineOptions, Texture, Words, sampler_bindings

# 5 x 7 dots for each character: seven rows, two hexadecimal digits a row, the left dot 16
FONT = {
    "0": "0E11131519110E", "1": "040C040404040E", "2": "0E11010204081F", "3": "1F02040201110E",
    "4": "02060A121F0202", "5": "1F101E0101110E", "6": "0608101E11110E", "7": "1F010204080808",
    "8": "0E11110E11110E", "9": "0E11110F01020C", "A": "0E11111F111111", "B": "1E11111E11111E",
    "C": "0E11101010110E", "D": "1C12111111121C", "E": "1F10101E10101F", "F": "1F10101E101010",
    "G": "0E11101711110F", "H": "1111111F111111", "I": "0E04040404040E", "J": "0702020202120C",
    "K": "11121418141211", "L": "1010101010101F", "M": "111B1515111111", "N": "11111915131111",
    "O": "0E11111111110E", "P": "1E11111E101010", "Q": "0E11111115120D", "R": "1E11111E141211",
    "S": "0F10100E01011E", "T": "1F040404040404", "U": "1111111111110E", "V": "11111111110A04",
    "W": "11111115151B11", "X": "11110A040A1111", "Y": "1111110A040404", "Z": "1F01020408101F",
    ".": "00000000000C0C", ",": "000000000C0408", ":": "000C0C000C0C00", "-": "0000001F000000",
    "+": "0004041F040400", "/": "00010204081000", "%": "18190204081303", "=": "00001F001F0000",
    "(": "02040808080402", ")": "08040202020408", "_": "1F1F1F1F1F1F1F",
}  # fmt: skip
CELL_WIDTH: Final = 6
CELL_HEIGHT: Final = 8
COLUMNS: Final = 16
FIRST: Final = 32  # the characters from the space to _, whose cell is full: bars are drawn with it
FLOATS_PER_VERTEX: Final = 5
MOST: Final = 4000  # rectangles

WHITE: Final = 0xFFF4F0EA  # alpha, blue, green, red
DIM: Final = 0xFFB0A8A0
ACCENT: Final = 0xFF50B8FF
SHADE: Final = 0x90100C0A


def font_texture(gpu: Gpu) -> Texture:
    width, height = COLUMNS * CELL_WIDTH, 4 * CELL_HEIGHT
    dots = bytearray(width * height)
    for character, rows in FONT.items():
        k = ord(character) - FIRST
        for y in range(7):
            row = int(rows[y * 2 : y * 2 + 2], 16)
            for x in range(5):
                if row & (16 >> x):
                    at = (k // COLUMNS * CELL_HEIGHT + y) * width + k % COLUMNS * CELL_WIDTH + x
                    dots[at] = 255
    return gpu.picture(lib.SDL_GPU_TEXTUREFORMAT_R8_UNORM, width, height, bytes(dots))


class Hud:
    def __init__(self, gpu: Gpu, target: Texture) -> None:
        options = PipelineOptions([target.form])
        options.glyphs = True
        options.cull = False
        options.blend = "over"
        self.pipeline = gpu.pipeline(
            gpu.shader("hud.vert", 0, 0, 1), gpu.shader("hud.frag", 1, 0, 0), options
        )
        self.bindings = sampler_bindings([(font_texture(gpu), gpu.sampler(False))])
        self.buffer = gpu.buffer(lib.SDL_GPU_BUFFERUSAGE_VERTEX, MOST * 6 * FLOATS_PER_VERTEX * 4)
        self.vertex_binding = ffi.new("SDL_GPUBufferBinding *", {"buffer": self.buffer.handle})
        self.info = ffi.new("SDL_GPUColorTargetInfo *")
        self.info.texture = target.handle
        self.info.load_op = lib.SDL_GPU_LOADOP_LOAD
        self.info.store_op = lib.SDL_GPU_STOREOP_STORE
        self.count = 0  # rectangles written this frame
        self.floats: Floats = ffi.NULL
        self.words: Words = ffi.NULL
        self.size = max(round(target.height / 540), 1)  # pixels to a dot

    def begin(self) -> None:
        self.floats = self.buffer.floats()
        self.words = ffi.cast("uint32_t *", self.floats)
        self.count = 0

    def rectangle(
        self, x: float, y: float, w: float, h: float, u: float, v: float, uw: float, color: int
    ) -> None:
        """u, v, uw: the dots of the font it shows, a cell high."""
        if self.count == MOST:
            return
        k = self.count * 6 * FLOATS_PER_VERTEX
        out, words = self.floats, self.words
        for i in range(6):
            right = 1.0 if i in (1, 2, 4) else 0.0
            low = 1.0 if i in (2, 4, 5) else 0.0
            out[k] = x + right * w
            out[k + 1] = y + low * h
            out[k + 2] = u + right * uw
            out[k + 3] = v + low * (CELL_HEIGHT if uw > 0.0 else 0)
            words[k + 4] = color
            k += FLOATS_PER_VERTEX
        self.count += 1

    def bar(self, x: float, y: float, w: float, h: float, color: int) -> None:
        # one dot of _'s cell, which is full
        self.rectangle(x, y, w, h, 15.0 * CELL_WIDTH + 2.5, 3.0 * CELL_HEIGHT + 2.5, 0.0, color)

    def text(self, x: float, y: float, words: str, color: int = WHITE) -> None:
        w, h = float(CELL_WIDTH * self.size), float(CELL_HEIGHT * self.size)
        for character in words.upper():
            k = ord(character) - FIRST
            if 0 < k < 63:
                u, v = float(k % COLUMNS * CELL_WIDTH), float(k // COLUMNS * CELL_HEIGHT)
                self.rectangle(x, y, w, h, u, v, float(CELL_WIDTH), color)
            x += w

    def upload(self, copy: CopyPass) -> None:
        self.buffer.upload(copy, self.count * 6 * FLOATS_PER_VERTEX * 4)

    def draw(self, commands: Commands) -> None:
        if self.count == 0:
            return
        p = lib.SDL_BeginGPURenderPass(commands, self.info, 1, ffi.NULL)
        lib.SDL_BindGPUGraphicsPipeline(p, self.pipeline)
        lib.SDL_BindGPUFragmentSamplers(p, 0, self.bindings, 1)
        lib.SDL_BindGPUVertexBuffers(p, 0, self.vertex_binding, 1)
        lib.SDL_DrawGPUPrimitives(p, self.count * 6, 1, 0, 0)
        lib.SDL_EndGPURenderPass(p)

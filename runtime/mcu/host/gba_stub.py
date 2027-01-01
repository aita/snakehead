# SPDX-License-Identifier: MIT
"""The Game Boy Advance's host API (gba.hpp) as the stub gba.pyi. It includes the runtime and
the board's headers: `snakehead stubgen` runs from runtime/mcu/games/gba's snakehead.toml."""
from snakehead.stubs import stubgen

stubgen(
    header="gba.hpp",
    namespace="gba",
    output="gba.pyi",
    module="gba",
)

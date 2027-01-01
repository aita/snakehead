# SPDX-License-Identifier: MIT
"""The PlayStation's host API (psx.hpp) as the stub psx.pyi. It includes the board's header:
`snakehead stubgen` runs from runtime/mcu/games/ps1's snakehead.toml."""
from snakehead.stubs import stubgen

stubgen(
    header="psx.hpp",
    namespace="psx",
    output="psx.pyi",
    module="psx",
)

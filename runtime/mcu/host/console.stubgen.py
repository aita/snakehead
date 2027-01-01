# SPDX-License-Identifier: MIT
"""The consoles' common host API (console.hpp) as the stub console.pyi."""
from snakehead.stubs import stubgen

stubgen(
    header="console.hpp",
    namespace="console",
    output="console.pyi",
    module="console",
)

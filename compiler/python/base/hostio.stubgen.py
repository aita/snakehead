# SPDX-License-Identifier: MIT
"""Reading and writing files (hostio.hpp) as the stub hostio.pyi."""
from snakehead.stubs import stubgen

stubgen(
    header="hostio.hpp",
    namespace="hostio",
    output="hostio.pyi",
    module="hostio",
)

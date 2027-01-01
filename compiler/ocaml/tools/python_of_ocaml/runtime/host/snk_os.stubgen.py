# SPDX-License-Identifier: MIT
"""What the translated compiler asks of the system (snk_os.hpp) as the stub snk_os.pyi."""
from snakehead.stubs import stubgen

stubgen(
    header="snk_os.hpp",
    namespace="snk_os",
    output="snk_os.pyi",
    module="snk_os",
)

"""The controls test's host API (tests/hosts/controls/controls.hpp), read from its own stub."""
from snakehead.stubs import stubgen

stubgen(
    header="../../hosts/controls/controls.hpp",
    namespace="controls",
    output="../../hosts/controls/controls.pyi",
    trace_output="../../hosts/controls/controls_trace.cpp",
    descriptors=True,
    attributes=True,
    module="controls",
)

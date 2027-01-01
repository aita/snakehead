"""The pads test's host API (tests/hosts/pads/pads.hpp), read from its own stub."""
from snakehead.stubs import stubgen

stubgen(
    header="../../hosts/pads/pads.hpp",
    namespace="pads",
    output="../../hosts/pads/pads.pyi",
    trace_output="../../hosts/pads/pads_trace.cpp",
    descriptors=True,
    attributes=True,
    module="pads",
)

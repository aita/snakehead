"""The vectors test's host API (tests/hosts/vectors/vectors.hpp), read from its own stub."""
from snakehead.stubs import stubgen

stubgen(
    header="../../hosts/vectors/vectors.hpp",
    namespace="vectors",
    output="../../hosts/vectors/vectors.pyi",
    trace_output="../../hosts/vectors/vectors_trace.cpp",
    descriptors=True,
    attributes=True,
    module="vectors",
)

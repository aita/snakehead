"""The troupe test's host API (circus.hpp) as the stub circus.pyi."""
from snakehead.stubs import function, stubgen

stubgen(
    header="circus.hpp",
    namespace="circus",
    output="circus.pyi",
    trace_output="circus_trace.cpp",
    descriptors=True,
    attributes=True,
    module="circus",
    functions={"circus::encore": function(reenters=True)},
)

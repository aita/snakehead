"""The pads test's host API (pads.hpp) as the stub pads.pyi: classes with snakehead_operators as
containers, and the trace functions, collector types and descriptors as pads_trace.cpp."""
from snakehead.stubs import function, stubgen

stubgen(
    header="pads.hpp",
    namespace="pads",
    output="pads.pyi",
    trace_output="pads_trace.cpp",
    descriptors=True,
    attributes=True,
    module="pads",
    functions={
        "pads::Pads::plug": function(allocates=True),
        "pads::Slots::at": function(allocates=True),
        "pads::Seats::at": function(optional=True, noraise=True),
        # (an index out of range is an IndexError all the same)
        "pads::Names::at": function(noraise=True),
        "pads::Seats::len": function(noraise=True),
    },
)

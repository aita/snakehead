"""The vectors test's host API (vectors.hpp) as the stub vectors.pyi: classes with operators, and the
trace functions, collector types and descriptors as vectors_trace.cpp."""
from snakehead.stubs import function, stubgen

stubgen(
    header="vectors.hpp",
    namespace="vectors",
    output="vectors.pyi",
    trace_output="vectors_trace.cpp",
    descriptors=True,
    attributes=True,
    module="vectors",
    exclude=["vectors::compared"],
    functions={
        # (making one reports nothing: no test after `Vec(x, y)`)
        "vectors::Vec::Vec": function(noraise=True),
        "vectors::Body::pos": function(property=True, setter="set_pos"),
        "vectors::Body::sets": function(property=True),
        "vectors::Body::goal": function(property=True, optional=True, setter="set_goal"),
        "vectors::Body::cap": function(property=True, setter="set_cap"),
        "vectors::Track::init": function(allocates=True),
        "vectors::Row::at": function(allocates=True),
    },
)

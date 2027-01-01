"""The gauge test's host API (gauge.hpp) as the stub gauge.pyi, with its fields, constructors and
properties, and Panel's trace function and the classes' collector types and descriptors as
gauge_trace.cpp."""
from snakehead.stubs import function, stubgen

stubgen(
    header="gauge.hpp",
    namespace="gauge",
    output="gauge.pyi",
    trace_output="gauge_trace.cpp",
    descriptors=True,
    attributes=True,
    module="gauge",
    functions={
        "gauge::Dial::limit": function(property=True, setter="set_limit"),
        "gauge::Dial::over": function(property=True),
        "gauge::Panel::dial": function(optional=True),
        "gauge::make_dial": function(allocates=True),
    },
)

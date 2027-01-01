"""The attrs test's host API (tests/hosts/attrs/shapes.cppm), read from its own stub: its properties."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="../../hosts/attrs/shapes.cppm",
    output="../../hosts/attrs/shapes.pyi",
    trace_output="../../hosts/attrs/shapes_trace.cpp",
    descriptors=True,
    attributes=True,
    module="shapes",
    exclude=["shapes::run_program"],
    functions={
        "shapes::Point::area": function(property=True),
        "shapes::Point::zoom": function(property=True, setter="set_zoom"),
        "shapes::Point::level": function(property=True, setter="set_level"),
        "shapes::Point::title": function(property=True, setter="set_title"),
        "shapes::Point::sets": function(property=True),
        "shapes::Labeled::label": function(property=True, optional=True),
        "shapes::Point::norm2": function(no_override="the host computes it its own way"),
    },
)

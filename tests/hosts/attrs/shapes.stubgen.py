"""The attrs test's host API (shapes.cppm) as the stub shapes.pyi, with attributes=True (fields,
constructors as __init__, module variables, default values), and Labeled's trace function and
every class's collector type and descriptor as shapes_trace.cpp."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="shapes.cppm",
    output="shapes.pyi",
    trace_output="shapes_trace.cpp",
    descriptors=True,
    attributes=True,
    module="shapes",
    exclude=["shapes::run_program"],
    functions={
        "shapes::Point::area": function(property=True),
        # properties a script also writes: obj.zoom = v calls set_zoom(v)
        "shapes::Point::zoom": function(property=True, setter="set_zoom"),
        "shapes::Point::level": function(property=True, setter="set_level"),
        "shapes::Point::title": function(property=True, setter="set_title"),
        "shapes::Point::sets": function(property=True),
        # ... and None: a std::optional, or a pointer with optional=True
        "shapes::Point::limit": function(property=True, setter="set_limit"),
        "shapes::Point::rank": function(property=True, setter="set_rank"),
        "shapes::Point::note": function(property=True, setter="set_note"),
        "shapes::Labeled::label": function(property=True, optional=True, setter="set_label"),
        "shapes::Counter::plus": function(noraise=True),
        "shapes::Point::norm2": function(no_override="the host computes it its own way"),
    },
)

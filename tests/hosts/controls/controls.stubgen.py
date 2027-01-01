"""The controls test's host API (controls.hpp) as the stub controls.pyi: *args and keyword-only
parameters, and std::span parameters as `T | list[T]`."""
from snakehead.stubs import function, stubgen

stubgen(
    header="controls.hpp",
    namespace="controls",
    output="controls.pyi",
    trace_output="controls_trace.cpp",
    descriptors=True,
    attributes=True,
    module="controls",
    exclude=["controls::joined"],
    functions={
        "controls::Button::init": function(keyword_only="hold"),
        "controls::Controls::button": function(args="keys", allocates=True),
        "controls::Controls::longest": function(args="of", optional=True),
        "controls::sum": function(args="xs"),
        "controls::count": function(args="flags"),
        "controls::weigh": function(args="xs"),
        "controls::clamp": function(keyword_only="low"),
        "controls::find": function(args="names"),
        "controls::held": function(args="keys"),
    },
)

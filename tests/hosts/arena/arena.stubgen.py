"""The arena host's API (arena.hpp) as the stub arena.pyi (docs/hosts.md, "Writing a host")."""
from snakehead.stubs import function, stubgen

stubgen(
    header="arena.hpp",
    namespace="arena",
    output="arena.pyi",
    trace_output="arena_trace.cpp",
    descriptors=True,
    attributes=True,
    module="arena",
    exclude=["arena::shown", "arena::run_frames", "arena::run_program"],
    functions={
        "arena::Node::pos": function(property=True, setter="set_pos", allocates=True),
        "arena::Scene::place": function(args="nodes", allocates=True),
    },
)

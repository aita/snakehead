"""The tree test's host API, read from its own stub (tests/hosts/tree/tree.pyi) and trace
function (tests/hosts/tree/tree_trace.cpp)."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="../../hosts/tree/tree.cppm",
    output="../../hosts/tree/tree.pyi",
    trace_output="../../hosts/tree/tree_trace.cpp",
    descriptors=True,
    module="tree",
    exclude=["tree::install", "tree::dispatch", "tree::queued"],
    functions={
        "tree::link": function(allocates=True),
        "tree::adopt_all": function(allocates=True),
        "tree::children_of": function(allocates=True),
        "tree::measure": function(allocates=True),
        "tree::flush": function(reenters=True),
    },
)

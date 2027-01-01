"""The tree test's host API (tree.cppm) as the stub tree.pyi, and TreeNode's trace function
(generated from its member and member_vec fields), collector type and descriptor as
tree_trace.cpp."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="tree.cppm",
    output="tree.pyi",
    trace_output="tree_trace.cpp",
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

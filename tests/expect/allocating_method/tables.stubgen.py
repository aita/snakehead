"""The tables test's host API, read from its own stub (tests/hosts/tables/tables.pyi)."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="../../hosts/tables/tables.cppm",
    output="../../hosts/tables/tables.pyi",
    module="tables",
    functions={
        "tables::tally": function(allocates=True),
        "tables::bump": function(allocates=True),
        "tables::place": function(allocates=True),
        "tables::multiples": function(allocates=True),
        "tables::tag": function(allocates=True),
        "tables::watched": function(allocates=True),
        "tables::Shelf::contents": function(allocates=True),
        "tables::Shelf::replay": function(reenters=True),
    },
)

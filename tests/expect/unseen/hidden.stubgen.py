"""The unseen-type check's host API (hidden.cppm) as the stub hidden.pyi."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="hidden.cppm",
    output="hidden.pyi",
    module="hidden",
    exclude=["hidden::Hidden"],
    functions={"hidden::make": function(allocates=True)},
)

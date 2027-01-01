"""A stub written by hand, not by snakehead stubgen (which leaves out what it holds): the checker's
own guard against a host method marked @reenters (SPEC.md 5.2 B19)."""
from snakehead.stubs import stubgen

stubgen(
    module_interface="handmade.cppm",
    output="handmade.pyi",
    module="handmade",
)

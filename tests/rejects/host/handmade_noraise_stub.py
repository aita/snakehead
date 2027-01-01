"""A stub written by hand (no handmade_noraise.cppm exists): @noraise on a host function, which the
stub reader rejects (it is for a host class's methods, SPEC.md 5.2 B5)."""
from snakehead.stubs import stubgen

stubgen(
    module_interface="handmade_noraise.cppm",
    output="handmade_noraise.pyi",
    module="handmade_noraise",
)

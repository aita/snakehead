"""A stub written by hand (no handmade_setter.cppm exists): a host property's setter that takes
another type than the property's, which the stub reader rejects."""
from snakehead.stubs import stubgen

stubgen(
    module_interface="handmade_setter.cppm",
    output="handmade_setter.pyi",
    module="handmade_setter",
)

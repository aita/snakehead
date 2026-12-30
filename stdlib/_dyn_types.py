# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""types for dynamic code: the types of its functions and generators as values, SimpleNamespace and MappingProxyType
(compiler/ocaml/src/syntax/twins.ml)."""


def _function():
    pass


def _generator():
    yield


FunctionType = type(_function)
LambdaType = FunctionType
GeneratorType = type(_generator())
BuiltinFunctionType = type(len)
BuiltinMethodType = BuiltinFunctionType


class SimpleNamespace:
    def __init__(self, mapping_or_iterable=(), /, **kwargs):
        for name, value in dict(mapping_or_iterable).items():
            if not isinstance(name, str):
                raise TypeError("keywords must be strings")
            setattr(self, name, value)
        for name, value in kwargs.items():
            setattr(self, name, value)

    def __repr__(self):
        return "namespace(" + ", ".join([name + "=" + repr(value) for name, value in vars(self).items()]) + ")"

    def __eq__(self, other):
        if isinstance(other, SimpleNamespace):
            return vars(self) == vars(other)
        return NotImplemented


class mappingproxy:
    def __init__(self, mapping, /):
        if isinstance(mapping, (list, tuple)) or not hasattr(mapping, "__getitem__"):
            raise TypeError("mappingproxy() argument must be a mapping, not " + type(mapping).__name__)
        self._snk_mapping = mapping

    def __getitem__(self, key, /):
        return self._snk_mapping[key]

    def __len__(self):
        return len(self._snk_mapping)

    def __iter__(self):
        return iter(self._snk_mapping)

    def __reversed__(self):
        return reversed(self._snk_mapping)

    def __contains__(self, key, /):
        return key in self._snk_mapping

    def __eq__(self, other, /):
        if isinstance(other, mappingproxy):
            return self._snk_mapping == other._snk_mapping
        return self._snk_mapping == other

    def __or__(self, other, /):
        return self._snk_mapping | (other._snk_mapping if isinstance(other, mappingproxy) else other)

    def __ror__(self, other, /):
        return other | self._snk_mapping

    def __repr__(self):
        return "mappingproxy(" + repr(self._snk_mapping) + ")"

    def __str__(self):
        return str(self._snk_mapping)

    def get(self, key, default=None, /):
        return self._snk_mapping.get(key, default)

    def keys(self):
        return self._snk_mapping.keys()

    def values(self):
        return self._snk_mapping.values()

    def items(self):
        return self._snk_mapping.items()

    def copy(self):
        return self._snk_mapping.copy()


MappingProxyType = mappingproxy

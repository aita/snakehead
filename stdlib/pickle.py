# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""Create portable serialized representations of Python objects.

Functions:

    dump(object, file)
    dumps(object) -> string
    loads(bytes) -> object

Misc variables:

    format_version
    compatible_formats

Snakehead: the values of the built-in types and objects of the program's own classes that define nothing
of the pickle protocol (dataclasses and named tuples too); a Pickler without the hooks of a class
below it (persistent_id() and the like), no load() and no Unpickler, no PickleBuffer. The bytes are those of CPython's C pickler. dumps() keeps a stack of its own, so
that no depth of nesting is a RecursionError. loads() finds what the program has, and does not
import a module (docs/design/pickle.md).

Adapted from CPython 3.14's Lib/pickle.py, with the batches, the errors and the messages of
Modules/_pickle.c where the two differ.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: dynamic code with typeshed's types on the public signatures; a list
of what is left to write in place of the recursion of save(); a stream read by position; what a
stream may call is a fixed list.
"""

import struct
from typing import Any

import _compat_pickle
import _snakehead_pickle

__all__ = ["PickleError", "PicklingError", "UnpicklingError", "Pickler", "dump", "dumps", "loads", "HIGHEST_PROTOCOL", "DEFAULT_PROTOCOL"]

# These are purely informational; no code uses these.
format_version = "5.0"                  # File format version we write
compatible_formats = ["1.0",            # Original protocol 0
                      "1.1",            # Protocol 0 with INST added
                      "1.2",            # Original protocol 1
                      "1.3",            # Protocol 1 with BINFLOAT added
                      "2.0",            # Protocol 2
                      "3.0",            # Protocol 3
                      "4.0",            # Protocol 4
                      "5.0",            # Protocol 5
                      ]                 # Old format versions we can read

# This is the highest protocol number we know how to read.
HIGHEST_PROTOCOL: int = 5

# The protocol we write by default.
DEFAULT_PROTOCOL: int = 5


class PickleError(Exception):
    """A common base class for the other pickling exceptions."""
    pass


class PicklingError(PickleError):
    """This exception is raised when an unpicklable object is passed to the
    dump() method.

    """
    pass


class UnpicklingError(PickleError):
    """This exception is raised when there is a problem unpickling an object,
    such as a security violation.

    Note that other exceptions may also be raised during unpickling, including
    (but not necessarily limited to) AttributeError, EOFError, ImportError,
    and IndexError.

    """
    pass


_FRAME_SIZE_MIN = 4
_FRAME_SIZE_TARGET = 64 * 1024
_BATCHSIZE = 1000

# What save() asks of a value: its type, as a number
_INT = 1
_STR = 2
_FLOAT = 3
_BOOL = 4
_NONE = 5
_BYTES = 6
_LIST = 7
_DICT = 8
_TUPLE = 9
_SET = 10
_FROZENSET = 11
_BYTEARRAY = 12
_RANGE = 13
_TYPE = 14

_kinds = {int: _INT, str: _STR, float: _FLOAT, bool: _BOOL, type(None): _NONE, bytes: _BYTES, list: _LIST, dict: _DICT,
          tuple: _TUPLE, set: _SET, frozenset: _FROZENSET, bytearray: _BYTEARRAY, range: _RANGE, type(int): _TYPE}

# What is left of a value that is being written: the kinds of _Step
_ITEMS = 1       # the items of a list, a dict or a set, in batches
_ONE_BY_ONE = 2  # the same in protocol 0, which has no batches
_WHOLE = 3       # the items of a tuple or a frozenset, made once they are all written
_ACTIONS = 4     # a list of what to do, two entries each: _SAVE and a value, _WRITE and bytes, _MEMO and a value

_SAVE = 1
_WRITE = 2
_MEMO = 3
_NAME = 4        # and a module with a name, which is not remembered


# The program's own modules, by name (the compiler writes them here)
_program_modules = ""
# Those of the library, where the program loads others while it runs (else none): a module that is no one's of these is one of them
_library_modules = ""


def _is_program(name):
    return name in _program_modules.split(" ") or _library_modules != "" and name not in _library_modules.split(" ")


# What of a class pickle does not call yet: its objects are refused, never pickled in another way than CPython's
_special = ("__reduce__", "__reduce_ex__", "__getstate__", "__setstate__", "__getnewargs__", "__getnewargs_ex__", "__getinitargs__", "__new__",
            "__slots__", "__setattr__", "__getattr__", "__getattribute__", "__del__", "__fspath__")


class _Class:
    """What pickle knows of a class of the program's"""

    def __init__(self, cls, facts):
        self.cls = cls
        self.namedtuple = facts[0] == "namedtuple"
        self.value = facts[0] == "value"      # held by value: a place that takes one has a copy
        self.frozen = facts[0] == "frozen" or self.value
        self.why = None       # why its objects are not pickled
        self.date = False     # whether it is datetime.date, which pickles as CPython's __reduce__() has it
        self.fields = []
        self.needed = []      # those that every object has
        self.properties = [name[1:] for name in facts[1].split() if name[0] == "="]
        self.held = {}        # of the fields that typed code holds in a form of its own, what that is (_parsed)
        for one in facts[3].split(";"):
            if one:
                name, _, what = one.partition(":")
                self.held[name] = _parsed(what, 0)[0]
        for i in range(4, len(facts), 2):
            self.fields.append(facts[i])
            if facts[i + 1]:
                self.needed.append(facts[i])
        special = facts[1].split()
        for name in _special:
            if name in special:
                self.why = "it defines %s, which pickle of Snakehead does not use yet" % name
        if facts[0] == "slots":
            self.why = "its objects have slots alone, which pickle of Snakehead does not write yet"
        elif facts[0] == "exception":
            self.why = "pickle of Snakehead does not take exceptions yet"
        elif cls.__module__ == "datetime" and cls.__qualname__ == "date":
            self.date = True
        elif hasattr(cls, "__members__"):
            self.why = "pickle of Snakehead does not take the members of Enums yet"
        else:
            for name in facts[2].split():
                if name != "abc" and not _is_program(name):
                    self.why = "pickle of Snakehead does not take objects of the library's classes yet"


def _parsed(text, i):
    """What facts() says of a field, from text[i] on, and where it ends: None for a place that takes a list, a dict, a set or a
    tuple as it is, or a pair of a letter and what the items are held as (snakehead::dyn::PickledClass::held)"""
    kind = text[i]
    if kind == ".":
        return None, i + 1
    if kind == "s":
        return ("s", None), i + 1
    if kind in "ldu":
        items, i = _parsed(text, i + 1)
        return (kind, items), i
    all = []
    i += 1
    while text[i] not in ")>":
        one, i = _parsed(text, i)
        all.append(one)
    return (kind, all), i + 1


_forms = {"l": list, "d": dict, "s": set, "u": tuple, "(": tuple}


def _form(held, kind):
    """The form in which a place that is held so takes a value of the kind; None: as it is"""
    if held is not None and held[0] == "<":
        for one in held[1]:
            if one is not None and _forms[one[0]] is kind:
                return one
        return None
    return held if held is not None and _forms[held[0]] is kind else None


_cached = "_snk_cached_"   # before the name of the field that holds a cached_property's value, or an object's own by a descriptor's name



def _method_of(cls, name):
    """Whether the class has a method or a class of the name, which an object's own value would hide"""
    return hasattr(cls, name) and callable(getattr(cls, name))


_known = {}     # each class seen, and its _Class or None


def _class_of(cls):
    """cls as a _Class; None: it is none of the program's"""
    if cls in _known:
        return _known[cls]
    facts = _snakehead_pickle.facts(cls)
    c = _Class(cls, facts) if facts is not None else None
    _known[cls] = c
    return c


_named = {}     # the program's classes by module and name, once a name was looked for


def _find(module, name):
    """The class of the program's that the module has by the name, or None"""
    if not _named or _library_modules != "" and (module, name) not in _named:
        for cls in _snakehead_pickle.classes():
            if (_is_program(cls.__module__) or cls.__module__ == "datetime" and cls.__qualname__ == "date") and "<locals>" not in cls.__qualname__:
                _named.setdefault((cls.__module__, cls.__qualname__), cls)   # (a program and the library that it loads may each have one)
    return _named.get((module, name))


class _Step:
    """A value of which a part is still to be written."""

    def __init__(self, kind, obj, items, size, one, many):
        self.kind = kind
        self.obj = obj
        self.items = items   # of a dict its keys and values in turn
        self.at = 0          # the next of them
        self.end = 0         # where the batch under way ends
        self.size = size     # how many entries a batch has
        self.one = one       # the opcode that adds one item
        self.many = many     # and the one that adds those since the mark

    def note(self):
        """What CPython's error says of the entry that failed; None: nothing"""
        what = type(self.obj).__name__
        if self.kind == _ACTIONS:
            return None
        if what == "dict":
            return "when serializing dict item %r" % (self.items[self.at - 2],) if self.at % 2 == 0 else None
        if what == "set" or what == "frozenset":
            return "when serializing %s element" % what
        return "when serializing %s item %d" % (what, self.at - 1)


class _Writer:
    """What pickle.Pickler does for one value."""

    def __init__(self, protocol, fix_imports):
        self.proto = protocol
        self.bin = protocol >= 1
        self.fix_imports = fix_imports and protocol < 3
        self.framing = protocol >= 4
        self.buf = bytearray()   # the frame under way
        self.chunks = []         # what is written before it
        # the values written so far, by id(), each with its number; and the values, so that no other gets such an id
        self.memo = {}
        self.kept = []
        self.todo = []
        self.names = {}          # the names of attributes, classes and modules, each one str for all it is written for, as CPython's are

    def dump(self, obj):
        self.buf = bytearray()   # (after a dump() of the same pickler, or one that failed)
        self.chunks = []
        self.todo.clear()
        if self.proto >= 2:
            self.chunks.append(b"\x80" + bytes([self.proto]))
        todo = self.todo
        try:
            self.save(obj)
            while todo:
                step = todo[-1]
                if step.kind == _ITEMS:
                    self.items(step)
                elif step.kind == _WHOLE:
                    self.whole(step)
                elif step.kind == _ACTIONS:
                    self.actions(step)
                else:
                    self.one_by_one(step)
        except BaseException as exc:
            for step in reversed(todo):
                note = step.note()
                if note is not None:
                    exc.add_note(str(note))
            raise
        self.buf += b"."
        self.commit_frame()
        return b"".join(self.chunks)

    # -- frames --

    def commit_frame(self):
        """Ends the frame under way (without frames: puts what is written with the rest)."""
        buf = self.buf
        if len(buf) == 0:
            return
        if self.framing and len(buf) >= _FRAME_SIZE_MIN:
            self.chunks.append(b"\x95" + len(buf).to_bytes(8, "little"))
        self.chunks.append(bytes(buf))
        self.buf = bytearray()

    def write_large_bytes(self, header, payload):
        """The header and the payload outside of any frame"""
        self.commit_frame()
        self.chunks.append(header)
        self.chunks.append(payload)

    # -- the memo --

    def memoize(self, obj):
        # The use of the Unpickler memo length as the memo key is just a
        # convention.  The only requirement is that the memo values be unique.
        idx = len(self.kept)
        if self.proto >= 4:
            self.buf.append(0x94)
        elif not self.bin:
            self.buf += ("p%d\n" % idx).encode("ascii")
        elif idx < 256:
            self.buf.append(0x71)
            self.buf.append(idx)
        else:
            self.buf += b"r" + idx.to_bytes(4, "little")
        self.memo[id(obj)] = idx
        self.kept.append(obj)

    def write_get(self, idx):
        if not self.bin:
            self.buf += ("g%d\n" % idx).encode("ascii")
        elif idx < 256:
            self.buf.append(0x68)
            self.buf.append(idx)
        else:
            self.buf += b"j" + idx.to_bytes(4, "little")

    # -- values --

    def save(self, obj):
        """Writes obj; of one that holds others, its beginning, and puts the rest on self.todo."""
        buf = self.buf
        if self.framing and len(buf) >= _FRAME_SIZE_TARGET:
            self.commit_frame()
            buf = self.buf
        kind = _kinds.get(type(obj))
        if kind == _INT:
            if self.bin and 0 <= obj <= 0xff:
                buf.append(0x4b)
                buf.append(obj)
            else:
                self.save_long(obj)
            return
        if kind == _NONE:
            buf.append(0x4e)
            return
        if kind == _BOOL:
            if self.proto >= 2:
                buf.append(0x88 if obj else 0x89)
            else:
                buf += b"I01\n" if obj else b"I00\n"
            return
        if kind == _FLOAT:
            if self.bin:
                buf.append(0x47)
                buf += struct.pack(">d", obj)
            else:
                buf += ("F" + repr(obj) + "\n").encode("ascii")
            return
        idx = self.memo.get(id(obj))
        if idx is not None:
            self.write_get(idx)
        elif kind == _STR:
            self.save_str(obj)
        elif kind == _LIST:
            self.start_items(obj, obj, b"]", b"(l", 1, 0x61, 0x65)
        elif kind == _DICT:
            items = []
            for k, v in obj.items():
                items.append(k)
                items.append(v)
            self.start_items(obj, items, b"}", b"(d", 2, 0x73, 0x75)
        elif kind == _TUPLE:
            self.save_tuple(obj)
        elif kind == _BYTES:
            self.save_bytes(obj)
        elif kind == _SET:
            if self.proto < 4:
                self.save_reduce(set, (list(obj),), obj)
            else:
                self.start_items(obj, list(obj), b"\x8f", b"", 1, 0, 0x90)
        elif kind == _FROZENSET:
            if self.proto < 4:
                self.save_reduce(frozenset, (list(obj),), obj)
            else:
                buf.append(0x28)
                self.todo.append(_Step(_WHOLE, obj, list(obj), 0, 0, 0x91))
        elif kind == _BYTEARRAY:
            self.save_bytearray(obj)
        elif kind == _RANGE:
            self.save_reduce(range, (obj.start, obj.stop, obj.step), obj)
        elif kind == _TYPE:
            self.save_type(obj)
        elif obj is _codecs_encode:
            self.save_global(obj, "_codecs", "encode")
        elif obj is _getattr:
            self.save_global(obj, "builtins", "getattr")
        elif obj is _reconstructor:
            self.save_global(obj, "copyreg", "_reconstructor")
        elif obj is NotImplemented:
            self.save_global(obj, "builtins", "NotImplemented")
        else:
            name = type(obj).__name__
            if name == "generator":
                raise TypeError("cannot pickle 'generator' object")
            c = _class_of(type(obj))
            if c is None:
                raise TypeError("cannot pickle '%s' object: pickle of Snakehead takes the built-in types and the program's classes alone" % name)
            if c.why is not None:
                raise TypeError("cannot pickle '%s' object: %s" % (name, c.why))
            if c.date:
                self.save_reduce(c.cls, (bytes([obj.year >> 8, obj.year & 0xff, obj.month, obj.day]),), obj)
            else:
                self.save_object(obj, c)

    def save_long(self, obj):
        if -0x80000000 <= obj <= 0x7fffffff:
            if not self.bin:
                self.buf += ("I%d\n" % obj).encode("ascii")
            elif 0 <= obj <= 0xffff:
                self.buf += b"M" + obj.to_bytes(2, "little")
            else:
                self.buf += b"J" + obj.to_bytes(4, "little", signed=True)
            return
        if self.proto < 2:
            self.buf += ("L%dL\n" % obj).encode("ascii")
            return
        # a sign bit is needed too, but for a negative number that is a power of two alone
        n = ((obj if obj >= 0 else ~obj).bit_length() >> 3) + 1
        if n < 256:
            self.buf.append(0x8a)
            self.buf.append(n)
        else:
            self.buf += b"\x8b" + n.to_bytes(4, "little")
        self.buf += obj.to_bytes(n, "little", signed=True)

    def save_str(self, obj):
        if self.bin:
            encoded = obj.encode("utf-8", "surrogatepass")
            n = len(encoded)
            if n <= 0xff and self.proto >= 4:
                self.buf.append(0x8c)
                self.buf.append(n)
                self.buf += encoded
            elif n > 0xffffffff and self.proto >= 4:
                self.write_large_bytes(b"\x8d" + n.to_bytes(8, "little"), encoded)
            elif n > 0xffffffff:
                raise OverflowError("cannot serialize a string larger than 4GiB")
            elif n >= _FRAME_SIZE_TARGET:
                self.write_large_bytes(b"X" + n.to_bytes(4, "little"), encoded)
            else:
                self.buf += b"X" + n.to_bytes(4, "little")
                self.buf += encoded
        else:
            self.buf.append(0x56)
            self.buf += _raw_unicode_escape(obj)
            self.buf.append(10)
        self.memoize(obj)

    def save_bytes(self, obj):
        n = len(obj)
        if self.proto < 3:
            if n == 0:   # bytes object is empty
                self.save_reduce(bytes, (), obj)
            else:
                self.save_reduce(_codecs_encode, (obj.decode("latin-1"), "latin1"), obj)
            return
        if n <= 0xff:
            self.buf.append(0x43)
            self.buf.append(n)
            self.buf += obj
        elif n > 0xffffffff and self.proto >= 4:
            self.write_large_bytes(b"\x8e" + n.to_bytes(8, "little"), obj)
        elif n > 0xffffffff:
            raise OverflowError("cannot serialize a bytes object larger than 4 GiB")
        elif n >= _FRAME_SIZE_TARGET:
            self.write_large_bytes(b"B" + n.to_bytes(4, "little"), obj)
        else:
            self.buf += b"B" + n.to_bytes(4, "little")
            self.buf += obj
        self.memoize(obj)

    def save_bytearray(self, obj):
        n = len(obj)
        if self.proto < 5:
            if n == 0:
                self.save_reduce(bytearray, (), obj)
            else:
                self.save_reduce(bytearray, (bytes(obj),), obj)
            return
        if n >= _FRAME_SIZE_TARGET:
            self.write_large_bytes(b"\x96" + n.to_bytes(8, "little"), bytes(obj))
        else:
            self.buf += b"\x96" + n.to_bytes(8, "little")
            self.buf += obj
        self.memoize(obj)

    def save_tuple(self, obj):
        n = len(obj)
        if n == 0:
            self.buf += b")" if self.bin else b"(t"
            return
        if n <= 3 and self.proto >= 2:
            self.todo.append(_Step(_WHOLE, obj, obj, 0, 0, 0x84 + n))
        else:
            self.buf.append(0x28)
            self.todo.append(_Step(_WHOLE, obj, obj, 0, 0, 0x74))

    def save_object(self, obj, c):
        """An object of the program's: as object.__reduce_ex__() has it"""
        cls = c.cls
        state = None
        if c.namedtuple:
            args = tuple([getattr(obj, name) for name in c.fields])
        else:
            args = ()
            names = self.names
            try:
                held = vars(obj)
            except TypeError as e:   # an attribute of a type that dynamic code does not hold, or their order not known
                raise TypeError("cannot pickle '%s' object: %s" % (cls.__name__, e)) from None
            state = {}
            for name, value in held.items():
                if name not in c.fields and (name in c.properties or _method_of(cls, name)):
                    raise TypeError("cannot pickle '%s' object: its attribute '%s' hides one of its class that is no plain value, which pickle of Snakehead does not load" % (cls.__name__, name))
                name = name.removeprefix(_cached)
                state[names.setdefault(name, name)] = value
        if self.proto >= 2:
            actions = [_SAVE, cls, _SAVE, args, _WRITE, 0x81, _MEMO, obj]
        else:
            base = tuple if c.namedtuple else object
            actions = [_SAVE, _reconstructor, _SAVE, (cls, base, args if c.namedtuple else None), _WRITE, 0x52, _MEMO, obj]
        if state:
            actions.append(_SAVE)
            actions.append(state)
            actions.append(_WRITE)
            actions.append(0x62)
        self.todo.append(_Step(_ACTIONS, obj, actions, 0, 0, 0))

    def save_type(self, obj):
        if obj is type(None):
            self.save_reduce(type(int), (None,), obj)
        elif obj is type(NotImplemented):
            self.save_reduce(type(int), (NotImplemented,), obj)
        elif obj.__module__ == "builtins" and obj.__name__ in _types:
            self.save_global(obj, "builtins", obj.__name__)
        elif "<locals>" in obj.__qualname__:
            raise PicklingError("Can't pickle local object %r" % (obj,))
        elif _find(obj.__module__, obj.__qualname__) is not obj:
            raise PicklingError("Can't pickle %r: it's not found as %s.%s" % (obj, obj.__module__, obj.__qualname__))
        elif self.proto < 4 and "." in obj.__qualname__:
            self.save_nested(obj, obj.__module__, obj.__qualname__.split("."))
        else:
            self.save_global(obj, obj.__module__, obj.__qualname__)

    def save_reduce(self, func, args, obj):
        """A call of func with args, which makes obj"""
        self.todo.append(_Step(_ACTIONS, obj, [_SAVE, func, _SAVE, args, _WRITE, 0x52, _MEMO, obj], 0, 0, 0))

    def save_nested(self, obj, module, path):
        """A class in a class before protocol 4: getattr(getattr(outermost, name), name)"""
        actions = []
        for name in path[1:]:
            actions.append(_SAVE)
            actions.append(_getattr)
            if self.proto < 2:
                actions.append(_WRITE)
                actions.append(0x28)
        actions.append(_NAME)
        actions.append((module, path[0]))
        for name in path[1:]:
            for x in (_SAVE, name, _WRITE, 0x86 if self.proto >= 2 else 0x74, _WRITE, 0x52):
                actions.append(x)
        actions.append(_MEMO)
        actions.append(obj)
        self.todo.append(_Step(_ACTIONS, obj, actions, 0, 0, 0))

    def write_name(self, module, name):
        if self.fix_imports:
            module, name = _compat_pickle.old_name(module, name)
        try:
            self.buf += ("c" + module + "\n" + name + "\n").encode("utf-8" if self.proto >= 3 else "ascii")
        except UnicodeEncodeError:
            what, text = ("global", name) if module.isascii() else ("module", module)
            raise PicklingError("can't pickle %s identifier %r using pickle protocol %d" % (what, text, self.proto)) from None

    def save_global(self, obj, module, name):
        if self.proto >= 4:
            # (one str for each name: two literals of one text are two objects where the C++ compiler does not merge them)
            module = self.names.setdefault(module, module)
            name = self.names.setdefault(name, name)
            self.todo.append(_Step(_ACTIONS, obj, [_SAVE, module, _SAVE, name, _WRITE, 0x93, _MEMO, obj], 0, 0, 0))
            return
        self.write_name(module, name)
        self.memoize(obj)

    # -- what is left of a value --

    def start_items(self, obj, items, empty, empty0, size, one, many):
        """A new container that takes its items afterwards, and they as a step"""
        self.buf += empty if self.bin else empty0
        self.memoize(obj)
        n = len(items)
        if n == 0:
            return
        if not self.bin:
            self.todo.append(_Step(_ONE_BY_ONE, obj, items, size, one, many))
            return
        step = _Step(_ITEMS, obj, items, size * _BATCHSIZE, one, many)
        if n == size and one != 0:   # one item needs no mark
            step.end = -1
        else:
            self.buf.append(0x28)
            step.end = step.size
        self.todo.append(step)

    def items(self, step):
        items = step.items
        todo = self.todo
        depth = len(todo)
        at = step.at
        # (a list may have changed since: by a __reduce__ of an item's)
        n = len(items)
        while True:
            if at == step.end or at >= n:
                if step.end < 0:
                    self.buf.append(step.one)
                    break
                self.buf.append(step.many)
                # CPython ends a dict and a set where a batch is not full, and a list where nothing is left
                if at >= n and (at != step.end or step.many == 0x65):
                    break
                self.buf.append(0x28)
                step.end = at + step.size
                if at >= n:
                    continue
            step.at = at = at + 1
            self.save(items[at - 1])
            if len(todo) != depth:
                return
        todo.pop()

    def one_by_one(self, step):
        items = step.items
        todo = self.todo
        depth = len(todo)
        n = len(items)
        while True:
            if step.at > 0 and step.at % step.size == 0:
                self.buf.append(step.one)
            if step.at >= n:
                break
            step.at += 1
            self.save(items[step.at - 1])
            if len(todo) != depth:
                return
        todo.pop()

    def whole(self, step):
        items = step.items
        todo = self.todo
        depth = len(todo)
        n = len(items)
        while step.at < n:
            step.at += 1
            self.save(items[step.at - 1])
            if len(todo) != depth:
                return
        todo.pop()
        obj = step.obj
        idx = self.memo.get(id(obj))
        if idx is None:
            self.buf.append(step.many)
            self.memoize(obj)
            return
        # The value was not in the memo when it was begun, so writing its items wrote it too: it is
        # recursive. What they left on the stack is thrown away, and the value taken from the memo.
        if step.many != 0x74 and step.many != 0x91:
            self.buf += b"0" * n
        elif self.bin:
            self.buf.append(0x31)
        else:   # proto 0 -- POP_MARK not available
            self.buf += b"0" * (n + 1)
        self.write_get(idx)

    def actions(self, step):
        actions = step.items
        todo = self.todo
        depth = len(todo)
        while step.at < len(actions):
            what = actions[step.at]
            x = actions[step.at + 1]
            step.at += 2
            if what == _SAVE:
                self.save(x)
                if len(todo) != depth:
                    return
            elif what == _WRITE:
                self.buf.append(x)
            elif what == _NAME:
                self.write_name(x[0], x[1])
            else:
                idx = self.memo.get(id(x))
                if idx is None:
                    self.memoize(x)
                else:   # recursive, as in whole()
                    self.buf.append(0x30)
                    self.write_get(idx)
        todo.pop()


def _raw_unicode_escape(s):
    """The text of an UNICODE opcode: CPython's raw-unicode-escape, and escapes for what ends a line"""
    out = []
    plain = True
    for c in s:
        k = ord(c)
        if k >= 0x10000:
            out.append("\\U%08x" % k)
            plain = False
        elif k >= 256 or c == "\\" or c == "\0" or c == "\n" or c == "\r" or c == "\x1a":
            out.append("\\u%04x" % k)
            plain = False
        else:
            out.append(c)
    return (s if plain else "".join(out)).encode("latin-1")


# -- unpickling --

def _digits(line):
    """The int of a line of protocol 0, with CPython's message for what is none"""
    nul = line.find(b"\0")   # (C reads as far as that)
    if nul >= 0:
        line = line[:nul]
    text = line.decode("latin-1").strip(" \t\n\r\x0b\x0c")
    digits = text[1:] if text[:1] == "-" or text[:1] == "+" else text
    if digits[:1] == "_" or digits[-1:] == "_" or "__" in digits or not digits.isascii() or not digits.replace("_", "").isdigit():
        raise ValueError("invalid literal for int() with base 10: %.200s" % repr(line[:200].decode("utf-8")))
    return int(text)


def _type_name(x):
    """The name of x's type, as CPython has it"""
    return "builtin_function_or_method" if x is _codecs_encode or x is _getattr else type(x).__name__


def _no_attribute(x, name):
    if type(x) is type(int):
        return AttributeError("type object '%s' has no attribute '%s'" % (x.__name__, name))
    return AttributeError("'%s' object has no attribute '%s'" % (_type_name(x), name))


def _not_decoded(line, start, end, why):
    if end - start == 1:
        return UnicodeDecodeError("'rawunicodeescape' codec can't decode byte 0x%02x in position %d: %s" % (line[start], start, why))
    return UnicodeDecodeError("'rawunicodeescape' codec can't decode bytes in position %d-%d: %s" % (start, end - 1, why))


def _place(name):
    return "a dict or a list" if name is None else "the attribute '%s' of an object" % name


def _shared(value, name):
    return UnpicklingError("a %s in %s, whose hint makes it one of its own, is also elsewhere in the stream: "
                           "pickle of Snakehead does not load that yet" % (type(value).__name__, _place(name)))


def _truncated():
    return UnpicklingError("pickle data was truncated")


class _Reader:
    """What pickle.Unpickler does for one stream."""

    def __init__(self, data, fix_imports, encoding, errors):
        self.data = data
        self.pos = 0
        self.fix_imports = fix_imports
        self.encoding = encoding
        self.errors = errors
        self.proto = 0
        self.memo = {}
        self.stack = []
        self.metastack = []   # the stacks below each mark
        self.open = {}        # the objects of the program's made and not finished, by id()
        self.loose = {}       # those of them that are held by value
        # what a key reaches, by id(): none of it is, or refers to, an object in self.open. What is put into one of
        # these later is looked through as the key was (check_added), so this stays so for the whole load
        self.clean = {}
        # What typed code holds has a form of its own (list[int]): a list is copied into it, a dict takes it itself. So one
        # that the stream has in two places could be two, which CPython has not. (docs/design/pickle.md, "One object in two places")
        # The lists and dicts that have such a form, by id(): each with itself and what its items are held as
        self.typed = {}
        # Those of the stream that were copied, by id(): each itself, the object and the name of its attribute that has
        # the copy (None: it is further in), and how many attributes have that one
        self.copied = {}
        # How often the stream referred to each again, by id(), before it was copied: each itself and the count
        self.again = {}

    def load(self):
        data = self.data
        size = len(data)
        stack = self.stack
        memo = self.memo
        pos = 0
        while True:
            if pos >= size:
                raise EOFError("Ran out of input")
            op = data[pos]
            pos += 1
            # the opcodes that streams are mostly made of; the others are other()'s
            if op == 0x94:    # MEMOIZE
                if not stack:
                    raise self.underflow()
                memo[len(memo)] = stack[-1]
            elif op == 0x4b:  # BININT1
                if pos >= size:
                    raise _truncated()
                stack.append(data[pos])
                pos += 1
            elif op == 0x68:  # BINGET
                if pos >= size:
                    raise _truncated()
                idx = data[pos]
                pos += 1
                if idx not in memo:
                    raise UnpicklingError("Memo value not found at index %d" % idx)
                x = memo[idx]
                stack.append(self.refer(x) if type(x) in _holders else x)
            elif op == 0x8c:  # SHORT_BINUNICODE
                if pos >= size:
                    raise _truncated()
                end = pos + 1 + data[pos]
                if end > size:
                    raise _truncated()
                stack.append(data[pos + 1:end].decode("utf-8", "surrogatepass"))
                pos = end
            elif op == 0x28:  # MARK
                self.metastack.append(stack)
                self.stack = stack = []
            elif op == 0x6a:  # LONG_BINGET
                if pos + 4 > size:
                    raise _truncated()
                idx = int.from_bytes(data[pos:pos + 4], "little")
                pos += 4
                if idx not in memo:
                    raise UnpicklingError("Memo value not found at index %d" % idx)
                x = memo[idx]
                stack.append(self.refer(x) if type(x) in _holders else x)
            elif op == 0x4d:  # BININT2
                if pos + 2 > size:
                    raise _truncated()
                stack.append(data[pos] | data[pos + 1] << 8)
                pos += 2
            elif op == 0x4a:  # BININT
                if pos + 4 > size:
                    raise _truncated()
                stack.append(int.from_bytes(data[pos:pos + 4], "little", signed=True))
                pos += 4
            elif op == 0x2e:  # STOP
                if not stack:
                    raise self.underflow()
                x = stack.pop()
                while self.open:
                    self.finish(next(iter(self.open.values())), {})
                for value, _, name, places in self.copied.values():
                    if id(value) in self.again and self.again[id(value)][1] >= places:
                        raise _shared(value, name)
                return x
            else:
                self.pos = pos
                self.other(op)
                pos = self.pos
                stack = self.stack

    # -- objects --

    def make(self, cls, args):
        """An object as NEWOBJ makes it, without __init__()"""
        c = _class_of(cls)
        if c.why is not None:
            raise UnpicklingError("cannot load a '%s' object: %s" % (cls.__name__, c.why))
        if c.namedtuple:
            if len(args) != len(c.fields):
                raise TypeError("%s.__new__() takes %d fields, %d given" % (cls.__name__, len(c.fields), len(args)))
            if self.loose:
                self.check_values(args)
            plans = [self.plan(args[i], c.held.get(name)) for i, name in enumerate(c.fields)] if c.held else []
            x = cls(*args)
            for i, plan in enumerate(plans):
                if plan is not None:
                    __put__(x, c.fields[i], args[i], True)   # (as put() has it, which a call has not)
                    self.note(plan, getattr(x, c.fields[i]), x, c.fields[i])
            return x
        if c.date:
            if len(args) != 3 or type(args[0]) is not int or type(args[1]) is not int or type(args[2]) is not int:
                raise TypeError("function missing required argument 'year' (pos 1)" if len(args) == 0 else "a call of datetime.date() with these arguments is not supported by Snakehead's pickle")
            return cls(args[0], args[1], args[2])
        if args:
            raise TypeError("%s() takes no arguments" % cls.__name__)
        x = _snakehead_pickle.blank(cls)
        if x is None:
            raise UnpicklingError("cannot load a '%s' object: Snakehead cannot make one without its __init__()" % cls.__name__)
        if c.needed:
            self.open[id(x)] = x
            if c.value:
                self.loose[id(x)] = x
        return x

    def check_values(self, value):
        """What takes an object that is held by value has a copy of it: not before it has its attributes"""
        todo = [value]
        seen = {}
        while todo:
            x = todo.pop()
            if id(x) in self.loose:
                raise UnpicklingError("a '%s' object is used before its attributes come in the stream" % type(x).__name__)
            kind = type(x)
            if id(x) in seen:
                continue
            if kind is list or kind is tuple or kind is set or kind is frozenset:
                seen[id(x)] = x
                todo.extend(x)
            elif kind is dict:
                seen[id(x)] = x
                todo.extend(x.keys())
                todo.extend(x.values())

    def finish(self, x, state):
        """Gives x its attributes. Compiled code takes it that an object has them all, so one that the state lacks
        is an error here, where CPython has the AttributeError when it is read"""
        cls = type(x)
        c = _class_of(cls)
        self.check_added(x, list(state.values()))
        for name in state:
            if type(name) is not str:
                raise UnpicklingError("the state of a '%s' object has a key that is no name, of type %s" % (cls.__name__, type(name).__name__))
            if name not in c.fields and (_cached + name in c.fields or hasattr(cls, "_snk_compute_" + name) or hasattr(cls, "_snk_descr_" + name)):   # (a cached_property, a descriptor)
                self.put(x, _cached + name, state[name])
                continue
            if name not in c.fields and (name in c.properties or _method_of(cls, name)):
                raise UnpicklingError("the state of a '%s' object has '%s', which its class defines and no object has by itself" % (cls.__name__, name))
            self.put(x, name, state[name])
        if id(x) in self.clean:   # (what x has now: of a list perhaps a copy)
            del self.clean[id(x)]
            self.check_key(x)
        if id(x) in self.open:
            for name in c.needed:
                if name not in state:
                    if not hasattr(cls, name):
                        raise UnpicklingError("the state of a '%s' object lacks its attribute '%s'" % (cls.__name__, name))
                    self.put(x, name, getattr(cls, name))
            del self.open[id(x)]
            self.loose.pop(id(x), None)

    def put(self, x, name, value):
        if self.loose:
            self.check_values(value)
        c = _class_of(type(x))
        held = None
        first = self.copied.get(id(value)) if type(value) is list else None
        if first is not None and first[1] is not None:   # (one that another attribute has already: the same, if it takes that)
            held = getattr(first[1], first[2])
        plan = None if held is not None else self.plan(value, c.held.get(name))
        try:
            if held is not None:
                value = held
            # (True: no one else holds the lists in it; one that the stream refers to again is note()'s and load()'s to see)
            __put__(x, name, value, True)
        except AttributeError as e:
            raise UnpicklingError("the state of a '%s' object has '%s', which the class has not: %s" % (type(x).__name__, name, e)) from None
        except TypeError as e:
            why = str(e)
            if why.startswith("field '"):
                why = why.partition(": ")[2]
            raise TypeError("the attribute '%s' of a '%s' object: %s" % (name, type(x).__name__, why)) from None
        if plan is not None:
            self.note(plan, getattr(x, name), x, name)
        elif first is not None:
            if held is None or id(getattr(x, name)) != id(held):
                raise _shared(value, name)
            first[3] += 1

    def plan(self, value, held):
        """What note() is to look at once a place that is held so has taken value: value, its form and the same for what is in
        it; None: nothing. Before it is taken, as a dict's items change with it. No deeper than the hint is"""
        kind = type(value)
        form = _form(held, kind)
        if form is None:
            return None
        parts = []
        items = form[1]
        if items is not None and id(value) not in self.typed:
            if kind is dict:
                parts = [(k, self.plan(v, items)) for k, v in value.items() if type(v) in _holders]
            elif form[0] == "(":
                parts = [(i, self.plan(v, items[i])) for i, v in enumerate(value) if i < len(items) and type(v) in _holders]
            else:
                parts = [(i, self.plan(v, items)) for i, v in enumerate(value) if type(v) in _holders]
            parts = [part for part in parts if part[1] is not None]
        return value, items, parts

    def note(self, plan, held, x, name):
        """Notes what became of a planned value: the place, x's attribute of the name or (x is None) one further in, has held"""
        value, items, parts = plan
        if id(held) != id(value) and (type(value) is not tuple or parts):   # (`is` of the two is refused: they may be one in CPython)
            first = self.copied.get(id(value))
            if first is not None:   # the one that another attribute has already
                if x is None or first[1] is None or type(value) is not list or not __alias__(x, name, first[1], first[2]):
                    raise _shared(value, name)
                first[3] += 1
                return
            if id(value) in self.typed:
                raise _shared(value, name)
            self.copied[id(value)] = [value, x, name, 1]
        if type(value) is not tuple:
            if id(held) in self.typed:   # (a dict that is twice in the value)
                return
            self.typed[id(held)] = (held, items)
        for key, part in parts:
            self.note(part, held[key], None, name)

    def refer(self, value):
        """A list, dict, set or tuple that the stream refers to again: that of the attribute that has a copy of it"""
        held = self.copied.get(id(value))
        if held is None:
            self.count(value, 1)
            return value
        if held[1] is None:
            raise _shared(value, held[2])
        return getattr(held[1], held[2])

    def drop(self, x):
        """One reference less: a tuple that refers to itself is written so (save_tuple)"""
        if type(x) in _holders:
            self.count(x, -1)

    def count(self, x, n):
        known = self.again.get(id(x))
        if known is None:
            self.again[id(x)] = [x, n]
        else:
            known[1] += n

    def check_whole(self, x):
        """No more goes into what was copied"""
        if self.copied and id(x) in self.copied:
            raise UnpicklingError("a %s refers to itself through %s, whose hint makes it one of its own: "
                                  "pickle of Snakehead does not load that yet" % (type(x).__name__, _place(self.copied[id(x)][2])))

    def check_key(self, key):
        """A key is hashed and compared, by code of the program perhaps, which must reach no object that has not
        its attributes yet: neither now nor when another key is compared with it later in the stream"""
        todo = [key]
        while todo:
            x = todo.pop()
            kind = type(x)
            if kind in _plain or id(x) in self.clean:
                continue
            if id(x) in self.open:
                raise UnpicklingError("a key is, or refers to, a '%s' object whose attributes are still to come in the stream, and code of the program may ask "
                                      "for them to compare keys: pickle of Snakehead does not load that" % kind.__name__)
            self.clean[id(x)] = x
            if kind is list or kind is tuple or kind is set or kind is frozenset:
                todo.extend(x)
            elif kind is dict:
                todo.extend(x.keys())
                todo.extend(x.values())
            else:
                c = _class_of(kind)
                if c is not None and not c.date:
                    todo.extend([getattr(x, name) for name in c.fields if hasattr(x, name)])
                    todo.extend([getattr(x, name) for name in __fields__(x) if name not in c.fields and hasattr(x, name)])

    def check_added(self, x, items):
        """The same for what is put into x after a key that reaches it was used"""
        if self.clean and id(x) in self.clean:
            self.check_key(items)

    # -- the stream --

    def read(self, n):
        pos = self.pos
        if n > len(self.data) - pos:
            raise _truncated()
        self.pos = pos + n
        return self.data[pos:pos + n]

    def read_bytes(self, n):
        """The same for a bytes or a bytearray, which C reads from what is left: at the end not even an empty one"""
        if self.pos >= len(self.data):
            raise _truncated()
        return self.read(n)

    def read_number(self, n):
        """An unsigned int of n bytes"""
        return int.from_bytes(self.read(n), "little")

    def read_size(self, n, what):
        """A length of n bytes"""
        size = int.from_bytes(self.read(n), "little")
        if size > 0x7fffffffffffffff:
            raise OverflowError("%s exceeds system's maximum size of 9223372036854775807 bytes" % what)
        return size

    def read_line(self, least):
        """A line without its newline, of [least] characters at least"""
        end = self.data.find(b"\n", self.pos)
        if end < 0 or end - self.pos < least:
            raise _truncated()
        line = self.data[self.pos:end]
        self.pos = end + 1
        return line

    # -- the stack --

    def underflow(self):
        return UnpicklingError("unexpected MARK found" if self.metastack else "unpickling stack underflow")

    def pop(self):
        if not self.stack:
            raise self.underflow()
        return self.stack.pop()

    def top(self):
        if not self.stack:
            raise self.underflow()
        return self.stack[-1]

    def pop_mark(self):
        """The values since the last mark"""
        if not self.metastack:
            raise UnpicklingError("could not find MARK")
        items = self.stack
        self.stack = self.metastack.pop()
        return items

    def make_tuple(self, n):
        stack = self.stack
        at = len(stack) - n
        if at < 0:
            raise self.underflow()
        t = tuple(stack[at:])
        del stack[at:]
        stack.append(t)

    # -- the opcodes --

    def other(self, op):
        f = _opcodes.get(op)
        if f is not None:
            f(self)
        elif 0x20 <= op <= 0x7e and op != 0x27 and op != 0x5c:
            raise UnpicklingError("invalid load key, '%c'." % op)
        else:
            raise UnpicklingError("invalid load key, '\\x%02x'." % op)

    def load_proto(self):
        n = self.read_number(1)
        if n > HIGHEST_PROTOCOL:
            raise ValueError("unsupported pickle protocol: %d" % n)
        self.proto = n

    def load_frame(self):
        size = int.from_bytes(self.read(8), "little")
        if size > 0x7fffffffffffffff:
            raise OverflowError("FRAME length exceeds system's maximum of 9223372036854775807 bytes")
        if size > len(self.data) - self.pos:
            raise _truncated()

    def load_none(self):
        self.stack.append(None)

    def load_true(self):
        self.stack.append(True)

    def load_false(self):
        self.stack.append(False)

    def load_int(self):
        line = self.read_line(1)
        try:
            x = _digits(line) if line[0] != 0 else 0   # (strtol() reads nothing there)
        except ValueError:
            raise ValueError("could not convert string to int") from None
        # I00 and I01 are the bools (and in C any two characters that strtol() read to their end, or to a NUL)
        self.stack.append(x == 1 if len(line) == 2 and (0x30 <= line[1] <= 0x31 or 0 in line) and (x == 0 or x == 1) else x)

    def load_long(self):
        line = self.read_line(1)
        # (int() skips the newline, and says it where it refuses)
        self.stack.append(_digits(line[:-1] if line[-1] == 0x4c else line + b"\n"))

    def load_long1(self):
        self.stack.append(int.from_bytes(self.read(self.read_number(1)), "little", signed=True))

    def load_long4(self):
        n = int.from_bytes(self.read(4), "little", signed=True)
        if n < 0:
            # Corrupt or hostile pickle -- we never write one like this
            raise UnpicklingError("LONG pickle has negative byte count")
        self.stack.append(int.from_bytes(self.read(n), "little", signed=True))

    def load_float(self):
        text = self.read_line(1).decode("latin-1")
        if "_" in text or text != text.strip():
            raise ValueError("could not convert string to float")
        try:
            x = float(text)
        except ValueError:
            raise ValueError("could not convert string to float") from None
        self.stack.append(x)

    def load_binfloat(self):
        self.stack.append(struct.unpack(">d", self.read(8))[0])

    def push_string(self, value):
        # Used to allow strings from Python 2 to be decoded either as
        # bytes or Unicode strings.  This should be used only with the
        # STRING, BINSTRING and SHORT_BINSTRING opcodes.
        self.stack.append(value if self.encoding == "bytes" else value.decode(self.encoding, self.errors))

    def load_string(self):
        line = self.read_line(0)
        # Strip outermost quotes
        if len(line) < 2 or line[0] != line[-1] or (line[0] != 0x22 and line[0] != 0x27):
            raise UnpicklingError("the STRING opcode argument must be quoted")
        self.push_string(_escape_decode(line[1:-1]))

    def load_binstring(self):
        # Deprecated BINSTRING uses signed 32-bit length
        n = int.from_bytes(self.read(4), "little", signed=True)
        if n < 0:
            raise UnpicklingError("BINSTRING pickle has negative byte count")
        self.push_string(self.read(n))

    def load_short_binstring(self):
        self.push_string(self.read(self.read_number(1)))

    def load_unicode(self):
        self.stack.append(_raw_unicode_unescape(self.read_line(0)))

    def load_binunicode(self):
        self.stack.append(self.read(self.read_number(4)).decode("utf-8", "surrogatepass"))

    def load_binunicode8(self):
        self.stack.append(self.read(self.read_size(8, "BINUNICODE")).decode("utf-8", "surrogatepass"))

    def load_short_binbytes(self):
        self.stack.append(self.read_bytes(self.read_number(1)))

    def load_binbytes(self):
        self.stack.append(self.read_bytes(self.read_number(4)))

    def load_binbytes8(self):
        self.stack.append(self.read_bytes(self.read_size(8, "BINBYTES")))

    def load_bytearray8(self):
        self.stack.append(bytearray(self.read_bytes(self.read_size(8, "BYTEARRAY8"))))

    def load_next_buffer(self):
        raise UnpicklingError("pickle stream refers to out-of-band data but no *buffers* argument was given")

    def load_readonly_buffer(self):
        x = self.top()
        if isinstance(x, bytearray):
            raise UnpicklingError("a buffer made readonly is not supported by Snakehead yet")
        if not isinstance(x, bytes):
            raise TypeError("memoryview: a bytes-like object is required, not '%s'" % _type_name(x))

    def load_tuple(self):
        items = self.pop_mark()
        self.stack.append(tuple(items))

    def load_empty_tuple(self):
        self.stack.append(())

    def load_tuple1(self):
        self.make_tuple(1)

    def load_tuple2(self):
        self.make_tuple(2)

    def load_tuple3(self):
        self.make_tuple(3)

    def load_empty_list(self):
        self.stack.append([])

    def load_list(self):
        items = self.pop_mark()
        self.stack.append(items)

    def load_append(self):
        if len(self.stack) < 2:
            raise self.underflow()
        x = self.stack.pop()
        self.add_items(self.stack[-1], [x])

    def load_appends(self):
        items = self.pop_mark()
        x = self.top()
        if items:
            self.add_items(x, items)

    def add_items(self, x, items):
        self.check_whole(x)
        if type(x) is list:
            self.check_added(x, items)
            if self.loose and self.typed:
                self.check_values(items)
            held = self.typed.get(id(x))
            if held is None or held[1] is None:
                x.extend(items)
            else:
                for value in items:
                    plan = self.plan(value, held[1])
                    x.append(value)
                    if plan is not None:
                        self.note(plan, x[-1], None, None)
        elif isinstance(x, bytearray):
            _only_ints(items)
            x.extend(items)
        else:
            raise _no_attribute(x, "append")

    def load_empty_dict(self):
        self.stack.append({})

    def load_dict(self):
        items = self.pop_mark()
        if len(items) % 2 != 0:
            raise UnpicklingError("odd number of items for DICT")
        d = {}
        for i in range(0, len(items), 2):
            if type(items[i]) not in _plain:
                self.check_key(items[i])
            d[items[i]] = items[i + 1]
        self.stack.append(d)

    def load_setitem(self):
        if len(self.stack) < 3:
            raise self.underflow()
        value = self.stack.pop()
        key = self.stack.pop()
        self.set_items(self.stack[-1], [key, value])

    def load_setitems(self):
        items = self.pop_mark()
        x = self.top()
        if items:
            self.set_items(x, items)

    def set_items(self, x, items):
        if len(items) % 2 != 0:
            # Corrupt or hostile pickle -- we never write one like this.
            raise UnpicklingError("odd number of items for SETITEMS")
        if type(x) is not dict and type(x) is not list and not isinstance(x, bytearray):
            raise TypeError("'%s' object does not support item assignment" % _type_name(x))
        if type(x) is dict:   # (all keys before a value is stored: x may be what a key refers to)
            for i in range(0, len(items), 2):
                if type(items[i]) not in _plain:
                    self.check_key(items[i])
        else:
            for key in items[::2]:
                if not isinstance(key, int):
                    raise TypeError("%s indices must be integers or slices, not %s" % (type(x).__name__, _type_name(key)))
            if isinstance(x, bytearray):
                _only_ints(items[1::2])
        self.check_whole(x)
        self.check_added(x, items)
        if self.loose and self.typed:
            self.check_values(items)
        held = self.typed.get(id(x))
        for i in range(0, len(items), 2):
            plan = self.plan(items[i + 1], held[1]) if held is not None else None
            x[items[i]] = items[i + 1]
            if plan is not None:
                self.note(plan, x[items[i]], None, None)

    def load_empty_set(self):
        self.stack.append(set())

    def load_additems(self):
        items = self.pop_mark()
        x = self.top()
        if items:
            if type(x) is not set:
                raise _no_attribute(x, "add")
            self.check_key(items)   # (which is check_added's too)
            if self.loose and self.typed:
                self.check_values(items)
            self.check_whole(x)
            x.update(items)

    def load_frozenset(self):
        items = self.pop_mark()
        self.check_key(items)
        self.stack.append(frozenset(items))

    def load_pop(self):
        if self.stack:
            self.drop(self.stack.pop())
        elif self.metastack:
            self.stack = self.metastack.pop()
        else:
            raise self.underflow()

    def load_pop_mark(self):
        for x in self.pop_mark():
            self.drop(x)

    def load_dup(self):
        x = self.top()
        self.stack.append(self.refer(x) if type(x) in _holders else x)

    def load_get(self):
        idx = _digits(self.read_line(1) + b"\n")
        if idx not in self.memo:
            raise UnpicklingError("Memo value not found at index %d" % idx)
        x = self.memo[idx]
        self.stack.append(self.refer(x) if type(x) in _holders else x)

    def load_put(self):
        line = self.read_line(1)
        x = self.top()
        idx = _digits(line + b"\n")
        if idx < 0:
            raise ValueError("negative PUT argument")
        self.memo[idx] = x

    def load_binput(self):
        idx = self.read_number(1)
        self.memo[idx] = self.top()

    def load_long_binput(self):
        idx = self.read_number(4)
        self.memo[idx] = self.top()

    # -- names and calls --

    def find_class(self, module, name):
        if self.proto < 3 and self.fix_imports:
            module, name = _compat_pickle.new_name(module, name)
        if module == "builtins":
            if name in _types:
                return _types[name]
            if name == "NotImplemented":
                return NotImplemented
            if name == "getattr":
                return _getattr
            if self.proto >= 4 and "." in name:
                raise AttributeError("Can't resolve path %r on module 'builtins'" % name)
            if name not in _other_builtins.split():
                raise AttributeError("module 'builtins' has no attribute '%s'" % name)
        elif module == "_codecs":
            if name == "encode":
                return _codecs_encode
        elif module == "copyreg":
            if name == "_reconstructor":
                return _reconstructor
        elif _find(module, name) is not None:
            return _find(module, name)
        elif _is_program(module):
            if self.proto >= 4 and "." in name:
                raise AttributeError("Can't resolve path %r on module %r" % (name, module))
            raise AttributeError("module '%s' has no attribute '%s'" % (module, name))
        else:
            raise ModuleNotFoundError("No module named '%s' that the program holds: pickle of Snakehead imports none" % module)
        raise UnpicklingError("'%s.%s' is not among the names that pickle of Snakehead loads" % (module, name))

    def load_global(self):
        module = self.read_line(1).decode("utf-8")
        name = self.read_line(1).decode("utf-8")
        self.stack.append(self.find_class(module, name))

    def load_stack_global(self):
        name = self.pop()
        module = self.pop()
        if type(name) is not str or type(module) is not str:
            raise UnpicklingError("STACK_GLOBAL requires str")
        self.stack.append(self.find_class(module, name))

    def load_reduce(self):
        args = self.pop()
        func = self.pop()
        if type(args) is not tuple:
            raise TypeError("argument list must be a tuple")
        self.stack.append(self.call(func, args))

    def call(self, func, args):
        if func is _reconstructor:
            return self.reconstruct(args)
        if (func is set or func is frozenset) and len(args) == 1 and _held(args[0]):
            self.check_key(list(args[0]))
        return _call(func, args)

    def reconstruct(self, args):
        """copyreg._reconstructor(cls, base, state), which protocols 0 and 1 call"""
        if len(args) == 3 and type(args[0]) is type(int):
            cls, base, state = args
            c = _class_of(cls)
            if c is not None and c.date:
                raise TypeError("a call of copyreg._reconstructor() for a datetime.date is not supported by Snakehead's pickle")
            if c is not None and (c.why is not None or (base is tuple and c.namedtuple and type(state) is tuple)):
                return self.make(cls, state)
            if c is not None and base is object and not c.namedtuple and state is None:
                return self.make(cls, ())
        raise UnpicklingError("a call of copyreg._reconstructor() with these arguments is not supported by Snakehead's pickle")

    def load_newobj(self):
        self.make_object("NEWOBJ", self.pop(), {})

    def load_newobj_ex(self):
        kwargs = self.pop()
        self.make_object("NEWOBJ_EX", self.pop(), kwargs)

    def make_object(self, what, args, kwargs):
        cls = self.pop()
        if type(cls) is not type(int):
            raise UnpicklingError("%s class argument must be a type, not %s" % (what, _type_name(cls)))
        if type(args) is not tuple:
            raise UnpicklingError("%s args argument must be a tuple, not %s" % (what, _type_name(args)))
        if type(kwargs) is not dict:
            raise UnpicklingError("%s kwargs argument must be a dict, not %s" % (what, _type_name(kwargs)))
        if kwargs:
            raise TypeError("%s.__new__() with keyword arguments is not supported by Snakehead yet" % cls.__name__)
        if cls is type(int):
            if len(args) != 3:
                raise TypeError("type.__new__() takes exactly 3 arguments (%d given)" % len(args))
            raise UnpicklingError("a stream that makes a class is not supported by Snakehead's pickle")
        self.stack.append(self.call(cls, args) if _class_of(cls) is None else self.make(cls, args))

    def load_inst(self):
        if not self.metastack:
            raise UnpicklingError("could not find MARK")
        module = self.read_line(1).decode("ascii")
        name = self.read_line(1).decode("ascii")
        cls = self.find_class(module, name)
        args = self.pop_mark()
        self.stack.append(self.call(cls, tuple(args)))

    def load_obj(self):
        if not self.metastack:
            raise UnpicklingError("could not find MARK")
        # (the class is the first after the mark)
        args = self.pop_mark()
        if not args:
            raise self.underflow()
        self.stack.append(self.call(args[0], tuple(args[1:])))

    def load_build(self):
        if len(self.stack) < 2:
            raise self.underflow()
        state = self.stack.pop()
        x = self.stack[-1]
        slots = None
        if type(state) is tuple and len(state) == 2:
            state, slots = state
        c = _class_of(type(x))
        if c is not None:
            if c.namedtuple:
                raise UnpicklingError("a state for a '%s' object, which is a tuple" % type(x).__name__)
            if slots is not None and (type(slots) is not dict or len(slots) > 0):
                raise UnpicklingError("a state with slots for a '%s' object, whose class has none" % type(x).__name__)
            if state is not None and type(state) is not dict:
                raise UnpicklingError("state is not a dictionary")
            self.finish(x, {} if state is None else state)
            return
        if state is not None:
            if type(state) is not dict:
                raise UnpicklingError("state is not a dictionary")
            if type(x) is type(int):   # (whose attributes CPython does not change either)
                raise TypeError("'mappingproxy' object does not support item assignment")
            raise _no_attribute(x, "__dict__")
        if slots is not None:
            if type(slots) is not dict:
                raise UnpicklingError("slot state is not a dictionary")
            for name in slots:
                raise _no_attribute(x, name)

    def extension(self, n):
        code = int.from_bytes(self.read(n), "little", signed=n == 4)
        if code <= 0:   # note that 0 is forbidden
            # Corrupt or hostile pickle.
            raise UnpicklingError("EXT specifies code <= 0")
        raise ValueError("unregistered extension code %d" % code)

    def load_ext1(self):
        self.extension(1)

    def load_ext2(self):
        self.extension(2)

    def load_ext4(self):
        self.extension(4)

    def load_persid(self):
        if not self.read_line(0).isascii():
            raise UnpicklingError("persistent IDs in protocol 0 must be ASCII strings")
        raise UnpicklingError("A load persistent id instruction was encountered, but no persistent_load function was specified.")

    def load_binpersid(self):
        self.pop()
        raise UnpicklingError("A load persistent id instruction was encountered, but no persistent_load function was specified.")


_opcodes = {
    0x80: _Reader.load_proto, 0x95: _Reader.load_frame,
    0x4e: _Reader.load_none, 0x88: _Reader.load_true, 0x89: _Reader.load_false,
    0x49: _Reader.load_int, 0x4c: _Reader.load_long, 0x8a: _Reader.load_long1, 0x8b: _Reader.load_long4,
    0x46: _Reader.load_float, 0x47: _Reader.load_binfloat,
    0x53: _Reader.load_string, 0x54: _Reader.load_binstring, 0x55: _Reader.load_short_binstring,
    0x56: _Reader.load_unicode, 0x58: _Reader.load_binunicode, 0x8d: _Reader.load_binunicode8,
    0x43: _Reader.load_short_binbytes, 0x42: _Reader.load_binbytes, 0x8e: _Reader.load_binbytes8, 0x96: _Reader.load_bytearray8,
    0x97: _Reader.load_next_buffer, 0x98: _Reader.load_readonly_buffer,
    0x74: _Reader.load_tuple, 0x29: _Reader.load_empty_tuple, 0x85: _Reader.load_tuple1, 0x86: _Reader.load_tuple2, 0x87: _Reader.load_tuple3,
    0x5d: _Reader.load_empty_list, 0x6c: _Reader.load_list, 0x61: _Reader.load_append, 0x65: _Reader.load_appends,
    0x7d: _Reader.load_empty_dict, 0x64: _Reader.load_dict, 0x73: _Reader.load_setitem, 0x75: _Reader.load_setitems,
    0x8f: _Reader.load_empty_set, 0x90: _Reader.load_additems, 0x91: _Reader.load_frozenset,
}
_opcodes.update({
    0x30: _Reader.load_pop, 0x31: _Reader.load_pop_mark, 0x32: _Reader.load_dup,
    0x67: _Reader.load_get, 0x70: _Reader.load_put, 0x71: _Reader.load_binput, 0x72: _Reader.load_long_binput,
    0x63: _Reader.load_global, 0x93: _Reader.load_stack_global, 0x52: _Reader.load_reduce, 0x81: _Reader.load_newobj, 0x92: _Reader.load_newobj_ex,
    0x69: _Reader.load_inst, 0x6f: _Reader.load_obj, 0x62: _Reader.load_build,
    0x82: _Reader.load_ext1, 0x83: _Reader.load_ext2, 0x84: _Reader.load_ext4, 0x50: _Reader.load_persid, 0x51: _Reader.load_binpersid,
})


def _raw_unicode_unescape(line):
    """The str of an UNICODE opcode's line"""
    text = line.decode("latin-1")
    if "\\" not in text:
        return text
    out = []
    i = 0
    n = len(text)
    while i < n:
        at = text.find("\\", i)
        if at < 0:
            break
        # a backslash after a backslash is one that starts no escape
        if at + 1 < n and (text[at + 1] == "u" or text[at + 1] == "U"):
            width = 4 if text[at + 1] == "u" else 8
            digits = text[at + 2:at + 2 + width]
            good = 0
            while good < len(digits) and digits[good] in "0123456789abcdefABCDEF":
                good += 1
            if good < width:
                raise _not_decoded(line, at, at + 2 + good, "truncated \\uXXXX escape" if width == 4 else "truncated \\UXXXXXXXX escape")
            k = int(digits, 16)
            if k > 0x10ffff:
                raise _not_decoded(line, at, at + 10, "\\Uxxxxxxxx out of range")
            out.append(text[i:at])
            out.append(chr(k))
            i = at + 2 + width
        else:
            step = 2 if at + 1 < n else 1
            out.append(text[i:at + step])
            i = at + step
    out.append(text[i:])
    return "".join(out)


_escapes = {0x5c: 0x5c, 0x27: 0x27, 0x22: 0x22, 0x62: 8, 0x66: 12, 0x74: 9, 0x6e: 10, 0x72: 13, 0x76: 11, 0x61: 7}


def _escape_decode(s):
    """The bytes of a Python 2 str's literal"""
    if s.find(b"\\") < 0:
        return s
    out = bytearray()
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        i += 1
        if c != 0x5c:
            out.append(c)
            continue
        if i >= n:
            raise ValueError("Trailing \\ in string")
        c = s[i]
        i += 1
        if c in _escapes:
            out.append(_escapes[c])
        elif c == 10:
            pass
        elif 0x30 <= c <= 0x37:
            k = c - 0x30
            end = min(i + 2, n)
            while i < end and 0x30 <= s[i] <= 0x37:
                k = k * 8 + s[i] - 0x30
                i += 1
            out.append(k & 0xff)
        elif c == 0x78:
            digits = s[i:i + 2].decode("latin-1")
            if len(digits) < 2 or digits[0] not in "0123456789abcdefABCDEF" or digits[1] not in "0123456789abcdefABCDEF":
                raise ValueError("invalid \\x escape at position %d" % (i - 2))
            out.append(int(digits, 16))
            i += 2
        else:
            out.append(0x5c)
            out.append(c)
    return bytes(out)


# -- what a stream may call. Each takes what a pickle gives it and no more: a number as the argument of bytes(), a range
# as that of list() would let a few bytes of a stream ask for all the memory there is.

def _codecs_encode(s, encoding="utf-8", errors="strict"):
    if type(s) is not str or type(encoding) is not str or type(errors) is not str:
        raise TypeError("a call of _codecs.encode() with these arguments is not supported by Snakehead's pickle")
    if not encoding.isascii():
        raise LookupError("unknown encoding: " + encoding)
    return s.encode(encoding, errors)


def _getattr(cls, name):
    """getattr() of a class of the program's: a class in it"""
    if type(cls) is type(int) and type(name) is str:
        found = _find(cls.__module__, cls.__qualname__ + "." + name)
        if found is not None:
            return found
    raise UnpicklingError("a stream takes from a class only a class in it, in pickle of Snakehead")


def _reconstructor(cls, base, state):
    """copyreg's, by which protocols 0 and 1 make an object: _Reader.reconstruct does it. For a program that a stream gives
    the function itself"""
    raise TypeError("copyreg._reconstructor() is not supported by Snakehead but in a stream")


_plain = {int: 1, str: 1, float: 1, bool: 1, type(None): 1, bytes: 1}   # whose hash and == are the runtime's
_holders = {list: 1, dict: 1, tuple: 1, set: 1}


_types = {"int": int, "str": str, "float": float, "bool": bool, "bytes": bytes, "bytearray": bytearray, "list": list, "dict": dict,
          "tuple": tuple, "set": set, "frozenset": frozenset, "range": range, "type": type(int), "object": object}


# (the names of builtins that a stream may not use here)
_other_builtins = (
    "ArithmeticError AssertionError AttributeError BaseException BaseExceptionGroup BlockingIOError BrokenPipeError "
    "BufferError BytesWarning ChildProcessError ConnectionAbortedError ConnectionError ConnectionRefusedError "
    "ConnectionResetError DeprecationWarning EOFError Ellipsis EncodingWarning EnvironmentError Exception ExceptionGroup "
    "False FileExistsError FileNotFoundError FloatingPointError FutureWarning GeneratorExit IOError ImportError "
    "ImportWarning IndentationError IndexError InterruptedError IsADirectoryError KeyError KeyboardInterrupt LookupError "
    "MemoryError ModuleNotFoundError NameError None NotADirectoryError NotImplementedError OSError OverflowError "
    "PendingDeprecationWarning PermissionError ProcessLookupError PythonFinalizationError RecursionError ReferenceError "
    "ResourceWarning RuntimeError RuntimeWarning StopAsyncIteration StopIteration SyntaxError SyntaxWarning SystemError "
    "SystemExit TabError TimeoutError True TypeError UnboundLocalError UnicodeDecodeError UnicodeEncodeError UnicodeError "
    "UnicodeTranslateError UnicodeWarning UserWarning ValueError Warning ZeroDivisionError _IncompleteInputError "
    "__build_class__ __debug__ __doc__ __import__ __loader__ __name__ __package__ __spec__ abs aiter all anext any ascii "
    "bin breakpoint callable chr classmethod compile complex delattr dir divmod enumerate eval exec filter format getattr "
    "globals hasattr hash hex id input isinstance issubclass iter len locals map max memoryview min next oct open ord pow "
    "print property repr reversed round setattr slice sorted staticmethod sum super vars zip "
)


def _only_ints(items):
    """What becomes an index or a byte: of an object of the program's, its __index__() would be asked"""
    for x in items:
        if not isinstance(x, int):
            raise TypeError("'%s' object cannot be interpreted as an integer" % _type_name(x))


def _held(x):
    """Whether the items of x are in memory already"""
    return isinstance(x, (list, tuple, dict, set, frozenset, str, bytes, bytearray))


def _call(func, args):
    if func is _codecs_encode or func is _getattr:
        return func(*args)
    n = len(args)
    first = args[0] if n > 0 else None
    if func is type(int):
        if n == 1 and (first is None or first is NotImplemented):
            return type(first)
    elif func is range:
        _only_ints(args)
        if n == 1:
            return range(first)
        if n == 2:
            return range(first, args[1])
        if n == 3:
            return range(first, args[1], args[2])
        raise TypeError("range expected at least 1 argument, got 0" if n == 0 else "range expected at most 3 arguments, got %d" % n)
    elif func is dict:
        if n == 0 or (n == 1 and type(first) is dict):
            return dict() if n == 0 else dict(first)
    elif func is list or func is tuple or func is set or func is frozenset:
        if n == 0 or (n == 1 and _held(first)):
            return func(*args)
    elif func is bytearray or func is bytes:
        if n == 0 or (n == 1 and _held(first)) or (n > 1 and type(first) is str):
            if n == 1 and not isinstance(first, (bytes, bytearray, str)):
                _only_ints(first)
            return func(*args)
    elif func is int or func is float or func is bool:
        if n == 0 or (n == 1 and isinstance(first, (int, float, str, bytes))):
            return func(*args)
    elif func is str:
        if n == 0 or (n == 1 and isinstance(first, (int, float, str))) or (n > 1 and isinstance(first, (bytes, bytearray))):
            return func(*args)
    elif func is object:
        if n == 0:
            return object()
    elif func is type(None) or func is type(NotImplemented):
        if n == 0:
            return None if func is type(None) else NotImplemented
        raise TypeError("%s takes no arguments" % func.__name__)
    elif type(func) is type(int):
        c = _class_of(func)
        if c is not None and c.date:
            if n != 1 or type(first) is not bytes or len(first) != 4 or not 1 <= first[2] <= 12:
                raise TypeError("a call of datetime.date() with these arguments is not supported by Snakehead's pickle")
            return func(first[0] << 8 | first[1], first[2], first[3])
        raise UnpicklingError("a stream that calls %s(): pickle of Snakehead makes objects of classes without a __reduce__() alone" % func.__name__)
    else:
        raise TypeError("'%s' object is not callable" % type(func).__name__)
    raise TypeError("a call of %s() with these arguments is not supported by Snakehead's pickle" % func.__name__)


# -- the functions --

def _protocol(protocol):
    proto = DEFAULT_PROTOCOL if protocol is None else protocol
    if proto < 0:
        return HIGHEST_PROTOCOL
    if proto > HIGHEST_PROTOCOL:
        raise ValueError("pickle protocol must be <= %d" % HIGHEST_PROTOCOL)
    return proto


class Pickler:
    """This takes a binary file for writing a pickle data stream.

    The optional *protocol* argument tells the pickler to use the given
    protocol; supported protocols are 0, 1, 2, 3, 4 and 5.  The default
    protocol is 5.

    The *file* argument must have a write() method that accepts a single
    bytes argument. It can thus be a file object opened for binary
    writing, an io.BytesIO instance, or any other custom object that meets
    this interface.
    """

    def __init__(self, file: Any, protocol: int | None = None, fix_imports: bool = True) -> None:
        self._snk_writer = _Writer(_protocol(protocol), fix_imports)
        if not hasattr(file, "write"):
            raise TypeError("file must have a 'write' attribute")
        for name in ("persistent_id", "reducer_override", "dispatch_table"):
            if hasattr(self, name):
                raise TypeError("%s of a class below pickle.Pickler is not supported yet" % name)
        self._snk_file = file

    def clear_memo(self) -> None:
        """Clears the pickler's "memo".

        The memo is the data structure that remembers which objects the
        pickler has already seen, so that shared or recursive objects are
        pickled by reference and not by value.  This method is useful when
        re-using picklers.
        """
        self._snk_writer.memo.clear()
        self._snk_writer.kept.clear()

    def dump(self, obj: Any) -> None:
        """Write a pickled representation of the given object to the open file."""
        self._snk_file.write(self._snk_writer.dump(obj))


def dump(obj: Any, file: Any, protocol: int | None = None, *, fix_imports: bool = True) -> None:
    """Write a pickled representation of obj to the open file object file.

    This is equivalent to ``Pickler(file, protocol).dump(obj)``, but may
    be more efficient.
    """
    Pickler(file, protocol, fix_imports).dump(obj)


def dumps(obj: Any, protocol: int | None = None, *, fix_imports: bool = True) -> bytes:
    """Return the pickled representation of the object as a bytes object.

    The optional *protocol* argument tells the pickler to use the given
    protocol; supported protocols are 0, 1, 2, 3, 4 and 5.  The default
    protocol is 5. It was introduced in Python 3.8, and is incompatible
    with previous versions.

    Specifying a negative protocol version selects the highest protocol
    version supported.  The higher the protocol used, the more recent the
    version of Python needed to read the pickle produced.

    If *fix_imports* is True and *protocol* is less than 3, pickle will
    try to map the new Python 3 names to the old module names used in
    Python 2, so that the pickle data stream is readable with Python 2.
    """
    proto = _protocol(protocol)
    if proto >= 4:
        data = _snakehead_pickle.plain_dumps(obj, proto, _program_modules)
        if data is not None:
            return data
    return _Writer(proto, fix_imports).dump(obj)


def loads(data: bytes | bytearray, /, *, fix_imports: bool = True, encoding: str = "ASCII", errors: str = "strict") -> Any:
    """Read and return an object from the given pickle data.

    The protocol version of the pickle is detected automatically, so no
    protocol argument is needed.  Bytes past the pickled object's
    representation are ignored.

    Optional keyword arguments are *fix_imports*, *encoding* and *errors*,
    which are used to control compatibility support for pickle stream
    generated by Python 2.  If *fix_imports* is True, pickle will try to
    map the old Python 2 names to the new names used in Python 3.  The
    *encoding* and *errors* tell pickle how to decode 8-bit string
    instances pickled by Python 2; these default to 'ASCII' and 'strict',
    respectively.  The *encoding* can be 'bytes' to read these 8-bit
    string instances as bytes objects.
    """
    stream = data if isinstance(data, bytes) else bytes(data)
    plain = _snakehead_pickle.plain_loads(stream, _program_modules)
    return plain[0] if plain is not None else _Reader(stream, fix_imports, encoding, errors).load()

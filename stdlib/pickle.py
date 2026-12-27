# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""Create portable serialized representations of Python objects.

Functions:

    dumps(object) -> string
    loads(bytes) -> object

Misc variables:

    format_version
    compatible_formats

Snakehead: the values of the built-in types alone so far; no file, no Pickler or Unpickler, no
PickleBuffer. The bytes are those of CPython's C pickler. dumps() keeps a stack of its own, so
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

__all__ = ["PickleError", "PicklingError", "UnpicklingError", "dumps", "loads"]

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
HIGHEST_PROTOCOL = 5

# The protocol we write by default.
DEFAULT_PROTOCOL = 5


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


class _Global:
    """A name of a module that a stream gives, or that dumps() writes, and what a call of it makes."""

    def __init__(self, module, name, make):
        self.module = module
        self.name = name
        self.make = make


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

    def dump(self, obj):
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
        elif type(obj) is _Global:
            self.save_global(obj, obj.module, obj.name)
        elif obj is NotImplemented:
            self.save_global(obj, "builtins", "NotImplemented")
        else:
            name = type(obj).__name__
            why = "" if name == "generator" else ": pickle of Snakehead takes the built-in types alone so far"
            raise TypeError("cannot pickle '%s' object%s" % (name, why))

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

    def save_type(self, obj):
        if obj is type(None):
            self.save_reduce(type(int), (None,), obj)
        elif obj is type(NotImplemented):
            self.save_reduce(type(int), (NotImplemented,), obj)
        elif obj.__module__ == "builtins" and obj.__name__ in _types:
            self.save_global(obj, "builtins", obj.__name__)
        else:
            raise PicklingError("Can't pickle %r: pickle of Snakehead takes the built-in types alone so far" % (obj,))

    def save_reduce(self, func, args, obj):
        """A call of func with args, which makes obj"""
        self.todo.append(_Step(_ACTIONS, obj, [_SAVE, func, _SAVE, args, _WRITE, 0x52, _MEMO, obj], 0, 0, 0))

    def save_global(self, obj, module, name):
        if self.proto >= 4:
            self.todo.append(_Step(_ACTIONS, obj, [_SAVE, module, _SAVE, name, _WRITE, 0x93, _MEMO, obj], 0, 0, 0))
            return
        if self.fix_imports:
            module, name = _compat_pickle.old_name(module, name)
        self.buf += ("c" + module + "\n" + name + "\n").encode("utf-8")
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
    return "builtin_function_or_method" if type(x) is _Global else type(x).__name__


def _no_attribute(x, name):
    if type(x) is type(int):
        return AttributeError("type object '%s' has no attribute '%s'" % (x.__name__, name))
    return AttributeError("'%s' object has no attribute '%s'" % (_type_name(x), name))


def _not_decoded(line, start, end, why):
    if end - start == 1:
        return UnicodeDecodeError("'rawunicodeescape' codec can't decode byte 0x%02x in position %d: %s" % (line[start], start, why))
    return UnicodeDecodeError("'rawunicodeescape' codec can't decode bytes in position %d-%d: %s" % (start, end - 1, why))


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
                stack.append(memo[idx])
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
                stack.append(memo[idx])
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
                return stack.pop()
            else:
                self.pos = pos
                self.other(op)
                pos = self.pos
                stack = self.stack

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
        if line[0] == 0:   # (strtol() reads nothing there)
            line = b"0"
        try:
            x = _digits(line)
        except ValueError:
            raise ValueError("could not convert string to int") from None
        # I00 and I01 are the bools
        self.stack.append(x == 1 if len(line) == 2 and (x == 0 or x == 1) else x)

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
        if type(x) is list:
            x.extend(items)
        elif isinstance(x, bytearray):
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
        for i in range(0, len(items), 2):
            x[items[i]] = items[i + 1]

    def load_empty_set(self):
        self.stack.append(set())

    def load_additems(self):
        items = self.pop_mark()
        x = self.top()
        if items:
            if type(x) is not set:
                raise _no_attribute(x, "add")
            x.update(items)

    def load_frozenset(self):
        items = self.pop_mark()
        self.stack.append(frozenset(items))

    def load_pop(self):
        if self.stack:
            self.stack.pop()
        elif self.metastack:
            self.stack = self.metastack.pop()
        else:
            raise self.underflow()

    def load_pop_mark(self):
        self.pop_mark()

    def load_dup(self):
        self.stack.append(self.top())

    def load_get(self):
        idx = _digits(self.read_line(1) + b"\n")
        if idx not in self.memo:
            raise UnpicklingError("Memo value not found at index %d" % idx)
        self.stack.append(self.memo[idx])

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
            if name not in _other_builtins.split():
                raise AttributeError("module 'builtins' has no attribute '%s'" % name)
        elif module == "_codecs":
            if name == "encode":
                return _codecs_encode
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
        self.stack.append(_call(func, args))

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
        self.stack.append(_call(cls, args))

    def load_inst(self):
        if not self.metastack:
            raise UnpicklingError("could not find MARK")
        module = self.read_line(1).decode("ascii")
        name = self.read_line(1).decode("ascii")
        cls = self.find_class(module, name)
        args = self.pop_mark()
        self.stack.append(_call(cls, tuple(args)))

    def load_obj(self):
        if not self.metastack:
            raise UnpicklingError("could not find MARK")
        # (the class is the first after the mark)
        args = self.pop_mark()
        if not args:
            raise self.underflow()
        self.stack.append(_call(args[0], tuple(args[1:])))

    def load_build(self):
        if len(self.stack) < 2:
            raise self.underflow()
        state = self.stack.pop()
        x = self.stack[-1]
        slots = None
        if type(state) is tuple and len(state) == 2:
            state, slots = state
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

def _encode(s, encoding="utf-8", errors="strict"):
    if type(s) is not str or type(encoding) is not str or type(errors) is not str:
        raise TypeError("a call of _codecs.encode() with these arguments is not supported by Snakehead's pickle")
    if not encoding.isascii():
        raise LookupError("unknown encoding: " + encoding)
    return s.encode(encoding, errors)


_codecs_encode = _Global("_codecs", "encode", _encode)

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


def _held(x):
    """Whether the items of x are in memory already"""
    return isinstance(x, (list, tuple, dict, set, frozenset, str, bytes, bytearray))


def _call(func, args):
    if type(func) is _Global:
        return func.make(*args)
    n = len(args)
    first = args[0] if n > 0 else None
    if func is type(int):
        if n == 1 and (first is None or first is NotImplemented):
            return type(first)
    elif func is range:
        if n == 1:
            return range(first)
        if n == 2:
            return range(first, args[1])
        if n == 3:
            return range(first, args[1], args[2])
        raise TypeError("range expected at least 1 argument, got 0" if n == 0 else "range expected at most 3 arguments, got %d" % n)
    elif func is list or func is tuple or func is set or func is frozenset or func is dict:
        if n == 0 or (n == 1 and _held(first)):
            return func(*args)
    elif func is bytearray or func is bytes:
        if n == 0 or (n == 1 and _held(first)) or (n > 1 and type(first) is str):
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
    else:
        raise TypeError("'%s' object is not callable" % type(func).__name__)
    raise TypeError("a call of %s() with these arguments is not supported by Snakehead's pickle" % func.__name__)


# -- the functions --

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
    proto = DEFAULT_PROTOCOL if protocol is None else protocol
    if proto < 0:
        proto = HIGHEST_PROTOCOL
    elif proto > HIGHEST_PROTOCOL:
        raise ValueError("pickle protocol must be <= %d" % HIGHEST_PROTOCOL)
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
    return _Reader(data if isinstance(data, bytes) else bytes(data), fix_imports, encoding, errors).load()

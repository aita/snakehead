# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What the classes of loaded modules that derive from another loaded module's, or from several, are below where no class of the
program's or the library's is (runtime/vm/derived.inc, line_of): one for object, and one for each built-in exception."""


class Plain:
    pass


class BaseException_(BaseException):
    pass


class Exception_(Exception):
    pass


class ArithmeticError_(ArithmeticError):
    pass


class AssertionError_(AssertionError):
    pass


class AttributeError_(AttributeError):
    pass


class BlockingIOError_(BlockingIOError):
    pass


class BrokenPipeError_(BrokenPipeError):
    pass


class BufferError_(BufferError):
    pass


class ChildProcessError_(ChildProcessError):
    pass


class ConnectionAbortedError_(ConnectionAbortedError):
    pass


class ConnectionError_(ConnectionError):
    pass


class ConnectionRefusedError_(ConnectionRefusedError):
    pass


class ConnectionResetError_(ConnectionResetError):
    pass


class DeprecationWarning_(DeprecationWarning):
    pass


class EOFError_(EOFError):
    pass


class FileExistsError_(FileExistsError):
    pass


class FileNotFoundError_(FileNotFoundError):
    pass


class FloatingPointError_(FloatingPointError):
    pass


class FutureWarning_(FutureWarning):
    pass


class GeneratorExit_(GeneratorExit):
    pass


class ImportError_(ImportError):
    pass


class IndexError_(IndexError):
    pass


class InterruptedError_(InterruptedError):
    pass


class IsADirectoryError_(IsADirectoryError):
    pass


class KeyError_(KeyError):
    pass


class KeyboardInterrupt_(KeyboardInterrupt):
    pass


class LookupError_(LookupError):
    pass


class MemoryError_(MemoryError):
    pass


class ModuleNotFoundError_(ModuleNotFoundError):
    pass


class NameError_(NameError):
    pass


class NotADirectoryError_(NotADirectoryError):
    pass


class NotImplementedError_(NotImplementedError):
    pass


class OSError_(OSError):
    pass


class OverflowError_(OverflowError):
    pass


class PendingDeprecationWarning_(PendingDeprecationWarning):
    pass


class PermissionError_(PermissionError):
    pass


class ProcessLookupError_(ProcessLookupError):
    pass


class RecursionError_(RecursionError):
    pass


class ReferenceError_(ReferenceError):
    pass


class ResourceWarning_(ResourceWarning):
    pass


class RuntimeError_(RuntimeError):
    pass


class RuntimeWarning_(RuntimeWarning):
    pass


class StopIteration_(StopIteration):
    pass


class SyntaxError_(SyntaxError):
    pass


class SystemError_(SystemError):
    pass


class SystemExit_(SystemExit):
    pass


class TimeoutError_(TimeoutError):
    pass


class TypeError_(TypeError):
    pass


class UnboundLocalError_(UnboundLocalError):
    pass


class UserWarning_(UserWarning):
    pass


class ValueError_(ValueError):
    pass


class Warning_(Warning):
    pass


class ZeroDivisionError_(ZeroDivisionError):
    pass

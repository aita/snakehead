# SPDX-License-Identifier: MIT AND PSF-2.0
"""_compat_pickle: the names of Python 2 for those of Python 3, and back, for streams of protocols 0 to 2.

Adapted from CPython 3.14's Lib/_compat_pickle.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: type annotations; a name of a module is one str, "module name"; the
tables written out, those of both directions once, and made when a name is first asked for.
"""
from __future__ import annotations

__all__ = ["new_name", "old_name"]


def _modules() -> dict[str, str]:
    """A module of Python 2 and of Python 3, in both directions"""
    return {
        "__builtin__": "builtins",
        "copy_reg": "copyreg",
        "Queue": "queue",
        "SocketServer": "socketserver",
        "ConfigParser": "configparser",
        "repr": "reprlib",
        "tkFileDialog": "tkinter.filedialog",
        "tkSimpleDialog": "tkinter.simpledialog",
        "tkColorChooser": "tkinter.colorchooser",
        "tkCommonDialog": "tkinter.commondialog",
        "Dialog": "tkinter.dialog",
        "Tkdnd": "tkinter.dnd",
        "tkFont": "tkinter.font",
        "tkMessageBox": "tkinter.messagebox",
        "ScrolledText": "tkinter.scrolledtext",
        "Tkconstants": "tkinter.constants",
        "ttk": "tkinter.ttk",
        "Tkinter": "tkinter",
        "markupbase": "_markupbase",
        "_winreg": "winreg",
        "thread": "_thread",
        "dummy_thread": "_dummy_thread",
        "dbhash": "dbm.bsd",
        "dumbdbm": "dbm.dumb",
        "dbm": "dbm.ndbm",
        "gdbm": "dbm.gnu",
        "xmlrpclib": "xmlrpc.client",
        "SimpleXMLRPCServer": "xmlrpc.server",
        "httplib": "http.client",
        "htmlentitydefs": "html.entities",
        "HTMLParser": "html.parser",
        "Cookie": "http.cookies",
        "cookielib": "http.cookiejar",
        "BaseHTTPServer": "http.server",
        "test.test_support": "test.support",
        "commands": "subprocess",
        "urlparse": "urllib.parse",
        "robotparser": "urllib.robotparser",
        "urllib2": "urllib.request",
        "anydbm": "dbm",
        "_abcoll": "collections.abc",
    }


def _modules_read() -> dict[str, str]:
    """... and those that are only read"""
    return {
        "cPickle": "pickle",
        "_elementtree": "xml.etree.ElementTree",
        "FileDialog": "tkinter.filedialog",
        "SimpleDialog": "tkinter.simpledialog",
        "DocXMLRPCServer": "xmlrpc.server",
        "SimpleHTTPServer": "http.server",
        "CGIHTTPServer": "http.server",
        "UserDict": "collections",
        "UserList": "collections",
        "UserString": "collections",
        "whichdb": "dbm",
        "StringIO": "io",
        "cStringIO": "io",
    }


def _modules_written() -> dict[str, str]:
    """... and those that are only written, the new one first"""
    return {
        "_bz2": "bz2",
        "_dbm": "dbm",
        "_functools": "functools",
        "_gdbm": "gdbm",
        "_pickle": "pickle",
    }


def _names() -> dict[str, str]:
    """A name of a module of Python 2 and of Python 3, in both directions"""
    return {
        "__builtin__ xrange": "builtins range",
        "__builtin__ reduce": "functools reduce",
        "__builtin__ intern": "sys intern",
        "__builtin__ unichr": "builtins chr",
        "__builtin__ unicode": "builtins str",
        "__builtin__ long": "builtins int",
        "itertools izip": "builtins zip",
        "itertools imap": "builtins map",
        "itertools ifilter": "builtins filter",
        "itertools ifilterfalse": "itertools filterfalse",
        "itertools izip_longest": "itertools zip_longest",
        "UserDict IterableUserDict": "collections UserDict",
        "UserList UserList": "collections UserList",
        "UserString UserString": "collections UserString",
        "whichdb whichdb": "dbm whichdb",
        "_socket fromfd": "socket fromfd",
        "_multiprocessing Connection": "multiprocessing.connection Connection",
        "multiprocessing.process Process": "multiprocessing.context Process",
        "multiprocessing.forking Popen": "multiprocessing.popen_fork Popen",
        "urllib ContentTooShortError": "urllib.error ContentTooShortError",
        "urllib getproxies": "urllib.request getproxies",
        "urllib pathname2url": "urllib.request pathname2url",
        "urllib quote_plus": "urllib.parse quote_plus",
        "urllib quote": "urllib.parse quote",
        "urllib unquote_plus": "urllib.parse unquote_plus",
        "urllib unquote": "urllib.parse unquote",
        "urllib url2pathname": "urllib.request url2pathname",
        "urllib urlcleanup": "urllib.request urlcleanup",
        "urllib urlencode": "urllib.parse urlencode",
        "urllib urlopen": "urllib.request urlopen",
        "urllib urlretrieve": "urllib.request urlretrieve",
        "urllib2 HTTPError": "urllib.error HTTPError",
        "urllib2 URLError": "urllib.error URLError",
        "exceptions ArithmeticError": "builtins ArithmeticError",
        "exceptions AssertionError": "builtins AssertionError",
        "exceptions AttributeError": "builtins AttributeError",
        "exceptions BaseException": "builtins BaseException",
        "exceptions BufferError": "builtins BufferError",
        "exceptions BytesWarning": "builtins BytesWarning",
        "exceptions DeprecationWarning": "builtins DeprecationWarning",
        "exceptions EOFError": "builtins EOFError",
        "exceptions EnvironmentError": "builtins EnvironmentError",
        "exceptions Exception": "builtins Exception",
        "exceptions FloatingPointError": "builtins FloatingPointError",
        "exceptions FutureWarning": "builtins FutureWarning",
        "exceptions GeneratorExit": "builtins GeneratorExit",
        "exceptions IOError": "builtins IOError",
        "exceptions ImportError": "builtins ImportError",
        "exceptions ImportWarning": "builtins ImportWarning",
        "exceptions IndentationError": "builtins IndentationError",
        "exceptions IndexError": "builtins IndexError",
        "exceptions KeyError": "builtins KeyError",
        "exceptions KeyboardInterrupt": "builtins KeyboardInterrupt",
        "exceptions LookupError": "builtins LookupError",
        "exceptions MemoryError": "builtins MemoryError",
        "exceptions NameError": "builtins NameError",
        "exceptions NotImplementedError": "builtins NotImplementedError",
        "exceptions OSError": "builtins OSError",
        "exceptions OverflowError": "builtins OverflowError",
        "exceptions PendingDeprecationWarning": "builtins PendingDeprecationWarning",
        "exceptions ReferenceError": "builtins ReferenceError",
        "exceptions RuntimeError": "builtins RuntimeError",
        "exceptions RuntimeWarning": "builtins RuntimeWarning",
        "exceptions StopIteration": "builtins StopIteration",
        "exceptions SyntaxError": "builtins SyntaxError",
        "exceptions SyntaxWarning": "builtins SyntaxWarning",
        "exceptions SystemError": "builtins SystemError",
        "exceptions SystemExit": "builtins SystemExit",
        "exceptions TabError": "builtins TabError",
        "exceptions TypeError": "builtins TypeError",
        "exceptions UnboundLocalError": "builtins UnboundLocalError",
        "exceptions UnicodeDecodeError": "builtins UnicodeDecodeError",
        "exceptions UnicodeEncodeError": "builtins UnicodeEncodeError",
        "exceptions UnicodeError": "builtins UnicodeError",
        "exceptions UnicodeTranslateError": "builtins UnicodeTranslateError",
        "exceptions UnicodeWarning": "builtins UnicodeWarning",
        "exceptions UserWarning": "builtins UserWarning",
        "exceptions ValueError": "builtins ValueError",
        "exceptions Warning": "builtins Warning",
        "exceptions ZeroDivisionError": "builtins ZeroDivisionError",
        "multiprocessing AuthenticationError": "multiprocessing.context AuthenticationError",
        "multiprocessing BufferTooShort": "multiprocessing.context BufferTooShort",
        "multiprocessing ProcessError": "multiprocessing.context ProcessError",
        "multiprocessing TimeoutError": "multiprocessing.context TimeoutError",
    }


def _names_read() -> dict[str, str]:
    """... and those that are only read"""
    return {
        "__builtin__ basestring": "builtins str",
        "exceptions StandardError": "builtins Exception",
        "UserDict UserDict": "collections UserDict",
        "socket _socketobject": "socket SocketType",
    }


def _names_written() -> dict[str, str]:
    """... and those that are only written, the new one first"""
    return {
        "_functools reduce": "__builtin__ reduce",
        "tkinter.filedialog FileDialog": "FileDialog FileDialog",
        "tkinter.filedialog LoadFileDialog": "FileDialog LoadFileDialog",
        "tkinter.filedialog SaveFileDialog": "FileDialog SaveFileDialog",
        "tkinter.simpledialog SimpleDialog": "SimpleDialog SimpleDialog",
        "xmlrpc.server ServerHTMLDoc": "DocXMLRPCServer ServerHTMLDoc",
        "xmlrpc.server XMLRPCDocGenerator": "DocXMLRPCServer XMLRPCDocGenerator",
        "xmlrpc.server DocXMLRPCRequestHandler": "DocXMLRPCServer DocXMLRPCRequestHandler",
        "xmlrpc.server DocXMLRPCServer": "DocXMLRPCServer DocXMLRPCServer",
        "xmlrpc.server DocCGIXMLRPCRequestHandler": "DocXMLRPCServer DocCGIXMLRPCRequestHandler",
        "http.server SimpleHTTPRequestHandler": "SimpleHTTPServer SimpleHTTPRequestHandler",
        "http.server CGIHTTPRequestHandler": "CGIHTTPServer CGIHTTPRequestHandler",
        "_socket socket": "socket _socketobject",
        "builtins BrokenPipeError": "exceptions OSError",
        "builtins ChildProcessError": "exceptions OSError",
        "builtins ConnectionAbortedError": "exceptions OSError",
        "builtins ConnectionError": "exceptions OSError",
        "builtins ConnectionRefusedError": "exceptions OSError",
        "builtins ConnectionResetError": "exceptions OSError",
        "builtins FileExistsError": "exceptions OSError",
        "builtins FileNotFoundError": "exceptions OSError",
        "builtins InterruptedError": "exceptions OSError",
        "builtins IsADirectoryError": "exceptions OSError",
        "builtins NotADirectoryError": "exceptions OSError",
        "builtins PermissionError": "exceptions OSError",
        "builtins ProcessLookupError": "exceptions OSError",
        "builtins TimeoutError": "exceptions OSError",
        "builtins ModuleNotFoundError": "exceptions ImportError",
    }


class _Table:
    """The names and the modules to find in one direction"""

    def __init__(self, names: dict[str, str], modules: dict[str, str]) -> None:
        self.names = names
        self.modules = modules

    def find(self, module: str, name: str) -> tuple[str, str]:
        found = self.names.get(module + " " + name)
        if found is not None:
            at = found.index(" ")
            return found[:at], found[at + 1:]
        return self.modules.get(module, module), name


def _turned(table: dict[str, str]) -> dict[str, str]:
    return {new: old for old, new in table.items()}


_new: _Table | None = None
_old: _Table | None = None


def new_name(module: str, name: str) -> tuple[str, str]:
    """The module and the name in Python 3 of what a stream of Python 2 names"""
    global _new
    table = _new
    if table is None:
        table = _new = _Table(_names() | _names_read(), _modules() | _modules_read())
    return table.find(module, name)


def old_name(module: str, name: str) -> tuple[str, str]:
    """The module and the name in Python 2 of a name of Python 3"""
    global _old
    table = _old
    if table is None:
        table = _old = _Table(_turned(_names()) | _names_written(), _turned(_modules()) | _modules_written())
    return table.find(module, name)

// SPDX-License-Identifier: MIT
// The text is runtime/THIRD-PARTY-NOTICES.txt's, put here by tools/notices.py: edit it there and
// run the script.
//
// snakehead::third_party_notices(): what THIRD-PARTY-NOTICES.txt says for every program
// Snakehead builds, then what the program's hosts added (add_third_party_notices).
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <string>
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/modules.hpp"
#endif

namespace snakehead {

namespace {

const char* const notice_parts[] = {
R"notice(Third-party notices: Snakehead (the runtime and the standard modules)

A program built by Snakehead contains Snakehead's runtime and the standard modules it imports.
Parts of them are adapted from CPython or from code CPython carries; their notices follow.
Keep this file with the program (snakehead build writes it beside the executable).

==============================================================================
CPython
https://github.com/python/cpython
==============================================================================

Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
The pieces below are adapted from CPython (3.14 unless the piece names another version) and
used under the PSF License Agreement, with the rest of CPython's LICENSE, which follows.

What is used, from where, and what was changed:
- snakehead/stdlib/_enum.py and snakehead/stdlib/_flags.py: the behaviour and messages of Lib/enum.py. Changes: written for dynamic code, whose compiler makes the members; no metaclass.
- snakehead/stdlib/graphlib.py: Lib/graphlib.py. Changes: dynamic code with typeshed's types on the public signatures; no __class_getitem__ and no __slots__; a node is a number, and what _NodeInfo has is in lists.
- snakehead/stdlib/_gzip.py: Lib/gzip.py (compress(), decompress() and the header's reader). Changes: type annotations; the files in gzip.py; the header read from the bytes by position; integer arithmetic for struct's functions.
- snakehead/stdlib/gzip.py: Lib/gzip.py (GzipFile, open() and the reader). Changes: type annotations; what the file classes share in compression/_streams.py; what is written waits in a list; integer arithmetic for struct's functions.
- snakehead/stdlib/hashlib.py: Lib/hashlib.py, Modules/blake2module.c and Modules/_hashopenssl.c (the interface, the messages and docstrings). Changes: one class for all hashes, in Python over functions of the runtime's.
- snakehead/stdlib/hmac.py: Lib/hmac.py. Changes: type annotations; its own Python version alone, without OpenSSL's and HACL*'s HMAC; the key's pads by the runtime.
- snakehead/stdlib/json/__init__.py: Lib/json/__init__.py. Changes: dynamic code with typeshed's types on the public signatures; no bytes, so no detect_encoding().
- snakehead/stdlib/json/_scan.py: Lib/json/scanner.py and Lib/json/decoder.py, and Modules/_json.c (scanstring_unicode's messages and places). Changes: typed code; a class over UTF-8 bytes instead of closures over regular expressions.
- snakehead/stdlib/json/_encode.py: Lib/json/encoder.py (_make_iterencode, py_encode_basestring and py_encode_basestring_ascii). Changes: typed code; a class writing into one list instead of closures that yield; the escapes by hand.
- snakehead/stdlib/json/decoder.py: Lib/json/decoder.py and Lib/json/scanner.py. Changes: dynamic code with typeshed's types on the public signatures; the regular expressions by hand; JSONObject and JSONArray take the decoder.
- snakehead/stdlib/json/encoder.py: Lib/json/encoder.py. Changes: dynamic code with typeshed's types on the public signatures; _make_iterencode's generators as methods that write into a list.
- snakehead/stdlib/fnmatch.py: Lib/fnmatch.py. Changes: type annotations; the matching by hand, with no regular expression; strs alone.
- snakehead/stdlib/shlex.py: Lib/shlex.py. Changes: dynamic code with typeshed's types on the public signatures; lists instead of deques; no standard input and no files.
- snakehead/stdlib/html/__init__.py: Lib/html/__init__.py. Changes: type annotations; unescape() by hand, with no regular expression.
- snakehead/stdlib/html/entities.py: Lib/html/entities.py. Changes: type annotations; the reverse tables as comprehensions.
- snakehead/stdlib/html/parser.py: Lib/html/parser.py, Lib/_markupbase.py. Changes: type annotations; getpos and updatepos of _markupbase.ParserBase are part of the class.
- snakehead/stdlib/configparser.py: Lib/configparser.py. Changes: written with types; no MutableMapping base; lookups through the dicts in turn.
- snakehead/stdlib/copy.py: Lib/copy.py. Changes: dynamic code; objects copied by the runtime, field by field; no pickle protocol and no weak references.
- snakehead/stdlib/pickle.py: Lib/pickle.py, with the batches, the errors and the messages of Modules/_pickle.c. Changes: dynamic code with typeshed's types on the public signatures; a list of what is left to write in place of recursion; a stream read by position; what a stream may call is a fixed list.
- snakehead/stdlib/_compat_pickle.py: Lib/_compat_pickle.py. Changes: type annotations; the tables of both directions written once, and made when a name is first asked for.
- snakehead/stdlib/datetime.py: Lib/_pydatetime.py, with the errors and messages of Modules/_datetimemodule.c (its isoformat parser, timedelta's rounding) where the two differ. Changes: typed, without __new__, pickling and __slots__; datetime not derived from date; strftime() written here after the C library's; local time from two functions of the runtime.
- snakehead/stdlib/random.py: Lib/random.py, with getrandbits() and the Mersenne Twister's seeding and step of Modules/_randommodule.c. Changes: typed; the module's functions call a hidden generator object; a generator of one's own keeps its state in a list; choice(), sample() and choices() of a list (sample() of any iterable); no getstate() or SystemRandom.
- snakehead/stdlib/struct.py: the format layout, checks and messages of Modules/_struct.c. Changes: written in the Snakehead subset; the reads and writes of one item are the runtime's.
- snakehead/stdlib/cmath.py: Modules/cmathmodule.c (its functions, their tables of special values and docstrings). Changes: written in Python, over floats' functions.
- snakehead/stdlib/colorsys.py: Lib/colorsys.py. Changes: type annotations.
- snakehead/stdlib/keyword.py: Lib/keyword.py (the lists). Changes: type annotations; iskeyword() and issoftkeyword() as functions.
- snakehead/stdlib/binascii.py: the behaviour and messages of Modules/binascii.c. Changes: written in the Snakehead subset; hex, base64, quoted-printable and crc32 of bytes only.
- snakehead/stdlib/mmap.py: the behaviour and messages of Modules/mmapmodule.c. Changes: written in the Snakehead subset over functions of the system layer; no resize(), no slice with a step, no tagname or trackfd.
- snakehead/stdlib/base64.py: Lib/base64.py. Changes: type annotations; bytes and bytearrays; no functions of files and no command line.
- snakehead/stdlib/nofiles/posixpath.py: Lib/posixpath.py and Lib/genericpath.py. Changes: type annotations; the functions that read the string alone, of str.
- snakehead/stdlib/getopt.py: Lib/getopt.py. Changes: type annotations; no gettext, no environment, no return in order.
- snakehead/stdlib/urllib/parse.py: Lib/urllib/parse.py. Changes: type annotations; of str; the regular expressions and ipaddress's check of a bracketed host written out; the results as NamedTuple classes.
- snakehead/stdlib/csv/__init__.py: the behaviour and messages of Modules/_csv.c and Lib/csv.py. Changes: written in the Snakehead subset; named dialects only, no Sniffer.
- snakehead/stdlib/csv/_core.py: the behaviour and messages of Modules/_csv.c and Lib/csv.py. Changes: written in the Snakehead subset; named dialects only, no Sniffer.
- snakehead/stdlib/csv/_writer.py: the behaviour and messages of Modules/_csv.c and Lib/csv.py. Changes: written in the Snakehead subset; named dialects only, no Sniffer.
- snakehead/stdlib/ipaddress.py: Lib/ipaddress.py (Copyright 2007 Google Inc.; the addresses). Changes: type annotations; the constant networks written as numbers; no networks or interfaces.
- snakehead/stdlib/queue.py: Lib/queue.py. Changes: type annotations; each class written out; no PriorityQueue.
- snakehead/stdlib/concurrent/futures/_base.py: Lib/concurrent/futures/_base.py (Copyright 2009 Brian Quinlan. All Rights Reserved. Licensed to PSF under a Contributor Agreement). Changes: type annotations; one class of waiters; the futures locked one after another; those done already in the order given.
- snakehead/stdlib/concurrent/futures/thread.py: Lib/concurrent/futures/thread.py and _base.py (Copyright 2009 Brian Quinlan. All Rights Reserved. Licensed to PSF under a Contributor Agreement). Changes: type annotations; one lock and a condition in place of a queue and a semaphore; no initializer, no buffersize.
- snakehead/stdlib/quopri.py: Lib/quopri.py. Changes: type annotations; encodestring() and decodestring() over binascii alone.
- snakehead/stdlib/logging/__init__.py: a part of Lib/logging/__init__.py's behaviour, with its docstrings. Changes: written for the Snakehead subset; no filters, files or configuration modules.
- snakehead/stdlib/http/__init__.py: Lib/http/__init__.py. Changes: HTTPStatus and HTTPMethod only, as plain enum classes, the phrases and descriptions in tables.
- snakehead/stdlib/decimal.py: Lib/_pydecimal.py. Changes: written with types; no regular expressions; the conditions of an operation raised when it is done, as libmpdec does.
- snakehead/stdlib/difflib.py: Lib/difflib.py. Changes: dynamic code with typeshed's types on the public signatures; Match as a class; no regular expressions; _mdiff's inner functions at the module's top; no color; diff_bytes() reads latin-1.
- snakehead/stdlib/_snakehead_diff.py: Lib/difflib.py (SequenceMatcher's find_longest_match(), get_matching_blocks() and the ratios). Changes: typed code over lists of places and over texts' code points.
- snakehead/stdlib/fractions.py: Lib/fractions.py. Changes: written with types; strings and format specifications read by hand, with no regular expressions; the operators written out; no complex numbers and no pickling.
- snakehead/stdlib/_bz2.py: Lib/bz2.py (compress() and decompress()) and Modules/_bz2module.c (the classes, their messages and docstrings). Changes: type annotations; the files in bz2.py; the classes in Python, over functions of the runtime's.
- snakehead/stdlib/bz2.py: Lib/bz2.py (BZ2File and open()). Changes: type annotations; what the file classes share in compression/_streams.py.
- snakehead/stdlib/_lzma.py: Lib/lzma.py (compress() and decompress()) and Modules/_lzmamodule.c (the classes, the filters' options, the messages and docstrings). Changes: type annotations; the files in lzma.py; the classes in Python, over functions of the runtime's.
- snakehead/stdlib/lzma.py: Lib/lzma.py (LZMAFile and open()). Changes: type annotations; what the file classes share in compression/_streams.py.
- snakehead/stdlib/_zstd.py: Lib/compression/zstd/__init__.py and Modules/_zstd (the classes, the messages and docstrings). Changes: type annotations; the files in compression/zstd.py; the classes in Python, over functions of the runtime's.
- snakehead/stdlib/compression/zstd.py: Lib/compression/zstd/_zstdfile.py (ZstdFile and open()). Changes: type annotations; what the file classes share in compression/_streams.py.
- snakehead/stdlib/compression/_streams.py: Lib/compression/_common/_streams.py (DecompressReader), and what the file classes of Lib/gzip.py, Lib/bz2.py, Lib/lzma.py and Lib/compression/zstd/_zstdfile.py have in common. Changes: type annotations; the reader has the buffer of an io.BufferedReader; a decompressor is a Decoder.
- snakehead/stdlib/calendar.py: Lib/calendar.py. Changes: dynamic code with typeshed's types on the public signatures; weekdays computed without datetime; no locales and no command line.
- snakehead/stdlib/pprint.py: Lib/pprint.py. Changes: dynamic code with typeshed's types on the public signatures; what is laid out told by the type; dataclasses and the types of collections not laid out; no regular expressions.
)notice",
R"notice(- snakehead/stdlib/heapq.py: Lib/heapq.py (original code by Kevin O'Connor, augmented by Tim Peters and Raymond Hettinger) and Modules/_heapqmodule.c (the docstrings of the functions CPython writes in C). Changes: type annotations; merge() adapted, its heap entries indices into three lists; nsmallest() and nlargest(): min() or max() for n == 1, sorted() for n at least the length, else the heap of (element, order) entries as indices on merge()'s sifts, sorted at the end through float ranks (a nan keyed by a nan); no key=.
- snakehead/stdlib/itertools.py: Modules/itertoolsmodule.c (islice, groupby) and Doc/library/itertools.rst (the equivalents of count, cycle, repeat, accumulate, dropwhile, pairwise, product, permutations, combinations and others); the functions' docstrings from Modules/itertoolsmodule.c. Changes: written in Python in the Snakehead subset, with type annotations; groupby's state in a class; plain loops for slice assignment and for-else.
- snakehead/stdlib/textwrap.py: Lib/textwrap.py (Copyright (C) 1999-2001 Gregory P. Ward. Copyright (C) 2002 Python Software Foundation. Written by Greg Ward). Changes: type annotations; the splitting into words written out for CPython's regular expressions; a while loop for dedent's margin; one loop in indent.
- snakehead/stdlib/unicodedata.py: Modules/unicodedata.c (the docstrings, the messages, the order of a normal form's steps). Changes: written anew in Python over other tables.
- snakehead/stdlib/string.py: Lib/string/__init__.py (Template, its default pattern and messages; the public docstrings). Changes: type annotations; a hand-written scanner over the default pattern instead of the compiled regular expression; the mapping is a positional dict[str, str]; subclass recompilation left out.
- snakehead/stdlib/contextlib.py: Lib/contextlib.py (_GeneratorContextManager, closing, nullcontext, suppress; the public docstrings). Changes: type annotations; the generator made by the decorated function's caller, so no _recreate_cm; __exit__ always given the exception object; exc.with_traceback(tb) for exc.__traceback__ = tb; suppress's classes tested one by one.
- snakehead/stdlib/collections.py: Lib/collections/__init__.py (OrderedDict's linked list, ChainMap and Counter; the public docstrings), Modules/_collectionsmodule.c and Objects/odictobject.c (the docstrings of deque, defaultdict and OrderedDict, which CPython writes in C). Changes: type annotations; classes that hold a dict instead of deriving from one; an iterable and a mapping as two parameters; links with None at the ends; most_common(n) by a sort; Counter's __eq__ and orders as loops; deque written anew as two lists.
- snakehead/stdlib/traceback.py: Lib/traceback.py (StackSummary.format, TracebackException's chain and format_exception_only; the public docstrings). Changes: type annotations; the frames read from the traceback's entries through the runtime instead of from frame objects; the chain walked directly instead of through TracebackException objects; no colours or SyntaxError details.
- snakehead/stdlib/bisect.py: Lib/bisect.py and Modules/_bisectmodule.c (converted to C by Dmitry Vasiliev; the functions' docstrings). Changes: type annotations; lists only; no key=; hi of None or -1.
- snakehead/stdlib/functools.py: Lib/functools.py (reduce; Copyright (C) 2006 Python Software Foundation) and Modules/_functoolsmodule.c (reduce's docstring). Changes: type annotations; the first element taken with a helper; None for no initial value.
- snakehead/stdlib/threading.py: Lib/threading.py (Thread's checks and messages, RLock, Condition and Event, with their docstrings) and Modules/_threadmodule.c (Lock's messages). Changes: type annotations; the target's arguments bound when the Thread is made; a Lock's state a field the runtime waits on; the condition's waiters a list; no weak references, daemons, hooks or names of the native thread.
- snakehead/stdlib/math.py: Modules/mathmodule.c (math_fsum, after Shewchuk and Raymond Hettinger's msum recipe; math_isqrt, Mark Dickinson's algorithm; math_isclose_impl; math_degrees_impl and math_radians_impl; the int functions' argument checks; the functions' docstrings). Changes: written in the Snakehead subset; fsum's partials in a list; isqrt over 64-bit ints, its last test without squaring; the int functions on 64-bit ints.
- snakehead/stdlib/mimetypes.py: Lib/mimetypes.py. Changes: type annotations; a list of the two maps where CPython has a tuple; no Windows registry and no command line.
- snakehead/stdlib/argparse.py: Lib/argparse.py (Author: Steven J. Bethard). Changes: compiled as dynamic code; no colour and no gettext; a few statements written another way.
- snakehead/stdlib/warnings.py: Lib/_py_warnings.py. Changes: dynamic code; the compiler gives a call its place, as no frame can be asked; deprecated() of functions alone.
- snakehead/stdlib/atexit.py: Modules/atexitmodule.c (docstrings). Changes: written in Python.
- snakehead/stdlib/_importlib_metadata.py: Lib/importlib/metadata. Changes: dynamic code; one kind of distribution, a directory; no email package.
- snakehead/stdlib/abc.py: Lib/abc.py (the docstrings of ABC and abstractmethod; Copyright 2007 Google, Inc. All Rights Reserved. Licensed to PSF under a Contributor Agreement). Changes: a Snakehead note where the module is narrower.
- snakehead/stdlib/operator.py: Modules/_operator.c (the functions' docstrings). Changes: none.
- snakehead/stdlib/statistics.py: Lib/statistics.py. Changes: written for floats, the exact sums with ints; NormalDist typed; a Snakehead note where the module is narrower.
- snakehead/stdlib/time.py: Modules/timemodule.c (the functions' docstrings). Changes: none.
- snakehead/stdlib/sqlite3.py: the logic, messages and docstrings of Modules/_sqlite (module.c, connection.c, cursor.c, statement.c, util.c). Changes: in Python, over functions of the runtime's that make one SQLite call each; the statement cache a dict.
- snakehead/stdlib/socket.py: Lib/socket.py (its classes and functions, their docstrings and messages; the socket pair over TCP by Geert Jansen, in the public domain) and the logic and messages of Modules/socketmodule.c. Changes: type annotations; one class socket over functions of the runtime's; SocketIO below FileIO; the checks in Python.
- snakehead/stdlib/snakehead_sockets.py: Lib/socket.py and Modules/socketmodule.c (the enums' members, SocketIO, recv() and send()). Changes: type annotations; SocketIO below FileIO, whose reads and writes are the socket's.
- snakehead/stdlib/snakehead_tls.py: Lib/ssl.py and Modules/_ssl.c (the enums' members and the constants). Changes: written out.
- snakehead/stdlib/ssl.py: Lib/ssl.py and the logic and messages of Modules/_ssl.c. Changes: dynamic code with type annotations on the public signatures; the context's and the connection's logic in Python over functions of the runtime's; no SSLObject, MemoryBIO, callbacks or PSK.
- snakehead/stdlib/socketserver.py: Lib/socketserver.py (with the BaseServer patch by Luke Kenneth Casson Leighton, Copyright (C) 2000). Changes: dynamic code with type annotations on the public signatures; no selectors; no forking servers.
- snakehead/stdlib/http/client.py: Lib/http/client.py. Changes: dynamic code with type annotations on the public signatures; no audit events; HTTPSConnection in _http_tls.py; what a body is found by its type.
- snakehead/stdlib/http/server.py: Lib/http/server.py. Changes: dynamic code with type annotations on the public signatures; dates by datetime; HTTPSServer in _http_tls.py; no CGI and no command line.
- snakehead/stdlib/http/cookies.py: Lib/http/cookies.py (Copyright 2000 by Timothy O'Malley; its notice is below). Changes: dynamic code with type annotations on the public signatures; mappings with a dict's methods; the regular expressions as functions; no pickle.
- snakehead/stdlib/_http_message.py: Lib/email/message.py, Lib/email/feedparser.py, Lib/email/_policybase.py and Lib/email/utils.py (what http.client.HTTPMessage is of). Changes: dynamic code with type annotations on the public signatures; one class, without a body.
- snakehead/stdlib/_http_tls.py: Lib/http/client.py (HTTPSConnection) and Lib/http/server.py (HTTPSServer). Changes: dynamic code with type annotations on the public signatures.
- snakehead/stdlib/urllib/request.py: Lib/urllib/request.py. Changes: dynamic code with type annotations on the public signatures; no audit events; methods made by assignment written out; the regular expressions as loops; http, https, data and file alone.
- snakehead/stdlib/urllib/error.py: Lib/urllib/error.py. Changes: dynamic code with type annotations on the public signatures; HTTPError has the response's methods and is no response.
- snakehead/stdlib/urllib/response.py: Lib/urllib/response.py. Changes: dynamic code with type annotations on the public signatures; no temporary-file wrapper.
- snakehead/stdlib/wsgiref/__init__.py: Lib/wsgiref/__init__.py. Changes: none.
- snakehead/stdlib/wsgiref/handlers.py: Lib/wsgiref/handlers.py. Changes: dynamic code with type annotations on the public signatures.
- snakehead/stdlib/wsgiref/headers.py: Lib/wsgiref/headers.py. Changes: dynamic code with type annotations on the public signatures.
- snakehead/stdlib/wsgiref/simple_server.py: Lib/wsgiref/simple_server.py. Changes: dynamic code with type annotations on the public signatures.
- snakehead/stdlib/wsgiref/types.py: Lib/wsgiref/types.py. Changes: StartResponse and FileWrapper are Callables.
- snakehead/stdlib/wsgiref/util.py: Lib/wsgiref/util.py. Changes: dynamic code with type annotations on the public signatures.
- snakehead/stdlib/wsgiref/validate.py: Lib/wsgiref/validate.py ((c) 2005 Ian Bicking and contributors, written for Paste; Licensed to PSF under a Contributor Agreement). Changes: dynamic code with type annotations on the public signatures.
- snakehead/stdlib/zlib.py: the behaviour, messages and docstrings of Modules/zlibmodule.c. Changes: the classes and the checks of arguments in Python, over functions of the runtime's.
- snakehead/stdlib/io.py: Lib/_pyio.py and Modules/_io/ (fileio.c, bufferedio.c, bytesio.c, textio.c, stringio.c, iobase.c, _iomodule.c: the behaviour, the messages and the public docstrings). Changes: written in the Snakehead subset, with type annotations; the buffers; the system's calls through snakehead.ffi.
- snakehead/stdlib/errno.py: Modules/errnomodule.c (the docstring). Changes: the numbers read through snakehead.ffi; those that Linux, macOS and Windows all have.
- snakehead/stdlib/ntpath.py: Lib/ntpath.py and Lib/genericpath.py. Changes: type annotations; strs alone; expandvars() by hand; realpath() asks the system for the final path; no isdevdrive.
- snakehead/stdlib/os/__init__.py: Lib/os.py and Modules/posixmodule.c (the behaviour and the docstrings). Changes: type annotations; str paths alone; walk() by a list of what is left; scandir() reads the directory whole; no processes, users or dir_fd.
- snakehead/stdlib/os/path.py: Lib/posixpath.py (the docstrings). Changes: none.
- snakehead/stdlib/posixpath.py: Lib/posixpath.py and Lib/genericpath.py. Changes: type annotations; strs alone; expandvars() by hand; no home directories of other users.
- snakehead/stdlib/snakehead_files.py: Lib/os.py (PathLike's and fspath()'s docstrings). Changes: a Protocol of strs alone.
- snakehead/stdlib/snakehead_osbase.py: Lib/os.py and Modules/posixmodule.c (the docstrings; the environment's behaviour). Changes: type annotations; strs alone; a stat_result is an object and not a tuple.
- snakehead/stdlib/snakehead_sys.py: Python/sysmodule.c (the docstrings). Changes: type annotations; float_info is an object and not a tuple.
- snakehead/stdlib/snakehead_glob.py: Lib/glob.py (_GlobberBase's behaviour). Changes: the selectors are one generator.
- snakehead/stdlib/snakehead_pattern.py: Lib/fnmatch.py and Lib/glob.py (_translate's behaviour, and its functions). Changes: a pattern is a list of pieces, not a regular expression.
)notice",
R"notice(- snakehead/stdlib/glob.py: Lib/glob.py. Changes: paths are strs; no dir_fd; matched without a regular expression; translate() takes its seps as a str.
- snakehead/stdlib/shutil.py: Lib/shutil.py. Changes: type annotations; paths are strs or PathLike, a str given back; no archives, chown() or extended attributes; rmtree() in C.
- snakehead/stdlib/tempfile.py: Lib/tempfile.py. Changes: type annotations; names are strs; NamedTemporaryFile() gives a file that removes itself, not a wrapper; no SpooledTemporaryFile.
- snakehead/stdlib/subprocess.py: Lib/subprocess.py, which has "Copyright (c) 2003-2005 by Peter Astrand <astrand@lysator.liu.se>. Licensed to PSF under a Contributor Agreement." Changes: type annotations; Popen is a class for text and one for bytes; the child is started and waited for by C of its own; no preexec_fn, user or groups.
- snakehead/stdlib/pathlib.py: Lib/pathlib/__init__.py. Changes: type annotations; a Path is a Path on every system; its parts are read when it is made; no owner(), group(), from_uri(), is_reserved() or info.
- snakehead/stdlib/stat.py: Lib/stat.py. Changes: type annotations; filemode()'s table written out; the flags of chflags() and of Windows' file attributes left out.
- snakehead/stdlib/_dyn_collections.py: Lib/collections/__init__.py (Counter, OrderedDict and ChainMap: methods and docstrings). Changes: dynamic code; each class holds a dict.
- snakehead/stdlib/_dyn_heapq.py: Lib/heapq.py (original code by Kevin O'Connor, augmented by Tim Peters and Raymond Hettinger). Changes: merge() rewritten on a list of entries.
- snakehead/stdlib/_dyn_bisect.py: Lib/bisect.py. Changes: bisect and insort are functions of their own.
- snakehead/stdlib/_dyn_functools.py: Lib/functools.py (written by Nick Coghlan, Raymond Hettinger and Łukasz Langa; Copyright (C) 2006 Python Software Foundation). Changes: lru_cache and singledispatch are classes; partial has no Placeholder.
- snakehead/stdlib/_dyn_math.py: Modules/mathmodule.c (sumprod and its docstring). Changes: written in Python; the sum of floats kept in three parts by math.fma.
- snakehead/stdlib/_dyn_queue.py: Lib/queue.py. Changes: dynamic code; SimpleQueue on a Condition.
- snakehead/stdlib/_dyn_operator.py: Lib/operator.py (itemgetter, attrgetter, methodcaller and docstrings). Changes: dynamic code.
- snakehead/stdlib/_dyn_itertools.py: Modules/itertoolsmodule.c (docstrings). Changes: written in Python.
- snakehead/stdlib/_dyn_contextlib.py: Lib/contextlib.py (contextmanager, _GeneratorContextManager and ExitStack). Changes: dynamic code; no functools.wraps.
- snakehead/stdlib/_dyn_contextlib_async.py: Lib/contextlib.py (asynccontextmanager, _AsyncGeneratorContextManager and aclosing). Changes: dynamic code; coroutines are generators.
- snakehead/stdlib/_given_files.py: Lib/tempfile.py (NamedTemporaryFile and TemporaryFile) and Lib/shutil.py (copyfileobj, copytree, ignore_patterns and rmtree). Changes: rmtree without file descriptors; no audit events; no copies by the system.
- snakehead/stdlib/_given_subprocess.py: Lib/subprocess.py (run, call, check_call, check_output and CompletedProcess), which has "Copyright (c) 2003-2005 by Peter Astrand <astrand@lysator.liu.se>. Licensed to PSF under a Contributor Agreement." Changes: Popen holds one of the module's two classes.
- snakehead/stdlib/_given_tools.py: Lib/contextlib.py (suppress, closing and nullcontext). Changes: dynamic code; no exception groups.
- snakehead/stdlib/_given_urls.py: Lib/urllib/parse.py (urlencode). Changes: dynamic code.
- snakehead/stdlib/_dyn_csv.py: Lib/csv.py (DictReader and DictWriter). Changes: dynamic code; the formatting parameters are written out.
- snakehead/stdlib/_dyn_dataclasses.py: Lib/dataclasses.py (asdict, astuple, fields, replace and is_dataclass). Changes: dynamic code; the fields are asked of the runtime.
- snakehead/stdlib/_dyn_cmath.py: Modules/cmathmodule.c (docstrings). Changes: written in Python.
- snakehead/stdlib/snakehead_complex.py: Objects/complexobject.c (the operators, repr, format and the parsing of a text). Changes: written in Python.
- snakehead/stdlib/snakehead_groups.py: Objects/exceptions.c (BaseExceptionGroup and _PyExc_PrepReraiseStar) and Python/ceval.c (_PyEval_ExceptionGroupMatch). Changes: written in Python.
- snakehead/stdlib/_dyn_colorsys.py: Lib/colorsys.py. Changes: a docstring of its own.
- snakehead/stdlib/_dyn_random.py: Lib/random.py (choice, sample, choices and triangular, with their docstrings). Changes: dynamic code; sample() has no counts.
- snakehead/stdlib/_dyn_statistics.py: Lib/statistics.py (the averages, the spread, quantiles, mode and multimode, with their docstrings). Changes: dynamic code; an exact sum is two ints, not a Fraction.
- snakehead/stdlib/_dyn_string.py: Lib/string/__init__.py (Template: the messages and the docstrings). Changes: dynamic code; a scanner instead of the compiled regular expression.
- snakehead/stdlib/_dyn_re.py: Lib/re/__init__.py and Modules/_sre/sre.c (the functions and the methods of Pattern and Match with their docstrings; Copyright (c) 1997-2001 by Secret Labs AB). Changes: dynamic code; each class holds one of stdlib/re.
- snakehead/stdlib/re/__init__.py: Lib/re/__init__.py and Modules/_sre/sre.c (the methods of Pattern and Match with their docstrings; Copyright (c) 1997-2001 by Secret Labs AB). Changes: type annotations; Pattern and Match written in Python in the Snakehead subset, generic over str and bytes; a cache for each of the two; no Scanner, no pickling.
- snakehead/stdlib/re/_constants.py: Lib/re/_constants.py and Modules/_sre/sre_constants.h (Copyright (c) 1998-2001 by Secret Labs AB). Changes: plain ints written out, with lists of their names, instead of named int objects made from a list; functions instead of the replacement dicts.
- snakehead/stdlib/re/_parser.py: Lib/re/_parser.py (Copyright (c) 1998-2001 by Secret Labs AB). Changes: type annotations; the tree's (op, av) pairs as objects of one class; a bytes pattern given as its latin-1 text; no FutureWarning; no named characters; a template's literals and groups as two lists.
- snakehead/stdlib/re/_compiler.py: Lib/re/_compiler.py (Copyright (c) 1997-2001 by Secret Labs AB). Changes: type annotations; a mode instead of the case functions; a range put into the character map in one loop; the bit maps computed with shifts; dis() as a class.
- snakehead/stdlib/re/_engine.py: Modules/_sre/sre_lib.h (at, charset, count, match, search; Copyright (c) 1997-2001 by Secret Labs AB). Changes: written in Python in the Snakehead subset; the code linked into nodes, literals in a row as one, sets as tables; contexts as a chain of objects; places as byte offsets of UTF-8; the first bytes of a match found for more patterns.
- snakehead/stdlib/re/_casefix.py: Lib/re/_casefix.py. Changes: a type annotation.
- snakehead/runtime/src/math.cpp: Modules/mathmodule.c (vector_norm with DoubleLength, dl_mul and dl_fast_sum; math_nextafter_impl's steps; math_ulp; m_tgamma and m_lgamma with lanczos_sum and m_sinpi). Changes: C++ over a std::vector<double>; the steps a uint64_t already checked; gamma's and lgamma's special cases in modules.hpp; std::fma and std::nextafter.
- snakehead/runtime/include/snakehead/modules.hpp: Modules/mathmodule.c (math_1, is_error, loghelper's check of a float, m_tgamma's and m_lgamma's errors, math_fmod_impl, math_2 with m_remainder, math_pow_impl, math_fma_impl, math_ldexp_impl, math_frexp_impl, math_modf_impl) and Objects/longobject.c (PyLong_FromDouble's errors). Changes: C++ on doubles and 64-bit ints; an error a fault; frexp and modf as two functions each.
- snakehead/runtime/src/core_hash.cpp: Python/pyhash.c (_Py_HashDouble, siphash13), Python/bootstrap_hash.c (lcg_urandom). Changes: a float by its bits, without a loop; words read whole; the seed's bytes made a word at a time.
- snakehead/runtime/include/snakehead/core/hash.hpp: Python/pyhash.c, Objects/tupleobject.c (tuple_hash), Include/internal/pycore_tuple.h, Objects/setobject.c (frozenset_hash). Changes: functions of one element's hash; 64-bit constants only; live entries alone.
- snakehead/runtime/include/snakehead/listsort.hpp: Objects/listobject.c of CPython 3.14.0 (binarysort, count_run, gallop_left, gallop_right, merge_lo, merge_hi, merge_at, powerloop, found_new_run, merge_force_collapse, merge_compute_minrun, the run loop of list_sort_impl). Changes: C++ templates over the key type, an optional value type and a less-than callable; elements moved; the merge area a std::vector; no error paths; the emptied list, the keys and the reversals for reverse=True in list.hpp.
- snakehead/runtime/include/snakehead/int.hpp: Objects/floatobject.c (float_rem, _float_div_mod). Changes: two C++ functions; a zero divisor a fault.
- snakehead/runtime/include/snakehead/bigint.hpp: Objects/longobject.c (the digit of 30 bits and the limits its functions keep). Changes: C++ declarations over the tagged word.
- snakehead/runtime/include/snakehead/core/bigint.hpp: Objects/longobject.c (the digit of 30 bits and the limits its functions keep). Changes: declarations of plain functions over the tagged word.
- snakehead/runtime/src/core_bigint.cpp: Objects/longobject.c (x_add, x_sub, x_mul, k_mul, k_lopsided_mul, v_iadd, v_isub, v_lshift, v_rshift, inplace_divrem1, x_divrem, long_hash, long_true_divide, PyLong_FromDouble, long_to_decimal_string_internal, long_format_binary, long_from_binary_base, long_from_non_binary_base, long_invmod, long_pow, long_rshift1, long_bitwise, _PyLong_GCD); Lib/_pylong.py (_divmod_pos, _div2n1n, _div3n2n). Changes: free functions over spans of 30-bit digits, scratch digits on the stack or in one block, the result a tagged word or a cell of the collector's heap; the recursive division over whole digits, in place; errors returned as a status; no interrupt checks; the power by plain squaring; the decimal conversion always quadratic.
- snakehead/runtime/src/core.cpp: Objects/sliceobject.c (PySlice_Unpack, PySlice_AdjustIndices; written by Jim Hugunin and Chris Chase) and Python/bltinmodule.c (cs_to_double). Changes: C++ over 64-bit ints, one function for a slice's first position, step and count; the compensated sum as one loop.
- snakehead/runtime/src/core_number.cpp: Objects/unicodeobject.c (_PyUnicode_InsertThousandsGrouping), Python/pystrtod.c (the 'g' exponent rule); Copyright (c) Corporation for National Research Initiatives. Changes: one group size and separator; our own digits.
- snakehead/runtime/include/snakehead/core/text.hpp: Objects/unicodeobject.c (ADJUST_INDICES); Copyright (c) Corporation for National Research Initiatives. Changes: a function over 64-bit positions, each given or not.
- snakehead/runtime/src/core_text.cpp: Objects/unicodeobject.c (handle_capital_sigma, lower_ucs4), Objects/unicodectype.c (the extended case packing); Copyright (c) Corporation for National Research Initiatives. Changes: over UTF-8 with our own tables.
- snakehead/runtime/include/snakehead/array.hpp: Modules/arraymodule.c (the typecodes' widths and the messages). Changes: C++ over a byte vector; no 'u' and 'w'.
- snakehead/runtime/src/array.cpp: Modules/arraymodule.c (the typecodes' ranges and the messages). Changes: the checks as one function.
- snakehead/runtime/src/modules.cpp: Modules/_randommodule.c (random_seed). Changes: seed() of a 64-bit int only.
- snakehead/runtime/native/bz2.cpp: Modules/_bz2module.c (the loops over BZ2_bzCompress() and BZ2_bzDecompress(), the messages). Changes: C++; an error is a reply that the Python module raises.
- snakehead/runtime/native/lzma.cpp: Modules/_lzmamodule.c (the loops over lzma_code(), which function makes each stream, the messages). Changes: C++; an error is a reply that the Python module raises; filters come as numbers.
)notice",
R"notice(- snakehead/runtime/native/zstd.cpp: Modules/_zstd (the loops over ZSTD_compressStream2() and ZSTD_decompressStream(), how a dictionary is given to a stream, the messages). Changes: C++; an error is a reply that the Python module raises.
- snakehead/runtime/native/output.hpp: Include/internal/pycore_blocks_output_buffer.h (the blocks' sizes). Changes: C++; one block of C's heap that grows.
- snakehead/runtime/native/sqlite3.cpp: Modules/_sqlite (which SQLite call each step makes, the test for a second statement, the types a parameter may have, the messages). Changes: C++; one SQLite call a function, with errors as replies that the Python module raises.
- snakehead/runtime/native/socket.cpp: Modules/socketmodule.c (which system call each step makes, how a timeout is kept, the forms of an address). Changes: C++; one function for each operation, an error its number, which the Python module raises.
- snakehead/runtime/native/ssl.cpp: Modules/_ssl.c (how each error is named, which calls are asked again, what of a certificate is shown). Changes: C++; one function for each operation, its errors numbers and texts, which the Python module raises.
- snakehead/runtime/native/zlib.cpp: Modules/zlibmodule.c (the loops over deflate() and inflate(), the errors and their messages). Changes: C++; an error is a reply that the Python module raises.
- snakehead/stdlib/_dyn_xml.py: Lib/xml/etree/ElementTree.py (iterparse() and the queue of XMLPullParser; Copyright (c) 1999-2008 by Fredrik Lundh). Changes: a class with __next__ in place of a generator.
- snakehead/stdlib/xml/etree/ElementTree.py: Lib/xml/etree/ElementTree.py and Modules/_elementtree.c (the messages; Copyright (c) 1999-2008 by Fredrik Lundh). Changes: a scanner of XML of its own in place of Expat; the iterators keep a stack of their own; what is written is encoded at once; no warnings.
- snakehead/stdlib/xml/etree/ElementPath.py: Lib/xml/etree/ElementPath.py (Copyright (c) 2003-2009 by Fredrik Lundh). Changes: the closures of a path are functions of their own; a path's tokens are a list.
- snakehead/runtime/src/re.cpp: Modules/_sre/sre.c (sre_category; Copyright (c) 1997-2001 by Secret Labs AB). Changes: C++ over the runtime's own Unicode tables; one switch for a category and its negation.
- snakehead/runtime/include/snakehead/re.hpp: Modules/_sre/sre.c (unicode_iscased; Copyright (c) 1997-2001 by Secret Labs AB). Changes: C++ over the runtime's own Unicode tables.
- snakehead/tests/re/ (patterns.jsonl, texts.jsonl, calls.jsonl; test data, in no program): Lib/test/test_re.py and Lib/test/re_tests.py (the patterns, texts and calls they use). Changes: recorded as JSON lines.
  Of ElementTree (stdlib/xml/etree, stdlib/_dyn_xml.py) CPython says:
  The ElementTree toolkit is

  Copyright (c) 1999-2008 by Fredrik Lundh

  By obtaining, using, and/or copying this software and/or its
  associated documentation, you agree that you have read, understood,
  and will comply with the following terms and conditions:

  Permission to use, copy, modify, and distribute this software and
  its associated documentation for any purpose and without fee is
  hereby granted, provided that the above copyright notice appears in
  all copies, and that both that copyright notice and this permission
  notice appear in supporting documentation, and that the name of
  Secret Labs AB or the author not be used in advertising or publicity
  pertaining to distribution of the software without specific, written
  prior permission.

  SECRET LABS AB AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD
  TO THIS SOFTWARE, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANT-
  ABILITY AND FITNESS.  IN NO EVENT SHALL SECRET LABS AB OR THE AUTHOR
  BE LIABLE FOR ANY SPECIAL, INDIRECT OR CONSEQUENTIAL DAMAGES OR ANY
  DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
  WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS
  ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE
  OF THIS SOFTWARE.
  Of the SRE library (stdlib/re, re.hpp, re.cpp) CPython says: This version of the SRE library can be redistributed under CNRI's Python 1.6 license. For any other use, please contact Secret Labs AB (info@pythonware.com). Portions of this engine have been developed in cooperation with CNRI. Hewlett-Packard provided funding for 1.6 integration and other work.

A. HISTORY OF THE SOFTWARE
==========================

Python was created in the early 1990s by Guido van Rossum at Stichting
Mathematisch Centrum (CWI, see https://www.cwi.nl) in the Netherlands
as a successor of a language called ABC.  Guido remains Python's
principal author, although it includes many contributions from others.

In 1995, Guido continued his work on Python at the Corporation for
National Research Initiatives (CNRI, see https://www.cnri.reston.va.us)
in Reston, Virginia where he released several versions of the
software.

In May 2000, Guido and the Python core development team moved to
BeOpen.com to form the BeOpen PythonLabs team.  In October of the same
year, the PythonLabs team moved to Digital Creations, which became
Zope Corporation.  In 2001, the Python Software Foundation (PSF, see
https://www.python.org/psf/) was formed, a non-profit organization
created specifically to own Python-related Intellectual Property.
Zope Corporation was a sponsoring member of the PSF.

All Python releases are Open Source (see https://opensource.org for
the Open Source Definition).  Historically, most, but not all, Python
releases have also been GPL-compatible; the table below summarizes
the various releases.

    Release         Derived     Year        Owner       GPL-
                    from                                compatible? (1)

    0.9.0 thru 1.2              1991-1995   CWI         yes
    1.3 thru 1.5.2  1.2         1995-1999   CNRI        yes
    1.6             1.5.2       2000        CNRI        no
    2.0             1.6         2000        BeOpen.com  no
    1.6.1           1.6         2001        CNRI        yes (2)
    2.1             2.0+1.6.1   2001        PSF         no
    2.0.1           2.0+1.6.1   2001        PSF         yes
    2.1.1           2.1+2.0.1   2001        PSF         yes
    2.1.2           2.1.1       2002        PSF         yes
    2.1.3           2.1.2       2002        PSF         yes
    2.2 and above   2.1.1       2001-now    PSF         yes

Footnotes:

(1) GPL-compatible doesn't mean that we're distributing Python under
    the GPL.  All Python licenses, unlike the GPL, let you distribute
    a modified version without making your changes open source.  The
    GPL-compatible licenses make it possible to combine Python with
    other software that is released under the GPL; the others don't.

(2) According to Richard Stallman, 1.6.1 is not GPL-compatible,
    because its license has a choice of law clause.  According to
    CNRI, however, Stallman's lawyer has told CNRI's lawyer that 1.6.1
    is "not incompatible" with the GPL.

Thanks to the many outside volunteers who have worked under Guido's
direction to make these releases possible.


B. TERMS AND CONDITIONS FOR ACCESSING OR OTHERWISE USING PYTHON
===============================================================

Python software and documentation are licensed under the
Python Software Foundation License Version 2.

Starting with Python 3.8.6, examples, recipes, and other code in
the documentation are dual licensed under the PSF License Version 2
and the Zero-Clause BSD license.

Some software incorporated into Python is under different licenses.
The licenses are listed with code falling under that license.


PYTHON SOFTWARE FOUNDATION LICENSE VERSION 2
--------------------------------------------

1. This LICENSE AGREEMENT is between the Python Software Foundation
("PSF"), and the Individual or Organization ("Licensee") accessing and
otherwise using this software ("Python") in source or binary form and
its associated documentation.

2. Subject to the terms and conditions of this License Agreement, PSF hereby
grants Licensee a nonexclusive, royalty-free, world-wide license to reproduce,
analyze, test, perform and/or display publicly, prepare derivative works,
distribute, and otherwise use Python alone or in any derivative version,
provided, however, that PSF's License Agreement and PSF's notice of copyright,
i.e., "Copyright (c) 2001 Python Software Foundation; All Rights Reserved"
are retained in Python alone or in any derivative version prepared by Licensee.

3. In the event Licensee prepares a derivative work that is based on
or incorporates Python or any part thereof, and wants to make
the derivative work available to others as provided herein, then
Licensee hereby agrees to include in any such work a brief summary of
the changes made to Python.

4. PSF is making Python available to Licensee on an "AS IS"
basis.  PSF MAKES NO REPRESENTATIONS OR WARRANTIES, EXPRESS OR
IMPLIED.  BY WAY OF EXAMPLE, BUT NOT LIMITATION, PSF MAKES NO AND
DISCLAIMS ANY REPRESENTATION OR WARRANTY OF MERCHANTABILITY OR FITNESS
FOR ANY PARTICULAR PURPOSE OR THAT THE USE OF PYTHON WILL NOT
INFRINGE ANY THIRD PARTY RIGHTS.

5. PSF SHALL NOT BE LIABLE TO LICENSEE OR ANY OTHER USERS OF PYTHON
FOR ANY INCIDENTAL, SPECIAL, OR CONSEQUENTIAL DAMAGES OR LOSS AS
A RESULT OF MODIFYING, DISTRIBUTING, OR OTHERWISE USING PYTHON,
OR ANY DERIVATIVE THEREOF, EVEN IF ADVISED OF THE POSSIBILITY THEREOF.

6. This License Agreement will automatically terminate upon a material
breach of its terms and conditions.

7. Nothing in this License Agreement shall be deemed to create any
relationship of agency, partnership, or joint venture between PSF and
Licensee.  This License Agreement does not grant permission to use PSF
trademarks or trade name in a trademark sense to endorse or promote
products or services of Licensee, or any third party.

8. By copying, installing or otherwise using Python, Licensee
agrees to be bound by the terms and conditions of this License
Agreement.


BEOPEN.COM LICENSE AGREEMENT FOR PYTHON 2.0
-------------------------------------------

BEOPEN PYTHON OPEN SOURCE LICENSE AGREEMENT VERSION 1

1. This LICENSE AGREEMENT is between BeOpen.com ("BeOpen"), having an
office at 160 Saratoga Avenue, Santa Clara, CA 95051, and the
Individual or Organization ("Licensee") accessing and otherwise using
this software in source or binary form and its associated
documentation ("the Software").

2. Subject to the terms and conditions of this BeOpen Python License
Agreement, BeOpen hereby grants Licensee a non-exclusive,
royalty-free, world-wide license to reproduce, analyze, test, perform
and/or display publicly, prepare derivative works, distribute, and
otherwise use the Software alone or in any derivative version,
provided, however, that the BeOpen Python License is retained in the
Software, alone or in any derivative version prepared by Licensee.

3. BeOpen is making the Software available to Licensee on an "AS IS"
basis.  BEOPEN MAKES NO REPRESENTATIONS OR WARRANTIES, EXPRESS OR
IMPLIED.  BY WAY OF EXAMPLE, BUT NOT LIMITATION, BEOPEN MAKES NO AND
DISCLAIMS ANY REPRESENTATION OR WARRANTY OF MERCHANTABILITY OR FITNESS
FOR ANY PARTICULAR PURPOSE OR THAT THE USE OF THE SOFTWARE WILL NOT
INFRINGE ANY THIRD PARTY RIGHTS.

4. BEOPEN SHALL NOT BE LIABLE TO LICENSEE OR ANY OTHER USERS OF THE
SOFTWARE FOR ANY INCIDENTAL, SPECIAL, OR CONSEQUENTIAL DAMAGES OR LOSS
AS A RESULT OF USING, MODIFYING OR DISTRIBUTING THE SOFTWARE, OR ANY
DERIVATIVE THEREOF, EVEN IF ADVISED OF THE POSSIBILITY THEREOF.

5. This License Agreement will automatically terminate upon a material
breach of its terms and conditions.

6. This License Agreement shall be governed by and interpreted in all
respects by the law of the State of California, excluding conflict of
law provisions.  Nothing in this License Agreement shall be deemed to
create any relationship of agency, partnership, or joint venture
)notice",
R"notice(between BeOpen and Licensee.  This License Agreement does not grant
permission to use BeOpen trademarks or trade names in a trademark
sense to endorse or promote products or services of Licensee, or any
third party.  As an exception, the "BeOpen Python" logos available at
http://www.pythonlabs.com/logos.html may be used according to the
permissions granted on that web page.

7. By copying, installing or otherwise using the software, Licensee
agrees to be bound by the terms and conditions of this License
Agreement.


CNRI LICENSE AGREEMENT FOR PYTHON 1.6.1
---------------------------------------

1. This LICENSE AGREEMENT is between the Corporation for National
Research Initiatives, having an office at 1895 Preston White Drive,
Reston, VA 20191 ("CNRI"), and the Individual or Organization
("Licensee") accessing and otherwise using Python 1.6.1 software in
source or binary form and its associated documentation.

2. Subject to the terms and conditions of this License Agreement, CNRI
hereby grants Licensee a nonexclusive, royalty-free, world-wide
license to reproduce, analyze, test, perform and/or display publicly,
prepare derivative works, distribute, and otherwise use Python 1.6.1
alone or in any derivative version, provided, however, that CNRI's
License Agreement and CNRI's notice of copyright, i.e., "Copyright (c)
1995-2001 Corporation for National Research Initiatives; All Rights
Reserved" are retained in Python 1.6.1 alone or in any derivative
version prepared by Licensee.  Alternately, in lieu of CNRI's License
Agreement, Licensee may substitute the following text (omitting the
quotes): "Python 1.6.1 is made available subject to the terms and
conditions in CNRI's License Agreement.  This Agreement together with
Python 1.6.1 may be located on the internet using the following
unique, persistent identifier (known as a handle): 1895.22/1013.  This
Agreement may also be obtained from a proxy server on the internet
using the following URL: http://hdl.handle.net/1895.22/1013".

3. In the event Licensee prepares a derivative work that is based on
or incorporates Python 1.6.1 or any part thereof, and wants to make
the derivative work available to others as provided herein, then
Licensee hereby agrees to include in any such work a brief summary of
the changes made to Python 1.6.1.

4. CNRI is making Python 1.6.1 available to Licensee on an "AS IS"
basis.  CNRI MAKES NO REPRESENTATIONS OR WARRANTIES, EXPRESS OR
IMPLIED.  BY WAY OF EXAMPLE, BUT NOT LIMITATION, CNRI MAKES NO AND
DISCLAIMS ANY REPRESENTATION OR WARRANTY OF MERCHANTABILITY OR FITNESS
FOR ANY PARTICULAR PURPOSE OR THAT THE USE OF PYTHON 1.6.1 WILL NOT
INFRINGE ANY THIRD PARTY RIGHTS.

5. CNRI SHALL NOT BE LIABLE TO LICENSEE OR ANY OTHER USERS OF PYTHON
1.6.1 FOR ANY INCIDENTAL, SPECIAL, OR CONSEQUENTIAL DAMAGES OR LOSS AS
A RESULT OF MODIFYING, DISTRIBUTING, OR OTHERWISE USING PYTHON 1.6.1,
OR ANY DERIVATIVE THEREOF, EVEN IF ADVISED OF THE POSSIBILITY THEREOF.

6. This License Agreement will automatically terminate upon a material
breach of its terms and conditions.

7. This License Agreement shall be governed by the federal
intellectual property law of the United States, including without
limitation the federal copyright law, and, to the extent such
U.S. federal law does not apply, by the law of the Commonwealth of
Virginia, excluding Virginia's conflict of law provisions.
Notwithstanding the foregoing, with regard to derivative works based
on Python 1.6.1 that incorporate non-separable material that was
previously distributed under the GNU General Public License (GPL), the
law of the Commonwealth of Virginia shall govern this License
Agreement only as to issues arising under or with respect to
Paragraphs 4, 5, and 7 of this License Agreement.  Nothing in this
License Agreement shall be deemed to create any relationship of
agency, partnership, or joint venture between CNRI and Licensee.  This
License Agreement does not grant permission to use CNRI trademarks or
trade name in a trademark sense to endorse or promote products or
services of Licensee, or any third party.

8. By clicking on the "ACCEPT" button where indicated, or by copying,
installing or otherwise using Python 1.6.1, Licensee agrees to be
bound by the terms and conditions of this License Agreement.

        ACCEPT


CWI LICENSE AGREEMENT FOR PYTHON 0.9.0 THROUGH 1.2
--------------------------------------------------

Copyright (c) 1991 - 1995, Stichting Mathematisch Centrum Amsterdam,
The Netherlands.  All rights reserved.

Permission to use, copy, modify, and distribute this software and its
documentation for any purpose and without fee is hereby granted,
provided that the above copyright notice appear in all copies and that
both that copyright notice and this permission notice appear in
supporting documentation, and that the name of Stichting Mathematisch
Centrum or CWI not be used in advertising or publicity pertaining to
distribution of the software without specific, written prior
permission.

STICHTING MATHEMATISCH CENTRUM DISCLAIMS ALL WARRANTIES WITH REGARD TO
THIS SOFTWARE, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND
FITNESS, IN NO EVENT SHALL STICHTING MATHEMATISCH CENTRUM BE LIABLE
FOR ANY SPECIAL, INDIRECT OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT
OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

ZERO-CLAUSE BSD LICENSE FOR CODE IN THE PYTHON DOCUMENTATION
----------------------------------------------------------------------

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH
REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY
AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT,
INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR
OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
PERFORMANCE OF THIS SOFTWARE.

==============================================================================
MT19937 (Makoto Matsumoto and Takuji Nishimura)
http://www.math.sci.hiroshima-u.ac.jp/~m-mat/MT/emt.html
==============================================================================

random's generator, as CPython's Modules/_randommodule.c carries it. The original notice:

What is used, from where, and what was changed:
- snakehead/runtime/src/modules.cpp: init_genrand, init_by_array, genrand_uint32 and genrand_res53, as CPython carries them. Changes: the state and functions as a C++ struct.

A C-program for MT19937, with initialization improved 2002/1/26.
Coded by Takuji Nishimura and Makoto Matsumoto.

Before using, initialize the state by using init_genrand(seed)
or init_by_array(init_key, key_length).

Copyright (C) 1997 - 2002, Makoto Matsumoto and Takuji Nishimura,
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

  1. Redistributions of source code must retain the above copyright
 notice, this list of conditions and the following disclaimer.

  2. Redistributions in binary form must reproduce the above copyright
 notice, this list of conditions and the following disclaimer in the
 documentation and/or other materials provided with the distribution.

  3. The names of its contributors may not be used to endorse or promote
 products derived from this software without specific prior written
 permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE COPYRIGHT OWNER OR
CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.


Any feedback is very welcome.
http://www.math.sci.hiroshima-u.ac.jp/~m-mat/MT/emt.html
email: m-mat @ math.sci.hiroshima-u.ac.jp (remove space)

==============================================================================
csiphash (Marek Majkowski)
https://github.com/majek/csiphash/
==============================================================================

hash() of a str uses SipHash-1-3 as CPython's Python/pyhash.c has it, which is based on
csiphash. Its notice, as CPython keeps it:

What is used, from where, and what was changed:
- snakehead/runtime/src/core_hash.cpp: siphash13, through CPython's pyhash.c. Changes: a function for a round; words read whole.

<MIT License>
Copyright (c) 2013  Marek Majkowski <marek@popcount.org>

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
</MIT License>

Original location:
   https://github.com/majek/csiphash/

Solution inspired by code from:
   Samuel Neves (supercop/crypto_auth/siphash24/little)
   djb (supercop/crypto_auth/siphash24/little2)
   Jean-Philippe Aumasson (https://131002.net/siphash/siphash24.c)

==============================================================================
http.cookies (Timothy O'Malley)
https://github.com/python/cpython/blob/v3.14.0/Lib/http/cookies.py
==============================================================================

snakehead/stdlib/http/cookies.py is adapted from CPython's Lib/http/cookies.py, which carries this notice:

Copyright 2000 by Timothy O'Malley <timo@alum.mit.edu>

               All Rights Reserved

Permission to use, copy, modify, and distribute this software
and its documentation for any purpose and without fee is hereby
granted, provided that the above copyright notice appear in all
copies and that both that copyright notice and this permission
notice appear in supporting documentation, and that the name of
Timothy O'Malley  not be used in advertising or publicity
pertaining to distribution of the software without specific, written
prior permission.

Timothy O'Malley DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS
SOFTWARE, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY
AND FITNESS, IN NO EVENT SHALL Timothy O'Malley BE LIABLE FOR
ANY SPECIAL, INDIRECT OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS
ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
PERFORMANCE OF THIS SOFTWARE.

)notice",
R"notice(==============================================================================
tomli (Taneli Hukkinen), as CPython carries it in Lib/tomllib
https://github.com/hukkin/tomli
==============================================================================

What is used, from where, and what was changed:
- snakehead/stdlib/tomllib (__init__.py, _parser.py, _re.py): CPython 3.14's Lib/tomllib. Changes: compiled as dynamic code; the private functions without annotations; a plain dict for MappingProxyType; no lru_cache; TOMLDecodeError takes msg, doc and pos only.

<MIT License>
Copyright (c) 2021 Taneli Hukkinen

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
</MIT License>

==============================================================================
Drachennest (Alexander Bolz)
https://github.com/abolz/Drachennest
==============================================================================

repr() of a float finds the shortest digits as Drachennest's src/schubfach_64.cc does, after
Raffaello Giulietti's "The Schubfach way to render doubles":

What is used, from where, and what was changed:
- snakehead/runtime/src/core_number.cpp: ToDecimal64 and RoundToOdd (shortest, round_to_odd). Changes: written anew in mini-C++; the power of ten rebuilt from a smaller table.

Copyright 2020 Alexander Bolz

Boost Software License - Version 1.0 - August 17th, 2003

Permission is hereby granted, free of charge, to any person or organization
obtaining a copy of the software and accompanying documentation covered by
this license (the "Software") to use, reproduce, display, distribute,
execute, and transmit the Software, and to prepare derivative works of the
Software, and to permit third-parties to whom the Software is furnished to
do so, all subject to the following:

The copyright notices in the Software and this entire statement, including
the above license grant, this restriction and the following disclaimer,
must be included in all copies of the Software, in whole or in part, and
all derivative works of the Software, unless such copies or derivative
works are solely in the form of machine-executable object code generated by
a source language processor.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE, TITLE AND NON-INFRINGEMENT. IN NO EVENT
SHALL THE COPYRIGHT HOLDERS OR ANYONE DISTRIBUTING THE SOFTWARE BE LIABLE
FOR ANY DAMAGES OR OTHER LIABILITY, WHETHER IN CONTRACT, TORT OR OTHERWISE,
ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.

==============================================================================
fast_float (the fast_float authors)
https://github.com/fastfloat/fast_float
==============================================================================

float() of a text rounds as fast_float's compute_float does, after Daniel Lemire's "Number parsing at
a gigabyte per second". fast_float is used under its MIT License:

What is used, from where, and what was changed:
- snakehead/runtime/src/core_number.cpp: compute_float (nearest_bits). Changes: written anew in mini-C++ for double alone; the power of ten rebuilt from a smaller table.

Copyright (c) 2021 The fast_float authors

Permission is hereby granted, free of charge, to any
person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the
Software without restriction, including without
limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software
is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice
shall be included in all copies or substantial portions
of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF
ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED
TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT
SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR
IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.

==============================================================================
The original string type (Secret Labs AB, Fredrik Lundh)
https://github.com/python/cpython/blob/v3.14.0/Objects/unicodeobject.c
==============================================================================

CPython's Objects/unicodeobject.c carries this notice for the original string type; the str
helpers adapted from that file keep it:

What is used, from where, and what was changed:
- snakehead/runtime/src/core_number.cpp: Objects/unicodeobject.c (see CPython above). Changes: see CPython above.
- snakehead/runtime/src/core_text.cpp: Objects/unicodeobject.c (see CPython above). Changes: see CPython above.

--------------------------------------------------------------------
The original string type implementation is:

  Copyright (c) 1999 by Secret Labs AB
  Copyright (c) 1999 by Fredrik Lundh

By obtaining, using, and/or copying this software and/or its
associated documentation, you agree that you have read, understood,
and will comply with the following terms and conditions:

Permission to use, copy, modify, and distribute this software and its
associated documentation for any purpose and without fee is hereby
granted, provided that the above copyright notice appears in all
copies, and that both that copyright notice and this permission notice
appear in supporting documentation, and that the name of Secret Labs
AB or the author not be used in advertising or publicity pertaining to
distribution of the software without specific, written prior
permission.

SECRET LABS AB AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO
THIS SOFTWARE, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND
FITNESS.  IN NO EVENT SHALL SECRET LABS AB OR THE AUTHOR BE LIABLE FOR
ANY SPECIAL, INDIRECT OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT
OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
--------------------------------------------------------------------

==============================================================================
Unicode Character Database
https://www.unicode.org/license.txt
==============================================================================

The str methods' tables (case mappings and character properties, Unicode 16.0.0) are derived
from the Unicode Character Database, through CPython's str methods.

What is used, from where, and what was changed:
- snakehead/runtime/src/core_unicode.cpp: the Unicode Character Database 16.0.0, as CPython 3.14's str methods give it. Changes: tables generated by snakehead/tools/unicode_tables.py.
- snakehead/stdlib/snakehead_unicode_data.py and snakehead/stdlib/snakehead_unicode_names.py: the Unicode Character Database 16.0.0, as CPython 3.14's unicodedata gives it. Changes: tables generated by snakehead/tools/unicodedata_tables.py.

UNICODE LICENSE V3

COPYRIGHT AND PERMISSION NOTICE

Copyright © 1991-2026 Unicode, Inc.

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS.

IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.
)notice",
};

std::string& notices_text()
{
    static std::string text = [] {
        std::string t;
        for (const char* p : notice_parts)
            t += p;
        return t;
    }();
    return text;
}

}  // namespace

void add_third_party_notices(const char* text)
{
    std::string& t = notices_text();
    t += '\n';
    t += text;
    if (!t.empty() && t.back() != '\n')
        t += '\n';
}

str third_party_notices() { return str(notices_text()); }

}  // namespace snakehead

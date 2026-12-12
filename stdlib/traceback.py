# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""traceback (E3, SPEC.md 4.2): the supported part of CPython's traceback module.

format_exception, format_exc, print_exception, print_exc, format_tb, extract_tb,
format_exception_only, format_list, print_tb and print_list, with FrameSummary (its filename,
lineno, name and line). The text is CPython 3.14's, less what SPEC.md
8.1 item 4 allows: no caret lines, the file named as tracebacks name it, and one source line for
a statement over several. A frame is one of user code (4.8): the standard modules' and the
runtime's are not shown. The entries come from the exception's __traceback__ (tb_next and
tb_lineno); each entry's function name, file and source line are the runtime's (@cpp below), as
a script cannot read tb_frame. str(e) is the class's own __str__ where it has one, and
"<exception str() failed>" when that raises, as CPython's _safe_string.

Narrower than typeshed: the forms taking the exception alone (format_exception(exc, /, *, limit,
chain), not (type, value, tb)); no `file` argument (print_exc, print_exception, print_tb and
print_list write to sys.stderr; `chain` is keyword-only, so that a positional `file` is not
taken for it); format_exception_only takes an exception, not its class; format_list and
print_list take the list extract_tb gives; extract_tb gives a list[FrameSummary]
(StackSummary, a list subclass, is not supported yet); sys.tracebacklimit is not read; a
FrameSummary made by a script without a line has "" (no linecache), and is not unpacked or
indexed as a tuple (it compares equal to one, as CPython's). Not yet (SPEC.md 4.2: rejected
until asked for): print_last (it reads sys.last_exc), the stack functions (extract_stack,
format_stack, print_stack, walk_stack, walk_tb), clear_frames, TracebackException and
StackSummary.

The formatting follows CPython 3.14's Lib/traceback.py (StackSummary.format,
TracebackException's chain and format_exception_only). Copyright (c) 2001 Python Software
Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's
LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; the
frames read from the traceback's entries through the runtime instead of from frame objects; the
chain walked directly (compact=True's single line of causes and contexts) instead of through
TracebackException objects; no colours, exception groups or SyntaxError details.
"""

import sys
from types import TracebackType

from snakehead import cpp

__all__ = ["FrameSummary", "extract_tb", "format_exc", "format_exception", "format_exception_only",
           "format_list", "format_tb", "print_exc", "print_exception", "print_list", "print_tb"]

# CPython's _RECURSIVE_CUTOFF: a frame repeated more often in a row is counted instead
_RECURSIVE_CUTOFF = 3


@cpp("snakehead::traceback_name", raises=False)
def _tb_name(tb: TracebackType, /) -> str:
    """The name of the entry's function ("<module>" for a module's top)."""
    ...


@cpp("snakehead::traceback_filename", raises=False)
def _tb_filename(tb: TracebackType, /) -> str:
    """The entry's file, as tracebacks name it."""
    ...


@cpp("snakehead::traceback_source", raises=False)
def _tb_source(tb: TracebackType, /) -> str:
    """The entry's source line, stripped; "" where the build has no source for it."""
    ...


@cpp("snakehead::exception_type_name", raises=False)
def _type_name(exc: BaseException, /) -> str:
    """type(exc)'s name as the report writes it (its module before it outside __main__)."""
    ...


@cpp("snakehead::exception_report_str", raises=False)
def _safe_str(exc: BaseException, /) -> str:
    """str(exc), or "<exception str() failed>" when its __str__ raises."""
    ...


class FrameSummary:
    """One frame of a traceback: its file, line number, function name and source line."""

    def __init__(self, filename: str, lineno: int | None, name: str, *, line: str | None = None) -> None:
        self.filename = filename
        self.lineno = lineno
        self.name = name
        # CPython's line property: the first line of the text given, stripped; with none, the
        # source line linecache finds ("" here, where there is no linecache), None without a lineno
        text: str | None = None
        if line is not None:
            text = line.split("\n", 1)[0].strip()
        elif lineno is not None:
            text = ""
        self.line = text

    def __eq__(self, other: object) -> bool:
        """CPython's: another FrameSummary by filename, lineno, name (and locals, always None
        here); a tuple as (filename, lineno, name, line). Unhashable, as CPython's."""
        if not isinstance(other, FrameSummary):
            return NotImplemented
        return self.filename == other.filename and self.lineno == other.lineno and self.name == other.name

    def __repr__(self) -> str:
        return f"<FrameSummary file {self.filename}, line {self.lineno} in {self.name}>"


def extract_tb(tb: TracebackType | None, limit: int | None = None) -> list[FrameSummary]:
    """The frames of the traceback tb, outermost first: the first limit of them (a negative
    limit: the last -limit)."""
    frames: list[FrameSummary] = []
    while tb is not None:
        frames.append(FrameSummary(_tb_filename(tb), tb.tb_lineno, _tb_name(tb), line=_tb_source(tb)))
        tb = tb.tb_next
    if limit is not None:
        frames = frames[:limit] if limit >= 0 else frames[limit:]
    return frames


def _format_frame(frame: FrameSummary) -> str:
    """StackSummary.format_frame_summary, without colours or carets."""
    row = f'  File "{frame.filename}", line {frame.lineno}, in {frame.name}\n'
    line = frame.line
    if line is not None and line.strip() != "":
        row += f"    {line.strip()}\n"
    return row


def _repeated(count: int) -> str:
    count -= _RECURSIVE_CUTOFF
    return f"  [Previous line repeated {count} more time{'s' if count > 1 else ''}]\n"


def _format_frames(frames: list[FrameSummary]) -> list[str]:
    """StackSummary.format: a string per frame; a frame repeated more than three times in a row
    is shown three times, then counted."""
    result: list[str] = []
    last: FrameSummary | None = None
    count = 0
    for frame in frames:
        if last is None or last.filename != frame.filename or last.lineno != frame.lineno or last.name != frame.name:
            if count > _RECURSIVE_CUTOFF:
                result.append(_repeated(count))
            last = frame
            count = 0
        count += 1
        if count > _RECURSIVE_CUTOFF:
            continue
        result.append(_format_frame(frame))
    if count > _RECURSIVE_CUTOFF:
        result.append(_repeated(count))
    return result


def format_tb(tb: TracebackType | None, limit: int | None = None) -> list[str]:
    """The frames of the traceback tb, a string each, as the report shows them."""
    return _format_frames(extract_tb(tb, limit))


def format_list(extracted_list: list[FrameSummary], /) -> list[str]:
    """The frames of an already extracted list, a string each, as the report shows them."""
    return _format_frames(extracted_list)


def format_exception_only(exc: BaseException | None, /) -> list[str]:
    """The last line of exc as the report writes it, then its notes, a line each ("NoneType:
    None\\n" for None). Narrower than CPython's: an exception, not its class."""
    return _exception_only(exc)


def _exception_only(exc: BaseException | None) -> list[str]:
    """TracebackException.format_exception_only: the last line, then the notes, a line each."""
    if exc is None:
        return ["NoneType: None\n"]
    text = _safe_str(exc)
    lines = [f"{_type_name(exc)}: {text}\n" if text != "" else f"{_type_name(exc)}\n"]
    try:
        notes = exc.__notes__
    except AttributeError:
        notes = []
    for note in notes:
        for part in note.split("\n"):
            lines.append(part + "\n")
    return lines


_CAUSE = "\nThe above exception was the direct cause of the following exception:\n\n"
_CONTEXT = "\nDuring handling of the above exception, another exception occurred:\n\n"


def _seen_in(exc: BaseException, seen: list[BaseException]) -> bool:
    for s in seen:
        if s is exc:
            return True
    return False


def format_exception(exc: BaseException | None, /, *, limit: int | None = None, chain: bool = True) -> list[str]:
    """The report CPython writes for exc uncaught, as a list of strings (each ending in a newline;
    a frame's with its source line): the chain from the first cause or context, each exception
    with its traceback, its last line and its notes."""
    if exc is None:
        return ["NoneType: None\n"]
    # (the message before each exception, the exception), innermost first; an exception met
    # again ends the chain (TracebackException's _seen)
    seen: list[BaseException] = [exc]
    links: list[tuple[str, BaseException]] = [("", exc)]
    e = exc
    while chain:
        cause = e.__cause__
        context = e.__context__
        if cause is not None and not _seen_in(cause, seen):
            links.append((_CAUSE, cause))
            e = cause
        elif cause is None and context is not None and not e.__suppress_context__ and not _seen_in(context, seen):
            links.append((_CONTEXT, context))
            e = context
        else:
            break
        seen.append(e)
    out: list[str] = []
    for k in range(len(links) - 1, -1, -1):
        exc_k = links[k][1]
        frames = _format_frames(extract_tb(exc_k.__traceback__, limit))
        if frames:
            out.append("Traceback (most recent call last):\n")
            out.extend(frames)
        out.extend(_exception_only(exc_k))
        if k > 0:
            out.append(links[k][0])   # the sentence between it and the exception it led to
    return out


def format_exc(limit: int | None = None, chain: bool = True) -> str:
    """format_exception of the exception being handled, joined ("NoneType: None\\n" for none)."""
    return "".join(format_exception(sys.exception(), limit=limit, chain=chain))


def print_exception(exc: BaseException | None, /, *, limit: int | None = None, chain: bool = True) -> None:
    """format_exception's text, written to sys.stderr."""
    for part in format_exception(exc, limit=limit, chain=chain):
        print(part, end="", file=sys.stderr)


def print_exc(limit: int | None = None, *, chain: bool = True) -> None:
    """print_exception of the exception being handled."""
    print_exception(sys.exception(), limit=limit, chain=chain)


def print_tb(tb: TracebackType | None, limit: int | None = None) -> None:
    """format_tb's text, written to sys.stderr."""
    for part in format_tb(tb, limit):
        print(part, end="", file=sys.stderr)


def print_list(extracted_list: list[FrameSummary], /) -> None:
    """format_list's text, written to sys.stderr."""
    for part in format_list(extracted_list):
        print(part, end="", file=sys.stderr)

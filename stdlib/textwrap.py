# SPDX-License-Identifier: MIT AND PSF-2.0
"""textwrap: wrap, fill, shorten, TextWrapper, dedent and indent, adapted from CPython 3.14's.

Snakehead: the words are split by hand, as CPython's regular expressions split them;
wrap(), fill() and shorten() take TextWrapper's settings by name (no **kwargs), and a
TextWrapper's patterns (wordsep_re and the others) are not there to be replaced.

Adapted from CPython 3.14's Lib/textwrap.py, which says:
Copyright (C) 1999-2001 Gregory P. Ward.
Copyright (C) 2002 Python Software Foundation.
Written by Greg Ward <gward@python.net>
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: type annotations; the splitting written out for CPython's regular
expressions; min()/max() without default=, and dedent's margin
loop as a while loop; indent's two loops as one; no TypeError for a value other than a str (the
checker refuses one).
"""

from collections.abc import Callable
from typing import Final

__all__ = ["TextWrapper", "dedent", "fill", "indent", "shorten", "wrap"]

# Hardcode the recognized whitespace characters to the US-ASCII whitespace characters: splitting
# on unicode whitespace would break at a no-break space, which is never intended.
_whitespace: Final = "\t\n\x0b\x0c\r "


def _is_word(c: str) -> bool:
    """[\\w]"""
    return c.isalnum() or c == "_"


def _is_letter(c: str) -> bool:
    """[^\\d\\W]"""
    return _is_word(c) and not c.isdecimal()


def _is_word_punct(c: str) -> bool:
    return _is_word(c) or c in "!\"'&.,?"


def _dashes_then_word(text: str, i: int) -> int:
    """where the two or more hyphens at i end, if a word character follows them; else 0"""
    j = i
    n = len(text)
    while j < n and text[j] == "-":
        j += 1
    return j if j - i >= 2 and j < n and _is_word(text[j]) else 0


def _hyphen_break(text: str, j: int) -> bool:
    """whether a word may be broken after the hyphen at j: two letters before it (or letter,
    hyphen, letter), and two after it (or letter, hyphen, letter)"""
    before = (j >= 2 and _is_letter(text[j - 2]) and _is_letter(text[j - 1])) or (
        j >= 3 and _is_letter(text[j - 3]) and text[j - 2] == "-" and _is_letter(text[j - 1]))
    if not before:
        return False
    k = j + 1
    n = len(text)
    if k >= n or not _is_letter(text[k]):
        return False
    k += 1
    if k < n and text[k] == "-":
        k += 1
    return k < n and _is_letter(text[k])


def _chunk_end(text: str, i: int, hyphens: bool) -> int:
    """where the chunk that begins at i ends"""
    n = len(text)
    j = i + 1
    if text[i] in _whitespace:
        while j < n and text[j] in _whitespace:
            j += 1
        return j
    if hyphens:
        # an em-dash between words
        if i and text[i] == "-" and _is_word_punct(text[i - 1]):
            end = _dashes_then_word(text, i)
            if end:
                return end
    # a word, possibly hyphenated: the shortest that may end
    while j < n and text[j] not in _whitespace:
        if hyphens:
            if text[j] == "-" and _hyphen_break(text, j):
                return j + 1
            if _is_word_punct(text[j - 1]) and _dashes_then_word(text, j):
                return j
        j += 1
    return j


class TextWrapper:
    """
    Object for wrapping/filling text.  The public interface consists of
    the wrap() and fill() methods; the other methods are just there for
    subclasses to override in order to tweak the default behaviour.
    If you want to completely replace the main wrapping algorithm,
    you'll probably have to override _wrap_chunks().

    Several instance attributes control various aspects of wrapping:
      width (default: 70)
        the maximum width of wrapped lines (unless break_long_words
        is false)
      initial_indent (default: "")
        string that will be prepended to the first line of wrapped
        output.  Counts towards the line's width.
      subsequent_indent (default: "")
        string that will be prepended to all lines save the first
        of wrapped output; also counts towards each line's width.
      expand_tabs (default: true)
        Expand tabs in input text to spaces before further processing.
        Each tab will become 0 .. 'tabsize' spaces, depending on its position
        in its line.  If false, each tab is treated as a single character.
      tabsize (default: 8)
        Expand tabs in input text to 0 .. 'tabsize' spaces, unless
        'expand_tabs' is false.
      replace_whitespace (default: true)
        Replace all whitespace characters in the input text by spaces
        after tab expansion.  Note that if expand_tabs is false and
        replace_whitespace is true, every tab will be converted to a
        single space!
      fix_sentence_endings (default: false)
        Ensure that sentence-ending punctuation is always followed
        by two spaces.  Off by default because the algorithm is
        (unavoidably) imperfect.
      break_long_words (default: true)
        Break words longer than 'width'.  If false, those words will not
        be broken, and some lines might be longer than 'width'.
      break_on_hyphens (default: true)
        Allow breaking hyphenated words. If true, wrapping will occur
        preferably on whitespaces and right after hyphens part of
        compound words.
      drop_whitespace (default: true)
        Drop leading and trailing whitespace from lines.
      max_lines (default: None)
        Truncate wrapped lines.
      placeholder (default: ' [...]')
        Append to the last line of truncated text.
    """

    def __init__(self, width: int = 70, initial_indent: str = "", subsequent_indent: str = "",
                 expand_tabs: bool = True, replace_whitespace: bool = True, fix_sentence_endings: bool = False,
                 break_long_words: bool = True, drop_whitespace: bool = True, break_on_hyphens: bool = True,
                 tabsize: int = 8, *, max_lines: int | None = None, placeholder: str = " [...]") -> None:
        self.width = width
        self.initial_indent = initial_indent
        self.subsequent_indent = subsequent_indent
        self.expand_tabs = expand_tabs
        self.replace_whitespace = replace_whitespace
        self.fix_sentence_endings = fix_sentence_endings
        self.break_long_words = break_long_words
        self.drop_whitespace = drop_whitespace
        self.break_on_hyphens = break_on_hyphens
        self.tabsize = tabsize
        self.max_lines = max_lines
        self.placeholder = placeholder

    def _split(self, text: str) -> list[str]:
        """The text's chunks: words (broken after the hyphens of compound words if
        break_on_hyphens is true), em-dashes and runs of whitespace."""
        if self.expand_tabs:
            text = text.expandtabs(self.tabsize)
        if self.replace_whitespace:
            for c in _whitespace[:-1]:
                text = text.replace(c, " ")
        chunks: list[str] = []
        i = 0
        n = len(text)
        hyphens = self.break_on_hyphens
        while i < n:
            j = _chunk_end(text, i, hyphens)
            chunks.append(text[i:j])
            i = j
        return chunks

    def _fix_sentence_endings(self, chunks: list[str]) -> None:
        """Two spaces after a chunk that ends a sentence (a lowercase letter, then one of
        . ! ?, then perhaps a quote)."""
        i = 0
        while i < len(chunks) - 1:
            word = chunks[i]
            if word.endswith("\"") or word.endswith("'"):
                word = word[:-1]
            if chunks[i + 1] == " " and len(word) >= 2 and word[-1] in ".!?" and "a" <= word[-2] <= "z":
                chunks[i + 1] = "  "
                i += 2
            else:
                i += 1

    def _handle_long_word(self, reversed_chunks: list[str], cur_line: list[str], cur_len: int, width: int) -> None:
        """Handle a chunk of text (most likely a word, not whitespace) that
        is too long to fit in any line.
        """
        # Figure out when indent is larger than the specified width, and make
        # sure at least one character is stripped off on every pass
        space_left = 1 if width < 1 else width - cur_len
        # If we're allowed to break long words, then do so: put as much
        # of the next chunk onto the current line as will fit.
        if self.break_long_words and space_left > 0:
            end = space_left
            chunk = reversed_chunks[-1]
            if self.break_on_hyphens and len(chunk) > space_left:
                # break after last hyphen, but only if there are non-hyphens before it
                hyphen = chunk.rfind("-", 0, space_left)
                if hyphen > 0 and any([c != "-" for c in chunk[:hyphen]]):
                    end = hyphen + 1
            cur_line.append(chunk[:end])
            reversed_chunks[-1] = chunk[end:]
        # Otherwise, we have to preserve the long word intact.
        elif not cur_line:
            cur_line.append(reversed_chunks.pop())

    def _wrap_chunks(self, chunks: list[str]) -> list[str]:
        """Wrap a sequence of text chunks into lines of length self.width or less."""
        lines: list[str] = []
        if self.width <= 0:
            raise ValueError(f"invalid width {self.width!r} (must be > 0)")
        max_lines = self.max_lines
        if max_lines is not None:
            indent = self.subsequent_indent if max_lines > 1 else self.initial_indent
            if len(indent) + len(self.placeholder.lstrip()) > self.width:
                raise ValueError("placeholder too large for max width")
        # Arrange in reverse order so items can be efficiently popped
        chunks.reverse()
        while chunks:
            cur_line: list[str] = []
            cur_len = 0
            indent = self.subsequent_indent if lines else self.initial_indent
            width = self.width - len(indent)
            # First chunk on line is whitespace -- drop it, unless this
            # is the very beginning of the text.
            if self.drop_whitespace and chunks[-1].strip() == "" and lines:
                chunks.pop()
            while chunks:
                size = len(chunks[-1])
                if cur_len + size <= width:
                    cur_line.append(chunks.pop())
                    cur_len += size
                else:
                    break
            # The current line is full, and the next chunk is too big to fit on any line.
            if chunks and len(chunks[-1]) > width:
                self._handle_long_word(chunks, cur_line, cur_len, width)
                cur_len = sum([len(c) for c in cur_line])
            # If the last chunk on this line is all whitespace, drop it.
            if self.drop_whitespace and cur_line and cur_line[-1].strip() == "":
                cur_len -= len(cur_line[-1])
                cur_line.pop()
            if cur_line:
                if (max_lines is None or len(lines) + 1 < max_lines
                        or (not chunks or self.drop_whitespace and len(chunks) == 1 and not chunks[0].strip())
                        and cur_len <= width):
                    lines.append(indent + "".join(cur_line))
                else:
                    while cur_line:
                        if cur_line[-1].strip() and cur_len + len(self.placeholder) <= width:
                            cur_line.append(self.placeholder)
                            lines.append(indent + "".join(cur_line))
                            return lines
                        cur_len -= len(cur_line[-1])
                        cur_line.pop()
                    if lines:
                        prev_line = lines[-1].rstrip()
                        if len(prev_line) + len(self.placeholder) <= self.width:
                            lines[-1] = prev_line + self.placeholder
                            return lines
                    lines.append(indent + self.placeholder.lstrip())
                    return lines
        return lines

    def wrap(self, text: str) -> list[str]:
        """Reformat the single paragraph in 'text' so it fits in lines of
        no more than 'self.width' columns, and return a list of wrapped
        lines.
        """
        chunks = self._split(text)
        if self.fix_sentence_endings:
            self._fix_sentence_endings(chunks)
        return self._wrap_chunks(chunks)

    def fill(self, text: str) -> str:
        """Reformat the single paragraph in 'text' to fit in lines of no
        more than 'self.width' columns, and return a new string containing
        the entire wrapped paragraph.
        """
        return "\n".join(self.wrap(text))


def wrap(text: str, width: int = 70, *, initial_indent: str = "", subsequent_indent: str = "",
         expand_tabs: bool = True, replace_whitespace: bool = True, fix_sentence_endings: bool = False,
         break_long_words: bool = True, drop_whitespace: bool = True, break_on_hyphens: bool = True,
         tabsize: int = 8, max_lines: int | None = None, placeholder: str = " [...]") -> list[str]:
    """Wrap a single paragraph of text, returning a list of wrapped lines."""
    w = TextWrapper(width, initial_indent, subsequent_indent, expand_tabs, replace_whitespace, fix_sentence_endings,
                    break_long_words, drop_whitespace, break_on_hyphens, tabsize, max_lines=max_lines,
                    placeholder=placeholder)
    return w.wrap(text)


def fill(text: str, width: int = 70, *, initial_indent: str = "", subsequent_indent: str = "",
         expand_tabs: bool = True, replace_whitespace: bool = True, fix_sentence_endings: bool = False,
         break_long_words: bool = True, drop_whitespace: bool = True, break_on_hyphens: bool = True,
         tabsize: int = 8, max_lines: int | None = None, placeholder: str = " [...]") -> str:
    """Fill a single paragraph of text, returning a new string."""
    w = TextWrapper(width, initial_indent, subsequent_indent, expand_tabs, replace_whitespace, fix_sentence_endings,
                    break_long_words, drop_whitespace, break_on_hyphens, tabsize, max_lines=max_lines,
                    placeholder=placeholder)
    return w.fill(text)


def shorten(text: str, width: int, *, initial_indent: str = "", subsequent_indent: str = "",
            expand_tabs: bool = True, replace_whitespace: bool = True, fix_sentence_endings: bool = False,
            break_long_words: bool = True, drop_whitespace: bool = True, break_on_hyphens: bool = True,
            tabsize: int = 8, placeholder: str = " [...]") -> str:
    """Collapse and truncate the given text to fit in the given width.

    The text first has its whitespace collapsed.  If it then fits in
    the *width*, it is returned as is.  Otherwise, as many words
    as possible are joined and then the placeholder is appended::

        >>> textwrap.shorten("Hello  world!", width=12)
        'Hello world!'
        >>> textwrap.shorten("Hello  world!", width=11)
        'Hello [...]'
    """
    w = TextWrapper(width, initial_indent, subsequent_indent, expand_tabs, replace_whitespace, fix_sentence_endings,
                    break_long_words, drop_whitespace, break_on_hyphens, tabsize, max_lines=1,
                    placeholder=placeholder)
    return w.fill(" ".join(text.strip().split()))


def dedent(text: str) -> str:
    """Remove any common leading whitespace from every line in `text`.

    This can be used to make triple-quoted strings line up with the left
    edge of the display, while still presenting them in the source code
    in indented form.

    Note that tabs and spaces are both treated as whitespace, but they
    are not equal: the lines "  hello" and "\\thello" are
    considered to have no common leading whitespace.

    Entirely blank lines are normalized to a newline character.
    """
    # text without the whitespace every line begins with (tabs and spaces are not equal);
    # lines of whitespace alone become empty.
    lines = text.split("\n")
    # the length of the common leading whitespace: CPython's os.path.commonprefix() of the
    # smallest and the largest line that is not blank
    non_blank_lines = [ln for ln in lines if ln and not ln.isspace()]
    l1 = min(non_blank_lines) if non_blank_lines else ""
    l2 = max(non_blank_lines) if non_blank_lines else ""
    margin = 0
    # CPython: for margin, c in enumerate(l1): if c != l2[margin] or c not in " \t": break
    # (l1 holds a character other than a space or a tab, so the loop always breaks)
    while margin < len(l1) and l1[margin] == l2[margin] and l1[margin] in " \t":
        margin += 1
    return "\n".join([ln[margin:] if not ln.isspace() else "" for ln in lines])


def indent(text: str, prefix: str, predicate: Callable[[str], bool] | None = None) -> str:
    """Adds 'prefix' to the beginning of selected lines in 'text'.

    If 'predicate' is provided, 'prefix' will only be added to the lines
    where 'predicate(line)' is True. If 'predicate' is not provided,
    it will default to adding 'prefix' to all non-empty lines that do not
    consist solely of whitespace characters.
    """
    # prefix added to the lines of text for which predicate is true (by default, the lines
    # that are not whitespace alone).
    prefixed_lines: list[str] = []
    for line in text.splitlines(True):
        if (not line.isspace()) if predicate is None else predicate(line):
            prefixed_lines.append(prefix)
        prefixed_lines.append(line)
    return "".join(prefixed_lines)

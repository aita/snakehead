# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""A lexical analyzer class for simple shell-like syntaxes.

Snakehead: a shlex reads a str or an object with read(n), readline() and close(); there is no
standard input to read by default, and sourcehook() opens no file (override it).

Adapted from CPython 3.14's Lib/shlex.py.
Module and documentation by Eric S. Raymond, 21 Dec 1998
Input stacking and error message cleanup added by ESR, March 2000
push_source() and pop_source() made explicit by ESR, January 2001.
Posix compliance, split(), string arguments, and
iterator interface by Gustavo Niemeyer, April 2003.
changes to tokenize more like Posix shells by Vinay Sajip, July 2016.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: dynamic code with typeshed's types on the public signatures; lists
instead of deques, a class of its own instead of StringIO; split() of a str alone, its posix form
in one loop.
"""

from collections.abc import Iterator
from typing import Any

__all__ = ["shlex", "split", "quote", "join"]


class _Text:
    """The part of io.StringIO that shlex reads"""

    def __init__(self, text):
        self.text = text
        self.pos = 0

    def read(self, size):
        chars = self.text[self.pos:self.pos + size]
        self.pos += len(chars)
        return chars

    def readline(self):
        end = self.text.find("\n", self.pos)
        end = len(self.text) if end < 0 else end + 1
        line = self.text[self.pos:end]
        self.pos = end
        return line

    def close(self):
        pass


class _NoInput:
    "What a shlex given nothing to read has in place of CPython's sys.stdin"

    def read(self, size):
        raise ValueError("a shlex needs a stream or a str to read: there is no standard input")

    def readline(self):
        self.read(1)

    def close(self):
        pass


class shlex:
    "A lexical analyzer class for simple shell-like syntaxes."

    def __init__(self, instream: Any = None, infile: Any = None, posix: bool = False,
                 punctuation_chars: Any = False) -> None:
        if isinstance(instream, str):
            instream = _Text(instream)
        if instream is None:
            instream = _NoInput()
        self.instream = instream
        self.infile = infile
        self.posix = posix
        if posix:
            self.eof = None
        else:
            self.eof = ''
        self.commenters: str = '#'
        self.wordchars: str = ('abcdfeghijklmnopqrstuvwxyz'
                          'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_')
        if self.posix:
            self.wordchars += ('ßàáâãäåæçèéêëìíîïðñòóôõöøùúûüýþÿ'
                               'ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÐÑÒÓÔÕÖØÙÚÛÜÝÞ')
        self.whitespace: str = ' \t\r\n'
        self.whitespace_split: bool = False
        self.quotes: str = '\'"'
        self.escape: str = '\\'
        self.escapedquotes: str = '"'
        self.state = ' '
        self.pushback = []
        self.lineno: int = 1
        self.debug: int = 0
        self.token = ''
        self.filestack = []
        self.source = None
        if not punctuation_chars:
            punctuation_chars = ''
        elif punctuation_chars is True:
            punctuation_chars = '();<>|&'
        self._punctuation_chars = punctuation_chars
        if punctuation_chars:
            # _pushback_chars is a push back queue used by lookahead logic
            self._pushback_chars = []
            # these chars added because allowed in file names, args, wildcards
            self.wordchars += '~-./*?='
            #remove any punctuation chars from wordchars
            t = self.wordchars.maketrans(dict.fromkeys(punctuation_chars))
            self.wordchars = self.wordchars.translate(t)

    @property
    def punctuation_chars(self):
        return self._punctuation_chars

    def push_token(self, tok: str) -> None:
        "Push a token onto the stack popped by the get_token method"
        if self.debug >= 1:
            print("shlex: pushing token " + repr(tok))
        self.pushback.insert(0, tok)

    def push_source(self, newstream: Any, newfile: str | None = None) -> None:
        "Push an input source onto the lexer's input source stack."
        if isinstance(newstream, str):
            newstream = _Text(newstream)
        self.filestack.insert(0, (self.infile, self.instream, self.lineno))
        self.infile = newfile
        self.instream = newstream
        self.lineno = 1
        if self.debug:
            if newfile is not None:
                print('shlex: pushing to file %s' % (self.infile,))
            else:
                print('shlex: pushing to stream %s' % (self.instream,))

    def pop_source(self) -> None:
        "Pop the input source stack."
        self.instream.close()
        (self.infile, self.instream, self.lineno) = self.filestack.pop(0)
        if self.debug:
            print('shlex: popping to %s, line %d' \
                  % (self.instream, self.lineno))
        self.state = ' '

    def get_token(self) -> str | None:
        "Get a token from the input stream (or from stack if it's nonempty)"
        if self.pushback:
            tok = self.pushback.pop(0)
            if self.debug >= 1:
                print("shlex: popping token " + repr(tok))
            return tok
        # No pushback.  Get a token.
        raw = self.read_token()
        # Handle inclusions
        if self.source is not None:
            while raw == self.source:
                spec = self.sourcehook(self.read_token())
                if spec:
                    (newfile, newstream) = spec
                    self.push_source(newstream, newfile)
                raw = self.get_token()
        # Maybe we got EOF instead?
        while raw == self.eof:
            if not self.filestack:
                return self.eof
            else:
                self.pop_source()
                raw = self.get_token()
        # Neither inclusion nor EOF
        if self.debug >= 1:
            if raw != self.eof:
                print("shlex: token=" + repr(raw))
            else:
                print("shlex: token=EOF")
        return raw

    def read_token(self) -> str | None:
        quoted = False
        escapedstate = ' '
        while True:
            if self.punctuation_chars and self._pushback_chars:
                nextchar = self._pushback_chars.pop()
            else:
                nextchar = self.instream.read(1)
            if nextchar == '\n':
                self.lineno += 1
            if self.debug >= 3:
                print("shlex: in state %r I see character: %r" % (self.state,
                                                                  nextchar))
            if self.state is None:
                self.token = ''        # past end of file
                break
            elif self.state == ' ':
                if not nextchar:
                    self.state = None  # end of file
                    break
                elif nextchar in self.whitespace:
                    if self.debug >= 2:
                        print("shlex: I see whitespace in whitespace state")
                    if self.token or (self.posix and quoted):
                        break   # emit current token
                    else:
                        continue
                elif nextchar in self.commenters:
                    self.instream.readline()
                    self.lineno += 1
                elif self.posix and nextchar in self.escape:
                    escapedstate = 'a'
                    self.state = nextchar
                elif nextchar in self.wordchars:
                    self.token = nextchar
                    self.state = 'a'
                elif nextchar in self.punctuation_chars:
                    self.token = nextchar
                    self.state = 'c'
                elif nextchar in self.quotes:
                    if not self.posix:
                        self.token = nextchar
                    self.state = nextchar
                elif self.whitespace_split:
                    self.token = nextchar
                    self.state = 'a'
                else:
                    self.token = nextchar
                    if self.token or (self.posix and quoted):
                        break   # emit current token
                    else:
                        continue
            elif self.state in self.quotes:
                quoted = True
                if not nextchar:      # end of file
                    if self.debug >= 2:
                        print("shlex: I see EOF in quotes state")
                    # XXX what error should be raised here?
                    raise ValueError("No closing quotation")
                if nextchar == self.state:
                    if not self.posix:
                        self.token += nextchar
                        self.state = ' '
                        break
                    else:
                        self.state = 'a'
                elif (self.posix and nextchar in self.escape and self.state
                      in self.escapedquotes):
                    escapedstate = self.state
                    self.state = nextchar
                else:
                    self.token += nextchar
            elif self.state in self.escape:
                if not nextchar:      # end of file
                    if self.debug >= 2:
                        print("shlex: I see EOF in escape state")
                    # XXX what error should be raised here?
                    raise ValueError("No escaped character")
                # In posix shells, only the quote itself or the escape
                # character may be escaped within quotes.
                if (escapedstate in self.quotes and
                        nextchar != self.state and nextchar != escapedstate):
                    self.token += self.state
                self.token += nextchar
                self.state = escapedstate
            elif self.state in ('a', 'c'):
                if not nextchar:
                    self.state = None   # end of file
                    break
                elif nextchar in self.whitespace:
                    if self.debug >= 2:
                        print("shlex: I see whitespace in word state")
                    self.state = ' '
                    if self.token or (self.posix and quoted):
                        break   # emit current token
                    else:
                        continue
                elif nextchar in self.commenters:
                    self.instream.readline()
                    self.lineno += 1
                    if self.posix:
                        self.state = ' '
                        if self.token or (self.posix and quoted):
                            break   # emit current token
                        else:
                            continue
                elif self.state == 'c':
                    if nextchar in self.punctuation_chars:
                        self.token += nextchar
                    else:
                        if nextchar not in self.whitespace:
                            self._pushback_chars.append(nextchar)
                        self.state = ' '
                        break
                elif self.posix and nextchar in self.quotes:
                    self.state = nextchar
                elif self.posix and nextchar in self.escape:
                    escapedstate = 'a'
                    self.state = nextchar
                elif (nextchar in self.wordchars or nextchar in self.quotes
                      or (self.whitespace_split and
                          nextchar not in self.punctuation_chars)):
                    self.token += nextchar
                else:
                    if self.punctuation_chars:
                        self._pushback_chars.append(nextchar)
                    else:
                        self.pushback.insert(0, nextchar)
                    if self.debug >= 2:
                        print("shlex: I see punctuation in word state")
                    self.state = ' '
                    if self.token or (self.posix and quoted):
                        break   # emit current token
                    else:
                        continue
        result = self.token
        self.token = ''
        if self.posix and not quoted and result == '':
            result = None
        if self.debug > 1:
            if result:
                print("shlex: raw token=" + repr(result))
            else:
                print("shlex: raw token=EOF")
        return result

    def sourcehook(self, newfile: Any) -> Any:
        "Hook called on a filename to be sourced."
        raise NotImplementedError("shlex.sourcehook() opens no file here: override it to return (name, stream)")

    def error_leader(self, infile: str | None = None, lineno: int | None = None) -> str:
        "Emit a C-compiler-like, Emacs-friendly error-message leader."
        if infile is None:
            infile = self.infile
        if lineno is None:
            lineno = self.lineno
        return "\"%s\", line %d: " % (infile, lineno)

    def __iter__(self):
        return self

    def __next__(self) -> str:
        token = self.get_token()
        if token == self.eof:
            raise StopIteration
        return token


def _posix_words(s: str, comments: bool) -> list[str]:
    """What a posix shlex of s that splits at whitespace alone gives: read_token()'s states, a run of plain
    characters at a time."""
    words: list[str] = []
    n: int = len(s)
    i: int = 0
    word: str = ""
    inside: bool = False   # a word was begun, an empty quoted one too
    while i < n:
        c: str = s[i]
        i += 1
        if c == " " or c == "\n" or c == "\t" or c == "\r":
            if inside:
                words.append(word)
                word = ""
                inside = False
        elif c == "'":
            end: int = s.find("'", i)
            if end < 0:
                raise ValueError("No closing quotation")
            word += s[i:end]
            inside = True
            i = end + 1
        elif c == '"':
            inside = True
            start: int = i
            while True:
                if i >= n:
                    raise ValueError("No closing quotation")
                c = s[i]
                if c == '"':
                    word += s[start:i]
                    i += 1
                    break
                if c == "\\":
                    if i + 1 >= n:
                        raise ValueError("No escaped character")
                    d: str = s[i + 1]
                    word += s[start:i] if d == '"' or d == "\\" else s[start : i + 1]
                    start = i + 1
                    i += 1
                i += 1
        elif c == "\\":
            if i >= n:
                raise ValueError("No escaped character")
            word += s[i]
            inside = True
            i += 1
        elif comments and c == "#":
            line: int = s.find("\n", i)
            i = n if line < 0 else line + 1
            if inside:
                words.append(word)
                word = ""
                inside = False
        else:
            start = i - 1
            while i < n and not (s[i] in " \t\r\n'\"\\" or comments and s[i] == "#"):
                i += 1
            word += s[start:i]
            inside = True
    if inside:
        words.append(word)
    return words


def split(s: str, comments: bool = False, posix: bool = True) -> list[str]:
    """Split the string *s* using shell-like syntax."""
    if posix:
        return _posix_words(s, comments)
    lex = shlex(s, posix=posix)
    lex.whitespace_split = True
    if not comments:
        lex.commenters = ''
    return list(lex)


def join(split_command: Any) -> str:
    """Return a shell-escaped string from *split_command*."""
    return ' '.join(quote(arg) for arg in split_command)


def quote(s: str) -> str:
    """Return a shell-escaped version of the string *s*."""
    if not s:
        return "''"

    safe = True
    for c in s.encode("utf-8", "surrogatepass"):
        # letters, digits and %+,-./:=@_
        if not (97 <= c <= 122 or 65 <= c <= 90 or 43 <= c <= 58 or c == 95 or c == 61 or c == 64 or c == 37):
            safe = False
            break
    # No quoting is needed if `s` is an ASCII string consisting only of safe characters
    if safe:
        return s

    # use single quotes, and put single quotes into double quotes
    # the string $'b is then quoted as '$'"'"'b'
    return "'" + s.replace("'", "'\"'\"'") + "'"

# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""What xml.etree.ElementTree's iterparse() gives, and the events that a pull parser holds: classes of its own that a program
meets without a name for them in that module.

Adapted from CPython 3.14's Lib/xml/etree/ElementTree.py (whose own notice is in stdlib/xml/etree/ElementTree.py).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: a class with __next__ in place of a generator.
"""

__all__ = ["Events", "IterParseIterator"]


class Events:
    """The events that wait for read_events()"""
    def __init__(self):
        self.items = []
        self.at = 0

    def append(self, event):
        self.items.append(event)

    def more(self):
        return self.at < len(self.items)

    def popleft(self):
        event = self.items[self.at]
        self.at += 1
        if self.at == len(self.items):
            self.items.clear()
            self.at = 0
        return event

    def clear(self):
        self.items.clear()
        self.at = 0


class IterParseIterator:
    def __init__(self, source, pullparser, close_source):
        self.root = None
        self._snk_source = source
        self._snk_parser = pullparser
        self._snk_close_source = close_source
        self._snk_ended = False

    def __iter__(self):
        return self

    def __next__(self):
        queue = self._snk_parser._events_queue
        while not queue.more():
            if self._snk_ended:
                raise StopIteration
            try:
                # load event buffer
                data = self._snk_source.read(16 * 1024)
                if data:
                    self._snk_parser.feed(data)
                else:
                    self._snk_ended = True
                    self.root = self._snk_parser._close_and_return_root()
            except BaseException:
                self.close()
                raise
            if self._snk_ended:
                self._snk_done()
        event = queue.popleft()
        if isinstance(event, Exception):
            self.close()
            raise event
        return event

    def _snk_done(self):
        if self._snk_close_source:
            self._snk_source.close()

    def close(self):
        self._snk_done()
        self._snk_ended = True
        self._snk_parser._events_queue.clear()

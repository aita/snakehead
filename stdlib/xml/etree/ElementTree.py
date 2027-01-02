# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Lightweight XML support for Python.

 XML is an inherently hierarchical data format, and the most natural way to
 represent it is with a tree.  This module has two classes for this purpose:

    1. ElementTree represents the whole XML document as a tree and

    2. Element represents a single node in this tree.

 Interactions with the whole document (reading and writing to/from files) are
 usually done on the ElementTree level.  Interactions with a single XML
 element and its sub-elements are done on the Element level.

 Element is a flexible container object designed to store hierarchical data
 structures in memory. It can be described as a cross between a list and a
 dictionary.  Each Element has a number of properties associated with it:

    'tag' - a string containing the element's name.

    'attributes' - a Python dictionary storing the element's attributes.

    'text' - a string containing the element's text content.

    'tail' - an optional string containing text after the element's end tag.

    And a number of child elements stored in a Python sequence.

 To create an element instance, use the Element constructor,
 or the SubElement factory function.

 You can also use the ElementTree class to wrap an element structure
 and convert it to and from XML.


Snakehead: the scanner is stdlib/_snakehead_xml.py, and not Expat. Where the module's C code and its Python differ, it is as the C
code, which CPython runs.

Adapted from CPython 3.14's Lib/xml/etree/ElementTree.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: the scanner; the iterators keep a stack of their own; what is written is encoded at once; no
warnings.
"""

#---------------------------------------------------------------------
# Licensed to PSF under a Contributor Agreement.
# See https://www.python.org/psf/license for licensing details.
#
# ElementTree
# Copyright (c) 1999-2008 by Fredrik Lundh.  All rights reserved.
#
# fredrik@pythonware.com
# http://www.pythonware.com
# --------------------------------------------------------------------
# The ElementTree toolkit is
#
# Copyright (c) 1999-2008 by Fredrik Lundh
#
# By obtaining, using, and/or copying this software and/or its
# associated documentation, you agree that you have read, understood,
# and will comply with the following terms and conditions:
#
# Permission to use, copy, modify, and distribute this software and
# its associated documentation for any purpose and without fee is
# hereby granted, provided that the above copyright notice appears in
# all copies, and that both that copyright notice and this permission
# notice appear in supporting documentation, and that the name of
# Secret Labs AB or the author not be used in advertising or publicity
# pertaining to distribution of the software without specific, written
# prior permission.
#
# SECRET LABS AB AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD
# TO THIS SOFTWARE, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANT-
# ABILITY AND FITNESS.  IN NO EVENT SHALL SECRET LABS AB OR THE AUTHOR
# BE LIABLE FOR ANY SPECIAL, INDIRECT OR CONSEQUENTIAL DAMAGES OR ANY
# DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
# WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS
# ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE
# OF THIS SOFTWARE.
# --------------------------------------------------------------------

__all__ = [
    # public symbols
    "Comment",
    "dump",
    "Element", "ElementTree",
    "fromstring", "fromstringlist",
    "indent", "iselement", "iterparse",
    "parse", "ParseError",
    "PI", "ProcessingInstruction",
    "QName",
    "SubElement",
    "tostring", "tostringlist",
    "TreeBuilder",
    "VERSION",
    "XML", "XMLID",
    "XMLParser", "XMLPullParser",
    "register_namespace",
    "canonicalize", "C14NWriterTarget",
    ]

VERSION = "1.3.0"

import io
import re
import sys
from typing import Any

from _dyn_slice import slice
from _dyn_xml import Events, IterParseIterator
from _snakehead_xml import (COMMENT, DATA, END, END_NS, NEED_MORE, PI as PI_EVENT, SKIPPED, START, START_NS, UNDEFINED_ENTITY,
                            UNKNOWN_ENCODING, DOCTYPE, XMLError, XMLScanner, encoded)

from snakehead.pragma import cpp

from . import ElementPath


class ParseError(SyntaxError):
    """An error when parsing an XML document.

    In addition to its exception value, a ParseError contains
    two extra attributes:
        'code'     - the specific exception code
        'position' - the line and column of the error

    """
    pass

# --------------------------------------------------------------------


def iselement(element):
    """Return True if *element* appears to be an Element."""
    return hasattr(element, 'tag')


def _type_name(x):
    return type(x).__name__


def _is_tag(path):
    """Whether a path is the tag of a child, and nothing to compile"""
    if not isinstance(path, str):
        return True
    if path[:2] == "{}" or path[:3] == "{*}":
        return False
    outside = True
    for c in path:
        if c == "{":
            outside = False
        elif c == "}":
            outside = True
        elif outside and c in "/*[@.":
            return False
    return True


class Element:
    """An XML element.

    This class is the reference implementation of the Element interface.

    An element's length is its number of subelements.  That means if you
    want to check if an element is truly empty, you should check BOTH
    its length AND its text attribute.

    The element tag, attribute names, and attribute values can be either
    bytes or strings.

    *tag* is the element name.  *attrib* is an optional dictionary containing
    element attributes. *extra* are additional element attributes given as
    keyword arguments.

    Example form:
        <tag attrib>text<child/>...</tag>tail

    """

    def __init__(self, tag, attrib={}, **extra):
        if not isinstance(attrib, dict):
            raise TypeError("Element() argument 2 must be dict, not %s" % (
                _type_name(attrib),))
        self.tag = tag
        self._snk_attrib = {**attrib, **extra} if extra else {**attrib} if attrib else None   # (the dict once it is asked for)
        self.text = None
        self.tail = None
        self._snk_children: list[Any] | None = None   # (the list once there is a child)

    def _snk_list(self) -> list[Any]:
        "the children, in the element's own list"
        children: list[Any] | None = self._snk_children
        if children is None:
            made: list[Any] = []
            self._snk_children = made
            return made
        return children

    def _snk_count(self) -> int:
        children: list[Any] | None = self._snk_children
        return 0 if children is None else len(children)

    @property
    def attrib(self):
        """A dictionary containing the element's attributes"""
        if self._snk_attrib is None:
            self._snk_attrib = {}
        return self._snk_attrib

    @attrib.setter
    def attrib(self, value):
        if not isinstance(value, dict):
            raise TypeError("attrib must be dict, not %s" % _type_name(value))
        self._snk_attrib = value

    def __repr__(self):
        return "<Element %r at %#x>" % (self.tag, id(self))

    def makeelement(self, tag, attrib):
        """Create a new element with the same type.

        *tag* is a string containing the element name.
        *attrib* is a dictionary containing the element attributes.

        Do not call this method, use the SubElement factory function instead.

        """
        return Element(tag, attrib)

    def __copy__(self):
        elem = Element(self.tag)   # (with the same dict, as in C)
        elem._snk_attrib = self._snk_attrib
        elem.text = self.text
        elem.tail = self.tail
        elem.extend(self)
        return elem

    def __len__(self):
        return self._snk_count()

    def __getitem__(self, index):
        if not isinstance(index, slice) and not -self._snk_count() <= index < self._snk_count():
            raise IndexError("child index out of range")
        children: Any = self._snk_list()   # (an index of either kind)
        return children[index]

    def __setitem__(self, index, element):
        if isinstance(index, slice):
            element = list(element)
            for elt in element:
                if not isinstance(elt, Element):
                    raise TypeError("expected an Element, not \"%s\"" % _type_name(elt))
        elif not isinstance(element, Element):
            raise TypeError("expected an Element, not \"%s\"" % _type_name(element))
        if not isinstance(index, slice) and not -self._snk_count() <= index < self._snk_count():
            raise IndexError("child assignment index out of range")
        children: Any = self._snk_list()   # (an index of either kind)
        children[index] = element

    def __delitem__(self, index):
        if not isinstance(index, slice) and not -self._snk_count() <= index < self._snk_count():
            raise IndexError("child assignment index out of range")
        children: Any = self._snk_list()   # (an index of either kind)
        del children[index]

    def append(self, subelement):
        """Add *subelement* to the end of this element.

        The new element will appear in document order after the last existing
        subelement (or directly after the text, if it's the first subelement),
        but before the end tag for this element.

        """
        if not isinstance(subelement, Element):
            raise TypeError("append() argument 1 must be xml.etree.ElementTree.Element, not %s" % _type_name(subelement))
        self._snk_list().append(subelement)

    def extend(self, elements):
        """Append subelements from a sequence.

        *elements* is a sequence with zero or more elements.

        """
        for element in elements:
            if not isinstance(element, Element):
                raise TypeError("expected an Element, not \"%s\"" % _type_name(element))
            self._snk_list().append(element)

    def insert(self, index, subelement):
        """Insert *subelement* at position *index*."""
        if not isinstance(subelement, Element):
            raise TypeError("insert() argument 2 must be xml.etree.ElementTree.Element, not %s" % _type_name(subelement))
        self._snk_list().insert(index, subelement)

    def remove(self, subelement):
        """Remove matching subelement.

        Unlike the find methods, this method compares elements based on
        identity, NOT ON tag value or contents.  To remove subelements by
        other means, the easiest way is to use a list comprehension to
        select what elements to keep, and then use slice assignment to update
        the parent element.

        ValueError is raised if a matching element could not be found.

        """
        # assert iselement(element)
        try:
            self._snk_list().remove(subelement)
        except ValueError:
            # to align the error message with the C implementation
            raise ValueError("Element.remove(x): element not found") from None

    def find(self, path, namespaces=None):
        """Find first matching element by tag name or path.

        *path* is a string having either an element tag or an XPath,
        *namespaces* is an optional mapping from namespace prefix to full
        name.

        Return the first matching element, or None if no element was found.

        """
        if namespaces is None and _is_tag(path):
            children: list[Any] | None = self._snk_children
            if children is not None:
                for e in children:
                    if e.tag == path:
                        return e
            return None
        return ElementPath.find(self, path, namespaces)

    def findtext(self, path, default=None, namespaces=None):
        """Find text for first matching element by tag name or path.

        *path* is a string having either an element tag or an XPath,
        *default* is the value to return if the element was not found,
        *namespaces* is an optional mapping from namespace prefix to full
        name.

        Return text content of first matching element, or default value if
        none was found.  Note that if an element is found having no text
        content, the empty string is returned.

        """
        if namespaces is None and _is_tag(path):
            children: list[Any] | None = self._snk_children
            if children is not None:
                for e in children:
                    if e.tag == path:
                        return "" if e.text is None else e.text
            return default
        return ElementPath.findtext(self, path, default, namespaces)

    def findall(self, path, namespaces=None):
        """Find all matching subelements by tag name or path.

        *path* is a string having either an element tag or an XPath,
        *namespaces* is an optional mapping from namespace prefix to full
        name.

        Returns list containing all matching elements in document order.

        """
        if namespaces is None and _is_tag(path):
            children: list[Any] | None = self._snk_children
            return [] if children is None else [e for e in children if e.tag == path]
        return ElementPath.findall(self, path, namespaces)

    def iterfind(self, path, namespaces=None):
        """Find all matching subelements by tag name or path.

        *path* is a string having either an element tag or an XPath,
        *namespaces* is an optional mapping from namespace prefix to full
        name.

        Return an iterable yielding all matching elements in document order.

        """
        return ElementPath.iterfind(self, path, namespaces)

    def clear(self):
        """Reset element.

        This function removes all subelements, clears all attributes, and sets
        the text and tail attributes to None.

        """
        self._snk_attrib = None   # (a dict that it was given stays as it is)
        self._snk_children = None
        self.text = self.tail = None

    def get(self, key, default=None):
        """Get element attribute.

        Equivalent to attrib.get, but some implementations may handle this a
        bit more efficiently.  *key* is what attribute to look for, and
        *default* is what to return if the attribute was not found.

        Returns a string containing the attribute value, or the default if
        attribute was not found.

        """
        attrib = self._snk_attrib
        return default if attrib is None else attrib.get(key, default)

    def set(self, key, value):
        """Set element attribute.

        Equivalent to attrib[key] = value, but some implementations may handle
        this a bit more efficiently.  *key* is what attribute to set, and
        *value* is the attribute value to set it to.

        """
        self.attrib[key] = value

    def keys(self):
        """Get list of attribute names.

        Names are returned in an arbitrary order, just like an ordinary
        Python dict.  Equivalent to attrib.keys()

        """
        return self.attrib.keys()

    def items(self):
        """Get element attributes as a sequence.

        The attributes are returned in arbitrary order.  Equivalent to
        attrib.items().

        Return a list of (name, value) tuples.

        """
        return self.attrib.items()

    def iter(self, tag=None):
        """Create tree iterator.

        The iterator loops over the element and all subelements in document
        order, returning all elements with a matching tag.

        If the tree structure is modified during iteration, new or removed
        elements may or may not be included.  To get a stable set, use the
        list() function on the iterator, and loop over the resulting list.

        *tag* is what tags to look for (default is to return all elements)

        Return an iterator containing all the matching elements.

        """
        if tag == "*":
            tag = None
        if tag is None or self.tag == tag:
            yield self
        first: list[Any] | None = self._snk_children
        if first is None:
            return
        # (the children that are being gone through, and how far; those they are below)
        children: list[Any] = first
        i: int = 0
        lists: list[list[Any]] = []
        places: list[int] = []
        while True:
            if i >= len(children):
                if not lists:
                    return
                children = lists.pop()
                i = places.pop()
                continue
            e: Element = children[i]
            i += 1
            if tag is None or e.tag == tag:
                yield e
            below: list[Any] | None = e._snk_children
            if below is not None and len(below) > 0:
                lists.append(children)
                places.append(i)
                children = below
                i = 0

    def itertext(self):
        """Create text iterator.

        The iterator loops over the element and all subelements in document
        order, returning all inner text.

        """
        tag = self.tag
        if not isinstance(tag, str) and tag is not None:
            return
        t = self.text
        if t:
            yield t
        for e in self:
            yield from e.itertext()
            t = e.tail
            if t:
                yield t


def SubElement(parent, tag, attrib={}, **extra):
    """Subelement factory which creates an element instance, and appends it
    to an existing parent.

    The element tag, attribute names, and attribute values can be either
    bytes or Unicode strings.

    *parent* is the parent element, *tag* is the subelements name, *attrib* is
    an optional directory containing element attributes, *extra* are
    additional attributes given as keyword arguments.

    """
    if not isinstance(parent, Element):
        raise TypeError("SubElement() argument 1 must be xml.etree.ElementTree.Element, not %s" % _type_name(parent))
    if not isinstance(attrib, dict):
        raise TypeError("SubElement() argument 3 must be dict, not %s" % _type_name(attrib))
    element: Element = Element(tag)   # (not the parent's makeelement(), as in C)
    if extra:
        element._snk_attrib = {**attrib, **extra}
    elif attrib:
        element._snk_attrib = {**attrib}
    parent.append(element)
    return element


def Comment(text=None):
    """Comment element factory.

    This function creates a special element which the standard serializer
    serializes as an XML comment.

    *text* is a string containing the comment string.

    """
    element = Element(Comment)
    element.text = text
    return element


def ProcessingInstruction(target, text=None):
    """Processing Instruction element factory.

    This function creates a special element which the standard serializer
    serializes as an XML comment.

    *target* is a string containing the processing instruction, *text* is a
    string containing the processing instruction contents, if any.

    """
    element = Element(ProcessingInstruction)
    element.text = target
    if text:
        element.text = element.text + " " + text
    return element

PI = ProcessingInstruction


class QName:
    """Qualified name wrapper.

    This class can be used to wrap a QName attribute value in order to get
    proper namespace handing on output.

    *text_or_uri* is a string containing the QName value either in the form
    {uri}local, or if the tag argument is given, the URI part of a QName.

    *tag* is an optional argument which if given, will make the first
    argument (text_or_uri) be interpreted as a URI, and this argument (tag)
    be interpreted as a local name.

    """
    def __init__(self, text_or_uri, tag=None):
        if tag:
            text_or_uri = "{%s}%s" % (text_or_uri, tag)
        self.text = text_or_uri
    def __str__(self):
        return self.text
    def __repr__(self):
        return '<%s %r>' % (_type_name(self), self.text)
    def __hash__(self):
        return hash(self.text)
    def __le__(self, other):
        if isinstance(other, QName):
            return self.text <= other.text
        return self.text <= other
    def __lt__(self, other):
        if isinstance(other, QName):
            return self.text < other.text
        return self.text < other
    def __ge__(self, other):
        if isinstance(other, QName):
            return self.text >= other.text
        return self.text >= other
    def __gt__(self, other):
        if isinstance(other, QName):
            return self.text > other.text
        return self.text > other
    def __eq__(self, other):
        if isinstance(other, QName):
            return self.text == other.text
        return self.text == other

# --------------------------------------------------------------------


def _encoding_of(file):
    try:
        return file.encoding or "utf-8"
    except (AttributeError, io.UnsupportedOperation):   # (a StringIO's is None in CPython)
        return "utf-8"


class ElementTree:
    """An XML element hierarchy.

    This class also provides support for serialization to and from
    standard XML.

    *element* is an optional root element node,
    *file* is an optional file handle or file name of an XML file whose
    contents will be used to initialize the tree with.

    """
    def __init__(self, element=None, file=None):
        if element is not None and not iselement(element):
            raise TypeError('expected an Element, not %s' %
                            type(element).__name__)
        self._snk_root = element # first node
        if file:
            self.parse(file)

    def getroot(self):
        """Return root element of this tree."""
        return self._snk_root

    def _setroot(self, element):
        """Replace root element of this tree.

        This will discard the current contents of the tree and replace it
        with the given element.  Use with care!

        """
        if not iselement(element):
            raise TypeError('expected an Element, not %s'
                            % type(element).__name__)
        self._snk_root = element

    def parse(self, source, parser=None):
        """Load external XML document into element tree.

        *source* is a file name or file object, *parser* is an optional
        parser instance that defaults to XMLParser.

        ParseError is raised if the parser fails to parse the document.

        Returns the root element of the given source document.

        """
        close_source = False
        if not hasattr(source, "read"):
            source = open(source, "rb")
            close_source = True
        try:
            if parser is None:
                # If no parser was specified, create a default XMLParser
                parser = XMLParser()
            while data := source.read(65536):
                parser.feed(data)
            self._snk_root = parser.close()
            return self._snk_root
        finally:
            if close_source:
                source.close()

    def iter(self, tag=None):
        """Create and return tree iterator for the root element.

        The iterator loops over all elements in this tree, in document
        order.

        *tag* is a string with the tag name to iterate over
        (default is to return all elements).

        """
        # assert self._snk_root is not None
        return self._snk_root.iter(tag)

    def find(self, path, namespaces=None):
        """Find first matching element by tag name or path.

        Same as getroot().find(path), which is Element.find()

        *path* is a string having either an element tag or an XPath,
        *namespaces* is an optional mapping from namespace prefix to full
        name.

        Return the first matching element, or None if no element was found.

        """
        # assert self._snk_root is not None
        if path[:1] == "/":
            path = "." + path
        return self._snk_root.find(path, namespaces)

    def findtext(self, path, default=None, namespaces=None):
        """Find first matching element by tag name or path.

        Same as getroot().findtext(path),  which is Element.findtext()

        *path* is a string having either an element tag or an XPath,
        *namespaces* is an optional mapping from namespace prefix to full
        name.

        Return the first matching element, or None if no element was found.

        """
        # assert self._snk_root is not None
        if path[:1] == "/":
            path = "." + path
        return self._snk_root.findtext(path, default, namespaces)

    def findall(self, path, namespaces=None):
        """Find all matching subelements by tag name or path.

        Same as getroot().findall(path), which is Element.findall().

        *path* is a string having either an element tag or an XPath,
        *namespaces* is an optional mapping from namespace prefix to full
        name.

        Return list containing all matching elements in document order.

        """
        # assert self._snk_root is not None
        if path[:1] == "/":
            path = "." + path
        return self._snk_root.findall(path, namespaces)

    def iterfind(self, path, namespaces=None):
        """Find all matching subelements by tag name or path.

        Same as getroot().iterfind(path), which is element.iterfind()

        *path* is a string having either an element tag or an XPath,
        *namespaces* is an optional mapping from namespace prefix to full name.

        Return an iterable yielding all matching elements in document order.

        """
        # assert self._snk_root is not None
        if path[:1] == "/":
            path = "." + path
        return self._snk_root.iterfind(path, namespaces)

    def write(self, file_or_filename,
              encoding=None,
              xml_declaration=None,
              default_namespace=None,
              method=None, *,
              short_empty_elements=True):
        """Write element tree to a file as XML.

        Arguments:
          *file_or_filename* -- file name or a file object opened for
                                writing

          *encoding* -- the output encoding (default: US-ASCII)

          *xml_declaration* -- bool indicating if an XML declaration should
                               be added to the output. If None, an XML
                               declaration is added if encoding IS NOT
                               either of: US-ASCII, UTF-8, or Unicode

          *default_namespace* -- sets the default XML namespace (for
                                 "xmlns")

          *method* -- either "xml" (default), "html, "text", or "c14n"

          *short_empty_elements* -- controls the formatting of elements
                                    that contain no content.  If True
                                    (default) they are emitted as a single
                                    self-closed tag, otherwise they are
                                    emitted as a pair of start/end tags

        """
        if self._snk_root is None:
            raise TypeError('ElementTree not initialized')
        if not method:
            method = "xml"
        elif method not in _serialize:
            raise ValueError("unknown method %r" % method)
        if not encoding:
            if method == "c14n":
                encoding = "utf-8"
            else:
                encoding = "us-ascii"
        out = []
        write = out.append
        try:
            target = file_or_filename.write
        except AttributeError:
            target = None
        declared_encoding = encoding
        if encoding.lower() == "unicode":
            declared_encoding = "utf-8" if target is None else _encoding_of(file_or_filename)
        if method == "xml" and (xml_declaration or
                (xml_declaration is None and
                 encoding.lower() != "unicode" and
                 declared_encoding.lower() not in ("utf-8", "us-ascii"))):
            write("<?xml version='1.0' encoding='%s'?>\n" % (
                declared_encoding,))
        if method == "text":
            _serialize_text(write, self._snk_root)
        else:
            qnames, namespaces = _namespaces(self._snk_root, default_namespace)
            serialize = _serialize[method]
            if serialize is _serialize_xml:
                writer: _SnkWriter = _SnkWriter(qnames, short_empty_elements)
                writer.write(self._snk_root, namespaces)
                parts: list[str] = writer.out
                write("".join(parts))
            else:
                serialize(write, self._snk_root, qnames, namespaces,
                          short_empty_elements=short_empty_elements)
        text = out[0] if len(out) == 1 else "".join(out)
        if target is None:
            with open(file_or_filename, "wb") as file:
                file.write(encoded(text, str(declared_encoding)))
        elif encoding.lower() == "unicode":
            target(text)
        else:
            target(encoded(text, str(encoding)))

    def write_c14n(self, file):
        # lxml.etree compatibility.  use output method instead
        return self.write(file, method="c14n")

# --------------------------------------------------------------------
# serialization support

class _SnkNames:
    """The namespaces used in a tree."""

    def __init__(self, default_namespace: Any) -> None:
        self.default_namespace: Any = default_namespace
        # maps qnames to *encoded* prefix:local names
        self.qnames: Any = {None: None}
        # maps uri:s to prefixes
        self.namespaces: Any = {}
        if default_namespace:
            self.namespaces[default_namespace] = ""
        self.last: Any = None   # the tag of the element before

    def add_qname(self, qname: Any) -> None:
        # calculate serialized qname representation
        qnames = self.qnames
        namespaces = self.namespaces
        try:
            if qname[:1] == "{":
                uri, tag = qname[1:].rsplit("}", 1)
                prefix = namespaces.get(uri)
                if prefix is None:
                    prefix = _namespace_map.get(uri)
                    if prefix is None:
                        prefix = "ns%d" % len(namespaces)
                    if prefix != "xml":
                        namespaces[uri] = prefix
                if prefix:
                    qnames[qname] = "%s:%s" % (prefix, tag)
                else:
                    qnames[qname] = tag # default element
            else:
                if self.default_namespace:
                    # FIXME: can this be handled in XML 1.0?
                    raise ValueError(
                        "cannot use non-qualified names with "
                        "default_namespace option"
                        )
                qnames[qname] = qname
        except TypeError:
            _raise_serialization_error(qname)

    def add_tag(self, tag: Any) -> None:
        if isinstance(tag, QName):
            if tag.text not in self.qnames:
                self.add_qname(tag.text)
        elif isinstance(tag, str):
            if tag not in self.qnames:
                self.add_qname(tag)
        elif tag is not None and tag is not Comment and tag is not PI:
            _raise_serialization_error(tag)
        self.last = tag

    def add_items(self, items: Any) -> None:
        for key, value in items:
            if isinstance(key, QName):
                key = key.text
            if key not in self.qnames:
                self.add_qname(key)
            if isinstance(value, QName) and value.text not in self.qnames:
                self.add_qname(value.text)

    def add_text(self, text: Any) -> None:
        if isinstance(text, QName) and text.text not in self.qnames:
            self.add_qname(text.text)

    def add_any(self, elem: Any) -> None:
        self.add_tag(elem.tag)
        self.add_items(elem.items())
        self.add_text(elem.text)

    def add_plain(self, elem: Element) -> None:
        "add_any(), of an element of no class below Element"
        tag = elem.tag
        if tag is not self.last:
            self.add_tag(tag)
        attrib = elem._snk_attrib
        if attrib is not None:
            self.add_items(attrib.items())
        text = elem.text
        if text is not None and not isinstance(text, str):
            self.add_text(text)

    def add_tree(self, root: Element) -> None:
        "add_any() of the elements of root.iter()"
        self.add_plain(root)
        first: list[Any] | None = root._snk_children
        if first is None:
            return
        # (the children that are being gone through, and how far)
        lists: list[list[Any]] = [first]
        places: list[int] = [0]
        while lists:
            children: list[Any] = lists[-1]
            i: int = places[-1]
            below: list[Any] | None = None
            while below is None and i < len(children):
                child: Element = children[i]
                i += 1
                if type(child) is Element:
                    self.add_plain(child)
                else:
                    self.add_any(child)
                below = child._snk_children
            if below is None:
                lists.pop()
                places.pop()
            else:
                places[-1] = i
                lists.append(below)
                places.append(0)


def _namespaces(elem, default_namespace=None):
    # identify namespaces used in this tree
    names: _SnkNames = _SnkNames(default_namespace)
    if type(elem) is Element:
        names.add_tree(elem)
    else:   # (its class may answer for itself)
        for e in elem.iter():
            names.add_any(e)
    return names.qnames, names.namespaces

# whether s holds none of & < > (and with `attribute`, none of " and the white space that is not a blank)
@cpp("snakehead::re::xml_plain", raises=False, allocates=None)
def _snk_plain(s: str, attribute: bool, /) -> bool: ...


class _SnkTag:
    "What an element of a tag begins and ends with"

    def __init__(self, name: str) -> None:
        self.start: str = "<" + name
        self.whole: str = "<" + name + ">"
        self.end: str = "</" + name + ">"


class _SnkWriter:
    "_serialize_xml() into the list that ElementTree.write() joins"

    def __init__(self, qnames: Any, short_empty_elements: Any) -> None:
        self.out: list[str] = []
        self.qnames: Any = qnames
        self.short_empty_elements: Any = short_empty_elements
        self.short: bool = True if short_empty_elements else False
        self.tags: Any = {}   # (_SnkTag of each tag met)
        self.last: Any = None   # the tag met last, and its _SnkTag
        self.last_tag: _SnkTag = _SnkTag("")

    def write(self, elem: Any, namespaces: Any) -> None:
        if type(elem) is Element:
            self.write_plain(elem, namespaces)
        else:   # (its class may answer for itself)
            out: Any = self.out
            _serialize_xml(lambda text: out.append(text), elem, self.qnames, namespaces,
                           short_empty_elements=self.short_empty_elements)

    def write_text(self, text: Any) -> None:
        if isinstance(text, str) and _snk_plain(text, False):
            self.out.append(text)
            return
        escaped = _escape_cdata(text)
        if not isinstance(escaped, str):
            raise TypeError("write() argument must be str, not %s" % _type_name(escaped))
        self.out.append(escaped)

    def write_namespaces(self, namespaces: Any) -> None:
        for v, k in sorted(namespaces.items(),
                           key=lambda x: x[1]):  # sort on prefix
            if k:
                k = ":" + k
            self.out.append(" xmlns%s=\"%s\"" % (k, _escape_attrib(v)))

    def write_items(self, items: Any) -> None:
        out: list[str] = self.out
        qnames = self.qnames
        for k, v in items.items():
            if isinstance(k, QName):
                k = k.text
            if isinstance(v, QName):
                v = qnames[v.text]
            elif not (isinstance(v, str) and _snk_plain(v, True)):
                v = _escape_attrib(v)
            out.append(" ")
            out.append(qnames[k])
            out.append("=\"")
            out.append(v)
            out.append("\"")

    def find_tag(self, tag: Any) -> _SnkTag:
        found = self.tags.get(tag)
        if found is None:
            found = _SnkTag(self.qnames[tag])
            self.tags[tag] = found
        self.last = tag
        self.last_tag = found
        return found

    def write_plain(self, elem: Element, namespaces: Any) -> None:
        out: list[str] = self.out
        tag = elem.tag
        text = elem.text
        children: list[Any] | None = elem._snk_children
        inside: bool = True   # (whether what the element holds is written)
        end: str = ""
        if tag is None:
            pass
        elif tag is self.last or isinstance(tag, str) or isinstance(tag, QName):
            shown: _SnkTag = self.last_tag if tag is self.last else self.find_tag(tag)
            if text or (children is not None and len(children) > 0) or not self.short:
                end = shown.end
            else:
                inside = False
            attrib = elem._snk_attrib
            named: bool = namespaces is not None and len(namespaces) > 0
            items: bool = attrib is not None and len(attrib) > 0
            if named or items:
                out.append(shown.start)
                if named:
                    self.write_namespaces(namespaces)
                if items:
                    self.write_items(attrib)
                out.append(">" if inside else " />")
            elif inside:
                out.append(shown.whole)
            else:
                out.append(shown.start)
                out.append(" />")
        else:
            inside = False
            out.append(("<!--%s-->" if tag is Comment else "<?%s?>") % text)
        if inside:
            if text:
                self.write_text(text)
            if children is not None:
                for e in children:
                    self.write(e, None)
            if end:
                out.append(end)
        tail = elem.tail
        if tail is not None and tail:
            self.write_text(tail)


def _serialize_xml(write, elem, qnames, namespaces,
                   short_empty_elements, **kwargs):
    tag = elem.tag
    text = elem.text
    if tag is Comment:
        write("<!--%s-->" % text)
    elif tag is ProcessingInstruction:
        write("<?%s?>" % text)
    else:
        tag = qnames[tag]
        if tag is None:
            if text:
                write(_escape_cdata(text))
            for e in elem:
                _serialize_xml(write, e, qnames, None,
                               short_empty_elements=short_empty_elements)
        else:
            write("<" + tag)
            items = list(elem.items())
            if items or namespaces:
                if namespaces:
                    for v, k in sorted(namespaces.items(),
                                       key=lambda x: x[1]):  # sort on prefix
                        if k:
                            k = ":" + k
                        write(" xmlns%s=\"%s\"" % (
                            k,
                            _escape_attrib(v)
                            ))
                for k, v in items:
                    if isinstance(k, QName):
                        k = k.text
                    if isinstance(v, QName):
                        v = qnames[v.text]
                    else:
                        v = _escape_attrib(v)
                    write(" %s=\"%s\"" % (qnames[k], v))
            if text or len(elem) or not short_empty_elements:
                write(">")
                if text:
                    write(_escape_cdata(text))
                for e in elem:
                    _serialize_xml(write, e, qnames, None,
                                   short_empty_elements=short_empty_elements)
                write("</" + tag + ">")
            else:
                write(" />")
    if elem.tail:
        write(_escape_cdata(elem.tail))

_CDATA_CONTENT_ELEMENTS = {"script", "style", "xmp", "iframe", "noembed",
                           "noframes", "plaintext"}

HTML_EMPTY = {"area", "base", "basefont", "br", "col", "embed", "frame", "hr",
              "img", "input", "isindex", "link", "meta", "param", "source",
              "track", "wbr", "plaintext"}

def _serialize_html(write, elem, qnames, namespaces, **kwargs):
    tag = elem.tag
    text = elem.text
    if tag is Comment:
        write("<!--%s-->" % _escape_cdata(text))
    elif tag is ProcessingInstruction:
        write("<?%s?>" % _escape_cdata(text))
    else:
        tag = qnames[tag]
        if tag is None:
            if text:
                write(_escape_cdata(text))
            for e in elem:
                _serialize_html(write, e, qnames, None)
        else:
            write("<" + tag)
            items = list(elem.items())
            if items or namespaces:
                if namespaces:
                    for v, k in sorted(namespaces.items(),
                                       key=lambda x: x[1]):  # sort on prefix
                        if k:
                            k = ":" + k
                        write(" xmlns%s=\"%s\"" % (
                            k,
                            _escape_attrib(v)
                            ))
                for k, v in items:
                    if isinstance(k, QName):
                        k = k.text
                    if isinstance(v, QName):
                        v = qnames[v.text]
                    else:
                        v = _escape_attrib_html(v)
                    # FIXME: handle boolean attributes
                    write(" %s=\"%s\"" % (qnames[k], v))
            write(">")
            ltag = tag.lower()
            if text:
                if ltag in _CDATA_CONTENT_ELEMENTS:
                    write(text)
                else:
                    write(_escape_cdata(text))
            for e in elem:
                _serialize_html(write, e, qnames, None)
            if ltag not in HTML_EMPTY:
                write("</" + tag + ">")
    if elem.tail:
        write(_escape_cdata(elem.tail))

def _serialize_text(write, elem):
    for part in elem.itertext():
        write(part)
    if elem.tail:
        write(elem.tail)

_serialize = {
    "xml": _serialize_xml,
    "html": _serialize_html,
    "text": _serialize_text,
# this optional method is imported at the end of the module
#   "c14n": _serialize_c14n,
}


def register_namespace(prefix, uri):
    """Register a namespace prefix.

    The registry is global, and any existing mapping for either the
    given prefix or the namespace URI will be removed.

    *prefix* is the namespace prefix, *uri* is a namespace uri. Tags and
    attributes in this namespace will be serialized with prefix if possible.

    ValueError is raised if prefix is reserved or is invalid.

    """
    if re.match(r"ns\d+$", str(prefix)):
        raise ValueError("Prefix format reserved for internal use")
    for k, v in list(_namespace_map.items()):
        if k == uri or v == prefix:
            del _namespace_map[k]
    _namespace_map[uri] = prefix

_namespace_map = {
    # "well-known" namespace prefixes
    "http://www.w3.org/XML/1998/namespace": "xml",
    "http://www.w3.org/1999/xhtml": "html",
    "http://www.w3.org/1999/02/22-rdf-syntax-ns#": "rdf",
    "http://schemas.xmlsoap.org/wsdl/": "wsdl",
    # xml schema
    "http://www.w3.org/2001/XMLSchema": "xs",
    "http://www.w3.org/2001/XMLSchema-instance": "xsi",
    # dublin core
    "http://purl.org/dc/elements/1.1/": "dc",
}

def _raise_serialization_error(text):
    raise TypeError(
        "cannot serialize %r (type %s)" % (text, type(text).__name__)
        )

def _escape_cdata(text):
    # escape character data
    try:
        # it's worth avoiding do-nothing calls for strings that are
        # shorter than 500 characters, or so.  assume that's, by far,
        # the most common case in most applications.
        if "&" in text:
            text = text.replace("&", "&amp;")
        if "<" in text:
            text = text.replace("<", "&lt;")
        if ">" in text:
            text = text.replace(">", "&gt;")
        return text
    except (TypeError, AttributeError):
        _raise_serialization_error(text)

def _escape_attrib(text):
    # escape attribute value
    try:
        if "&" in text:
            text = text.replace("&", "&amp;")
        if "<" in text:
            text = text.replace("<", "&lt;")
        if ">" in text:
            text = text.replace(">", "&gt;")
        if "\"" in text:
            text = text.replace("\"", "&quot;")
        # Although section 2.11 of the XML specification states that CR or
        # CR LN should be replaced with just LN, it applies only to EOLNs
        # which take part of organizing file into lines. Within attributes,
        # we are replacing these with entity numbers, so they do not count.
        # http://www.w3.org/TR/REC-xml/#sec-line-ends
        # The current solution, contained in following six lines, was
        # discussed in issue 17582 and 39011.
        if "\r" in text:
            text = text.replace("\r", "&#13;")
        if "\n" in text:
            text = text.replace("\n", "&#10;")
        if "\t" in text:
            text = text.replace("\t", "&#09;")
        return text
    except (TypeError, AttributeError):
        _raise_serialization_error(text)

def _escape_attrib_html(text):
    # escape attribute value
    try:
        if "&" in text:
            text = text.replace("&", "&amp;")
        if ">" in text:
            text = text.replace(">", "&gt;")
        if "\"" in text:
            text = text.replace("\"", "&quot;")
        return text
    except (TypeError, AttributeError):
        _raise_serialization_error(text)

# --------------------------------------------------------------------

def tostring(element, encoding=None, method=None, *,
             xml_declaration=None, default_namespace=None,
             short_empty_elements=True):
    """Generate string representation of XML element.

    All subelements are included.  If encoding is "unicode", a string
    is returned. Otherwise a bytestring is returned.

    *element* is an Element instance, *encoding* is an optional output
    encoding defaulting to US-ASCII, *method* is an optional output which
    can be one of "xml" (default), "html", "text" or "c14n",
    *default_namespace* sets the default XML namespace (for "xmlns").

    Returns an (optionally) encoded string containing the XML data.

    """
    stream = io.StringIO() if encoding == 'unicode' else io.BytesIO()
    ElementTree(element).write(stream, encoding,
                               xml_declaration=xml_declaration,
                               default_namespace=default_namespace,
                               method=method,
                               short_empty_elements=short_empty_elements)
    return stream.getvalue()

def tostringlist(element, encoding=None, method=None, *,
                 xml_declaration=None, default_namespace=None,
                 short_empty_elements=True):
    return [tostring(element, encoding, method, xml_declaration=xml_declaration,
                     default_namespace=default_namespace, short_empty_elements=short_empty_elements)]


def dump(elem):
    """Write element tree or element structure to sys.stdout.

    This function should be used for debugging only.

    *elem* is either an ElementTree, or a single Element.  The exact output
    format is implementation dependent.  In this version, it's written as an
    ordinary XML file.

    """
    # debugging
    if not isinstance(elem, ElementTree):
        elem = ElementTree(elem)
    elem.write(sys.stdout, encoding="unicode")
    tail = elem.getroot().tail
    if not tail or tail[-1] != "\n":
        sys.stdout.write("\n")


def indent(tree, space="  ", level=0):
    """Indent an XML document by inserting newlines and indentation space
    after elements.

    *tree* is the ElementTree or Element to modify.  The (root) element
    itself will not be changed, but the tail text of all elements in its
    subtree will be adapted.

    *space* is the whitespace to insert for each indentation level, two
    space characters by default.

    *level* is the initial indentation level. Setting this to a higher
    value than 0 can be used for indenting subtrees that are more deeply
    nested inside of a document.
    """
    if isinstance(tree, ElementTree):
        tree = tree.getroot()
    if level < 0:
        raise ValueError(f"Initial indentation level must be >= 0, got {level}")
    if not len(tree):
        return

    # Reduce the memory consumption by reusing indentation strings.
    indentations = ["\n" + level * space]

    def _indent_children(elem, level):
        # Start a new indentation level for the first child.
        child_level = level + 1
        try:
            child_indentation = indentations[child_level]
        except IndexError:
            child_indentation = indentations[level] + space
            indentations.append(child_indentation)

        if not elem.text or not elem.text.strip():
            elem.text = child_indentation

        for child in elem:
            if len(child):
                _indent_children(child, child_level)
            if not child.tail or not child.tail.strip():
                child.tail = child_indentation

        # Dedent after the last child by overwriting the previous indentation.
        if not child.tail.strip():
            child.tail = indentations[level]

    _indent_children(tree, 0)


# --------------------------------------------------------------------
# parsing


def parse(source, parser=None):
    """Parse XML document into element tree.

    *source* is a filename or file object containing XML data,
    *parser* is an optional parser instance defaulting to XMLParser.

    Return an ElementTree instance.

    """
    tree = ElementTree()
    tree.parse(source, parser)
    return tree


def iterparse(source, events=None, parser=None) -> Any:
    """Incrementally parse XML document into ElementTree.

    This class also reports what's going on to the user based on the
    *events* it is initialized with.  The supported events are the strings
    "start", "end", "start-ns" and "end-ns" (the "ns" events are used to get
    detailed namespace information).  If *events* is omitted, only
    "end" events are reported.

    *source* is a filename or file object containing XML data, *events* is
    a list of events to report back, *parser* is an optional parser
    instance.

    Returns an iterator providing (event, elem) pairs.

    """
    # Use the internal, undocumented _parser argument for now; When the
    # parser argument of iterparse is removed, this can be killed.
    pullparser = XMLPullParser(events=events, _parser=parser)

    if not hasattr(source, "read"):
        source = open(source, "rb")
        close_source = True
    else:
        close_source = False

    return IterParseIterator(source, pullparser, close_source)


class XMLPullParser:

    def __init__(self, events=None, *, _parser=None):
        # The _parser argument is for internal use only and must not be relied
        # upon in user code. It will be removed in a future release.
        # See https://bugs.python.org/issue17741 for more details.

        self._events_queue = Events()
        self._parser = _parser or XMLParser()
        # wire up the parser for event reporting
        if events is None:
            events = ("end",)
        self._parser._setevents(self._events_queue, events)

    def feed(self, data):
        """Feed encoded data to parser."""
        if self._parser is None:
            raise ValueError("feed() called after end of stream")
        if data:
            try:
                self._parser.feed(data)
            except SyntaxError as exc:
                self._events_queue.append(exc)

    def _close_and_return_root(self):
        # iterparse needs this to set its root attribute properly :(
        root = self._parser.close()
        self._parser = None
        return root

    def close(self):
        """Finish feeding data to parser.

        Unlike XMLParser, does not return the root element. Use
        read_events() to consume elements from XMLPullParser.
        """
        self._close_and_return_root()

    def read_events(self):
        """Return an iterator over currently available (event, elem) pairs.

        Events are consumed from the internal event queue as they are
        retrieved from the iterator.
        """
        events = self._events_queue
        while events.more():
            event = events.popleft()
            if isinstance(event, Exception):
                raise event
            else:
                yield event

    def flush(self):
        if self._parser is None:
            raise ValueError("flush() called after end of stream")
        self._parser.flush()


def XML(text, parser=None):
    """Parse XML document from string constant.

    This function can be used to embed "XML Literals" in Python code.

    *text* is a string containing XML data, *parser* is an
    optional parser instance, defaulting to the standard XMLParser.

    Returns an Element instance.

    """
    if not parser:
        parser = XMLParser()
    parser.feed(text)
    return parser.close()


def XMLID(text, parser=None):
    """Parse XML document from string constant for its IDs.

    *text* is a string containing XML data, *parser* is an
    optional parser instance, defaulting to the standard XMLParser.

    Returns an (Element, dict) tuple, in which the
    dict maps element id:s to elements.

    """
    if not parser:
        parser = XMLParser()
    parser.feed(text)
    tree = parser.close()
    ids = {}
    for elem in tree.iter():
        id = elem.get("id")
        if id:
            ids[id] = elem
    return tree, ids

def fromstring(text, parser=None):
    """Parse XML document from string constant.  The same as XML()."""
    return XML(text, parser)


def fromstringlist(sequence, parser=None):
    """Parse XML document from sequence of string fragments.

    *sequence* is a list of other sequence, *parser* is an optional parser
    instance, defaulting to the standard XMLParser.

    Returns an Element instance.

    """
    if not parser:
        parser = XMLParser()
    for text in sequence:
        parser.feed(text)
    return parser.close()

# --------------------------------------------------------------------


class TreeBuilder:
    """Generic element structure builder.

    This builder converts a sequence of start, data, and end method
    calls to a well-formed element structure.

    You can use this class to build an element structure using a custom XML
    parser, or a parser for some other XML-like format.

    *element_factory* is an optional element factory which is called
    to create new Element instances, as necessary.

    *comment_factory* is a factory to create comments to be used instead of
    the standard factory.  If *insert_comments* is false (the default),
    comments will not be inserted into the tree.

    *pi_factory* is a factory to create processing instructions to be used
    instead of the standard factory.  If *insert_pis* is false (the default),
    processing instructions will not be inserted into the tree.
    """
    def __init__(self, element_factory=None, *,
                 comment_factory=None, pi_factory=None,
                 insert_comments=False, insert_pis=False):
        self._snk_data: list = [] # data collector
        self._snk_elem: list = [] # element stack
        self._snk_last = None # last element
        self._snk_root = None # root element
        self._snk_tail = None # true if we're after an end tag
        if comment_factory is None:
            comment_factory = Comment
        self._snk_comment_factory = comment_factory
        self.insert_comments = insert_comments
        if pi_factory is None:
            pi_factory = ProcessingInstruction
        self._snk_pi_factory = pi_factory
        self.insert_pis = insert_pis
        if element_factory is None:
            element_factory = Element
        self._snk_factory = element_factory

    def close(self):
        """Flush builder buffers and return toplevel document Element."""
        assert len(self._snk_elem) == 0, "missing end tags"
        assert self._snk_root is not None, "missing toplevel element"
        return self._snk_root

    def _snk_flush(self):
        if self._snk_data:
            if self._snk_last is not None:
                parts: Any = self._snk_data
                text = parts[0] if len(parts) == 1 else "".join(parts)
                if self._snk_tail:
                    assert self._snk_last.tail is None, "internal error (tail)"
                    self._snk_last.tail = text
                else:
                    assert self._snk_last.text is None, "internal error (text)"
                    self._snk_last.text = text
            self._snk_data = []

    def data(self, data):
        """Add text to current element."""
        self._snk_data.append(data)

    def start(self, tag, attrs):
        """Open new element and return it.

        *tag* is the element name, *attrs* is a dict containing element
        attributes.

        """
        self._snk_flush()
        self._snk_last = elem = self._snk_factory(tag, attrs)
        if self._snk_elem:
            self._snk_elem[-1].append(elem)
        elif self._snk_root is None:
            self._snk_root = elem
        self._snk_elem.append(elem)
        self._snk_tail = 0
        return elem

    def end(self, tag):
        """Close and return current Element.

        *tag* is the element name.

        """
        self._snk_flush()
        self._snk_last = self._snk_elem.pop()
        assert self._snk_last.tag == tag,\
               "end tag mismatch (expected %s, got %s)" % (
                   self._snk_last.tag, tag)
        self._snk_tail = 1
        return self._snk_last

    def comment(self, text):
        """Create a comment using the comment_factory.

        *text* is the text of the comment.
        """
        return self._snk_handle_single(
            self._snk_comment_factory, self.insert_comments, text)

    def pi(self, target, text=None):
        """Create a processing instruction using the pi_factory.

        *target* is the target name of the processing instruction.
        *text* is the data of the processing instruction, or ''.
        """
        return self._snk_handle_single(
            self._snk_pi_factory, self.insert_pis, target, text)

    def _snk_handle_single(self, factory, insert, *args):
        elem = factory(*args)
        if insert:
            self._snk_flush()
            self._snk_last = elem
            if self._snk_elem:
                self._snk_elem[-1].append(elem)
            self._snk_tail = 1
        return elem


# also see ElementTree and TreeBuilder
class XMLParser:
    """Element structure builder for XML source data based on the expat parser.

    *target* is an optional target object which defaults to an instance of the
    standard TreeBuilder class, *encoding* is an optional encoding string
    which if given, overrides the encoding specified in the XML file:
    http://www.iana.org/assignments/character-sets

    """

    def __init__(self, *, target=None, encoding=None):
        self._snk_own = target is None   # (a builder of its own, whose methods are done in place: _snk_build)
        if target is None:
            target = TreeBuilder()
        self.target = target
        self.entity = {}
        self.version = "Expat 2.7.4"
        self._snk_scanner = XMLScanner(encoding)
        self._snk_start = getattr(target, "start", None)
        self._snk_end = getattr(target, "end", None)
        self._snk_data = getattr(target, "data", None)
        self._snk_comment = getattr(target, "comment", None)
        self._snk_pi = getattr(target, "pi", None)
        self._snk_start_ns = getattr(target, "start_ns", None)
        self._snk_end_ns = getattr(target, "end_ns", None)
        self._snk_doctype = getattr(target, "doctype", None)
        # for XMLPullParser: where the events go, and which
        self._snk_queue = None
        self._snk_events = ()

    def _setevents(self, events_queue, events_to_report):
        events = tuple(events_to_report)
        for event_name in events:
            if event_name not in ("start", "end", "start-ns", "end-ns", "comment", "pi"):
                raise ValueError("unknown event '%s'" % event_name)
        self._snk_queue = events_queue
        self._snk_events = events

    def _snk_raiseerror(self, value):
        if value.code == UNKNOWN_ENCODING:
            raise LookupError("unknown encoding: " + self._snk_scanner.wanted)
        err = ParseError(str(value))
        err.code = value.code
        err.position = value.line, value.column
        raise err

    def _snk_build(self):
        """_snk_run() for a TreeBuilder of the parser's own: what its methods do, in place"""
        scanner: XMLScanner = self._snk_scanner
        builder: TreeBuilder = self.target
        queue = self._snk_queue
        starts = "start" in self._snk_events
        ends = "end" in self._snk_events
        stack: list = builder._snk_elem
        scanner.lends = True
        kind: int = 0
        while True:
            try:
                kind = scanner.next()
            except XMLError as v:
                self._snk_raiseerror(v)
            if kind == DATA:
                builder._snk_data.append(scanner.text)
            elif kind == START:
                if builder._snk_data:
                    builder._snk_flush()
                elem: Element = Element(scanner.name)
                if scanner.attrs:
                    elem._snk_attrib = scanner.attrs
                builder._snk_last = elem
                if stack:
                    parent: Element = stack[-1]
                    parent._snk_list().append(elem)
                elif builder._snk_root is None:
                    builder._snk_root = elem
                stack.append(elem)
                builder._snk_tail = 0
                if starts:
                    queue.append(("start", elem))
            elif kind == END:
                if builder._snk_data:
                    builder._snk_flush()
                elem = stack.pop()
                builder._snk_last = elem
                builder._snk_tail = 1
                if ends:
                    queue.append(("end", elem))
            elif kind == NEED_MORE:
                return
            else:
                self._snk_other(kind, scanner)

    def _snk_run(self):
        """Gives the target what was read."""
        if self._snk_own:
            return self._snk_build()
        scanner = self._snk_scanner
        start = self._snk_start
        end = self._snk_end
        data = self._snk_data
        queue = self._snk_queue
        starts = "start" in self._snk_events
        ends = "end" in self._snk_events
        texts = []
        while True:
            try:
                kind = scanner.next()
            except XMLError as v:
                if texts and data is not None:
                    data("".join(texts))
                self._snk_raiseerror(v)
            if kind == DATA:
                texts.append(scanner.text)
                continue
            if texts:
                if data is not None:
                    data(texts[0] if len(texts) == 1 else "".join(texts))
                texts = []
            if kind == START:
                if start is not None:
                    made = start(scanner.name, scanner.attrs)
                    if starts:
                        queue.append(("start", made))
            elif kind == END:
                if end is not None:
                    made = end(scanner.name)
                    if ends:
                        queue.append(("end", made))
            elif kind == NEED_MORE:
                return
            else:
                self._snk_other(kind, scanner)

    def _snk_other(self, kind, scanner):
        name = scanner.name
        text = scanner.text
        events = self._snk_events
        if kind == COMMENT:
            if self._snk_comment is not None:
                made = self._snk_comment(text)
                if "comment" in events:
                    self._snk_queue.append(("comment", made))
        elif kind == PI_EVENT:
            if self._snk_pi is not None:
                made = self._snk_pi(name, text)
                if "pi" in events:
                    self._snk_queue.append(("pi", made))
        elif kind == START_NS:
            made = (name, text)
            if self._snk_start_ns is not None:
                made = self._snk_start_ns(name, text)
            if "start-ns" in events:
                self._snk_queue.append(("start-ns", made))
        elif kind == END_NS:
            made = None
            if self._snk_end_ns is not None:
                made = self._snk_end_ns(name)
            if "end-ns" in events:
                self._snk_queue.append(("end-ns", made))
        elif kind == SKIPPED:
            if self._snk_data is None:
                return
            if text[1:-1] in self.entity:
                self._snk_data(self.entity[text[1:-1]])
                return
            line, column = scanner.place()
            err = ParseError("undefined entity %s: line %d, column %d" % (text, line, column))
            err.code = UNDEFINED_ENTITY
            err.position = line, column
            raise err
        elif kind == DOCTYPE:
            if self._snk_doctype is not None:
                self._snk_doctype(name, scanner.public, text)

    def feed(self, data):
        """Feed encoded data to parser."""
        try:
            if isinstance(data, str):
                self._snk_scanner.feed_text(data)
            elif isinstance(data, (bytes, bytearray)):
                self._snk_scanner.feed(bytes(data))
            else:
                raise TypeError("a bytes-like object is required, not '%s'" % _type_name(data))
        except XMLError as v:
            self._snk_raiseerror(v)
        self._snk_run()

    def close(self):
        """Finish feeding data to parser and return element structure."""
        try:
            self._snk_scanner.finish()
        except XMLError as v:
            self._snk_raiseerror(v)
        self._snk_run()
        close_handler = getattr(self.target, "close", None)
        if close_handler is not None:
            return close_handler()

    def flush(self):
        self._snk_run()

# --------------------------------------------------------------------
# C14N 2.0

def canonicalize(xml_data=None, *, out=None, from_file=None, **options):
    """Convert XML to its C14N 2.0 serialised form.

    If *out* is provided, it must be a file or file-like object that
    receives the serialised canonical XML output (text, not bytes) through
    its ``.write()`` method.  To write to a file, open it in text mode with
    encoding "utf-8".  If *out* is not provided, this function returns the
    output as text string.

    Either *xml_data* (an XML string) or *from_file* (a file path or
    file-like object) must be provided as input.

    The configuration options are the same as for the ``C14NWriterTarget``.
    """
    if xml_data is None and from_file is None:
        raise ValueError("Either 'xml_data' or 'from_file' must be provided as input")
    sio = None
    if out is None:
        sio = out = io.StringIO()

    parser = XMLParser(target=C14NWriterTarget(out.write, **options))

    if xml_data is not None:
        parser.feed(xml_data)
        parser.close()
    elif from_file is not None:
        parse(from_file, parser=parser)

    return sio.getvalue() if sio is not None else None


def _looks_like_prefix_name(text):
    return re.match(r'^\w+:\w+$', str(text)) is not None


class C14NWriterTarget:
    """
    Canonicalization writer target for the XMLParser.

    Serialises parse events to XML C14N 2.0.

    The *write* function is used for writing out the resulting data stream
    as text (not bytes).  To write to a file, open it in text mode with
    encoding "utf-8" and pass its ``.write`` method.

    Configuration options:

    - *with_comments*: set to true to include comments
    - *strip_text*: set to true to strip whitespace before and after text
                    content
    - *rewrite_prefixes*: set to true to replace namespace prefixes by
                          "n{number}"
    - *qname_aware_tags*: a set of qname aware tag names in which prefixes
                          should be replaced in text content
    - *qname_aware_attrs*: a set of qname aware attribute names in which
                           prefixes should be replaced in text content
    - *exclude_attrs*: a set of attribute names that should not be
                       serialised
    - *exclude_tags*: a set of tag names that should not be serialised
    """
    def __init__(self, write, *,
                 with_comments=False, strip_text=False, rewrite_prefixes=False,
                 qname_aware_tags=None, qname_aware_attrs=None,
                 exclude_attrs=None, exclude_tags=None):
        self._write = write
        self._snk_data = []
        self._with_comments = with_comments
        self._strip_text = strip_text
        self._exclude_attrs = set(exclude_attrs) if exclude_attrs else None
        self._exclude_tags = set(exclude_tags) if exclude_tags else None

        self._rewrite_prefixes = rewrite_prefixes
        if qname_aware_tags:
            self._qname_aware_tags = set(qname_aware_tags)
        else:
            self._qname_aware_tags = None
        if qname_aware_attrs:
            self._find_qname_aware_attrs = set(qname_aware_attrs).intersection
        else:
            self._find_qname_aware_attrs = None

        # Stack with globally and newly declared namespaces as (uri, prefix) pairs.
        self._declared_ns_stack = [[
            ("http://www.w3.org/XML/1998/namespace", "xml"),
        ]]
        # Stack with user declared namespace prefixes as (uri, prefix) pairs.
        self._ns_stack = []
        if not rewrite_prefixes:
            self._ns_stack.append(list(_namespace_map.items()))
        self._ns_stack.append([])
        self._prefix_map = {}
        self._preserve_space = [False]
        self._pending_start = None
        self._root_seen = False
        self._root_done = False
        self._ignored_depth = 0

    def _iter_namespaces(self, ns_stack, _reversed=reversed):
        for namespaces in _reversed(ns_stack):
            if namespaces:  # almost no element declares new namespaces
                yield from namespaces

    def _resolve_prefix_name(self, prefixed_name):
        prefix, name = prefixed_name.split(':', 1)
        for uri, p in self._iter_namespaces(self._ns_stack):
            if p == prefix:
                return f'{{{uri}}}{name}'
        raise ValueError(f'Prefix {prefix} of QName "{prefixed_name}" is not declared in scope')

    def _qname(self, qname, uri=None):
        if uri is None:
            uri, tag = qname[1:].rsplit('}', 1) if qname[:1] == '{' else ('', qname)
        else:
            tag = qname

        prefixes_seen = set()
        for u, prefix in self._iter_namespaces(self._declared_ns_stack):
            if u == uri and prefix not in prefixes_seen:
                return f'{prefix}:{tag}' if prefix else tag, tag, uri
            prefixes_seen.add(prefix)

        # Not declared yet => add new declaration.
        if self._rewrite_prefixes:
            if uri in self._prefix_map:
                prefix = self._prefix_map[uri]
            else:
                prefix = self._prefix_map[uri] = f'n{len(self._prefix_map)}'
            self._declared_ns_stack[-1].append((uri, prefix))
            return f'{prefix}:{tag}', tag, uri

        if not uri and '' not in prefixes_seen:
            # No default namespace declared => no prefix needed.
            return tag, tag, uri

        for u, prefix in self._iter_namespaces(self._ns_stack):
            if u == uri:
                self._declared_ns_stack[-1].append((uri, prefix))
                return f'{prefix}:{tag}' if prefix else tag, tag, uri

        if not uri:
            # As soon as a default namespace is defined,
            # anything that has no namespace (and thus, no prefix) goes there.
            return tag, tag, uri

        raise ValueError(f'Namespace "{uri}" is not declared in scope')

    def data(self, data):
        if not self._ignored_depth:
            self._snk_data.append(data)

    def _snk_flush(self):
        data = ''.join(self._snk_data)
        del self._snk_data[:]
        if self._strip_text and not self._preserve_space[-1]:
            data = data.strip()
        if self._pending_start is not None:
            args, self._pending_start = self._pending_start, None
            qname_text = data if data and _looks_like_prefix_name(data) else None
            self._start(*args, qname_text)
            if qname_text is not None:
                return
        if data and self._root_seen:
            self._write(_escape_cdata_c14n(data))

    def start_ns(self, prefix, uri):
        if self._ignored_depth:
            return
        # we may have to resolve qnames in text content
        if self._snk_data:
            self._snk_flush()
        self._ns_stack[-1].append((uri, prefix))

    def start(self, tag, attrs):
        if self._exclude_tags is not None and (
                self._ignored_depth or tag in self._exclude_tags):
            self._ignored_depth += 1
            return
        if self._snk_data:
            self._snk_flush()

        new_namespaces = []
        self._declared_ns_stack.append(new_namespaces)

        if self._qname_aware_tags is not None and tag in self._qname_aware_tags:
            # Need to parse text first to see if it requires a prefix declaration.
            self._pending_start = (tag, attrs, new_namespaces)
            return
        self._start(tag, attrs, new_namespaces)

    def _start(self, tag, attrs, new_namespaces, qname_text=None):
        if self._exclude_attrs is not None and attrs:
            attrs = {k: v for k, v in attrs.items() if k not in self._exclude_attrs}

        qnames = {tag, *attrs}
        resolved_names = {}

        # Resolve prefixes in attribute and tag text.
        if qname_text is not None:
            qname = resolved_names[qname_text] = self._resolve_prefix_name(qname_text)
            qnames.add(qname)
        if self._find_qname_aware_attrs is not None and attrs:
            qattrs = self._find_qname_aware_attrs(attrs)
            if qattrs:
                for attr_name in qattrs:
                    value = attrs[attr_name]
                    if _looks_like_prefix_name(value):
                        qname = resolved_names[value] = self._resolve_prefix_name(value)
                        qnames.add(qname)
            else:
                qattrs = None
        else:
            qattrs = None

        # Assign prefixes in lexicographical order of used URIs.
        parse_qname = self._qname
        parsed_qnames = {n: parse_qname(n) for n in sorted(
            qnames, key=lambda n: n.split('}', 1))}

        # Write namespace declarations in prefix order ...
        if new_namespaces:
            attr_list = [
                ('xmlns:' + prefix if prefix else 'xmlns', uri)
                for uri, prefix in new_namespaces
            ]
            attr_list.sort()
        else:
            # almost always empty
            attr_list = []

        # ... followed by attributes in URI+name order
        if attrs:
            for k, v in sorted(attrs.items()):
                if qattrs is not None and k in qattrs and v in resolved_names:
                    v = parsed_qnames[resolved_names[v]][0]
                attr_qname, attr_name, uri = parsed_qnames[k]
                # No prefix for attributes in default ('') namespace.
                attr_list.append((attr_qname if uri else attr_name, v))

        # Honour xml:space attributes.
        space_behaviour = attrs.get('{http://www.w3.org/XML/1998/namespace}space')
        self._preserve_space.append(
            space_behaviour == 'preserve' if space_behaviour
            else self._preserve_space[-1])

        # Write the tag.
        write = self._write
        write('<' + parsed_qnames[tag][0])
        if attr_list:
            write(''.join([f' {k}="{_escape_attrib_c14n(v)}"' for k, v in attr_list]))
        write('>')

        # Write the resolved qname text content.
        if qname_text is not None:
            write(_escape_cdata_c14n(parsed_qnames[resolved_names[qname_text]][0]))

        self._root_seen = True
        self._ns_stack.append([])

    def end(self, tag):
        if self._ignored_depth:
            self._ignored_depth -= 1
            return
        if self._snk_data:
            self._snk_flush()
        self._write(f'</{self._qname(tag)[0]}>')
        self._preserve_space.pop()
        self._root_done = len(self._preserve_space) == 1
        self._declared_ns_stack.pop()
        self._ns_stack.pop()

    def comment(self, text):
        if not self._with_comments:
            return
        if self._ignored_depth:
            return
        if self._root_done:
            self._write('\n')
        elif self._root_seen and self._snk_data:
            self._snk_flush()
        self._write(f'<!--{_escape_cdata_c14n(text)}-->')
        if not self._root_seen:
            self._write('\n')

    def pi(self, target, data):
        if self._ignored_depth:
            return
        if self._root_done:
            self._write('\n')
        elif self._root_seen and self._snk_data:
            self._snk_flush()
        self._write(
            f'<?{target} {_escape_cdata_c14n(data)}?>' if data else f'<?{target}?>')
        if not self._root_seen:
            self._write('\n')


def _escape_cdata_c14n(text):
    # escape character data
    try:
        # it's worth avoiding do-nothing calls for strings that are
        # shorter than 500 character, or so.  assume that's, by far,
        # the most common case in most applications.
        if '&' in text:
            text = text.replace('&', '&amp;')
        if '<' in text:
            text = text.replace('<', '&lt;')
        if '>' in text:
            text = text.replace('>', '&gt;')
        if '\r' in text:
            text = text.replace('\r', '&#xD;')
        return text
    except (TypeError, AttributeError):
        _raise_serialization_error(text)


def _escape_attrib_c14n(text):
    # escape attribute value
    try:
        if '&' in text:
            text = text.replace('&', '&amp;')
        if '<' in text:
            text = text.replace('<', '&lt;')
        if '"' in text:
            text = text.replace('"', '&quot;')
        if '\t' in text:
            text = text.replace('\t', '&#x9;')
        if '\n' in text:
            text = text.replace('\n', '&#xA;')
        if '\r' in text:
            text = text.replace('\r', '&#xD;')
        return text
    except (TypeError, AttributeError):
        _raise_serialization_error(text)

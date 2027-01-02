# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
#
# ElementTree
# $Id: ElementPath.py 3375 2008-02-13 08:05:08Z fredrik $
#
# limited xpath support for element trees
#
# history:
# 2003-05-23 fl   created
# 2003-05-28 fl   added support for // etc
# 2003-08-27 fl   fixed parsing of periods in element names
# 2007-09-10 fl   new selection engine
# 2007-09-12 fl   fixed parent selector
# 2007-09-13 fl   added iterfind; changed findall to return a list
# 2007-11-30 fl   added namespaces support
# 2009-10-30 fl   added child element value filter
#
# Copyright (c) 2003-2009 by Fredrik Lundh.  All rights reserved.
#
# fredrik@pythonware.com
# http://www.pythonware.com
#
# --------------------------------------------------------------------
# The ElementTree toolkit is
#
# Copyright (c) 1999-2009 by Fredrik Lundh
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

# Licensed to PSF under a Contributor Agreement.
# See https://www.python.org/psf/license for licensing details.

##
# Implementation module for XPath support.  There's usually no reason
# to import this module directly; the <b>ElementTree</b> does this for
# you, if needed.
##

"""The paths of find(), findall() and iterfind().

Adapted from CPython 3.14's Lib/xml/etree/ElementPath.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: the closures of a path are functions of
their own, told what they need; a path's tokens are a list.
"""

import re

xpath_tokenizer_re: re.Pattern[str] = re.compile(
    r"("
    r"'[^']*'|\"[^\"]*\"|"
    r"::|"
    r"//?|"
    r"\.\.|"
    r"\(\)|"
    r"!=|"
    r"[/.*:\[\]\(\)@=])|"
    r"((?:\{[^}]+\})?[^/\[\]\(\)@!=\s]+)|"
    r"\s+"
    )

def xpath_tokenizer(pattern, namespaces=None):
    default_namespace = namespaces.get('') if namespaces else None
    parsing_attribute = False
    for token in xpath_tokenizer_re.findall(pattern):
        ttype, tag = token
        if tag and tag[0] != "{":
            if ":" in tag:
                prefix, uri = tag.split(":", 1)
                try:
                    if not namespaces:
                        raise KeyError
                    yield ttype, "{%s}%s" % (namespaces[prefix], uri)
                except KeyError:
                    raise SyntaxError("prefix %r not found in prefix map" % prefix) from None
            elif default_namespace and not parsing_attribute:
                yield ttype, "{%s}%s" % (default_namespace, tag)
            else:
                yield token
            parsing_attribute = False
        else:
            yield token
            parsing_attribute = ttype == '@'


def get_parent_map(context):
    parent_map = context.parent_map
    if parent_map is None:
        context.parent_map = parent_map = {}
        for p in context.root.iter():
            for e in p:
                parent_map[e] = p
    return parent_map


def _is_wildcard_tag(tag):
    return tag[:3] == '{*}' or tag[-2:] == '}*'


# What a path is made of: a function that gives the elements found below those of [result], and what it is told.

def select_tag(context, result, tag, _):
    """Those of [result] that a tag with a wildcard names"""
    if tag == '{*}*':
        # Same as '*', but no comments or processing instructions.
        # It can be a surprise that '*' includes those, but there is no
        # justification for '{*}*' doing the same.
        for elem in result:
            if isinstance(elem.tag, str):
                yield elem
    elif tag == '{}*':
        # Any tag that is not in a namespace.
        for elem in result:
            el_tag = elem.tag
            if isinstance(el_tag, str) and el_tag[0] != '{':
                yield elem
    elif tag[:3] == '{*}':
        # The tag in any (or no) namespace.
        suffix = tag[2:]  # '}name'
        name = tag[3:]
        for elem in result:
            el_tag = elem.tag
            if el_tag == name or isinstance(el_tag, str) and el_tag[-len(suffix):] == suffix:
                yield elem
    else:
        # Any tag in the given namespace.
        ns = tag[:-1]
        for elem in result:
            el_tag = elem.tag
            if isinstance(el_tag, str) and el_tag[:len(ns)] == ns:
                yield elem


def select_child(context, result, tag, _):
    for elem in result:
        for e in elem:
            if e.tag == tag:
                yield e


def select_children(context, result, tag, _):
    for elem in result:
        for e in elem:
            yield e


def select_self(context, result, tag, _):
    for elem in result:
        yield elem


def select_descendant(context, result, tag, _):
    for elem in result:
        for e in elem.iter(tag):
            if e is not elem:
                yield e


def select_parent(context, result, tag, _):
    # FIXME: raise error if .. is applied at toplevel?
    parent_map = get_parent_map(context)
    result_map = {}
    for elem in result:
        if elem in parent_map:
            parent = parent_map[elem]
            if parent not in result_map:
                result_map[parent] = None
                yield parent


def select_attribute(context, result, key, _):
    for elem in result:
        if elem.get(key) is not None:
            yield elem


def select_attribute_is(context, result, key, value):
    for elem in result:
        if elem.get(key) == value:
            yield elem


def select_attribute_is_not(context, result, key, value):
    for elem in result:
        attr_value = elem.get(key)
        if attr_value is not None and attr_value != value:
            yield elem


def select_with(context, result, tag, _):
    for elem in result:
        if elem.find(tag) is not None:
            yield elem


def select_text_is(context, result, tag, value):
    for elem in result:
        if tag:
            for e in elem.findall(tag):
                if "".join(e.itertext()) == value:
                    yield elem
                    break
        elif "".join(elem.itertext()) == value:
            yield elem


def select_text_is_not(context, result, tag, value):
    for elem in result:
        if tag:
            for e in elem.iterfind(tag):
                if "".join(e.itertext()) != value:
                    yield elem
                    break
        elif "".join(elem.itertext()) != value:
            yield elem


def select_index(context, result, index, _):
    parent_map = get_parent_map(context)
    for elem in result:
        parent = parent_map.get(elem)
        if parent is None:
            continue
        # FIXME: what if the selector is "*" ?
        elems = list(parent.findall(elem.tag))
        if -len(elems) <= index < len(elems) and elems[index] is elem:
            yield elem


class _Tokens:
    def __init__(self, tokens):
        self.tokens = tokens
        self.at = 0

    def next(self):
        """The next token, None after the last"""
        if self.at >= len(self.tokens):
            return None
        self.at += 1
        return self.tokens[self.at - 1]


def prepare_child(tokens, token, steps):
    tag = token[1]
    if _is_wildcard_tag(tag):
        steps.append((select_children, None, None))
        steps.append((select_tag, tag, None))
    else:
        if tag[:2] == '{}':
            tag = tag[2:]  # '{}tag' == 'tag'
        steps.append((select_child, tag, None))
    return True


def prepare_descendant(tokens, token, steps):
    token = tokens.next()
    if token is None:
        return False
    if token[0] == "*":
        tag = "*"
    elif not token[0]:
        tag = token[1]
    else:
        raise SyntaxError("invalid descendant")
    if _is_wildcard_tag(tag):
        steps.append((select_descendant, None, None))
        steps.append((select_tag, tag, None))
    else:
        if tag[:2] == '{}':
            tag = tag[2:]  # '{}tag' == 'tag'
        steps.append((select_descendant, tag, None))
    return True


def prepare_predicate(tokens, token, steps):
    # FIXME: replace with real parser!!! refs:
    # http://javascript.crockford.com/tdop/tdop.html
    signs: list[str] = []
    predicate: list[str] = []
    while 1:
        token = tokens.next()
        if token is None:
            return False
        kind = token[0]
        value = token[1]
        if kind == "]":
            break
        if kind == '' and value == '':
            # ignore whitespace
            continue
        if kind and kind[:1] in "'\"":
            value = kind[1:-1]
            kind = "'"
        signs.append(str(kind) if kind else "-")
        predicate.append(str(value))
    signature = "".join(signs)
    # use signature to determine predicate type
    if signature == "@-":
        # [@attribute] predicate
        steps.append((select_attribute, predicate[1], None))
        return True
    if signature == "@-='":
        # [@attribute='value']
        steps.append((select_attribute_is, predicate[1], predicate[-1]))
        return True
    if signature == "@-!='":
        # [@attribute!='value']
        steps.append((select_attribute_is_not, predicate[1], predicate[-1]))
        return True
    if signature == "-" and not re.match(r"\-?\d+$", predicate[0]):
        # [tag]
        steps.append((select_with, predicate[0], None))
        return True
    if signature == ".='" or signature == ".!='" or (
            (signature == "-='" or signature == "-!='")
            and not re.match(r"\-?\d+$", predicate[0])):
        # [.='value'] or [tag='value'] or [.!='value'] or [tag!='value']
        steps.append((select_text_is_not if '!=' in signature else select_text_is, predicate[0], predicate[-1]))
        return True
    if signature == "-" or signature == "-()" or signature == "-()-":
        # [index] or [last()] or [last()-index]
        if signature == "-":
            # [index]
            index = int(predicate[0]) - 1
            if index < 0:
                raise SyntaxError("XPath position >= 1 expected")
        else:
            if predicate[0] != "last":
                raise SyntaxError("unsupported function")
            if signature == "-()-":
                try:
                    index = int(predicate[2]) - 1
                except ValueError:
                    raise SyntaxError("unsupported expression")
                if index > -2:
                    raise SyntaxError("XPath offset from last() must be negative")
            else:
                index = -1
        steps.append((select_index, index, None))
        return True
    raise SyntaxError("invalid predicate")


def prepare(tokens, token, steps):
    """Adds what [token] begins to the steps; False where the path ends within it"""
    kind = token[0]
    if kind == "":
        return prepare_child(tokens, token, steps)
    if kind == "*":
        steps.append((select_children, None, None))
        return True
    if kind == ".":
        steps.append((select_self, None, None))
        return True
    if kind == "..":
        steps.append((select_parent, None, None))
        return True
    if kind == "//":
        return prepare_descendant(tokens, token, steps)
    if kind == "[":
        return prepare_predicate(tokens, token, steps)
    raise KeyError(kind)


def compiled(path, namespaces):
    if path[:1] == "/":
        raise SyntaxError("cannot use absolute path on element")
    tokens = _Tokens(list(xpath_tokenizer(path, namespaces)))
    steps = []
    token = tokens.next()
    if token is None:
        return None
    while token is not None:
        if not prepare(tokens, token, steps):
            raise SyntaxError("invalid path")
        token = tokens.next()
        if token is not None and token[0] == "/":
            token = tokens.next()
    return steps


_cache = {}

class _SelectorContext:
    def __init__(self, root):
        self.root = root
        self.parent_map = None

# --------------------------------------------------------------------

##
# Generate all matching objects.

def iterfind(elem, path, namespaces=None):
    # compile selector pattern
    if path[-1:] == "/":
        path = path + "*" # implicit all (FIXME: keep this?)

    cache_key = (path,)
    if namespaces:
        cache_key += tuple(sorted(namespaces.items()))

    steps = _cache.get(cache_key)
    if steps is None:
        if len(_cache) > 100:
            _cache.clear()
        steps = compiled(path, namespaces)
        if steps is None:
            return iter([])
        _cache[cache_key] = steps
    # execute selector pattern
    result = [elem]
    context = _SelectorContext(elem)
    for select, a, b in steps:
        result = select(context, result, a, b)
    return result

##
# Find first matching object.

def find(elem, path, namespaces=None):
    return next(iterfind(elem, path, namespaces), None)

##
# Find all matching objects.

def findall(elem, path, namespaces=None):
    return list(iterfind(elem, path, namespaces))

##
# Find text for first matching object.

def findtext(elem, path, default=None, namespaces=None):
    try:
        elem = next(iterfind(elem, path, namespaces))
        if elem.text is None:
            return ""
        return elem.text
    except StopIteration:
        return default

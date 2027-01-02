# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The library's functions of texts and of data, given what CPython takes, by python mode: tuples and other iterables for lists, ints for texts
(configparser, urlencode)."""
import argparse
import base64
import binascii
import calendar
import configparser
import contextlib
import copy
import csv
import difflib
import fnmatch
import getopt
import graphlib
import hashlib
import html
import html.parser
import io
import ipaddress
import json
import os
import pathlib
import pprint
import re
import shlex
import string
import textwrap
import tomllib
import types
import urllib.parse
import zlib
from json import loads as J


def csv_1():
    f = io.StringIO()
    w = csv.writer(f)
    row = [1, 2, 3]
    w.writerow(row)
    w.writerows([row, row])
    print(repr(f.getvalue()))


def csv_2():
    f = io.StringIO()
    w = csv.writer(f)
    w.writerow((1, 'a', 2.5))
    print(repr(f.getvalue()))


def csv_3():
    f = io.StringIO()
    n = ('a', 'b')
    w = csv.DictWriter(f, n)
    w.writeheader()
    w.writerow({'a': 1, 'b': 2})
    print(repr(f.getvalue()))


def csv_4():
    f = io.StringIO()
    n = ['a', 'b']
    w = csv.DictWriter(f, n)
    d = {'a': 1, 'b': 2}
    w.writerow(d)
    print(repr(f.getvalue()))


def csv_5():
    x = ('a,b', 'c,d')
    print(list(csv.reader(x)))


def json_1():
    x = [1, 2, 3]
    print(json.dumps(x), json.dumps({'a': x}))


def json_2():
    x = {1: 'a', 2: 'b'}
    print(json.dumps(x))


def json_3():
    x = (1, 2.5, None, True)
    print(json.dumps(x))


def json_4():
    print(json.dumps({'b': 1, 'a': [1, 2]}, sort_keys=True, separators=(',', ':'), indent=2))


def os_1():
    x = ['/a/b', '/a/c']
    print(os.path.commonprefix(x), os.path.commonpath(x))


def os_2():
    x = ('/a/b', '/a/c')
    print(os.path.commonpath(x))


def shlex_1():
    x = ('a b', 'c')
    print(shlex.join(x))


def getopt_1():
    x = ['-a', '1', 'r']
    print(getopt.getopt(x, 'a:'))


def getopt_2():
    x = ['--foo', 'r']
    print(getopt.getopt(x, '', ('foo', 'bar')))


def configparser_1():
    c = configparser.ConfigParser()
    c.read_dict({'a': {'x': '1'}})
    print(c['a']['x'])


def configparser_2():
    c = configparser.ConfigParser()
    d = {'a': {'x': 1}}
    c.read_dict(d)
    print(c['a']['x'])


def configparser_3():
    c = configparser.ConfigParser(defaults={'q': '1'})
    c.add_section('s')
    print(c.get('s', 'q'))


def configparser_4():
    c = configparser.ConfigParser()
    print(c.read(('nofile', 'nofile2')))


def string_1():
    print(string.Template('$a $b').substitute({'a': 1, 'b': 'z'}))


def string_2():
    d = {'a': 1}
    print(string.Template('$a $b').safe_substitute(d, b=2.5))


def textwrap_1():
    print(textwrap.fill('aaa bbb ccc', 7), textwrap.shorten('aaa bbb ccc', 8))


def re_1():
    print(re.sub('a', lambda m: 'b', 'aa'), re.split(',', 'a,b'), re.escape('a.b'))


def difflib_1():
    a = ['a', 'b']
    b = ('a', 'c')
    print(list(difflib.unified_diff(a, b)))


def difflib_2():
    a = ('appel', 'apple')
    print(difflib.get_close_matches('appl', a))


def urllib_1():
    d = {'a': 1, 'b': 'x'}
    print(urllib.parse.urlencode(d))


def urllib_2():
    d = [('a', 1), ('b', 2)]
    print(urllib.parse.urlencode(d))


def urllib_3():
    d = {'a': [1, 2]}
    print(urllib.parse.urlencode(d, doseq=True))


def urllib_4():
    t = ('http', 'a.b', '/c', '', '', '')
    print(urllib.parse.urlunparse(t))


def urllib_5():
    t = ['http', 'a.b', '/c', '', '']
    print(urllib.parse.urlunsplit(t))


def argparse_1():
    p = argparse.ArgumentParser()
    p.add_argument('-n', type=int, choices=(1, 2))
    print(p.parse_args(('-n', '1')).n)


def argparse_2():
    p = argparse.ArgumentParser()
    p.add_argument('-n', type=int, choices=[1, 2], default=2)
    x: list[str] = []
    print(p.parse_args(x).n)


def pathlib_1():
    x = ('a', 'b')
    print(pathlib.Path(*x), pathlib.Path('a').joinpath('b', 'c'))


def io_1():
    f = io.StringIO()
    x = ('a', 'b')
    f.writelines(x)
    print(f.getvalue())


def io_2():
    f = io.BytesIO()
    f.write(bytearray(b'a'))
    f.writelines([b'b', b'c'])
    print(f.getvalue())


def hashlib_1():
    print(hashlib.sha256(bytearray(b'a')).hexdigest()[:8], hashlib.md5(b'a').hexdigest()[:8])


def base64_1():
    print(base64.b64encode(bytearray(b'a')), binascii.hexlify(b'a'))


def zlib_1():
    print(zlib.crc32(bytearray(b'a')), zlib.decompress(zlib.compress(b'a')))


def copy_1():
    x = [1, [2, 3]]
    print(copy.deepcopy(x), copy.copy((1, 2)))


def pprint_1():
    x = {'a': [1, 2]}
    pprint.pprint(x)
    print(pprint.pformat((1, 2)))


def graphlib_1():
    g = {'a': ['b'], 'b': ['c']}
    print(list(graphlib.TopologicalSorter(g).static_order()))


def graphlib_2():
    g = {'a': {'b'}, 'b': {'c'}}
    print(list(graphlib.TopologicalSorter(g).static_order()))


def fnmatch_1():
    x = ('a.py', 'b.c')
    print(fnmatch.filter(x, '*.py'))


def html_1():
    print(html.escape('<a>'), html.unescape('&lt;'))


def types_1():
    x = types.SimpleNamespace(a=1)
    print(x)


def types_2():
    d = {'a': 1}
    print(types.MappingProxyType(d)['a'])


def tomllib_1():
    print(tomllib.loads('a = 1'))


def getopt_3():
    print(getopt.getopt(['-a', '1', 'r'], 'a:'), getopt.getopt(('-a', '1', 'r'), 'a:'), getopt.gnu_getopt(('x', '-a', '1', 'r'), 'a:'))


def getopt_4():
    x = J('["-a", "1", "--foo=2", "r"]')
    print(getopt.getopt(x, 'a:', J('["foo="]')), getopt.gnu_getopt(x, 'a:', ('foo=',)), getopt.getopt(x, 'a:', 'foo='))


def getopt_5():
    print(getopt.getopt((), ''), getopt.getopt([], '', []), getopt.getopt(args=['-a'], shortopts='a'))


def getopt_6():
    print(getopt.getopt(['-z'], 'a'))


def getopt_7():
    print(getopt.getopt(['--fo'], '', ['foo=', 'fob']))


def configparser_5():
    c = configparser.ConfigParser()
    c.read_dict({'a': {'x': 1, 'y': 'z', 'q': 2.5, 'b': True}, 'b': {}})
    print(c['a']['x'], dict(c['a']), c.getint('a', 'x'), c.getfloat('a', 'q'), c.sections())


def configparser_6():
    c = configparser.ConfigParser()
    c.read_dict(J('{"a": {"x": 1}, "b": {"y": "v"}}'))
    print(c.items('a'), c.items('b'))


def configparser_7():
    c = configparser.ConfigParser(defaults={'q': 1, 'w': 'v'})
    c.add_section('s')
    print(c.get('s', 'q'), c.defaults())


def configparser_8():
    c = configparser.ConfigParser()
    print(c.read(['nofile']), c.read('nofile'), c.read(('n1', 'n2')), c.read((x for x in ['n'])))
    c.read_file(['[a]\n', 'x=1\n'])
    c.read_file(('[b]\n', 'x=1\n'))
    print(c.sections())


def configparser_9():
    c = configparser.ConfigParser()
    print(c.read(pathlib.Path('nofile')), c.read([pathlib.Path('nofile'), 'x']))


def configparser_10():
    c = configparser.ConfigParser()
    c.read_dict({1: {2: 3}})
    print(c.sections(), c.items('1'))


def configparser_11():
    c = configparser.ConfigParser()
    c.read_dict([('a', {'x': 1}), ('a', {'y': 1})])


def configparser_12():
    c = configparser.ConfigParser()
    c.add_section('s')
    c.set('s', 'a', 1)


def configparser_13():
    c = configparser.RawConfigParser()
    c.read_dict({'a': {'x': 1, 'y': '%(x)s'}})
    print(dict(c['a']))
    d = configparser.ConfigParser()
    d.read_dict(c)
    print(d['a']['y'], d['a'].getint('x'), d['a'].get('n', 4))


def urllib_6():
    print(urllib.parse.urlencode({'a': 1, 'b': 'x y'}), urllib.parse.urlencode([('a', 1), ('b', 2.5)]), urllib.parse.urlencode((('a', 1), ('a', 'é'))), urllib.parse.urlencode({'a': [1, 2]}, doseq=True), urllib.parse.urlencode({'a': [1, 2]}))


def urllib_7():
    print(urllib.parse.urlencode(J('{"a": 1, "b": null}')), urllib.parse.urlencode({'a': b'x y', 1: True}), urllib.parse.urlencode({'a': 'x y'}, quote_via=urllib.parse.quote), urllib.parse.urlencode({'a': '/'}, safe='/'))


def urllib_8():
    print(urllib.parse.urlencode('ab'))


def urllib_9():
    t = ('http', 'a.b', '/c', '', 'q', '')
    print(urllib.parse.urlunparse(t), urllib.parse.urlunparse(list(t)), urllib.parse.urlunsplit(('http', 'a.b', '/c', 'q', 'f')), urllib.parse.urlunsplit(['http', 'a.b', '/c', '', '']))


def urllib_10():
    p = urllib.parse.urlparse('http://u@h:80/p;x?q=1#f')
    print(urllib.parse.urlunparse(p), urllib.parse.urlunparse(p._replace(path='/z')), urllib.parse.urlunsplit(urllib.parse.urlsplit('http://h/p?q')), p.port)


def urllib_11():
    print(urllib.parse.urlunparse(('a', 'b')))


def string_3():
    print(string.Template('$a ${b}').substitute({'a': 1}, b=2.5), string.Template('$a $z').safe_substitute(a=[1]), string.capwords('ab cd'), string.Formatter().format('{} {x}', 1, x=2))


def os_3():
    print(os.path.commonpath(['/a/b', '/a/c']), os.path.commonpath(('/a/b',)), os.path.commonprefix(('ab', 'ac')), os.path.commonprefix([]), os.path.commonpath((x for x in ['/a', '/a/b'])), os.path.join('a', *('b', 'c')))


def fnmatch_2():
    print(fnmatch.filter(('a.py', 'b'), '*.py'), fnmatch.filter({'a.py'}, '*.py'), fnmatch.filter({'a.py': 1}, '*'), fnmatch.filterfalse(['a.py', 'b'], '*.py'))


def textwrap_2():
    print(textwrap.wrap('a b c d', 3), textwrap.fill('a b c d', width=3), textwrap.indent('a\nb', ' '), textwrap.dedent(' a\n b'))


def json_5():
    print(json.dumps([1, 2.0, True]), json.dumps({1: 2, 1.5: 3, True: 4}), json.dumps({'a': (1, 2)}, indent=1), json.loads('[1, 2.0]'), json.dumps([1], separators=(',', ':')), json.dumps([1], separators=[',', ':']))


def csv_6():
    f = io.StringIO()
    w = csv.writer(f)
    w.writerow([1, 2.0, True, None])
    w.writerow(range(3))
    w.writerows(((1, 2), [3]))
    w.writerow({1: 2})
    d = csv.DictWriter(f, ['a', 'b'], restval=0)
    d.writeheader()
    d.writerows([{'a': 1}, {'b': 2.5}])
    print(repr(f.getvalue()))


def difflib_3():
    s = difflib.SequenceMatcher(None, [1, 2, 3], (1, 3))
    print(s.ratio(), s.get_opcodes(), difflib.get_close_matches('ab', ['abc', 'x'], n=1, cutoff=0), list(difflib.ndiff(['a'], ('b',))))


def graphlib_3():
    t = graphlib.TopologicalSorter({1: [2], 2: (3,)})
    print(list(t.static_order()))
    t = graphlib.TopologicalSorter()
    t.add(1, 2.5, 'a')
    print(len(list(t.static_order())))


def html_2():
    p = html.parser.HTMLParser()
    p.feed('<a b=1>')
    print(p.getpos(), p.get_starttag_text())


def shlex_2():
    print(shlex.join(['a b', 'c']), shlex.split("a 'b c'"), list(shlex.shlex('a b')))


def calendar_1():
    print(calendar.timegm((2024, 1, 1, 0, 0, 0)), calendar.weekday(2024, 1, True), calendar.TextCalendar(0).formatweek([(1, 0), (2, 1)], 2))


def ipaddress_1():
    print(ipaddress.ip_address(1), ipaddress.IPv4Address(b'\x01\x02\x03\x04'), ipaddress.ip_address(1) + 1)


def textwrap_3():
    pprint.pprint([1, 2.5, (3,)], width=5)
    pprint.pp({'b': 1, 'a': {2}})
    print(textwrap.shorten('a b c', 4, placeholder='.'))


def hashlib_2():
    print(hashlib.pbkdf2_hmac('sha256', b'a', b'b', 1).hex()[:8], hashlib.new('md5', b'a').hexdigest()[:4])


def argparse_3():
    p = argparse.ArgumentParser()
    p.add_argument('-x', type=float, default=1)
    p.add_argument('-n', nargs=2, type=int)
    p.add_argument('-c', choices=(1, 2), type=int)
    print(p.parse_args(['-n', '1', '2']), p.parse_args(('-x', '2')), p.parse_known_args(['z'])[1])


def re_2():
    print(re.sub('a', 'b', 'aaa', count=True), re.split('a', 'xaxa', maxsplit=1), re.compile('a').sub('b', 'aa', 1), re.match('(a)(b)?', 'a').groups(0), re.search('b', 'ab').span())


def tomllib_2():
    print(tomllib.loads('a = [1, 2.0]\nb = 1'), tomllib.load(io.BytesIO(b'a = 1')))


def base64_2():
    print(base64.b85encode(b'abc'), base64.b64encode(b'a', altchars=b'-_'), base64.b32encode(b'a'))


def contextlib_1():
    f = io.StringIO()


def attempt(f):
    print("--", f.__name__)
    try:
        f()
    except Exception as e:
        print(type(e).__name__, e)


for f in [csv_1, csv_2, csv_3, csv_4, csv_5, json_1, json_2, json_3, json_4, os_1, os_2, shlex_1, getopt_1, getopt_2,
          configparser_1, configparser_2, configparser_3, configparser_4, string_1, string_2, textwrap_1, re_1,
          difflib_1, difflib_2, urllib_1, urllib_2, urllib_3, urllib_4, urllib_5, argparse_1, argparse_2, pathlib_1,
          io_1, io_2, hashlib_1, base64_1, zlib_1, copy_1, pprint_1, graphlib_1, graphlib_2, fnmatch_1, html_1,
          types_1, types_2, tomllib_1, getopt_3, getopt_4, getopt_5, getopt_6, getopt_7, configparser_5,
          configparser_6, configparser_7, configparser_8, configparser_9, configparser_10, configparser_11,
          configparser_12, configparser_13, urllib_6, urllib_7, urllib_8, urllib_9, urllib_10, urllib_11, string_3,
          os_3, fnmatch_2, textwrap_2, json_5, csv_6, difflib_3, graphlib_3, html_2, shlex_2, calendar_1, ipaddress_1,
          textwrap_3, hashlib_2, argparse_3, re_2, tomllib_2, base64_2, contextlib_1]:
    attempt(f)

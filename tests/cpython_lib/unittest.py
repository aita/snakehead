# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The part of unittest that CPython's tests of the ported modules use, as dynamic code: the
assertions of TestCase. tests/cpython_lib_test.py puts it beside a test program, which calls each
test method itself (dynamic code has no list of a class's methods)."""


class SkipTest(Exception):
    pass


class StringIO:
    """io.StringIO, as far as the tests write into one and read it"""

    def __init__(self, text=""):
        self.text = text
        self.pos = 0

    def write(self, s):
        self.text += s
        return len(s)

    def getvalue(self):
        return self.text

    def read(self, size=-1):
        rest = self.text[self.pos:] if size < 0 else self.text[self.pos:self.pos + size]
        self.pos += len(rest)
        return rest

    def readline(self):
        end = self.text.find("\n", self.pos)
        line = self.text[self.pos:] if end < 0 else self.text[self.pos:end + 1]
        self.pos += len(line)
        return line

    def close(self):
        pass

    def seek(self, pos):
        self.pos = pos
        return pos


class _Raises:
    def __init__(self, expected, text):
        self.expected = expected
        self.text = text
        self.exception = None

    def __enter__(self):
        return self

    def __exit__(self, kind, e, tb):
        if e is None:
            raise AssertionError("not raised")
        if not _is_one(e, self.expected):
            return False
        self.exception = e
        if self.text is not None and self.text not in str(e):
            raise AssertionError(repr(self.text) + " not in " + repr(str(e)))
        return True


class _SubTest:
    def __enter__(self):
        return self

    def __exit__(self, kind, e, tb):
        return False


def _is_one(e, expected):
    if isinstance(expected, tuple):
        for x in expected:
            if isinstance(e, x):
                return True
        return False
    return isinstance(e, expected)


def _plain(pattern):
    # a regular expression of the tests that is a text with escapes
    out = ""
    i = 0
    while i < len(pattern):
        c = pattern[i]
        if c == "\\" and i + 1 < len(pattern):
            i += 1
            c = pattern[i]
        elif c in "^$":
            c = ""
        elif c in "*+?[]{}|()" or (c == "." and pattern[i + 1:i + 2] == "*"):
            raise SkipTest("a regular expression: " + pattern)
        out += c
        i += 1
    return out


# what addCleanup() was given: one test a program runs at a time
_cleanups = []


class TestCase:
    def setUp(self):
        pass

    def tearDown(self):
        pass

    def addCleanup(self, f, *args, **kwargs):
        _cleanups.append((f, args))

    def doCleanups(self):
        while _cleanups:
            f, args = _cleanups.pop()
            f(*args)

    def fail(self, msg=None):
        raise AssertionError(msg)

    def skipTest(self, reason):
        raise SkipTest(reason)

    def subTest(self, msg=None, **params):
        return _SubTest()

    def assertTrue(self, x, msg=None):
        if not x:
            raise AssertionError(repr(x) + " is not true")

    def assertFalse(self, x, msg=None):
        if x:
            raise AssertionError(repr(x) + " is not false")

    def assertCountEqual(self, a, b, msg=None):
        rest = list(b)
        for x in a:
            if x not in rest:
                raise AssertionError(repr(x) + " not found in " + repr(b))
            rest.remove(x)
        if rest:
            raise AssertionError(repr(rest) + " not found in " + repr(a))

    def assertEqual(self, a, b, msg=None):
        if not a == b:
            raise AssertionError(repr(a) + " != " + repr(b))

    def assertNotEqual(self, a, b, msg=None):
        if not a != b:
            raise AssertionError(repr(a) + " == " + repr(b))

    def assertListEqual(self, a, b, msg=None):
        self.assertEqual(a, b)

    def assertTupleEqual(self, a, b, msg=None):
        self.assertEqual(a, b)

    def assertDictEqual(self, a, b, msg=None):
        self.assertEqual(a, b)

    def assertSequenceEqual(self, a, b, msg=None):
        self.assertEqual(list(a), list(b))

    def assertMultiLineEqual(self, a, b, msg=None):
        self.assertEqual(a, b)

    def assertIs(self, a, b, msg=None):
        if a is not b:
            raise AssertionError(repr(a) + " is not " + repr(b))

    def assertIsNot(self, a, b, msg=None):
        if a is b:
            raise AssertionError("unexpectedly identical: " + repr(a))

    def assertIsNone(self, a, msg=None):
        if a is not None:
            raise AssertionError(repr(a) + " is not None")

    def assertIsNotNone(self, a, msg=None):
        if a is None:
            raise AssertionError("unexpectedly None")

    def assertIn(self, a, b, msg=None):
        if a not in b:
            raise AssertionError(repr(a) + " not found in " + repr(b))

    def assertNotIn(self, a, b, msg=None):
        if a in b:
            raise AssertionError(repr(a) + " unexpectedly found in " + repr(b))

    def assertLess(self, a, b, msg=None):
        if not a < b:
            raise AssertionError(repr(a) + " not less than " + repr(b))

    def assertLessEqual(self, a, b, msg=None):
        if not a <= b:
            raise AssertionError(repr(a) + " not less than or equal to " + repr(b))

    def assertGreater(self, a, b, msg=None):
        if not a > b:
            raise AssertionError(repr(a) + " not greater than " + repr(b))

    def assertGreaterEqual(self, a, b, msg=None):
        if not a >= b:
            raise AssertionError(repr(a) + " not greater than or equal to " + repr(b))

    def assertAlmostEqual(self, a, b, places=7, msg=None):
        if a != b and round(abs(a - b), places) != 0:
            raise AssertionError(repr(a) + " != " + repr(b))

    def assertIsInstance(self, a, t, msg=None):
        if not _is_one(a, t):
            raise AssertionError(repr(a) + " is not an instance of " + repr(t))

    def assertNotIsInstance(self, a, t, msg=None):
        if _is_one(a, t):
            raise AssertionError(repr(a) + " is an instance of " + repr(t))

    def assertStartsWith(self, s, prefix, msg=None):
        if not s.startswith(prefix):
            raise AssertionError(repr(s) + " doesn't start with " + repr(prefix))

    def assertEndsWith(self, s, suffix, msg=None):
        if not s.endswith(suffix):
            raise AssertionError(repr(s) + " doesn't end with " + repr(suffix))

    def assertRaises(self, expected, *call, msg=None, **kwargs):
        return self._raises(expected, None, call, kwargs)

    def assertRaisesRegex(self, expected, pattern, *call, msg=None, **kwargs):
        return self._raises(expected, _plain(pattern), call, kwargs)

    def _raises(self, expected, text, call, kwargs):
        context = _Raises(expected, text)
        if not call:
            return context
        with context:
            call[0](*call[1:], **kwargs)
        return None

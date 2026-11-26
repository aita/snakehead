'''Quotes, prefixes, escapes, implicit concatenation, f-strings and docstrings.'''


def strings() -> None:
    '''   Leading and trailing spaces in the docstring.   '''
    a = 'single'
    b = "double"
    c = 'it\'s'
    d = "say \"hi\""
    e = 'say "hi"'
    f = 'mixed \' and "'
    g = u'unicode prefix'
    h = R'raw \d'
    i = r'raw with " quote'
    j = B'bytes'
    k = Rb'raw bytes'
    l = '\xAB é é \x41'
    m = 'tab\tnewline\n'
    n = ''
    o = '''triple single'''
    p = """triple with "quotes" inside"""
    q = 'implicit' ' concatenation'
    r = ('implicitly '
         'concatenated over lines')
    s = ("a long implicitly concatenated string that does not fit on one line at all, "
         "so it stays split across lines")
    t = F'{a}'
    u = f'{a!r} and {b:>10} and {c!s:^{width}}'
    v = f"{a['key']}"
    w = f'{a["key"]}'
    x = f'{a+b} {  c  } {d(e,f)}'
    y = f'''triple {a}'''
    z = f'{{escaped}} {a}'
    multi = """first line
    second line
"""
    print(a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w, x, y, z, multi)


def docstring_multiline() -> None:
    """
        Indented more than the code.
          Even more.
    """


def docstring_ends_with_quote() -> None:
    '''Ends with a quote"'''


def docstring_summary() -> None:
    """Summary line.

    Details after a blank line.
    """

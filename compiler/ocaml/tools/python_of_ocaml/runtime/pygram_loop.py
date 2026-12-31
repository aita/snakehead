

# SPDX-License-Identifier: MIT
# Not of polypact's: python_of_ocaml writes this after its copy of the generated parser (--copy NAME=FILE+FILE), whose
# names it uses.


class _Probe(Value):
    """A value of no symbol's"""


def _gives_back(p: int) -> bool:
    """Whether a production is of one symbol and gives its value as it is, whatever it is: most reductions of an
    expression are of these. (An action that looks at the value refuses this one.)"""
    if _PROD_LEN[p] != 1:
        return False
    try:
        return isinstance(_ACTION_FNS[p]([_Probe()], [NO_LOC], NO_LOC, Externs()), _Probe)
    except Exception:
        return False


_PICKS = [_gives_back(p) for p in range(len(_PROD_LEN))]


def _parse_lightly(tokens: list[Token], state: int, max_depth: int) -> Value:
    """_parse, over the same tables. A reduction gives the action its values and
    places in the same two lists each time, which no action keeps, and a right-hand side of one symbol keeps its place."""
    externs = Externs()
    states = [state]
    values = [Value()]
    locs = [NO_LOC]
    depths = [0]
    given: list[Value] = []
    places: list[Loc] = []
    end = tokens[-1].loc.end if len(tokens) > 0 else START_POS
    eof = Token(0, Value(), Loc(end, end), "")
    at = 0
    loc = NO_LOC
    try:
        while True:
            if state >= _REDUCING:
                p = _REDUCE[state - _REDUCING]
            else:
                tok = tokens[at] if at < len(tokens) else eof
                kind = tok.kind
                if kind < 0 or kind >= len(_TERM_NAMES):
                    raise ParseError(SyntaxErrorInfo(tok.loc, f"unknown token kind {kind}", [], _py_repr(tok.text)))
                if kind == 1:
                    found = tok.value
                    raise ParseError(found.v if isinstance(found, V_SyntaxErrorInfo) else SyntaxErrorInfo(tok.loc, "invalid token", [], _py_repr(tok.text)))
                code = _ACTIONS[_ACTION_ROW[state]].get(kind, _NO_ACTION)
                if code == _NO_ACTION:
                    raise ParseError(_syntax_error(states, locs, tok))
                if code >= 0:
                    state = code
                    states.append(state)
                    values.append(tok.value)
                    locs.append(tok.loc)
                    depths.append(0)
                    at += 1
                    continue
                if code == -1:
                    return values[-1]
                p = -code - 2
            if _PICKS[p]:
                depth = _PROD_LEVELS[p]
                if len(_PROD_NESTED[p]) > 0:
                    depth += depths[-1]
                if depth <= max_depth:
                    state = _GOTOS[_GOTO_ROW[states[-2]]][_PROD_LHS[p]]
                    states[-1] = state
                    depths[-1] = depth
                    continue
            n = _PROD_LEN[p]
            size = len(states)
            base = size - n
            if n == 1:
                loc = locs[base]
            elif n > 0:
                last = locs[size - 1].end
                loc = Loc(last, last)
                for i in range(base, size):
                    of = locs[i]
                    if of.start != of.end:
                        loc = Loc(of.start, last)
                        break
            else:
                last = locs[size - 1].end
                loc = Loc(last, last)
            depth = 0
            for k in _PROD_NESTED[p]:
                depth = max(depth, depths[k])
            depth += _PROD_LEVELS[p]
            if depth > max_depth:
                raise ParseError(SyntaxErrorInfo(loc, f"nested too deeply: more than {max_depth} levels", [], ""))
            given.clear()
            places.clear()
            for i in range(base, size):
                given.append(values[i])
                places.append(locs[i])
            value = _ACTION_FNS[p](given, places, loc, externs)
            del states[base:], values[base:], locs[base:], depths[base:]
            state = _GOTOS[_GOTO_ROW[states[-1]]][_PROD_LHS[p]]
            states.append(state)
            values.append(value)
            locs.append(loc)
            depths.append(depth)
    except ActionError as e:
        raise ParseError(SyntaxErrorInfo(loc, e.message, [], "")) from None
    except _ActionError as e:
        raise ParseError(SyntaxErrorInfo(e.loc, e.message, [], "")) from None


def file_input_of(tokens: list[Token], max_depth: int) -> list[Stmt]:
    """parse_file_input_tokens, by _parse_lightly"""
    return _p_get_list_Stmt(_parse_lightly(tokens, 0, max_depth))


def expr_input_of(tokens: list[Token], max_depth: int) -> Expr:
    """parse_expr_input_tokens, by _parse_lightly"""
    return _p_get_Expr(_parse_lightly(tokens, 1, max_depth))

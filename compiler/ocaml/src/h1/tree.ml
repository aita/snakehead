(* SPDX-License-Identifier: MIT *)
(* H1: the HIR before its types (docs/design/hir-check.md). The checker of bodies (Check, Narrow and what they call) reads it, and
   makes Hir of it. Lower makes it from the syntax tree; another front end can make it too, so nothing is meant by which
   node it is, by a table beside the tree, or by how a made name is spelled.

   It is a tree of its own beside Hir, whose nodes are chosen by the operands' types (Arith, Operator, a call of the runtime's), so
   that none of them stands for an operation whose types are not known. What it says that the syntax tree does not:
   - what each name is, by the scopes alone ([where]);
   - the four comprehensions are one node, of a kind.

   Types in it:
   - a hint (a parameter's, a variable's, a result's; a type parameter's bound; a class's base) is in the language of types: [hint], the syntax
     tree's expression, which Types reads.
   - a type written where a value stands (`Box[int](x)`, `cast(T, x)`, `isinstance(x, T)`, `except E`, a pattern's class) is an
     expression as any other. Only the checker knows that it is a type, from what the names in it stand for; it then reads it as
     [as_hint] gives it, which depends on the expression alone.

   Literals, operators, places and parameters are the syntax tree's own, by their names here too: a module that reads this tree
   names it A, as one that reads the syntax tree does, and most of a function's text is the same for both. *)

module S = Syntax.Ast

type loc = S.loc = { line : int; col : int; end_line : int; end_col : int }

type constant = S.constant =
  | Int of string
  | Float of float * string
  | Imag of float
  | Str of string
  | Bytes of string
  | Bool of bool
  | None_
  | Ellipsis

type boolop = S.boolop = And | Or
type binop = S.binop = Add | Sub | Mult | MatMult | Div | Mod | Pow | LShift | RShift | BitOr | BitXor | BitAnd | FloorDiv
type unaryop = S.unaryop = Invert | Not | UAdd | USub
type cmpop = S.cmpop = Eq | NotEq | Lt | LtE | Gt | GtE | Is | IsNot | In | NotIn

type hint = S.expr
type arg = S.arg = { name : string; annotation : hint option; aloc : loc }
type type_param = S.type_param = { tname : string; tbound : hint option; tloc : loc }
type alias = S.alias = { aname : string; asname : string option; alias_loc : loc }

(* What a name is, by the scopes around it. The checker does not go by it yet: it looks the name up. *)
type where =
  | Local
  | Outer  (** an enclosing function's *)
  | Module
  | Builtin  (** a built-in's, or nobody's *)
  | Made  (** not said (the checker wrote it itself): found when it is read *)

type kind = [ `List | `Set | `Dict | `Gen ]

type expr = { desc : expr_desc; loc : loc }

and expr_desc =
  | BoolOp of boolop * expr list
  | NamedExpr of expr * expr
  | BinOp of expr * binop * expr
  | UnaryOp of unaryop * expr
  | Lambda of arguments * expr
  | IfExp of expr * expr * expr  (** test, body, orelse *)
  | Dict of expr option list * expr list
  | Set of expr list
  | Comp of kind * expr list * comprehension list  (** the element (a dict's key and value) *)
  | Yield of expr option
  | YieldFrom of expr
  | Await of expr
  | Compare of expr * cmpop list * expr list
  | Call of expr * expr list * keyword list
  | FormattedValue of expr * int * expr option  (** value, conversion, format spec *)
  | JoinedStr of expr list
  | Constant of constant
  | Attribute of expr * string
  | Subscript of expr * expr
  | Starred of expr
  | Name of string * where
  | List of expr list
  | Tuple of expr list
  | Slice of expr option * expr option * expr option

and comprehension = { target : expr; iter : expr; ifs : expr list }
and keyword = { arg : string option; value : expr; kloc : loc }

and arguments = {
  posonlyargs : arg list;
  args : arg list;
  vararg : arg option;
  kwonlyargs : arg list;
  kw_defaults : expr option list;
  kwarg : arg option;
  defaults : expr list;
}

type stmt = { s : stmt_desc; sloc : loc }

and stmt_desc =
  | FunctionDef of funcdef
  | ClassDef of classdef
  | Return of expr option
  | Delete of expr list
  | Assign of expr list * expr
  | AugAssign of expr * binop * expr
  | AnnAssign of expr * hint * expr option * bool  (** target, annotation, value, simple *)
  | For of expr * expr * stmt list * stmt list
  | While of expr * stmt list * stmt list
  | If of expr * stmt list * stmt list
  | With of withitem list * stmt list
  | Raise of expr option * expr option
  | Try of stmt list * handler list * stmt list * stmt list
  | Assert of expr * expr option
  | Import of alias list
  | ImportFrom of string option * alias list * int
  | Global of string list  (** (the names say it: this is for the errors of a misplaced one) *)
  | Nonlocal of string list
  | Expr of expr
  | Pass
  | Break
  | Continue
  | Match of expr * match_case list

and match_case = { pattern : pattern; guard : expr option; mbody : stmt list }
and pattern = { p : pattern_desc; ploc : loc }

and pattern_desc =
  | MatchValue of expr  (** a literal (-1, "a"), or a dotted name (Color.RED) *)
  | MatchSingleton of constant  (** None, True, False *)
  | MatchSequence of pattern list  (** [a, b], (a, *rest) *)
  | MatchMapping of expr list * pattern list * string option  (** {"k": p, **rest} *)
  | MatchClass of expr * pattern list * string list * pattern list
      (** Point(p1, x=p2): the class, the positional patterns, the keywords and their patterns *)
  | MatchStar of string option  (** *rest, *_ *)
  | MatchAs of pattern option * string option  (** p as name; a capture (name alone); _ (neither) *)
  | MatchOr of pattern list

and funcdef = {
  fname : string;
  fargs : arguments;
  body : stmt list;
  decorators : expr list;
  returns : hint option;
  type_params : type_param list;  (** def f[T, U](...) *)
  is_async : bool;  (** async def *)
}

and classdef = {
  cname : string;
  bases : hint list;
  keywords : keyword list;
  cbody : stmt list;
  cdecorators : expr list;
  ctype_params : type_param list;  (** class Box[T] *)
}

and withitem = { context_expr : expr; optional_vars : expr option }
and handler = { htype : expr option; hname : string option; hbody : stmt list; hloc : loc }

type module_ = { body : stmt list }

let no_loc = S.no_loc
let type_statement = S.type_statement
let copied = S.copied
let copy_columns = S.copy_columns
let loop_copies = S.loop_copies
let in_loop_copy = S.in_loop_copy
let constant_copy = S.constant_copy
let written = S.written
let written_there = S.written_there
let span = S.span

let mk desc loc = { desc; loc }

(* Whether [e] is the name [n], whatever it is there *)
let is_name n (e : expr) = match e.desc with Name (m, _) -> m = n | _ -> false

(* -- the syntax tree's form of an expression --------------------------------------------------------------------- *)

let rec to_syntax (u : expr) : S.expr =
  let x = to_syntax in
  let xs = List.map x and opt = Option.map x in
  let desc = match u.desc with
    | Constant c -> S.Constant c
    | Name (n, _) -> S.Name n
    | Attribute (b, f) -> S.Attribute (x b, f)
    | Subscript (a, b) -> S.Subscript (x a, x b)
    | Slice (a, b, c) -> S.Slice (opt a, opt b, opt c)
    | Starred a -> S.Starred (x a)
    | BinOp (a, op, b) -> S.BinOp (x a, op, x b)
    | UnaryOp (op, a) -> S.UnaryOp (op, x a)
    | BoolOp (op, l) -> S.BoolOp (op, xs l)
    | Compare (a, ops, l) -> S.Compare (x a, ops, xs l)
    | IfExp (a, b, c) -> S.IfExp (x a, x b, x c)
    | NamedExpr (a, b) -> S.NamedExpr (x a, x b)
    | Call (f, args, kws) -> S.Call (x f, xs args, List.map keyword_to_syntax kws)
    | List l -> S.List (xs l)
    | Tuple l -> S.Tuple (xs l)
    | Set l -> S.Set (xs l)
    | Dict (ks, vs) -> S.Dict (List.map opt ks, xs vs)
    | Comp (kind, elts, gens) -> (
      let gens = List.map (fun (g : comprehension) -> { S.target = x g.target; iter = x g.iter; ifs = xs g.ifs }) gens in
      match (kind, elts) with
      | `List, [ a ] -> S.ListComp (x a, gens)
      | `Set, [ a ] -> S.SetComp (x a, gens)
      | `Gen, [ a ] -> S.GeneratorExp (x a, gens)
      | `Dict, [ a; b ] -> S.DictComp (x a, x b, gens)
      | _ -> invalid_arg "H1.Tree: a comprehension's elements")
    | Lambda (a, body) -> S.Lambda (arguments_to_syntax a, x body)
    | JoinedStr l -> S.JoinedStr (xs l)
    | FormattedValue (a, c, spec) -> S.FormattedValue (x a, c, opt spec)
    | Yield a -> S.Yield (opt a)
    | YieldFrom a -> S.YieldFrom (x a)
    | Await a -> S.Await (x a) in
  { S.desc; loc = u.loc }

and keyword_to_syntax (k : keyword) : S.keyword = { S.arg = k.arg; value = to_syntax k.value; kloc = k.kloc }

and arguments_to_syntax (a : arguments) : S.arguments =
  { S.posonlyargs = a.posonlyargs; args = a.args; vararg = a.vararg; kwonlyargs = a.kwonlyargs; kwarg = a.kwarg;
    kw_defaults = List.map (Option.map to_syntax) a.kw_defaults; defaults = List.map to_syntax a.defaults }

(* A type written where a value stands, in the language of types *)
let as_hint : expr -> hint = to_syntax

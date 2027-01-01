(* SPDX-License-Identifier: MIT *)
(* The syntax tree: the part of Python's grammar the subset needs, shaped like
   CPython's `ast` so that the two can be compared (tests/parser). Columns are
   byte offsets from the start of the line, as in CPython. *)

type loc = { line : int; col : int; end_line : int; end_col : int }

let no_loc = { line = 0; col = 0; end_line = 0; end_col = 0 }

(* `type Name = T` (PEP 695) is held as `Name: TypeAlias = T`, whose annotation has this place *)
let type_statement = { no_loc with line = -1 }

(* A place in the [k]-th copy of code the compiler writes more than once (a decorator's wrapper, once
   for each function it is on: Decorate): the same place, told apart, since much is known by its
   place (a closure, a local whose type its first use gives, a hidden variable). [written]: the
   place in the file, for a message or the text there. *)
let copy_columns = 100_000
let copied k l = if l = no_loc then l else { l with col = l.col + (k * copy_columns); end_col = l.end_col + (k * copy_columns) }
(* (the copies of a loop that is written twice, Typed_loops: above any other's number. What is told of the program,
   a warning, is told of the loop itself) *)
let loop_copies = 9000
(* (the second form of a class of a loaded module, Loaded.moved: no warning either) *)
let second_forms = 7000
let in_second_form l = l.col >= second_forms * copy_columns
let in_loop_copy l = l.col >= loop_copies * copy_columns
(* The numbers of a function's copies for the constants its calls pass (Semantic.Const_params): apart, for copies inside
   one add theirs. Which of them [l] is in, 0 for none; a loop's copy in one is in it too *)
let first_constant_copy = 200 and constant_copies_apart = 50
let constant_copy l = let k = (l.col / copy_columns) mod loop_copies in if k < first_constant_copy then 0 else 1 + ((k - first_constant_copy) / constant_copies_apart)
(* ... and those of a class for what its objects hold (Semantic.Class_copies): between them there is room for the numbers of the copies
   of a method of one, up to those of a loaded module's second forms *)
let class_copy i = 1000 + (i * 600)
let most_class_copies = 10   (* (the class itself, and the numbers 1 to 9) *)
(* [l] without the number of a function's copy, in the copy of the class that it is in *)
let in_class_copy l =
  let k = l.col / copy_columns mod loop_copies in
  if k < first_constant_copy || k >= second_forms then l
  else let own = if k < class_copy 0 then 0 else k - ((k - class_copy 0) mod 600) in
    let back = (k - own) * copy_columns in { l with col = l.col - back; end_col = l.end_col - back }
(* The line of code that the compiler put in the place of a call (Opt.Inline) stands for the whole place: the function
   it is of, the line in it, and the line of the call, which may be such a line itself. It is a number that no file has
   as many lines as; [lines_apart] of them to a call. Lifetime: the process. *)
type taken_in = { callee : string  (** its name in a traceback *); def_line : int; library : bool  (** in no traceback *); from : int  (** the call's line *) }
let first_taken_in = 1_000_000_000 and lines_apart = 4096
let taken_in : (int, taken_in) Hashtbl.t = Hashtbl.create 16
let take_in t =
  let k = Hashtbl.length taken_in in
  Hashtbl.replace taken_in k t;
  fun line -> first_taken_in + (k * lines_apart) + (line - t.def_line)
let taken_from line =
  if line < first_taken_in then None
  else
    let t = Hashtbl.find taken_in ((line - first_taken_in) / lines_apart) in
    Some (t, t.def_line + ((line - first_taken_in) mod lines_apart))
let line_written line = match taken_from line with Some (_, l) -> l | None -> line

let written l =
  { line = line_written l.line; end_line = line_written l.end_line; col = l.col mod copy_columns; end_col = l.end_col mod copy_columns }
(* ... in the copy for a constant that it is in *)
let written_there l =
  let own = match constant_copy l with 0 -> 0 | i -> (first_constant_copy + ((i - 1) * constant_copies_apart)) * copy_columns in
  { l with col = own + (l.col mod copy_columns); end_col = own + (l.end_col mod copy_columns) }

let span a b = { line = a.line; col = a.col; end_line = b.end_line; end_col = b.end_col }

type constant =
  | Int of string  (** the literal as written, without underscores *)
  | Float of float * string  (** the value, and the literal as written *)
  | Imag of float
  | Str of string  (** UTF-8 *)
  | Bytes of string
  | Bool of bool
  | None_
  | Ellipsis

type boolop = And | Or

type binop =
  | Add | Sub | Mult | MatMult | Div | Mod | Pow | LShift | RShift
  | BitOr | BitXor | BitAnd | FloorDiv

type unaryop = Invert | Not | UAdd | USub

type cmpop = Eq | NotEq | Lt | LtE | Gt | GtE | Is | IsNot | In | NotIn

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
  | ListComp of expr * comprehension list
  | SetComp of expr * comprehension list
  | DictComp of expr * expr * comprehension list
  | GeneratorExp of expr * comprehension list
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
  | Name of string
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

and arg = { name : string; annotation : expr option; aloc : loc }

type alias = { aname : string; asname : string option; alias_loc : loc }

type stmt = { s : stmt_desc; sloc : loc }

and stmt_desc =
  | FunctionDef of funcdef
  | ClassDef of classdef
  | Return of expr option
  | Delete of expr list
  | Assign of expr list * expr
  | AugAssign of expr * binop * expr
  | AnnAssign of expr * expr * expr option * bool  (** target, annotation, value, simple *)
  | For of expr * expr * stmt list * stmt list
  | While of expr * stmt list * stmt list
  | If of expr * stmt list * stmt list
  | With of withitem list * stmt list
  | Raise of expr option * expr option
  | Try of stmt list * handler list * stmt list * stmt list
  | Assert of expr * expr option
  | Import of alias list
  | ImportFrom of string option * alias list * int
  | Global of string list
  | Nonlocal of string list
  | Expr of expr
  | Pass
  | Break
  | Continue
  | Match of expr * match_case list

and match_case = { pattern : pattern; guard : expr option; mbody : stmt list }

(* A pattern of a match statement, as CPython's ast has it. *)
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
  returns : expr option;
  type_params : type_param list;  (** def f[T, U](...) *)
  is_async : bool;  (** async def *)
}

and type_param = { tname : string; tbound : expr option; tloc : loc }

and classdef = {
  cname : string;
  bases : expr list;
  keywords : keyword list;
  cbody : stmt list;
  cdecorators : expr list;
  ctype_params : type_param list;  (** class Box[T] *)
}

and withitem = { context_expr : expr; optional_vars : expr option }

and handler = { htype : expr option; hname : string option; hbody : stmt list; hloc : loc }

type module_ = { body : stmt list }

let mk desc loc = { desc; loc }

(* An annotation that is None, or "None" *)
let is_none_type (e : expr) = match e.desc with Constant (None_ | Str "None") -> true | _ -> false

(* `except* T` is a clause whose type is starred, [Starred T] (all clauses of a try, or none): Syntax.Except_star writes it
   as an except *)
let is_star (h : handler) = match h.htype with Some { desc = Starred _; _ } -> true | _ -> false
let star_type (h : handler) = match h.htype with Some { desc = Starred t; _ } -> Some t | t -> t

(* SPDX-License-Identifier: MIT *)
(* TRIAL (docs/design/hir-check.md): the HIR before its types, which the checker of bodies would read in place of
   the syntax tree. It is a tree of its own beside Hir: Hir's nodes are chosen by the operands' types (Arith, Operator,
   a runtime's call), so none of them can stand for an operation whose types are not known.

   What it says that the syntax tree does not:
   - what each name is, by the scopes alone ([where]): a local, an enclosing function's, the module's, a built-in's;
   - the four comprehensions are one node, of a kind;
   - `global` and `nonlocal` are gone: the names say it.
   A hint stays the syntax tree's expression (Syntax.Ast.expr): it is of the language of types, and Types reads it as before.
   Literals, operators and places are the syntax tree's own types.

   Nodes are compared by identity, as the syntax tree's are (a marker, the statement being checked). *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

type where =
  | Local
  | Outer  (** an enclosing function's *)
  | Module
  | Builtin  (** a built-in's, or nobody's *)
  | Made  (** the checker wrote it: found when it is read *)

type kind = [ `List | `Set | `Dict | `Gen ]

type expr = { desc : desc; loc : A.loc; id : int  (** of the trial: to find the syntax tree's node by *) }

and desc =
  | Constant of A.constant
  | Name of string * where
  | Attribute of expr * string
  | Subscript of expr * expr
  | Slice of expr option * expr option * expr option
  | Starred of expr
  | BinOp of expr * A.binop * expr
  | UnaryOp of A.unaryop * expr
  | BoolOp of A.boolop * expr list
  | Compare of expr * A.cmpop list * expr list
  | IfExp of expr * expr * expr
  | NamedExpr of expr * expr
  | Call of expr * expr list * keyword list
  | List of expr list
  | Tuple of expr list
  | Set of expr list
  | Dict of expr option list * expr list
  | Comp of kind * expr list * comprehension list  (** the element (a dict's key and value) *)
  | Lambda of arguments * expr
  | JoinedStr of expr list
  | FormattedValue of expr * int * expr option
  | Yield of expr option
  | YieldFrom of expr
  | Await of expr

and comprehension = { target : expr; iter : expr; ifs : expr list }
and keyword = { arg : string option; value : expr; kloc : A.loc }

and arguments = { ast : A.arguments; defaults : expr list; kw_defaults : expr option list }
(** the parameters, whose hints are the syntax tree's, and their default values *)

type stmt = { s : stmt_desc; sloc : A.loc }

and stmt_desc =
  | Expr of expr
  | Assign of expr list * expr
  | AugAssign of expr * A.binop * expr
  | AnnAssign of expr * A.expr * expr option * bool
  | Return of expr option
  | Delete of expr list
  | If of expr * stmt list * stmt list
  | While of expr * stmt list * stmt list
  | For of expr * expr * stmt list * stmt list
  | With of withitem list * stmt list
  | Raise of expr option * expr option
  | Assert of expr * expr option
  | Try of A.stmt  (** (the trial does not go into it, nor into a match statement or a def: the port asks Check) *)
  | Match of A.stmt
  | FunctionDef of A.stmt
  | ClassDef of A.stmt
  | Import of A.stmt
  | Scope of A.stmt  (** `global`, `nonlocal`: only for the error of a misplaced one *)
  | Pass
  | Break
  | Continue

and withitem = { context_expr : expr; optional_vars : expr option }

let ids = ref 0
let mk desc loc = incr ids; { desc; loc; id = !ids }

(* -- from the syntax tree and back: each node once, so that a node is the same one both ways --------------------- *)

let hash_loc (l : A.loc) = Hashtbl.hash (l.line, l.col, l.end_col)

module Of_a = Ephemeron.K1.Make (struct type t = A.expr let equal = ( == ) let hash (e : A.expr) = hash_loc e.loc end)
module Of_u = Ephemeron.K1.Make (struct type t = expr let equal = ( == ) let hash (e : expr) = e.id end)
module Of_as = Ephemeron.K1.Make (struct type t = A.stmt let equal = ( == ) let hash (s : A.stmt) = hash_loc s.sloc end)
module Of_us = Ephemeron.K1.Make (struct type t = stmt let equal = ( == ) let hash (s : stmt) = Hashtbl.hash s end)

let of_a : expr Of_a.t = Of_a.create 4096
let of_u : A.expr Of_u.t = Of_u.create 4096
let of_as : stmt Of_as.t = Of_as.create 1024
let of_us : A.stmt Of_us.t = Of_us.create 1024

let reset () = Of_a.reset of_a; Of_u.reset of_u; Of_as.reset of_as; Of_us.reset of_us

(* The scopes around a name: the innermost first, then what the module's top binds *)
type scopes = { own : string -> bool; outer : string -> bool; top : string -> bool }

let where scopes n = match scopes with
  | None -> Made
  | Some s -> if s.own n then Local else if s.outer n then Outer else if s.top n then Module else Builtin

let inside names = Option.map (fun s -> { s with own = (fun n -> List.mem n names || s.own n) })

(* a lambda's body: its parameters, then what is around it *)
let in_lambda names = Option.map (fun s -> { s with own = (fun n -> List.mem n names); outer = (fun n -> s.own n || s.outer n) })

let rec expr sc (e : A.expr) : expr =
  match Of_a.find_opt of_a e with
  | Some u -> u
  | None ->
    let u = mk (desc sc e.desc) e.loc in
    if sc <> None then Of_a.replace of_a e u;   (* (one that the checker made may be made very often) *)
    Of_u.replace of_u u e;
    u

and desc sc (d : A.expr_desc) : desc =
  let x = expr sc in
  let xs = List.map x and opt = Option.map x in
  match d with
  | A.Constant c -> Constant c
  | A.Name n -> Name (n, where sc n)
  | A.Attribute (b, f) -> Attribute (x b, f)
  | A.Subscript (a, b) -> Subscript (x a, x b)
  | A.Slice (a, b, c) -> Slice (opt a, opt b, opt c)
  | A.Starred a -> Starred (x a)
  | A.BinOp (a, op, b) -> BinOp (x a, op, x b)
  | A.UnaryOp (op, a) -> UnaryOp (op, x a)
  | A.BoolOp (op, l) -> BoolOp (op, xs l)
  | A.Compare (a, ops, l) -> Compare (x a, ops, xs l)
  | A.IfExp (a, b, c) -> IfExp (x a, x b, x c)
  | A.NamedExpr (a, b) -> NamedExpr (x a, x b)
  | A.Call (f, args, kws) -> Call (x f, xs args, List.map (keyword sc) kws)
  | A.List l -> List (xs l)
  | A.Tuple l -> Tuple (xs l)
  | A.Set l -> Set (xs l)
  | A.Dict (ks, vs) -> Dict (List.map opt ks, xs vs)
  | A.ListComp (a, gens) -> comp sc `List [ a ] gens
  | A.SetComp (a, gens) -> comp sc `Set [ a ] gens
  | A.DictComp (a, b, gens) -> comp sc `Dict [ a; b ] gens
  | A.GeneratorExp (a, gens) -> comp sc `Gen [ a ] gens
  | A.Lambda (args, body) ->
    let names = List.map (fun (a : A.arg) -> a.name) (args.posonlyargs @ args.args @ args.kwonlyargs @ Option.to_list args.vararg @ Option.to_list args.kwarg) in
    Lambda ({ ast = args; defaults = xs args.defaults; kw_defaults = List.map opt args.kw_defaults }, expr (in_lambda names sc) body)
  | A.JoinedStr l -> JoinedStr (xs l)
  | A.FormattedValue (a, c, spec) -> FormattedValue (x a, c, opt spec)
  | A.Yield a -> Yield (opt a)
  | A.YieldFrom a -> YieldFrom (x a)
  | A.Await a -> Await (x a)

(* the first iterable is of the scope around the comprehension *)
and comp sc kind elts (gens : A.comprehension list) =
  let inner = inside (List.concat_map (fun (g : A.comprehension) -> W.target_names g.target) gens) sc in
  let gens = List.mapi (fun i (g : A.comprehension) ->
      { target = expr inner g.target; iter = expr (if i = 0 then sc else inner) g.iter; ifs = List.map (expr inner) g.ifs }) gens in
  Comp (kind, List.map (expr inner) elts, gens)

and keyword sc (k : A.keyword) : keyword = { arg = k.arg; value = expr sc k.value; kloc = k.kloc }

let rec stmt sc (st : A.stmt) : stmt =
  match Of_as.find_opt of_as st with
  | Some u -> u
  | None ->
    let x = expr sc and b = List.map (stmt sc) in
    let xs = List.map x and opt = Option.map x in
    let s = match st.s with
      | A.Expr e -> Expr (x e)
      | A.Assign (ts, v) -> Assign (xs ts, x v)
      | A.AugAssign (t, op, v) -> AugAssign (x t, op, x v)
      | A.AnnAssign (t, a, v, simple) -> AnnAssign (x t, a, opt v, simple)
      | A.Return v -> Return (opt v)
      | A.Delete ts -> Delete (xs ts)
      | A.If (c, y, n) -> If (x c, b y, b n)
      | A.While (c, y, n) -> While (x c, b y, b n)
      | A.For (t, it, y, n) -> For (x t, x it, b y, b n)
      | A.With (items, y) ->
        With (List.map (fun (i : A.withitem) -> { context_expr = x i.context_expr; optional_vars = opt i.optional_vars }) items, b y)
      | A.Raise (e, c) -> Raise (opt e, opt c)
      | A.Assert (t, m) -> Assert (x t, opt m)
      | A.Try (y, hs, n, f) ->
        ignore (b y); List.iter (fun (h : A.handler) -> ignore (opt h.htype); ignore (b h.hbody)) hs; ignore (b n); ignore (b f);
        Try st
      | A.Match (v, cases) ->
        ignore (x v); List.iter (fun (c : A.match_case) -> ignore (opt c.guard); ignore (b c.mbody)) cases;
        Match st
      | A.FunctionDef _ -> FunctionDef st
      | A.ClassDef _ -> ClassDef st
      | A.Import _ | A.ImportFrom _ -> Import st
      | A.Global _ | A.Nonlocal _ -> Scope st
      | A.Pass -> Pass
      | A.Break -> Break
      | A.Continue -> Continue in
    let u = { s; sloc = st.sloc } in
    if sc <> None then Of_as.replace of_as st u;
    Of_us.replace of_us u st;
    u

let rec to_ast (u : expr) : A.expr =
  match Of_u.find_opt of_u u with
  | Some e -> e
  | None ->
    let xs = List.map to_ast and opt = Option.map to_ast in
    let gens = List.map (fun (g : comprehension) -> { A.target = to_ast g.target; iter = to_ast g.iter; ifs = xs g.ifs }) in
    let d = match u.desc with
      | Constant c -> A.Constant c
      | Name (n, _) -> A.Name n
      | Attribute (b, f) -> A.Attribute (to_ast b, f)
      | Subscript (a, b) -> let b = to_ast b in A.Subscript (to_ast a, b)
      | Slice (a, b, c) -> A.Slice (opt a, opt b, opt c)
      | Starred a -> A.Starred (to_ast a)
      | BinOp (a, op, b) -> A.BinOp (to_ast a, op, to_ast b)
      | UnaryOp (op, a) -> A.UnaryOp (op, to_ast a)
      | BoolOp (op, l) -> A.BoolOp (op, xs l)
      | Compare (a, ops, l) -> A.Compare (to_ast a, ops, xs l)
      | IfExp (a, b, c) -> A.IfExp (to_ast a, to_ast b, to_ast c)
      | NamedExpr (a, b) -> A.NamedExpr (to_ast a, to_ast b)
      | Call (f, args, kws) -> A.Call (to_ast f, xs args, List.map to_keyword kws)
      | List l -> A.List (xs l)
      | Tuple l -> A.Tuple (xs l)
      | Set l -> A.Set (xs l)
      | Dict (ks, vs) -> A.Dict (List.map opt ks, xs vs)
      | Comp (`List, [ a ], gs) -> A.ListComp (to_ast a, gens gs)
      | Comp (`Set, [ a ], gs) -> A.SetComp (to_ast a, gens gs)
      | Comp (`Gen, [ a ], gs) -> A.GeneratorExp (to_ast a, gens gs)
      | Comp (`Dict, [ a; b ], gs) -> A.DictComp (to_ast a, to_ast b, gens gs)
      | Comp _ -> assert false
      | Lambda (a, body) -> A.Lambda ({ a.ast with defaults = xs a.defaults; kw_defaults = List.map opt a.kw_defaults }, to_ast body)
      | JoinedStr l -> A.JoinedStr (xs l)
      | FormattedValue (a, c, spec) -> A.FormattedValue (to_ast a, c, opt spec)
      | Yield a -> A.Yield (opt a)
      | YieldFrom a -> A.YieldFrom (to_ast a)
      | Await a -> A.Await (to_ast a) in
    let e = A.mk d u.loc in
    Of_u.replace of_u u e;
    e

and to_keyword (k : keyword) : A.keyword = { A.arg = k.arg; value = to_ast k.value; kloc = k.kloc }

let rec to_stmt (u : stmt) : A.stmt =
  match Of_us.find_opt of_us u with
  | Some s -> s
  | None ->
    let x = to_ast and b = List.map to_stmt in
    let xs = List.map x and opt = Option.map x in
    let s = match u.s with
      | Expr e -> A.Expr (x e)
      | Assign (ts, v) -> A.Assign (xs ts, x v)
      | AugAssign (t, op, v) -> A.AugAssign (x t, op, x v)
      | AnnAssign (t, a, v, simple) -> A.AnnAssign (x t, a, opt v, simple)
      | Return v -> A.Return (opt v)
      | Delete ts -> A.Delete (xs ts)
      | If (c, y, n) -> A.If (x c, b y, b n)
      | While (c, y, n) -> A.While (x c, b y, b n)
      | For (t, it, y, n) -> A.For (x t, x it, b y, b n)
      | With (items, y) ->
        A.With (List.map (fun (i : withitem) -> { A.context_expr = x i.context_expr; optional_vars = opt i.optional_vars }) items, b y)
      | Raise (e, c) -> A.Raise (opt e, opt c)
      | Assert (t, m) -> A.Assert (x t, opt m)
      | Try st | Match st | FunctionDef st | ClassDef st | Import st | Scope st -> st.s
      | Pass -> A.Pass
      | Break -> A.Break
      | Continue -> A.Continue in
    let st = { A.s; sloc = u.sloc } in
    Of_us.replace of_us u st;
    st

(* what the checker's own code writes is not resolved *)
let of_ast e = expr None e
let of_stmt s = stmt None s
let of_keyword k = keyword None k

let to_arguments a : A.arguments = { a.ast with defaults = List.map to_ast a.defaults; kw_defaults = List.map (Option.map to_ast) a.kw_defaults }

(* a lambda's parameters that the checker writes itself, without hints *)
let params loc names : arguments =
  { ast = { A.posonlyargs = []; args = List.map (fun n -> { A.name = n; annotation = None; aloc = loc }) names; vararg = None;
            kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
    defaults = []; kw_defaults = [] }

(* SPDX-License-Identifier: MIT *)
(* H1 from the syntax tree: what each name is, by the scopes. A module's tree is lowered whole, before a body of it is checked
   ([module_]); a function's record holds the syntax tree still (Hir.func.fast, meth.mast), and [body] gives what its body was
   lowered to: the same each time, since the checker knows a statement that it has met again by its node. *)

module S = Syntax.Ast
module W = Syntax.Ast_walk
module T = Tree

(* The scopes around a name: the innermost first, then what the module's top binds. None: nothing is known of them *)
type scope = { own : string -> bool; outer : string -> bool; top : string -> bool; made : bool;
               at_top : bool  (** the module's top itself, no function *) }

let nothing _ = false
let unknown = { own = nothing; outer = nothing; top = nothing; made = true; at_top = false }

let where sc n : T.where = if sc.made then Made else if sc.own n then Local else if sc.outer n then Outer else if sc.top n then Module else Builtin

(* a comprehension's targets, of the scope around it but for the names *)
let inside names sc = { sc with own = (fun n -> List.mem n names || sc.own n) }

let function_scope own sc = { sc with own; outer = (fun n -> sc.own n || sc.outer n); at_top = false }

(* -- which body was lowered to which, by the list itself --------------------------------------------------------- *)

let first_line (l : S.loc) = Hashtbl.hash (l.line, l.col)

module Of_syntax = Hashtbl.Make (struct
    type t = S.stmt list
    let equal = ( == )
    let hash = function (s : S.stmt) :: _ -> first_line s.sloc | [] -> 0
  end)

module To_syntax = Hashtbl.Make (struct
    type t = T.stmt list
    let equal = ( == )
    let hash = function (s : T.stmt) :: _ -> first_line s.sloc | [] -> 0
  end)

let lowered : T.stmt list Of_syntax.t = Of_syntax.create 256
let written : S.stmt list To_syntax.t = To_syntax.create 256

(* the statements of a module's top, which its initialisation takes one by one *)
module Of_stmt = Hashtbl.Make (struct type t = S.stmt let equal = ( == ) let hash (s : t) = first_line s.sloc end)

let lowered_top : T.stmt Of_stmt.t = Of_stmt.create 64

(* another load of a program, whose modules are lowered again *)
let reset () = Of_syntax.reset lowered; To_syntax.reset written; Of_stmt.reset lowered_top

let same (a : S.stmt list) (u : T.stmt list) =
  if a <> [] && u <> [] then (Of_syntax.replace lowered a u; To_syntax.replace written u a)

(* -- the lowering ------------------------------------------------------------------------------------------------ *)

let arg_names (a : S.arguments) =
  List.map (fun (a : S.arg) -> a.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)

let rec expr sc (e : S.expr) : T.expr =
  let x = expr sc in
  let xs = List.map x and opt = Option.map x in
  let desc = match e.desc with
    | S.Constant c -> T.Constant c
    | S.Name n -> T.Name (n, where sc n)
    | S.Attribute (b, f) -> T.Attribute (x b, f)
    | S.Subscript (a, b) -> T.Subscript (x a, x b)
    | S.Slice (a, b, c) -> T.Slice (opt a, opt b, opt c)
    | S.Starred a -> T.Starred (x a)
    | S.BinOp (a, op, b) -> T.BinOp (x a, op, x b)
    | S.UnaryOp (op, a) -> T.UnaryOp (op, x a)
    | S.BoolOp (op, l) -> T.BoolOp (op, xs l)
    | S.Compare (a, ops, l) -> T.Compare (x a, ops, xs l)
    | S.IfExp (a, b, c) -> T.IfExp (x a, x b, x c)
    | S.NamedExpr (a, b) -> T.NamedExpr (x a, x b)
    | S.Call (f, args, kws) -> T.Call (x f, xs args, List.map (keyword sc) kws)
    | S.List l -> T.List (xs l)
    | S.Tuple l -> T.Tuple (xs l)
    | S.Set l -> T.Set (xs l)
    | S.Dict (ks, vs) -> T.Dict (List.map opt ks, xs vs)
    | S.ListComp (a, gens) -> comp sc `List [ a ] gens
    | S.SetComp (a, gens) -> comp sc `Set [ a ] gens
    | S.DictComp (a, b, gens) -> comp sc `Dict [ a; b ] gens
    | S.GeneratorExp (a, gens) -> comp sc `Gen [ a ] gens
    | S.Lambda (args, body) ->
      let names = arg_names args in
      T.Lambda (arguments sc args, expr (function_scope (fun n -> List.mem n names) sc) body)
    | S.JoinedStr l -> T.JoinedStr (xs l)
    | S.FormattedValue (a, c, spec) -> T.FormattedValue (x a, c, opt spec)
    | S.Yield a -> T.Yield (opt a)
    | S.YieldFrom a -> T.YieldFrom (x a)
    | S.Await a -> T.Await (x a) in
  { T.desc; loc = e.loc }

(* the first iterable is of the scope around the comprehension *)
and comp sc kind elts (gens : S.comprehension list) =
  let inner = inside (List.concat_map (fun (g : S.comprehension) -> W.target_names g.target) gens) sc in
  let gens = List.mapi (fun i (g : S.comprehension) ->
      { T.target = expr inner g.target; iter = expr (if i = 0 then sc else inner) g.iter; ifs = List.map (expr inner) g.ifs }) gens in
  T.Comp (kind, List.map (expr inner) elts, gens)

and keyword sc (k : S.keyword) : T.keyword = { T.arg = k.arg; value = expr sc k.value; kloc = k.kloc }

and arguments sc (a : S.arguments) : T.arguments =
  { T.posonlyargs = a.posonlyargs; args = a.args; vararg = a.vararg; kwonlyargs = a.kwonlyargs; kwarg = a.kwarg;
    kw_defaults = List.map (Option.map (expr sc)) a.kw_defaults; defaults = List.map (expr sc) a.defaults }

let rec pattern sc (p : S.pattern) : T.pattern =
  let ps = List.map (pattern sc) in
  let desc = match p.p with
    | S.MatchValue e -> T.MatchValue (expr sc e)
    | S.MatchSingleton c -> T.MatchSingleton c
    | S.MatchSequence l -> T.MatchSequence (ps l)
    | S.MatchMapping (ks, l, rest) -> T.MatchMapping (List.map (expr sc) ks, ps l, rest)
    | S.MatchClass (c, l, names, kws) -> T.MatchClass (expr sc c, ps l, names, ps kws)
    | S.MatchStar n -> T.MatchStar n
    | S.MatchAs (q, n) -> T.MatchAs (Option.map (pattern sc) q, n)
    | S.MatchOr l -> T.MatchOr (ps l) in
  { T.p = desc; ploc = p.ploc }

let rec block sc (b : S.stmt list) : T.stmt list = List.map (stmt sc) b

and stmt sc (st : S.stmt) : T.stmt =
  let x = expr sc and b = block sc in
  let xs = List.map x and opt = Option.map x in
  let s = match st.s with
    | S.Expr e -> T.Expr (x e)
    | S.Assign (ts, v) -> T.Assign (xs ts, x v)
    | S.AugAssign (t, op, v) -> T.AugAssign (x t, op, x v)
    | S.AnnAssign (t, a, v, simple) -> T.AnnAssign (x t, a, opt v, simple)
    | S.Return v -> T.Return (opt v)
    | S.Delete ts -> T.Delete (xs ts)
    | S.If (c, y, n) -> T.If (x c, b y, b n)
    | S.While (c, y, n) -> T.While (x c, b y, b n)
    | S.For (t, it, y, n) -> T.For (x t, x it, b y, b n)
    | S.With (items, y) ->
      T.With (List.map (fun (i : S.withitem) -> { T.context_expr = x i.context_expr; optional_vars = opt i.optional_vars }) items, b y)
    | S.Raise (e, c) -> T.Raise (opt e, opt c)
    | S.Assert (t, m) -> T.Assert (x t, opt m)
    | S.Try (y, hs, n, f) ->
      T.Try (b y, List.map (fun (h : S.handler) -> { T.htype = opt h.htype; hname = h.hname; hbody = b h.hbody; hloc = h.hloc }) hs, b n, b f)
    | S.Match (v, cases) ->
      T.Match (x v, List.map (fun (c : S.match_case) -> { T.pattern = pattern sc c.pattern; guard = opt c.guard; mbody = b c.mbody }) cases)
    | S.FunctionDef f -> T.FunctionDef (funcdef sc f)
    | S.ClassDef c -> T.ClassDef (classdef sc c)
    | S.Import l -> T.Import l
    | S.ImportFrom (m, l, level) -> T.ImportFrom (m, l, level)
    | S.Global ns -> T.Global ns
    | S.Nonlocal ns -> T.Nonlocal ns
    | S.Pass -> T.Pass
    | S.Break -> T.Break
    | S.Continue -> T.Continue in
  let u = { T.s; sloc = st.sloc } in
  if sc.at_top then Of_stmt.replace lowered_top st u;
  u

and funcdef sc (f : S.funcdef) : T.funcdef =
  let inner =
    if sc.made then sc
    else
      let own = W.scope_bindings f in
      let global = List.map fst (W.global_decls f.body) in
      let sc = function_scope (Hashtbl.mem own) sc in
      if global = [] then sc
      else { sc with own = (fun n -> (not (List.mem n global)) && sc.own n); outer = (fun n -> (not (List.mem n global)) && sc.outer n) } in
  let body = block inner f.body in
  same f.body body;
  { T.fname = f.fname; fargs = arguments sc f.fargs; body; decorators = List.map (expr sc) f.decorators; returns = f.returns;
    type_params = f.type_params; is_async = f.is_async }

(* (what a class's body binds is its own there, and not seen in its methods) *)
and classdef sc (c : S.classdef) : T.classdef =
  let own = if sc.made then Hashtbl.create 1 else W.assigned_names c.cbody in
  let sc = { sc with at_top = false } in
  let here = { sc with own = (fun n -> Hashtbl.mem own n || sc.own n) } in
  let cbody = List.map (fun (s : S.stmt) -> match s.s with
      | S.FunctionDef f -> { T.s = T.FunctionDef (funcdef sc f); sloc = s.sloc }
      | _ -> stmt here s) c.cbody in
  { T.cname = c.cname; bases = List.map (expr sc) c.bases; keywords = List.map (keyword sc) c.keywords; cbody;
    cdecorators = List.map (expr sc) c.cdecorators; ctype_params = c.ctype_params }

(* A module's body, of the names that its top binds *)
let module_ (body : S.stmt list) =
  match Of_syntax.find_opt lowered body with
  | Some u -> u
  | None ->
    let own = W.assigned_names body in
    Hashtbl.iter (fun n () -> Hashtbl.replace own n ()) (W.handler_names body);
    List.iter (fun n -> Hashtbl.replace own n ()) (W.other_bindings body);
    let u = block { own = nothing; outer = nothing; top = Hashtbl.mem own; made = false; at_top = true } body in
    same body u;
    u

(* What a body was lowered to. One that the checker made itself (from another's record, or for an instance) is lowered here,
   with nothing said of its names. *)
let body (b : S.stmt list) : T.stmt list =
  match b with
  | [] -> []
  | _ -> (match Of_syntax.find_opt lowered b with Some u -> u | None -> let u = block unknown b in same b u; u)

(* what is not of a module's tree *)
let of_syntax e = expr unknown e
let of_stmt s = stmt unknown s

(* a statement of a module's top, or one that is made for its initialisation *)
let top_stmt s = match Of_stmt.find_opt lowered_top s with Some u -> u | None -> let u = of_stmt s in Of_stmt.replace lowered_top s u; u

(* -- back: for the records that hold the syntax tree still -------------------------------------------------------- *)

let rec back_pattern (p : T.pattern) : S.pattern =
  let x = T.to_syntax and ps = List.map back_pattern in
  let desc = match p.p with
    | T.MatchValue e -> S.MatchValue (x e)
    | T.MatchSingleton c -> S.MatchSingleton c
    | T.MatchSequence l -> S.MatchSequence (ps l)
    | T.MatchMapping (ks, l, rest) -> S.MatchMapping (List.map x ks, ps l, rest)
    | T.MatchClass (c, l, names, kws) -> S.MatchClass (x c, ps l, names, ps kws)
    | T.MatchStar n -> S.MatchStar n
    | T.MatchAs (q, n) -> S.MatchAs (Option.map back_pattern q, n)
    | T.MatchOr l -> S.MatchOr (ps l) in
  { S.p = desc; ploc = p.ploc }

let rec back_block (b : T.stmt list) : S.stmt list =
  match b with
  | [] -> []
  | _ -> (match To_syntax.find_opt written b with Some a -> a | None -> List.map back_stmt b)

and back_stmt (u : T.stmt) : S.stmt =
  let x = T.to_syntax and b = back_block in
  let xs = List.map x and opt = Option.map x in
  let s = match u.s with
    | T.Expr e -> S.Expr (x e)
    | T.Assign (ts, v) -> S.Assign (xs ts, x v)
    | T.AugAssign (t, op, v) -> S.AugAssign (x t, op, x v)
    | T.AnnAssign (t, a, v, simple) -> S.AnnAssign (x t, a, opt v, simple)
    | T.Return v -> S.Return (opt v)
    | T.Delete ts -> S.Delete (xs ts)
    | T.If (c, y, n) -> S.If (x c, b y, b n)
    | T.While (c, y, n) -> S.While (x c, b y, b n)
    | T.For (t, it, y, n) -> S.For (x t, x it, b y, b n)
    | T.With (items, y) ->
      S.With (List.map (fun (i : T.withitem) -> { S.context_expr = x i.context_expr; optional_vars = opt i.optional_vars }) items, b y)
    | T.Raise (e, c) -> S.Raise (opt e, opt c)
    | T.Assert (t, m) -> S.Assert (x t, opt m)
    | T.Try (y, hs, n, f) ->
      S.Try (b y, List.map (fun (h : T.handler) -> { S.htype = opt h.htype; hname = h.hname; hbody = b h.hbody; hloc = h.hloc }) hs, b n, b f)
    | T.Match (v, cases) ->
      S.Match (x v, List.map (fun (c : T.match_case) -> { S.pattern = back_pattern c.pattern; guard = opt c.guard; mbody = b c.mbody }) cases)
    | T.FunctionDef f -> S.FunctionDef (back_def f)
    | T.ClassDef c ->
      S.ClassDef { S.cname = c.cname; bases = xs c.bases; keywords = List.map T.keyword_to_syntax c.keywords; cbody = b c.cbody;
                   cdecorators = xs c.cdecorators; ctype_params = c.ctype_params }
    | T.Import l -> S.Import l
    | T.ImportFrom (m, l, level) -> S.ImportFrom (m, l, level)
    | T.Global ns -> S.Global ns
    | T.Nonlocal ns -> S.Nonlocal ns
    | T.Pass -> S.Pass
    | T.Break -> S.Break
    | T.Continue -> S.Continue in
  { S.s; sloc = u.sloc }

(* a def, whose body [body] gives again *)
and back_def (f : T.funcdef) : S.funcdef =
  let body = back_block f.body in
  same body f.body;
  { S.fname = f.fname; fargs = T.arguments_to_syntax f.fargs; body; decorators = List.map T.to_syntax f.decorators; returns = f.returns;
    type_params = f.type_params; is_async = f.is_async }

(* a def that is not of a module's tree *)
let def f = funcdef unknown f

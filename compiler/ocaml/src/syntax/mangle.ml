(* SPDX-License-Identifier: MIT *)
(* Private name mangling, as CPython's compiler does it (Python/compile.c, _Py_Mangle): inside a
   class body, and in the functions and classes nested in it, an identifier of the form `__x`
   that does not end in two underscores is `_C__x`, where C is the innermost enclosing class's
   name less its leading underscores (no mangling where that leaves nothing). It applies to
   names (read, assigned, deleted, global and nonlocal ones), attribute names (`self.__x`,
   `other.__x`), the names a def or class statement binds, parameter names, keyword arguments,
   an except clause's `as` name and a match statement's capture names. Strings are not
   mangled: getattr(o, "__x") reads `__x`, as in CPython. Run on each module right after it is
   parsed, after the comparison with CPython's ast (which has the names as written), so that
   every later pass sees the mangled names, as CPython's run time does (an AttributeError
   names `_C__x`). *)

module A = Ast

let mangle cls n =
  let k = String.length n in
  if k < 3 || String.sub n 0 2 <> "__" || (String.sub n (k - 2) 2 = "__") || String.contains n '.' then n
  else
    let i = ref 0 in
    while !i < String.length cls && cls.[!i] = '_' do incr i done;
    if !i = String.length cls then n else "_" ^ String.sub cls !i (String.length cls - !i) ^ n

(* (a class of a class or of a function, by its own name: Nested, Local_classes, Redefined) *)
let class_name n = Made.written_name (Nested.own_name n)

(* [m]: the identifier map of the innermost class around (the identity outside any class) *)
let rec expr m (e : A.expr) : A.expr =
  let x = expr m in
  let xs = List.map x in
  let xo = Option.map x in
  let d = match e.desc with
    | A.BoolOp (o, vs) -> A.BoolOp (o, xs vs)
    | A.NamedExpr (t, v) -> A.NamedExpr (x t, x v)
    | A.BinOp (a, o, b) -> A.BinOp (x a, o, x b)
    | A.UnaryOp (o, a) -> A.UnaryOp (o, x a)
    | A.Lambda (a, b) -> A.Lambda (arguments m a, x b)
    | A.IfExp (a, b, c) -> A.IfExp (x a, x b, x c)
    | A.Dict (ks, vs) -> A.Dict (List.map xo ks, xs vs)
    | A.Set vs -> A.Set (xs vs)
    | A.ListComp (a, cs) -> A.ListComp (x a, comps m cs)
    | A.SetComp (a, cs) -> A.SetComp (x a, comps m cs)
    | A.DictComp (a, b, cs) -> A.DictComp (x a, x b, comps m cs)
    | A.GeneratorExp (a, cs) -> A.GeneratorExp (x a, comps m cs)
    | A.Yield v -> A.Yield (xo v)
    | A.YieldFrom v -> A.YieldFrom (x v)
    | A.Await v -> A.Await (x v)
    | A.Compare (a, os, bs) -> A.Compare (x a, os, xs bs)
    | A.Call (f, args, kws) -> A.Call (x f, xs args, List.map (keyword m) kws)
    | A.FormattedValue (v, c, s) -> A.FormattedValue (x v, c, xo s)
    | A.JoinedStr vs -> A.JoinedStr (xs vs)
    | A.Constant _ as c -> c
    | A.Attribute (v, a) -> A.Attribute (x v, m a)
    | A.Subscript (v, i) -> A.Subscript (x v, x i)
    | A.Starred v -> A.Starred (x v)
    | A.Name n -> A.Name (m n)
    | A.List vs -> A.List (xs vs)
    | A.Tuple vs -> A.Tuple (xs vs)
    | A.Slice (a, b, c) -> A.Slice (xo a, xo b, xo c) in
  { e with desc = d }

and comps m cs = List.map (fun (c : A.comprehension) -> { A.target = expr m c.target; iter = expr m c.iter; ifs = List.map (expr m) c.ifs }) cs

and keyword m (k : A.keyword) = { k with arg = Option.map m k.arg; value = expr m k.value }

and arg m (a : A.arg) = { a with name = m a.name; annotation = Option.map (expr m) a.annotation }

and arguments m (a : A.arguments) =
  { A.posonlyargs = List.map (arg m) a.posonlyargs; args = List.map (arg m) a.args; vararg = Option.map (arg m) a.vararg;
    kwonlyargs = List.map (arg m) a.kwonlyargs; kw_defaults = List.map (Option.map (expr m)) a.kw_defaults;
    kwarg = Option.map (arg m) a.kwarg; defaults = List.map (expr m) a.defaults }

and pattern m (p : A.pattern) : A.pattern =
  let pt = pattern m in
  let d = match p.p with
    | A.MatchValue v -> A.MatchValue (expr m v)
    | A.MatchSingleton _ as s -> s
    | A.MatchSequence ps -> A.MatchSequence (List.map pt ps)
    | A.MatchMapping (ks, ps, rest) -> A.MatchMapping (List.map (expr m) ks, List.map pt ps, Option.map m rest)
    | A.MatchClass (c, ps, kws, kps) -> A.MatchClass (expr m c, List.map pt ps, kws, List.map pt kps)
    | A.MatchStar n -> A.MatchStar (Option.map m n)
    | A.MatchAs (q, n) -> A.MatchAs (Option.map pt q, Option.map m n)
    | A.MatchOr ps -> A.MatchOr (List.map pt ps) in
  { p with p = d }

and stmt m (s : A.stmt) : A.stmt =
  let x = expr m in
  let b = List.map (stmt m) in
  let d = match s.s with
    | A.FunctionDef f ->
      A.FunctionDef { f with fname = m f.fname; fargs = arguments m f.fargs; body = b f.body; decorators = List.map x f.decorators;
                             returns = Option.map x f.returns }
    | A.ClassDef c ->
      (* its bases, keywords and decorators are evaluated in the enclosing scope; its body is the
         new class's *)
      let inner = mangle (class_name c.cname) in
      A.ClassDef { c with cname = m c.cname; bases = List.map x c.bases; keywords = List.map (keyword m) c.keywords;
                          cdecorators = List.map x c.cdecorators; cbody = List.map (stmt inner) c.cbody }
    | A.Return v -> A.Return (Option.map x v)
    | A.Delete ts -> A.Delete (List.map x ts)
    | A.Assign (ts, v) -> A.Assign (List.map x ts, x v)
    | A.AugAssign (t, o, v) -> A.AugAssign (x t, o, x v)
    | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (x t, x a, Option.map x v, simple)
    | A.For (t, it, body, orelse) -> A.For (x t, x it, b body, b orelse)
    | A.While (c, body, orelse) -> A.While (x c, b body, b orelse)
    | A.If (c, body, orelse) -> A.If (x c, b body, b orelse)
    | A.With (items, body) ->
      A.With (List.map (fun (w : A.withitem) -> { A.context_expr = x w.context_expr; optional_vars = Option.map x w.optional_vars }) items, b body)
    | A.Raise (e, c) -> A.Raise (Option.map x e, Option.map x c)
    | A.Try (body, hs, orelse, final) ->
      A.Try (b body, List.map (fun (h : A.handler) -> { h with htype = Option.map x h.htype; hname = Option.map m h.hname; hbody = b h.hbody }) hs,
             b orelse, b final)
    | A.Assert (c, msg) -> A.Assert (x c, Option.map x msg)
    | (A.Import _ | A.ImportFrom _ | A.Pass | A.Break | A.Continue) as d -> d
    | A.Global ns -> A.Global (List.map m ns)
    | A.Nonlocal ns -> A.Nonlocal (List.map m ns)
    | A.Expr e -> A.Expr (x e)
    | A.Match (subj, cases) ->
      A.Match (x subj, List.map (fun (c : A.match_case) -> { A.pattern = pattern m c.pattern; guard = Option.map x c.guard; mbody = b c.mbody }) cases) in
  { s with s = d }

(* The module with its private names mangled; the module itself where none is (nothing copied). *)
let module_ (md : A.module_) : A.module_ =
  let changed = ref false in
  let top n = n in
  let rec watch (s : A.stmt) : A.stmt =
    match s.s with
    | A.ClassDef _ ->
      let s' = stmt top s in
      if s' <> s then changed := true;
      s'
    | A.FunctionDef f -> List.iter (fun s -> ignore (watch s)) f.body; s
    | _ -> List.iter (fun b -> List.iter (fun s -> ignore (watch s)) b) (Ast_walk.blocks s); s in
  List.iter (fun s -> ignore (watch s)) md.body;
  if !changed then { A.body = List.map (stmt top) md.body } else md

(* SPDX-License-Identifier: MIT *)
(* The coroutines of a program without an event loop, in dynamic code: an `async def` that the module drives itself, with send().

       async def f(n):                    def _dyn_co_f(n):
           return n + await g(n)              return n + (yield from _dyn_awaited(g(n)))
                                          def f(n):
                                              return _dyn_coroutine(_dyn_co_f(n), "f")

   An `await g(n)` of an `async def` that the module's name g always is (known) goes over the generator itself, `yield from _dyn_co_g(n)`:
   nothing sees the coroutine that CPython makes there, which costs three objects a call.

   stdlib/_dyn_coroutines.py has the two. Taken where the module calls something's send(): in other modules an `async def` is what a host runs
   (docs/concurrency.md); but in each that a program loads while it runs ([loaded]), which has no host: who imports it may send.

   An async generator is a generator too, whose own values are told from what an await in it passes on:

       async def g(n):                    def _dyn_co_g(n):
           yield await f(n)                   yield _dyn_item((yield from _dyn_awaited(f(n))))
                                          def g(n):
                                              return _dyn_async_generator(_dyn_co_g(n), "g")

   and `async for x in e`, `async with e as x`, [... async for x in e], which the parser gives with $async(e) for the e, are written out
   first (plain).

   Run on each module before what `yield` and `await` in an expression are taken out of (Suspend). *)

module A = Ast
module W = Ast_walk

let hidden cls f = "_dyn_co_" ^ (match cls with Some c -> c ^ "_" | None -> "") ^ f

let made = "_dyn_coroutine" and awaited = "_dyn_awaited" and generator = "Generator"

let rec is_async (s : A.stmt) = match s.s with
  | A.FunctionDef f -> f.is_async || List.exists is_async f.body
  | A.ClassDef c -> List.exists is_async c.cbody
  | _ -> List.exists (List.exists is_async) (W.blocks s)

(* Whether some call in the module is one of x.send(...) *)
let sends (m : A.module_) =
  let found = ref false in
  let note (e : A.expr) = (match e.desc with A.Call ({ desc = A.Attribute (_, "send"); _ }, _, _) -> found := true | _ -> ()); e in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt note s)) m.body;
  !found

let marker = "$async"
let unmarked (e : A.expr) = match e.desc with A.Call ({ desc = A.Name n; _ }, [ x ], []) when n = marker -> Some x | _ -> None

let refuse_marked (m : A.module_) =
  let note (e : A.expr) = (if unmarked e <> None then
                             Diag.error e.loc "`async for` and `async with` are not supported yet but in dynamic code that drives its coroutines itself, with send()"); e in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt note s)) m.body

let item = "_dyn_item" and async_generator = "_dyn_async_generator" and aiter = "_dyn_aiter" and anext = "_dyn_anext" and aenter = "_dyn_aenter" and aexit = "_dyn_aexit"

(* Whether an expression awaits, in no function inside it *)
let rec awaits (e : A.expr) = match e.desc with
  | A.Await _ -> true
  | A.Lambda _ -> false
  | A.ListComp (_, gs) | A.SetComp (_, gs) | A.DictComp (_, _, gs) when List.exists (fun (g : A.comprehension) -> unmarked g.iter <> None) gs -> true
  | _ -> List.exists awaits (W.children e)

(* The statements of an async def's body, without the async forms. Lifetime of [count]: a build *)
let count = ref 0
let rec plain (body : A.stmt list) : A.stmt list = List.concat_map plain_stmt body
and plain_stmt (s : A.stmt) : A.stmt list =
  let fresh n = incr count; Printf.sprintf "_dyn_%s_%d" n !count in
  let st s' = { s with A.s = s' } in
  let mk d = A.mk d s.sloc in
  let name n = mk (A.Name n) in
  let call f args = mk (A.Call (name f, args, [])) in
  let assign n v = st (A.Assign ([ name n ], v)) in
  let bool b = mk (A.Constant (A.Bool b)) in
  let await e = mk (A.Await e) in
  let before = ref [] in
  (* a comprehension that awaits, as an async def of its own before the statement *)
  let rec expr (e : A.expr) : A.expr =
    let made ~generator (gs : A.comprehension list) inner first_value =
      let f = fresh "comp" and it = "_dyn_first" and out = "_dyn_out" in
      let at d = A.mk d e.loc in
      let first = List.hd gs in
      let source = Option.value (unmarked first.iter) ~default:first.iter in
      let param = at (A.Name it) in
      let gs' = { first with iter = (if unmarked first.iter <> None then at (A.Call (at (A.Name marker), [ param ], [])) else param) } :: List.tl gs in
      let rec nest = function
        | [] -> [ st (A.Expr (inner out)) ]
        | (g : A.comprehension) :: rest ->
          let body = List.fold_right (fun c body -> [ st (A.If (c, body, [])) ]) g.ifs (nest rest) in
          [ st (A.For (g.target, g.iter, body, [])) ] in
      let body = nest gs' in
      let body = if generator then body else st (A.Assign ([ at (A.Name out) ], first_value)) :: body @ [ st (A.Return (Some (at (A.Name out)))) ] in
      let arg = { A.name = it; annotation = None; aloc = e.loc } in
      let def = { A.fname = f; decorators = []; returns = None; type_params = []; is_async = true; body;
                  fargs = { posonlyargs = []; args = [ arg ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } } in
      before := !before @ [ { A.sloc = { e.loc with col = e.loc.col + (1000 * !count) }; s = A.FunctionDef def } ];
      let made = at (A.Call (at (A.Name f), [ expr source ], [])) in
      if generator then made else at (A.Await made) in
    let own (gs : A.comprehension list) es =
      List.exists (fun (g : A.comprehension) -> unmarked g.iter <> None || List.exists awaits g.ifs) gs
      || List.exists awaits (List.map (fun (g : A.comprehension) -> g.iter) (List.tl gs)) || List.exists awaits es in
    let at d = A.mk d e.loc in
    let add m args out = at (A.Call (at (A.Attribute (at (A.Name out), m)), args, [])) in
    match e.desc with
    | A.ListComp (x, gs) when own gs [ x ] -> made ~generator:false gs (add "append" [ x ]) (at (A.List []))
    | A.SetComp (x, gs) when own gs [ x ] -> made ~generator:false gs (add "add" [ x ]) (at (A.Call (at (A.Name "set"), [], [])))
    | A.DictComp (k, v, gs) when own gs [ k; v ] -> made ~generator:false gs (add "__setitem__" [ k; v ]) (at (A.Dict ([], [])))
    | A.GeneratorExp (x, gs) when own gs [ x ] -> made ~generator:true gs (fun _ -> at (A.Yield (Some x))) (at (A.Constant A.None_))
    | A.Lambda _ -> e
    | _ -> children expr e in
  let is_marked (i : A.withitem) = unmarked i.context_expr <> None in
  let out = match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> [ s ]
    | A.For (t, it, body, o) when unmarked it <> None ->
      let source = expr (Option.get (unmarked it)) in
      let i = fresh "iter" and go = fresh "go" and v = fresh "value" in
      let next = await (call anext [ name i ]) in
      [ assign i (call aiter [ source ]); assign go (bool true);
        st (A.While (name go,
                     [ st (A.Try ([ assign v next ], [ { A.htype = Some (name "StopAsyncIteration"); hname = None; hbody = [ assign go (bool false) ]; hloc = s.sloc } ], [], []));
                       st (A.If (name go, st (A.Assign ([ t ], name v)) :: plain body, [])) ], plain o)) ]
    | A.With (items, body) when List.exists is_marked items ->
      let rec nest = function
        | [] -> plain body
        | (i : A.withitem) :: rest when not (is_marked i) -> plain_stmt (st (A.With ([ i ], []))) |> List.map (fun (w : A.stmt) -> match w.s with
            | A.With (items, []) -> { w with s = A.With (items, nest rest) } | _ -> w)
        | i :: rest ->
          let m = fresh "manager" and ok = fresh "ok" and e = fresh "raised" and v = fresh "value" in
          let exits args = await (call aexit (name m :: args)) in
          let none = mk (A.Constant A.None_) in
          let source = expr (Option.get (unmarked i.context_expr)) in
          [ assign m source; assign v (await (call aenter [ name m ])); assign ok (bool true);
            st (A.Try ((match i.optional_vars with Some t -> [ st (A.Assign ([ t ], name v)) ] | None -> []) @ nest rest,
                       [ { A.htype = Some (name "BaseException"); hname = Some e; hloc = s.sloc;
                           hbody = [ assign ok (bool false);
                                     st (A.If (mk (A.UnaryOp (A.Not, exits [ call "type" [ name e ]; name e; mk (A.Attribute (name e, "__traceback__")) ])), [ st (A.Raise (None, None)) ], [])) ] } ],
                       [], [ st (A.If (name ok, [ st (A.Expr (exits [ none; none; none ])) ], [])) ])) ] in
      nest items
    | _ ->
      let s = W.map_blocks plain s in
      if List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> true | _ -> false)) (W.own_exprs s)
      then
        let blocks = W.blocks s in
        ignore blocks;
        [ own_mapped expr s ]
      else [ s ] in
  !before @ out

(* an expression with [f] of those directly in it, a comprehension's and a lambda's left out but for the first iterable *)
and children f (e : A.expr) : A.expr = { e with desc = match e.desc with
    | A.BoolOp (o, xs) -> A.BoolOp (o, List.map f xs) | A.NamedExpr (a, b) -> A.NamedExpr (a, f b)
    | A.BinOp (a, o, b) -> let a = f a in A.BinOp (a, o, f b) | A.UnaryOp (o, a) -> A.UnaryOp (o, f a)
    | A.IfExp (a, b, c) -> A.IfExp (f a, f b, f c) | A.Dict (ks, vs) -> A.Dict (List.map (Option.map f) ks, List.map f vs)
    | A.Set xs -> A.Set (List.map f xs) | A.List xs -> A.List (List.map f xs) | A.Tuple xs -> A.Tuple (List.map f xs)
    | A.Yield v -> A.Yield (Option.map f v) | A.YieldFrom v -> A.YieldFrom (f v) | A.Await v -> A.Await (f v)
    | A.Compare (a, os, cs) -> let a = f a in A.Compare (a, os, List.map f cs)
    | A.Call (g, args, kws) -> let g = f g in let args = List.map f args in A.Call (g, args, List.map (fun (k : A.keyword) -> { k with value = f k.value }) kws)
    | A.FormattedValue (v, c, s) -> A.FormattedValue (f v, c, Option.map f s) | A.JoinedStr xs -> A.JoinedStr (List.map f xs)
    | A.Attribute (a, n) -> A.Attribute (f a, n) | A.Subscript (a, b) -> let a = f a in A.Subscript (a, f b) | A.Starred a -> A.Starred (f a)
    | A.Slice (a, b, c) -> A.Slice (Option.map f a, Option.map f b, Option.map f c)
    | A.ListComp (x, g :: gs) -> A.ListComp (x, { g with iter = f g.iter } :: gs)
    | A.SetComp (x, g :: gs) -> A.SetComp (x, { g with iter = f g.iter } :: gs)
    | A.DictComp (k, v, g :: gs) -> A.DictComp (k, v, { g with iter = f g.iter } :: gs)
    | A.GeneratorExp (x, g :: gs) -> A.GeneratorExp (x, { g with iter = f g.iter } :: gs)
    | d -> d }

(* a statement with [f] of its own expressions, not of its blocks' *)
and own_mapped f (s : A.stmt) : A.stmt =
  let fo = Option.map f in
  { s with s = match s.s with
    | A.Return v -> A.Return (fo v) | A.Assign (ts, v) -> let v = f v in A.Assign (ts, v) | A.AugAssign (t, o, v) -> A.AugAssign (t, o, f v)
    | A.AnnAssign (t, a, v, b) -> A.AnnAssign (t, a, fo v, b) | A.For (t, it, x, y) -> A.For (t, f it, x, y) | A.While (c, x, y) -> A.While (f c, x, y)
    | A.If (c, x, y) -> A.If (f c, x, y) | A.With (items, x) -> A.With (List.map (fun (i : A.withitem) -> { i with context_expr = f i.context_expr }) items, x)
    | A.Raise (x, y) -> A.Raise (fo x, fo y) | A.Assert (x, y) -> A.Assert (f x, fo y) | A.Expr e -> A.Expr (f e) | A.Match (x, cs) -> A.Match (f x, cs)
    | d -> d }

let decorated n (f : A.funcdef) = List.exists (fun (d : A.expr) -> d.desc = A.Name n) f.decorators

(* Whether it is an async generator: a yield in it, and in no function inside it *)
let gives_values (f : A.funcdef) =
  let rec yields (s : A.stmt) = match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> false
    | _ -> List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Yield _ -> true | _ -> false)) (W.own_exprs s)
           || List.exists (List.exists yields) (W.blocks s) in
  List.exists yields f.body

(* The functions that `await f(...)` may enter without a coroutine, with how many arguments each takes: the module's own async defs, plain ones,
   whose names mean nothing else anywhere in it *)
let known (m : A.module_) =
  let inner = lazy (W.inner_names ~functions:true m.body) and other = lazy (W.other_bindings m.body @ W.rebound_globals m.body) in
  let found = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ is_async = true; decorators = []; type_params = []; fargs = { vararg = None; kwarg = None; kwonlyargs = []; _ } as a; _ } as f)
        when not (gives_values f) && W.binding_sites m.body f.fname = 1 && not (List.mem f.fname (Lazy.force other)) && not (Hashtbl.mem (Lazy.force inner) f.fname) ->
        Hashtbl.replace found f.fname (List.length a.posonlyargs + List.length a.args)
      | _ -> ()) m.body;
  found

let rec block ~path ~cls (body : A.stmt list) = List.concat_map (stmt ~path ~cls) body

and stmt ~path ~cls (s : A.stmt) : A.stmt list =
  match s.s with
  | A.FunctionDef f ->
    let body = block ~path:(path ^ f.fname ^ ".<locals>.") ~cls:None (if f.is_async then plain f.body else f.body) in
    if not f.is_async then [ { s with s = A.FunctionDef { f with body } } ]
    else begin
      let of_values = gives_values { f with body } in
      let rec items (s : A.stmt) = match s.s with
        | A.FunctionDef _ | A.ClassDef _ -> s
        | _ ->
          let own (e : A.expr) = match e.desc with
            | A.Yield v -> { e with desc = A.Yield (Some (A.mk (A.Call (A.mk (A.Name item) e.loc, [ Option.value v ~default:(A.mk (A.Constant A.None_) e.loc) ], [])) e.loc)) }
            | _ -> e in
          own_mapped (Ctxmgr.map_expr own) (W.map_blocks (List.map items) s) in
      let body = if of_values then List.map items body else body in
      let e desc = A.mk desc s.sloc in
      let name n = e (A.Name n) in
      let a = f.fargs in
      let bare (x : A.arg) = { x with annotation = None } in
      let all = a.posonlyargs @ a.args @ List.map bare (Option.to_list a.vararg) @ a.kwonlyargs @ List.map bare (Option.to_list a.kwarg) in
      let hidden = hidden cls f.fname in
      let static = cls <> None && decorated "staticmethod" f in
      let own = List.filter (fun (d : A.expr) -> cls <> None && (d.desc = A.Name "staticmethod" || d.desc = A.Name "classmethod")) f.decorators in
      let given = List.map (fun (x : A.arg) -> name x.name) all in
      let call = match cls, given with
        | Some c, _ when static -> e (A.Call (e (A.Attribute (name c, hidden)), given, []))
        | Some _, self :: rest -> e (A.Call (e (A.Attribute (self, hidden)), rest, []))
        | _ -> e (A.Call (name hidden, given, [])) in
      let doc, rest = match body with
        | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
        | b -> ([], b) in
      (* (a generator, with an await or without one) *)
      let begin_ = { A.s = A.If (e (A.Constant (A.Bool false)), [ { A.s = A.Expr (e (A.Yield None)); sloc = s.sloc } ], []); sloc = s.sloc } in
      let plain = { A.posonlyargs = []; args = all; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
      [ { s with s = A.FunctionDef { f with fname = hidden; fargs = plain; decorators = own; returns = Some (e (A.Subscript (name generator, e (A.Tuple [ name "Any"; name "Any"; name "Any" ])))); is_async = false; body = begin_ :: rest } };
        (* (a place of its own: what the inference leaves out, as nothing calls it, is told by its place) *)
        { A.sloc = { s.sloc with col = s.sloc.col + 200_000 }; s = A.FunctionDef { f with returns = Some (name "Any"); is_async = false;
                                            body = doc @ [ { A.s = A.Return (Some (e (A.Call (name (if of_values then async_generator else made), [ call; e (A.Constant (A.Str (path ^ f.fname))) ], [])))); sloc = s.sloc } ] } } ]
    end
  | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = block ~path:(path ^ c.cname ^ ".") ~cls:(Some c.cname) c.cbody } } ]
  | _ -> [ W.map_blocks (block ~path ~cls) s ]

let module_ ?(loaded = false) (m : A.module_) : A.module_ =
  if not (List.exists is_async m.body && (loaded || sends m)) then (refuse_marked m; m)
  else begin
    let known = known m in
    let starred (e : A.expr) = match e.desc with A.Starred _ -> true | _ -> false in
    let await (e : A.expr) = match e.desc with
      | A.Await ({ desc = A.Call (({ desc = A.Name f; _ } as callee), args, []); _ } as call)
        when Hashtbl.find_opt known f = Some (List.length args) && not (List.exists starred args) ->
        { e with desc = A.YieldFrom { call with desc = A.Call ({ callee with desc = A.Name (hidden None f) }, args, []) } }
      (* (what a loop's next value is waited for with: made to go over already) *)
      | A.Await ({ desc = A.Call ({ desc = A.Name n; _ }, _, _); _ } as x) when n = anext -> { e with desc = A.YieldFrom x }
      | A.Await x -> { e with desc = A.YieldFrom (A.mk (A.Call (A.mk (A.Name awaited) x.loc, [ x ], [])) x.loc) }
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt await) (block ~path:"" ~cls:None m.body) in
    let loc = { A.no_loc with line = 0 } in
    let alias aname asname = { A.aname; asname = Some asname; alias_loc = loc } in
    let import = { A.s = A.ImportFrom (Some "_dyn_coroutines", [ alias "coroutine" made; alias "awaited" awaited; alias "Item" item; alias "async_generator" async_generator;
                                                                       alias "aiter_of" aiter; alias "anext_of" anext; alias "aenter" aenter; alias "aexit" aexit ]
                                                                    @ List.filter_map (fun n -> if Implicit_import.reads n m.body && not (Implicit_import.binds n m.body) then Some (alias n n) else None) [ "aiter"; "anext" ], 0); sloc = loc } in
    let rec put = function
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ } | A.ImportFrom (Some "__future__", _, _); _ } as s) :: rest -> s :: put rest
      | rest -> import :: rest in
    let imported = List.exists (fun (s : A.stmt) -> List.mem generator (W.import_names s)) m.body in
    let abc = if imported then [] else [ { A.s = A.ImportFrom (Some "collections.abc", [ { (alias generator generator) with asname = None } ], 0); sloc = loc } ] in
    { A.body = (match put body with
          | b when abc = [] -> b
          | b -> List.concat_map (fun s -> if s == import then abc @ [ s ] else [ s ]) b) }
  end

(* The module where other modules give the functions [names] other values, which is known after module_ has run (Module_stores): what enters one of
   them without a coroutine goes by its name again *)
let by_name ~names (m : A.module_) : A.module_ =
  let hides = List.map (fun n -> (hidden None n, n)) names in
  let call (e : A.expr) = match e.desc with
    | A.Call (({ desc = A.Name h; _ } as callee), args, []) when List.mem_assoc h hides ->
      { e with desc = A.Call ({ callee with desc = A.Name awaited }, [ { e with desc = A.Call ({ callee with desc = A.Name (List.assoc h hides) }, args, []) } ], []) }
    | _ -> e in
  if not (List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> List.mem_assoc f.fname hides | _ -> false) m.body) then m
  else { A.body = List.map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f when List.mem f.fname names -> s   (* (it makes the coroutine) *)
      | _ -> Ctxmgr.map_stmt call s) m.body }

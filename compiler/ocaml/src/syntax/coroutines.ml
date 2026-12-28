(* SPDX-License-Identifier: MIT *)
(* The coroutines of a program without an event loop, in dynamic code: an `async def` that the module drives itself, with send().

       async def f(n):                    def _dyn_co_f(n):
           return n + await g(n)              return n + (yield from _dyn_awaited(g(n)))
                                          def f(n):
                                              return _dyn_coroutine(_dyn_co_f(n), "f")

   An `await g(n)` of an `async def` that the module's name g always is (known) goes over the generator itself, `yield from _dyn_co_g(n)`:
   nothing sees the coroutine that CPython makes there, which costs three objects a call.

   stdlib/_dyn_coroutines.py has the two. Taken where the module calls something's send(): in other modules an `async def` is what a host runs
   (docs/concurrency.md). An async generator stays an error.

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

let decorated n (f : A.funcdef) = List.exists (fun (d : A.expr) -> d.desc = A.Name n) f.decorators

(* The functions that `await f(...)` may enter without a coroutine, with how many arguments each takes: the module's own async defs, plain ones,
   whose names mean nothing else anywhere in it *)
let known (m : A.module_) =
  let inner = lazy (W.inner_names ~functions:true m.body) and other = lazy (W.other_bindings m.body @ W.rebound_globals m.body) in
  let found = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ is_async = true; decorators = []; type_params = []; fargs = { vararg = None; kwarg = None; kwonlyargs = []; _ } as a; _ } as f)
        when W.binding_sites m.body f.fname = 1 && not (List.mem f.fname (Lazy.force other)) && not (Hashtbl.mem (Lazy.force inner) f.fname) ->
        Hashtbl.replace found f.fname (List.length a.posonlyargs + List.length a.args)
      | _ -> ()) m.body;
  found

let rec block ~path ~cls (body : A.stmt list) = List.concat_map (stmt ~path ~cls) body

and stmt ~path ~cls (s : A.stmt) : A.stmt list =
  match s.s with
  | A.FunctionDef f ->
    let body = block ~path:(path ^ f.fname ^ ".<locals>.") ~cls:None f.body in
    if not f.is_async then [ { s with s = A.FunctionDef { f with body } } ]
    else begin
      let rec yields (s : A.stmt) = match s.s with
        | A.FunctionDef _ | A.ClassDef _ -> false
        | _ -> List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Yield _ -> true | _ -> false)) (W.own_exprs s)
               || List.exists (List.exists yields) (W.blocks s) in
      if List.exists yields f.body then Diag.error s.sloc "an async generator (a yield in an async def) is not supported yet";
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
                                            body = doc @ [ { A.s = A.Return (Some (e (A.Call (name made, [ call; e (A.Constant (A.Str (path ^ f.fname))) ], [])))); sloc = s.sloc } ] } } ]
    end
  | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = block ~path:(path ^ c.cname ^ ".") ~cls:(Some c.cname) c.cbody } } ]
  | _ -> [ W.map_blocks (block ~path ~cls) s ]

let module_ (m : A.module_) : A.module_ =
  if not (List.exists is_async m.body && sends m) then m
  else begin
    let known = known m in
    let starred (e : A.expr) = match e.desc with A.Starred _ -> true | _ -> false in
    let await (e : A.expr) = match e.desc with
      | A.Await ({ desc = A.Call (({ desc = A.Name f; _ } as callee), args, []); _ } as call)
        when Hashtbl.find_opt known f = Some (List.length args) && not (List.exists starred args) ->
        { e with desc = A.YieldFrom { call with desc = A.Call ({ callee with desc = A.Name (hidden None f) }, args, []) } }
      | A.Await x -> { e with desc = A.YieldFrom (A.mk (A.Call (A.mk (A.Name awaited) x.loc, [ x ], [])) x.loc) }
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt await) (block ~path:"" ~cls:None m.body) in
    let loc = { A.no_loc with line = 0 } in
    let alias aname asname = { A.aname; asname = Some asname; alias_loc = loc } in
    let import = { A.s = A.ImportFrom (Some "_dyn_coroutines", [ alias "coroutine" made; alias "awaited" awaited ], 0); sloc = loc } in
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

(* SPDX-License-Identifier: MIT *)
(* globals() of dynamic code, where the module's variable is read by a name that only the run knows:

       obj, count = globals()[case]          obj, count = _dyn_global(case)

   with a function that the module gets, which knows each name of the module:

       def _dyn_global(name):
           try:
               if name == "EMPTY":
                   return EMPTY
               ...
           except NameError:     (no value yet)
               pass
           raise KeyError(name)

   Also globals().get(name), globals().get(name, other) and `name in globals()`. A name that CPython has there and an Any cannot
   hold (a module, __name__ and the like) is a TypeError where it is asked for. Every other use of globals() stays the error it is. *)

module A = Ast
module W = Ast_walk

let reader = "_dyn_global"

(* what CPython has in every module's globals() *)
let of_every_module = [ "__name__"; "__doc__"; "__file__"; "__builtins__"; "__spec__"; "__loader__"; "__package__"; "__annotations__"; "__cached__"; "__annotate__"; "__conditional_annotations__" ]

let module_ (m : A.module_) : A.module_ =
  let names = List.of_seq (Hashtbl.to_seq_keys (W.assigned_names m.body)) in
  let rec imported (s : A.stmt) = W.import_names s @ List.concat_map (List.concat_map imported) (W.blocks s) in
  let imports = List.concat_map imported m.body in
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some c.cname | _ -> None) m.body in
  let first = ref None in
  let asked = ref [] and any_name = ref false in   (* the names that are written out; whether another is asked for *)
  let is_globals (e : A.expr) = match e.desc with A.Call ({ desc = A.Name "globals"; _ }, [], []) -> true | _ -> false in
  (* (a store or a del of an item is none of these) *)
  let stored = Hashtbl.create 4 in
  let rec targets (s : A.stmt) =
    let rec note (e : A.expr) = match e.desc with
      | A.Subscript _ -> Hashtbl.replace stored e.loc ()
      | A.Tuple xs | A.List xs -> List.iter note xs
      | A.Starred x -> note x
      | _ -> () in
    (match s.s with
     | A.Assign (ts, _) | A.Delete ts -> List.iter note ts
     | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> note t
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter note i.optional_vars) items
     | A.FunctionDef f -> List.iter targets f.body
     | A.ClassDef c -> List.iter targets c.cbody
     | _ -> ());
    List.iter (List.iter targets) (W.blocks s) in
  let truth e b = A.mk (A.Constant (A.Bool b)) { e.A.loc with col = e.A.loc.col + 1 } in
  let expr (e : A.expr) =
    let read args =
      (match args with { A.desc = A.Constant (A.Str n); _ } :: _ -> asked := n :: !asked | _ -> any_name := true);
      if !first = None then first := Some e.loc;
      { e with desc = A.Call (A.mk (A.Name reader) e.loc, args, []) } in
    match e.desc with
    | A.Subscript (g, { desc = A.Slice _; _ }) when is_globals g -> e
    | A.Subscript (g, name) when is_globals g && not (Hashtbl.mem stored e.loc) -> read [ name ]
    | A.Call ({ desc = A.Attribute (g, "get"); _ }, [ name ], []) when is_globals g -> read [ name; A.mk (A.Constant A.None_) e.loc; truth e true ]
    | A.Call ({ desc = A.Attribute (g, "get"); _ }, [ name; other ], []) when is_globals g -> read [ name; other; truth e true ]
    | A.Compare (name, [ (A.In | A.NotIn) as op ], [ g ]) when is_globals g ->
      let there = read [ name; truth e false; truth e true; truth e true ] in
      if op = A.In then there else { e with desc = A.UnaryOp (A.Not, there) }
    | _ -> e in
  let rec uses (s : A.stmt) =
    List.exists (W.exists_expr is_globals) (W.own_exprs s)
    || (match s.s with
        | A.FunctionDef f -> List.exists (W.exists_expr is_globals) (f.decorators @ f.fargs.defaults) || List.exists uses f.body
        | A.ClassDef c -> List.exists uses c.cbody
        | _ -> List.exists (List.exists uses) (W.blocks s)) in
  if List.mem "globals" (names @ imports @ classes) || not (List.exists uses m.body) then m
  else begin
    List.iter targets m.body;
    let body = List.map (Ctxmgr.map_stmt expr) m.body in
    match !first with
    | None -> m
    | Some at ->
      let k = ref 100_000 in
      let loc () = incr k; { at with A.col = !k } in
      let e desc = A.mk desc (loc ()) in
      let st s = { A.s; sloc = loc () } in
      let name n = e (A.Name n) and text s = e (A.Constant (A.Str s)) in
      let raise_ exc args = st (A.Raise (Some (e (A.Call (name exc, args, []))), None)) in
      let given = [ "name"; "other"; "has_other"; "there" ] in
      let of_module = List.filter (fun n -> !any_name || List.mem n !asked) @@ List.sort_uniq compare (classes @ List.filter (fun n -> not (List.mem n (imports @ of_every_module))) names) in
      (* (a variable of the module that a parameter of the function would hide) *)
      let hidden n = List.mem n given in
      let answer n = [ st (A.If (name "there", [ st (A.Expr (name n)); st (A.Return (Some (e (A.Constant (A.Bool true))))) ], [])); st (A.Return (Some (name n))) ] in
      let tests = List.map (fun n -> st (A.If (e (A.Compare (name "name", [ A.Eq ], [ text n ])), answer n, []))) (List.filter (fun n -> not (hidden n)) of_module) in
      let no_values = List.sort_uniq compare (List.filter hidden of_module @ imports @ of_every_module) in
      let refused = st (A.If (e (A.Compare (name "name", [ A.In ], [ e (A.Tuple (List.map text no_values)) ])),
                              [ raise_ "TypeError" [ e (A.BinOp (e (A.BinOp (text "globals()['", A.Add, name "name")), A.Add, text "'] is not supported by Snakehead yet")) ] ], [])) in
      let missing = st (A.If (name "has_other", [ st (A.Return (Some (name "other"))) ], [])) in
      let guarded = st (A.Try (tests @ [ refused ], [ { A.htype = Some (name "NameError"); hname = None; hbody = [ st A.Pass ]; hloc = loc () } ], [], [])) in
      let arg n = { A.name = n; annotation = Some (name "Any"); aloc = loc () } in
      let f = { A.fname = reader; type_params = []; decorators = []; returns = Some (name "Any"); is_async = false;
                fargs = { A.posonlyargs = []; args = List.map arg given; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None;
                          defaults = [ e (A.Constant A.None_); e (A.Constant (A.Bool false)); e (A.Constant (A.Bool false)) ] };
                body = [ guarded; missing; raise_ "KeyError" [ name "name" ] ] } in
      let rec put = function
        | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ } | A.Import _ | A.ImportFrom _; _ } as s) :: rest -> s :: put rest
        (* (numbered in the order of the text, each statement around what is in it: the names of one that has an error are found by its place) *)
        | rest ->
          let n = ref 50_000 in
          let next ~over = incr n; { at with A.col = !n; end_line = at.A.line; end_col = if over then 99_999 else !n } in
          let rec number (s : A.stmt) =
            let sloc = next ~over:true in
            let all = List.map number in
            let s = { s with A.s = (match s.A.s with
                | A.If (c, a, b) -> let a = all a in A.If (c, a, all b)
                | A.Try (b, hs, o, f) -> let b = all b in A.Try (b, List.map (fun (h : A.handler) -> { h with hbody = all h.hbody }) hs, all o, all f)
                | A.FunctionDef f -> A.FunctionDef { f with body = all f.body }
                | d -> d) } in
            let s = match s.s with
              | A.If (c, a, b) -> { s with s = A.If (Ctxmgr.map_expr (fun e -> { e with A.loc = { sloc with A.end_col = sloc.A.col } }) c, a, b) }
              | A.Return _ | A.Expr _ | A.Raise _ -> Ctxmgr.map_stmt (fun e -> { e with A.loc = next ~over:false }) s
              | _ -> s in
            { s with sloc } in
          number { A.s = A.FunctionDef f; sloc = loc () } :: rest in
      { A.body = put body }
  end

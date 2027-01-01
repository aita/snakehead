(* SPDX-License-Identifier: MIT *)
(* Attributes of a module's functions, in dynamic code: each is a variable of the module, where the program writes the function's name.

       def f():                               def f():
           if f.data is None:                     global f$data
               f.data = load()                    if f$data_of() is None:
           return f.data                              f$data = load()
       f.data = None                              return f$data_of()
                                              f$data = None

   f$data_of() reads the variable, and where it has no value yet raises CPython's AttributeError. hasattr(f, "data") and
   getattr(f, "data", other) read it too. A function that is also a value (g = f, a decorator's argument) keeps its attributes in the
   runtime, which is slower. Taken only where the module defines f once, without a decorator, and its own
   statements store the attribute (a decorated or a nested function's, and one that functions alone store, stay the errors they are). *)

module A = Ast
module W = Ast_walk

let variable f n = Printf.sprintf "_dyn_attr_%s$%s" f n
let reader f n = Printf.sprintf "_dyn_attr_%s$%s$of" f n

(* [s] with [f] of each expression of its own, not of its blocks' *)
let own_mapped f (s : A.stmt) =
  let kept = Queue.create () in
  let bare = W.map_blocks (fun b -> Queue.push b kept; []) s in
  let mapped = Ctxmgr.map_stmt f bare in
  W.map_blocks (fun _ -> Queue.pop kept) mapped

let special n = String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n

let module_ ~main (m : A.module_) : A.module_ =
  let defs = List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f when f.decorators = [] -> Some f.fname
      | _ -> None) m.body in
  (* the attributes that the module's own statements store, by the functions: a variable that functions alone store is none of the module's *)
  let stored = Hashtbl.create 4 in
  let rec find names (s : A.stmt) =
    let rec target (e : A.expr) = match e.desc with
      | A.Attribute ({ desc = A.Name f; _ }, n) when List.mem f names && not (special n) -> Hashtbl.replace stored (f, n) e.loc
      | A.Tuple xs | A.List xs -> List.iter target xs
      | A.Starred x -> target x
      | _ -> () in
    (match s.s with
     | A.Assign (ts, _) -> List.iter target ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
     | _ -> ());
    List.iter (List.iter (find names)) (W.blocks s) in
  if defs = [] then m
  else begin
    List.iter (find defs) m.body;
    if Hashtbl.length stored = 0 then m
    else begin
      let once f = List.length (List.filter (( = ) f) defs) = 1 && W.binding_sites m.body f <= 1 && not (List.mem f (W.rebound_globals m.body))
                   && not (List.mem f (W.other_bindings m.body)) in
      (* (a lambda's parameter or a comprehension's variable of the same name) *)
      let hidden = W.inner_names ~functions:false m.body in
      (* a function that is a value somewhere keeps them itself (snakehead::dyn::function_dict), as every one of another module than the main *)
      let values = Hashtbl.create 8 in
      let rec see (e : A.expr) = match e.desc with
        | A.Name n -> Hashtbl.replace values n ()
        | A.Call ({ desc = A.Name n; _ }, args, kws) when n <> "hasattr" && n <> "getattr" -> List.iter see args; List.iter (fun (k : A.keyword) -> see k.value) kws
        | A.Call ({ desc = A.Name ("hasattr" | "getattr"); _ }, { desc = A.Name _; _ } :: { desc = A.Constant _; _ } :: rest, []) -> List.iter see rest
        | A.Attribute ({ desc = A.Name _; _ }, n) when not (special n) || List.mem n [ "__name__"; "__qualname__"; "__doc__" ] -> ()
        | _ -> List.iter see (W.children e) in
      let rec whole (s : A.stmt) =
        List.iter see (W.own_exprs s);
        (match s.s with
         | A.FunctionDef g -> List.iter see (g.decorators @ g.fargs.defaults @ List.filter_map Fun.id g.fargs.kw_defaults); List.iter whole g.body
         | A.ClassDef c -> List.iter see (c.cdecorators @ c.bases); List.iter whole c.cbody
         | A.Delete ts -> List.iter see ts
         | _ -> ());
        List.iter (List.iter whole) (W.blocks s) in
      List.iter whole m.body;
      let taken = List.filter (fun f -> main && once f && not (Hashtbl.mem hidden f) && not (Hashtbl.mem values f)) defs in
      let is names f n = List.mem f names && Hashtbl.mem stored (f, n) in
      let read (e : A.expr) f n args = { e with A.desc = A.Call (A.mk (A.Name (reader f n)) e.loc, args, []) } in
      let yes (e : A.expr) k = A.mk (A.Constant (A.Bool true)) { e.loc with col = e.loc.col + k } in
      let expr names (e : A.expr) = match e.desc with
        | A.Attribute ({ desc = A.Name f; _ }, n) when is names f n -> read e f n []
        | A.Call ({ desc = A.Name "hasattr"; _ }, [ { desc = A.Name f; _ }; { desc = A.Constant (A.Str n); _ } ], []) when is names f n ->
          read e f n [ A.mk (A.Constant (A.Bool false)) e.loc; yes e 1; yes e 2 ]
        | A.Call ({ desc = A.Name "getattr"; _ }, { desc = A.Name f; _ } :: { desc = A.Constant (A.Str n); _ } :: ([] | [ _ ] as other), []) when is names f n ->
          read e f n (match other with [ o ] -> [ o; yes e 1 ] | _ -> [])
        | _ -> e in
      let rec stmt names globals (s : A.stmt) : A.stmt list =
        let inside = List.concat_map (stmt names globals) in
        match s.s with
        | A.FunctionDef g ->
          let bound = W.own_names g in
          let names' = List.filter (fun n -> not (Hashtbl.mem bound n)) names in
          let own = Hashtbl.create 4 in
          let body = List.concat_map (stmt names' own) g.body in
          let body = match List.of_seq (Hashtbl.to_seq_keys own) with
            | [] -> body
            | ns ->
              let decl = { A.s = A.Global (List.sort compare ns); sloc = (List.hd g.body).sloc } in
              (match body with
               | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: decl :: rest
               | _ -> decl :: body) in
          (match (Ctxmgr.map_stmt (expr names) { s with s = A.FunctionDef { g with body = [] } }).s with
           | A.FunctionDef g -> [ { s with s = A.FunctionDef { g with body } } ]
           | _ -> assert false)
        | A.ClassDef c ->
          (match (Ctxmgr.map_stmt (expr names) { s with s = A.ClassDef { c with cbody = [] } }).s with
           | A.ClassDef c' -> [ { s with s = A.ClassDef { c' with cbody = inside c.cbody } } ]
           | _ -> assert false)
        | _ ->
          let rec target (e : A.expr) = match e.desc with
            | A.Attribute ({ desc = A.Name f; _ }, n) when is names f n -> Hashtbl.replace globals (variable f n) (); { e with desc = A.Name (variable f n) }
            | A.Tuple xs -> { e with desc = A.Tuple (List.map target xs) }
            | A.List xs -> { e with desc = A.List (List.map target xs) }
            | A.Starred x -> { e with desc = A.Starred (target x) }
            | _ -> e in
          let before, s = match s.s with
            | A.Assign (ts, v) -> ([], { s with s = A.Assign (List.map target ts, v) })
            | A.AnnAssign (t, a, v, simple) ->
              let t' = target t in
              ([], if t' == t then s else { s with s = (match v with Some v -> A.Assign ([ t' ], v) | None -> ignore (a, simple); A.Pass) })
            | A.For (t, it, b, o) -> ([], { s with s = A.For (target t, it, b, o) })
            | A.AugAssign (t, o, v) ->
              let t' = target t in
              (* (one that is not there yet: the AttributeError first) *)
              ((if t' == t then [] else [ { s with s = A.Expr (expr names t) } ]), { s with s = A.AugAssign (t', o, v) })
            | _ -> ([], s) in
          before @ [ W.map_blocks inside (own_mapped (expr names) s) ] in
      let body = List.concat_map (stmt taken (Hashtbl.create 1)) m.body in
      let readers = List.concat (List.mapi (fun i ((f, n), (at : A.loc)) ->
          if not (List.mem f taken) then [] else
            (* (each in columns of its own, a statement around its expressions: who asks what is at an error's place finds it) *)
            let k = ref (i * 100 mod A.copy_columns) in
            let loc () = incr k; { at with A.line = 0; end_line = 0; col = !k } in
            let e desc = A.mk desc (loc ()) and st s = let from = loc () in let s = s () in { A.s; sloc = { from with end_col = (loc ()).col } } in
            let name n = e (A.Name n) in
            let arg n = { A.name = n; annotation = Some (name "Any"); aloc = loc () } in
            let no = e (A.Constant (A.Bool false)) and no' = e (A.Constant (A.Bool false)) in
            let message = Printf.sprintf "'function' object has no attribute '%s'" n in
            let there () =
              let first = st (fun () -> A.Assign ([ name "found" ], name (variable f n))) in
              let asked = st (fun () -> A.If (name "there", [ st (fun () -> A.Return (Some (e (A.Constant (A.Bool true))))) ], [])) in
              [ first; asked; st (fun () -> A.Return (Some (name "found"))) ] in
            let absent () =
              let other = st (fun () -> A.If (name "has_other", [ st (fun () -> A.Return (Some (name "other"))) ], [])) in
              [ other; st (fun () -> A.Raise (Some (e (A.Call (name "AttributeError", [ e (A.Constant (A.Str message)) ], []))), Some (e (A.Constant A.None_)))) ] in
            [ st (fun () -> A.FunctionDef {
                A.fname = reader f n; type_params = []; decorators = []; returns = Some (name "Any"); is_async = false;
                fargs = { A.posonlyargs = []; args = List.map arg [ "other"; "has_other"; "there" ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None;
                          defaults = [ e (A.Constant A.None_); no; no' ] };
                body = [ st (fun () -> let there = there () in
                              A.Try (there, [ { A.htype = Some (name "NameError"); hname = None; hbody = absent (); hloc = loc () } ], [], [])) ] }) ])
          (List.sort compare (List.of_seq (Hashtbl.to_seq stored)))) in
      if readers = [] then m
      else
        let rec put = function
          | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ } | A.Import _ | A.ImportFrom _; _ } as s) :: rest -> s :: put rest
          | rest -> readers @ rest in
        { A.body = put body }
    end
  end

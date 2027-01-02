(* SPDX-License-Identifier: MIT *)
(* A variable of a function that a generator nested in it reads, or sets by `nonlocal`, in dynamic code. A nested generator takes the
   values of what it captures when its def runs (Check_functions.nested_generator), which is the variable itself only where nothing gives
   that another value. Another one is kept in an object that they share:

       def f():                              def f():
           n = 0                                 _snk_cell_n = cell("n")
           def g():                              _snk_cell_n.v = 0
               nonlocal n                        def g():
               n += 1                                _snk_cell_n.v += 1
               yield n                               yield _snk_cell_n.v
           return list(g()), n                   return list(g()), _snk_cell_n.v

   Such a variable is one that is bound more than once, in a loop, by a nested function, or after the generator's def (a function
   defined below it, the generator itself). Not one that an `except`, an import, a pattern, a := or a del binds, or a class in the function reads:
   that stays the error it is. *)

module A = Ast
module W = Ast_walk

let args_of (a : A.arguments) = a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg
let reads x (e : A.expr) =
  let found = ref false in
  ignore (W.replace_names (fun n _ -> if n = x then found := true; None) e);
  !found

let outer_exprs (f : A.funcdef) = f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults

(* Whether the nested function [g] has a variable [x] of its own *)
let binds_own (g : A.funcdef) x =
  List.mem_assoc x (W.global_decls g.body)
  || (not (List.mem x (W.nonlocal_names g.body))
      && (List.exists (fun (a : A.arg) -> a.name = x) (args_of g.fargs) || Hashtbl.mem (W.own_names g) x))

(* Whether [x] of the function around is read or set inside the statement, in a nested function's body: by a generator ([gen]) *)
let rec captured ~gen ~inside x (s : A.stmt) = match s.s with
  | A.FunctionDef g ->
    List.exists (fun e -> inside && reads x e) (outer_exprs g)
    || (not (binds_own g x)
        && (let inside = if gen then W.contains_yield g.body || g.is_async else true in
            List.exists (captured ~gen ~inside x) g.body || (inside && List.mem x (W.nonlocal_names g.body))))
  | A.ClassDef c -> List.exists (captured ~gen ~inside x) c.cbody || (inside && List.exists (reads x) c.bases)
  | _ -> (inside && List.exists (reads x) (W.own_exprs s @ (match s.s with A.Delete ts -> ts | _ -> [])))
         || List.exists (List.exists (captured ~gen ~inside x)) (W.blocks s)

exception Stays

let cell_name x = "_snk_cell_" ^ x

(* [classes]: the methods of classes in the function read it too (Class_scopes) *)
let convert ?(classes = false) x (f : A.funcdef) : A.funcdef =
  let value loc = A.mk (A.Attribute (A.mk (A.Name (cell_name x)) loc, "v")) loc in
  let walrus = ref false in
  let expr e =
    if W.exists_expr (fun (e : A.expr) -> match e.desc with A.NamedExpr ({ desc = A.Name n; _ }, _) -> n = x | _ -> false) e then walrus := true;
    W.replace_names (fun n loc -> if n = x then Some (value loc) else None) e in
  let fargs (a : A.arguments) = { a with defaults = List.map expr a.defaults; kw_defaults = List.map (Option.map expr) a.kw_defaults } in
  let count = ref 0 in
  let rec block ~own body = match List.concat_map (stmt ~own) body with [] when body <> [] -> [ { (List.hd body) with s = A.Pass } ] | b -> b
  and stmt ~own (s : A.stmt) : A.stmt list =
    let eo = Option.map expr in
    let block = block ~own in
    let one d = [ { s with s = d } ] in
    match s.s with
    | A.FunctionDef g ->
      let g' = { g with decorators = List.map expr g.decorators; fargs = fargs g.fargs } in
      let g' = if binds_own g x then g' else { g' with body = (match List.concat_map (stmt ~own:false) g.body with [] -> [ { s with s = A.Pass } ] | b -> b) } in
      if own && g.fname = x then begin
        incr count;
        let full = Printf.sprintf "%s$%d" (Made.written_name x) (200_000 + !count) in
        Hashtbl.replace Diag.shown_names full (Made.written_name x);
        let at = { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col } in
        [ { s with s = A.FunctionDef { g' with fname = full } }; { A.sloc = at; s = A.Assign ([ value at ], A.mk (A.Name full) at) } ]
      end
      else one (A.FunctionDef g')
    | A.ClassDef c when classes ->
      if own && c.cname = x then raise Stays;
      (* (a name that the class's body binds is the class's there, not in its methods) *)
      let mine = Hashtbl.mem (W.assigned_names c.cbody) x || List.exists (fun (b : A.stmt) -> match b.s with A.ClassDef k -> k.cname = x | _ -> false) c.cbody in
      let expr' e = if mine then e else expr e in
      let cbody = List.concat_map (fun (b : A.stmt) -> match b.s with
          | A.FunctionDef g ->
            let fargs (a : A.arguments) = { a with A.defaults = List.map expr' a.defaults; kw_defaults = List.map (Option.map expr') a.kw_defaults } in
            let body = if binds_own g x then g.body else (match List.concat_map (stmt ~own:false) g.body with [] -> [ { b with s = A.Pass } ] | l -> l) in
            [ { b with s = A.FunctionDef { g with decorators = List.map expr' g.decorators; fargs = fargs g.fargs; body } } ]
          | A.ClassDef _ -> stmt ~own:false b
          | _ -> if mine then [ b ] else stmt ~own:false b) c.cbody in
      one (A.ClassDef { c with bases = List.map expr c.bases; cdecorators = List.map expr c.cdecorators;
                               keywords = List.map (fun (k : A.keyword) -> { k with value = expr k.value }) c.keywords;
                               cbody = if cbody = [] then [ { s with s = A.Pass } ] else cbody })
    | A.ClassDef c -> if captured ~gen:false ~inside:true x s || (own && c.cname = x) then raise Stays else [ s ]
    | A.Nonlocal ns -> (match List.filter (( <> ) x) ns with [] -> [] | ns -> one (A.Nonlocal ns))
    | A.Global ns when List.mem x ns -> raise Stays
    | A.Import _ | A.ImportFrom _ -> if List.mem x (W.import_names s) then raise Stays else [ s ]
    | A.Delete ts -> if List.exists (fun (t : A.expr) -> List.mem x (W.target_names t)) ts then raise Stays else one (A.Delete (List.map expr ts))
    | A.Return v -> one (A.Return (eo v))
    (* (x = yield ..., whose value goes to a name alone) *)
    | A.Assign ([ { desc = A.Name n; loc } ], ({ desc = A.Yield _ | A.YieldFrom _ | A.Await _; _ } as v)) when n = x ->
      let held = A.mk (A.Name ("_snk_given_" ^ x)) loc in
      [ { s with s = A.Assign ([ held ], expr v) }; { A.s = A.Assign ([ value loc ], held); sloc = { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col } } ]
    | A.Assign (ts, v) -> one (A.Assign (List.map expr ts, expr v))
    | A.AugAssign (t, o, v) -> one (A.AugAssign (expr t, o, expr v))
    | A.AnnAssign ({ desc = A.Name n; loc }, _, v, _) when n = x -> (match v with Some v -> one (A.Assign ([ value loc ], expr v)) | None -> [])
    | A.AnnAssign (t, h, v, simple) -> one (A.AnnAssign (expr t, h, eo v, simple))
    | A.For (t, it, b, o) -> one (A.For (expr t, expr it, block b, if o = [] then [] else block o))
    | A.While (c, b, o) -> one (A.While (expr c, block b, if o = [] then [] else block o))
    | A.If (c, b, o) -> one (A.If (expr c, block b, if o = [] then [] else block o))
    | A.With (items, b) ->
      one (A.With (List.map (fun (i : A.withitem) -> { A.context_expr = expr i.context_expr; optional_vars = eo i.optional_vars }) items, block b))
    | A.Raise (a, b) -> one (A.Raise (eo a, eo b))
    | A.Try (b, hs, o, fin) ->
      let handler (h : A.handler) = if h.hname = Some x then raise Stays else { h with htype = eo h.htype; hbody = block h.hbody } in
      one (A.Try (block b, List.map handler hs, (if o = [] then [] else block o), if fin = [] then [] else block fin))
    | A.Assert (a, b) -> one (A.Assert (expr a, eo b))
    | A.Expr e -> one (A.Expr (expr e))
    | A.Match (e, cases) ->
      one (A.Match (expr e, List.map (fun (c : A.match_case) ->
          if List.mem x (W.pattern_names c.pattern) || List.exists (reads x) (W.pattern_exprs c.pattern) then raise Stays;
          { c with guard = eo c.guard; mbody = block c.mbody }) cases))
    | A.Global _ | A.Pass | A.Break | A.Continue -> [ s ] in
  let body = block ~own:true f.body in
  if !walrus then raise Stays;
  let at = let l = (List.hd f.body).sloc in { l with end_line = l.line; end_col = l.col } in
  let e d = A.mk d at in
  let made = { A.sloc = at; s = A.Assign ([ e (A.Name (cell_name x)) ], e (A.Call (e (A.Name "_snk_cell"), [ e (A.Constant (A.Str (Made.written_name x))) ], []))) } in
  let given = if List.exists (fun (a : A.arg) -> a.name = x) (args_of f.fargs) then [ { A.sloc = { at with col = at.col + 1 }; s = A.Assign ([ value { at with col = at.col + 1 } ], e (A.Name x)) } ] else [] in
  let doc, rest = match body with
    | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
    | b -> ([], b) in
  { f with body = doc @ (made :: given) @ rest }

(* Where the variable [x] of [f] is bound: how many times, whether in a loop, and the first line (0 of a parameter) *)
let bindings (f : A.funcdef) x =
  let param = List.exists (fun (a : A.arg) -> a.name = x) (args_of f.fargs) in
  let n = ref (if param then 1 else 0) and looped = ref false and first = ref (if param then 0 else max_int) in
  let rec stmt ~loop (s : A.stmt) =
    let here = match s.s with
      | A.FunctionDef g -> g.fname = x
      | A.ClassDef c -> c.cname = x
      | A.Assign (ts, _) -> List.exists (fun t -> List.mem x (W.target_names t)) ts
      | A.AugAssign (t, _, _) | A.AnnAssign (t, _, Some _, _) | A.For (t, _, _, _) -> List.mem x (W.target_names t)
      | A.With (items, _) -> List.exists (fun (i : A.withitem) -> Option.fold ~none:false ~some:(fun t -> List.mem x (W.target_names t)) i.optional_vars) items
      | _ -> false in
    if here then (incr n; first := min !first s.sloc.line; if loop || (match s.s with A.For _ -> true | _ -> false) then looped := true);
    match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> ()
    | A.For _ | A.While _ -> List.iter (List.iter (stmt ~loop:true)) (W.blocks s)
    | _ -> List.iter (List.iter (stmt ~loop)) (W.blocks s) in
  List.iter (stmt ~loop:false) f.body;
  (!n, !looped, !first)

(* Whether the statement [d] of the function that has [x] sets it in a nested function *)
let rec sets x (s : A.stmt) = match s.s with
  | A.FunctionDef g -> List.mem x (W.nonlocal_names g.body) || (not (binds_own g x) && List.exists (sets x) g.body)
  | A.ClassDef c -> List.exists (sets x) c.cbody
  | _ -> List.exists (List.exists (sets x)) (W.blocks s)

(* The variables of [f] to keep so *)
let shared (f : A.funcdef) =
  let params = List.map (fun (a : A.arg) -> a.name) (args_of f.fargs) in
  let own = Hashtbl.copy (W.own_names f) in
  List.iter (fun n -> Hashtbl.replace own n ()) params;
  List.iter (Hashtbl.remove own) (W.nonlocal_names f.body @ List.map fst (W.global_decls f.body));
  let bindings = bindings f in
  (* the defs, each with the functions in the function's own blocks *)
  let rec defs (s : A.stmt) = match s.s with
    | A.FunctionDef _ -> [ s ]
    | A.ClassDef _ -> []
    | _ -> List.concat_map (List.concat_map defs) (W.blocks s) in
  let defs = List.concat_map defs f.body in
  if defs = [] then []
  else
    Hashtbl.fold (fun x () acc ->
        match List.filter (captured ~gen:true ~inside:false x) defs with
        | [] -> acc
        | by ->
          let n, looped, first = bindings x in
          let set = List.exists (sets x) defs in
          if n > 0 && (n > 1 || looped || set || List.exists (fun (d : A.stmt) -> d.sloc.line <= first) by) then x :: acc else acc) own []
    |> List.sort compare

let module_ (m : A.module_) : A.module_ =
  let used = ref false in
  let rec func (f : A.funcdef) =
    let f = List.fold_left (fun f x -> match convert x f with g -> used := true; g | exception Stays -> f) f (shared f) in
    { f with body = List.map stmt f.body }
  and stmt (s : A.stmt) : A.stmt = match s.s with
    | A.FunctionDef f -> { s with s = A.FunctionDef (func f) }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
    | _ -> W.map_blocks (List.map stmt) s in
  let body = List.map stmt m.body in
  if !used then { A.body = Implicit_import.add ~m:"_dyn_cell" ~as_:"_snk_cell" "cell" body } else m

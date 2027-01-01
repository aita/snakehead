(* SPDX-License-Identifier: MIT *)
(* locals() in a function of dynamic code, and globals()["x"] = v of a name that is written out:

       def f(a):                             def f(a):
           b = 1                                 b = 1
           return "%(a)s" % locals()             return "%(a)s" % {"a": a, "b": b}
       globals()["x"] = 1                    x = 1

   and a variable that only functions bind gets a place in the module.

   Where the function's own statements before it do not say that each variable has a value, locals() asks each as it runs
   (locals_of([("a", lambda: a), ...]) of stdlib/_dyn_vars.py). *)

module A = Ast
module W = Ast_walk

let is_call n (e : A.expr) = match e.desc with A.Call ({ desc = A.Name m; _ }, [], []) -> m = n | _ -> false

let is_name s = s <> "" && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) s && not (s.[0] >= '0' && s.[0] <= '9')

let params (a : A.arguments) =
  List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)

(* The names that a statement binds whenever it ends, in the order of their first places; None: it may bind others too *)
let surely (s : A.stmt) : string list option =
  let all = Hashtbl.fold (fun n () xs -> n :: xs) (W.assigned_names [ s ]) [] in
  match s.s with
  | A.Assign (ts, _) -> Some (List.concat_map W.target_names ts)
  | A.AnnAssign (t, _, Some _, _) -> Some (W.target_names t)
  | A.With (items, []) -> Some (List.concat_map (fun (i : A.withitem) -> Option.fold ~none:[] ~some:W.target_names i.optional_vars) items)
  | A.Delete _ -> None
  | A.FunctionDef f -> Some [ f.fname ]
  | A.ClassDef c -> Some [ c.cname ]
  | A.Import _ | A.ImportFrom _ -> Some (W.import_names s)
  | _ -> if all = [] && W.import_names s = [] then Some [] else None

(* The function's variables in CPython's order: its parameters, those it binds in the order of their first places, those of them that a
   function inside it reads, and those of the functions around it *)
let variables ~outer (f : A.funcdef) =
  let mine = ref [] in
  let add n = if not (List.mem n !mine) then mine := n :: !mine in
  let globals = ref [] and freed = ref [] and inner = Hashtbl.create 8 and reads = Hashtbl.create 16 in
  List.iter (W.names_in_stmt reads) f.body;
  let rec inside (e : A.expr) = (match e.desc with A.Lambda _ -> W.names_in_expr inner e | _ -> ()); List.iter inside (W.children e) in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Global ns -> globals := ns @ !globals
     | A.Nonlocal ns -> freed := ns @ !freed
     | A.FunctionDef g -> add g.fname; List.iter (W.names_in_stmt inner) g.body
     | A.ClassDef c -> add c.cname; List.iter (W.names_in_stmt inner) c.cbody
     | A.Assign (ts, v) -> List.iter add (W.walrus_in v); List.iter (fun t -> List.iter add (W.target_names t)) ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> List.iter add (W.target_names t)
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter (fun t -> List.iter add (W.target_names t)) i.optional_vars) items
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter add (W.pattern_names c.pattern)) cases
     | A.Import _ | A.ImportFrom _ -> List.iter add (W.import_names s)
     | _ -> List.iter (fun e -> List.iter add (W.walrus_in e)) (W.own_exprs s));
    List.iter inside (W.own_exprs s);
    match s.s with
    | A.Try (b, hs, o, fin) ->
      List.iter stmt b;
      List.iter (fun (h : A.handler) -> Option.iter add h.hname; List.iter stmt h.hbody) hs;
      List.iter stmt o; List.iter stmt fin
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt f.body;
  let ps = params f.fargs in
  let own = List.filter (fun n -> not (List.mem n ps || List.mem n !globals || List.mem n !freed)) (List.rev !mine) in
  let shared, plain = List.partition (Hashtbl.mem inner) own in
  let foreign = List.sort_uniq compare (List.filter (fun n -> (Hashtbl.mem reads n || List.mem n !freed) && not (List.mem n (ps @ own @ !globals))) outer) in
  (* (names that the compiler gave are none of the program's) *)
  List.filter (fun n -> is_name n && not (String.starts_with ~prefix:"_snk_" n)) (ps @ plain @ List.sort compare shared @ foreign)

let reader = "_snk_of_locals"
let places = ref 0

let function_ ~used ~outer (f : A.funcdef) : A.funcdef =
  let all = lazy (variables ~outer f) in
  if List.mem "locals" (params f.fargs) then f
  else begin
    let dict bound (e : A.expr) =
      Ctxmgr.map_expr (fun (e : A.expr) ->
          if not (is_call "locals" e) then e
          else
            let mk d = A.mk d e.loc in
            let text n = mk (A.Constant (A.Str n)) in
            match bound with
            | Some b when List.for_all (fun n -> List.mem n b) (Lazy.force all) || (b = [] && Lazy.force all = []) ->
              mk (A.Dict (List.map (fun n -> Some (text n)) (Lazy.force all), List.map (fun n -> mk (A.Name n)) (Lazy.force all)))
            | _ ->
              used := true;
              let none = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
              (* (a lambda is known by its place) *)
              let at n = incr places; { e.loc with col = e.loc.col + (100_000 * !places) + n } in
              mk (A.Call (mk (A.Name reader), [ mk (A.List (List.map (fun n ->
                  mk (A.Tuple [ text n; A.mk (A.Lambda (none, A.mk (A.Name n) (at 2))) (at 0) ])) (Lazy.force all))) ], []))) e in
    let rec block bound (body : A.stmt list) = List.rev (snd (List.fold_left (fun (bound, out) (s : A.stmt) ->
        let s' = match s.s with
          | A.FunctionDef _ | A.ClassDef _ -> s
          | _ ->
            (* (the blocks first: none of theirs is left to the statement's own) *)
            let s = W.map_blocks (block None) s in
            if List.exists (W.exists_expr (is_call "locals")) (W.own_exprs s) then W.map_own_exprs (dict bound) s else s in
        let bound = match bound, surely s with
          | Some b, Some xs -> Some (List.sort_uniq compare (xs @ b))
          | _ -> None in
        (bound, s' :: out)) (bound, []) body)) in
    { f with body = block (Some (params f.fargs)) f.body }
  end

(* A variable that only functions bind (`global x`): the module's own too, without a value until one has run *)
let given_by_functions (body : A.stmt list) =
  let top = W.assigned_names body in
  let rec imported (s : A.stmt) = W.import_names s @ List.concat_map (List.concat_map imported) (W.blocks s) in
  List.iter (fun n -> Hashtbl.replace top n ()) (List.concat_map imported body);
  let rec defs (s : A.stmt) = Option.iter (fun n -> Hashtbl.replace top n ()) (W.def_name s); List.iter (List.iter defs) (W.blocks s) in
  List.iter defs body;
  let found = ref [] in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f ->
       let own = W.assigned_names f.body in
       let rec declared (s : A.stmt) = (match s.s with
           | A.Global ns -> List.iter (fun n -> if Hashtbl.mem own n && not (Hashtbl.mem top n || List.mem n !found) then found := n :: !found) ns
           | _ -> ()); List.iter (List.iter declared) (W.blocks s) in
       List.iter declared f.body;
       List.iter stmt f.body
     | A.ClassDef c -> List.iter stmt c.cbody
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  match !found, List.rev body with
  | [], _ | _, [] -> body
  | names, last :: _ ->
    let at = { last.sloc with A.line = last.sloc.end_line; col = last.sloc.end_col + 1 } in
    let e d = A.mk d at in
    let unset = List.map (fun n -> { A.sloc = at; s = A.Assign ([ e (A.Name n) ], e (A.Constant A.None_)) }) (List.rev names) in
    body @ [ { A.sloc = at; s = A.If (e (A.Constant (A.Bool false)), unset, []) } ]

let module_ (m : A.module_) : A.module_ =
  let uses n = Implicit_import.reads n m.body && not (Implicit_import.binds n m.body) in
  let locals = uses "locals" and globals = uses "globals" in
  let stores = ref [] and used = ref false in
  let item (t : A.expr) = match t.desc with
    | A.Subscript (g, { desc = A.Constant (A.Str n); _ }) when globals && is_call "globals" g && is_name n -> Some n
    | _ -> None in
  let store (s : A.stmt) =
    let t (t : A.expr) = match item t with Some n -> stores := n :: !stores; { t with desc = A.Name n } | None -> t in
    match s.s with
    | A.Assign (ts, v) -> { s with s = A.Assign (List.map t ts, v) }
    | A.AugAssign (x, op, v) -> { s with s = A.AugAssign (t x, op, v) }
    | A.Delete ts -> { s with s = A.Delete (List.map t ts) }
    | _ -> s in
  let rec stmt ~outer (s : A.stmt) : A.stmt = match s.s with
    | A.FunctionDef f ->
      let own = Hashtbl.fold (fun n () xs -> n :: xs) (W.assigned_names f.body) (params f.fargs) in
      let before = !stores in
      stores := [];
      let body = List.map (stmt ~outer:(own @ outer)) f.body in
      let mine = List.sort_uniq compare !stores in
      stores := before;
      List.iter (fun n -> if List.mem n own || List.mem n outer then Diag.error s.sloc "globals()['%s'] = ... in a function that has a variable %s is not supported yet" n n) mine;
      let declared = List.concat_map (fun (s : A.stmt) -> match s.s with A.Global ns -> ns | _ -> []) f.body in
      let mine = List.filter (fun n -> not (List.mem n declared)) mine in
      let body = if mine = [] then body else
          let g = { A.sloc = (match body with s :: _ -> s.sloc | [] -> s.sloc); s = A.Global mine } in
          (match body with ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> d :: g :: rest | _ -> g :: body) in
      let f = { f with body } in
      { s with s = A.FunctionDef (if locals then function_ ~used ~outer f else f) }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (stmt ~outer) c.cbody } }
    | _ -> store (W.map_blocks (List.map (stmt ~outer)) s) in
  let body = if locals || globals then List.map (stmt ~outer:[]) m.body else m.body in
  let body = given_by_functions body in
  { A.body = (if !used then Implicit_import.add ~m:"_dyn_vars" ~as_:reader "locals_of" body else body) }

(* SPDX-License-Identifier: MIT *)
(* A range held in a local that one loop alone reads, in dynamic code:

       times = range(n)                 times = <the int that n is>
       began = perf_counter()    -->    began = perf_counter()
       for _ in times: ...              for _ in range(times): ...

   The loop then counts on machine ints, where the object's iterator gives an Any at each round. What range(n) raises of an [n] that is no
   int is raised where it stands, as before ([bound], Semantic.Check). Taken where the local is named twice in its function, at the
   assignment and by the loop, both in one block, and nothing asks for the function's names. range(0, n) alike. *)

module A = Ast
module W = Ast_walk

let bound = "bound of a held range"

(* How often each name stands in a body, whatever for, nested functions and all; none where the names may be read by their text *)
let mentions (body : A.stmt list) =
  let count = Hashtbl.create 16 and open_ = ref false in
  let add n = Hashtbl.replace count n (1 + Option.value (Hashtbl.find_opt count n) ~default:0) in
  let expr e = ignore (W.exists_expr (fun (e : A.expr) -> (match e.desc with
      | A.Name ("locals" | "vars" | "eval" | "exec" | "dir") -> open_ := true
      | A.Name n -> add n
      | A.Lambda (a, _) -> List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg)
      | _ -> ()); false) e) in
  let rec stmt (s : A.stmt) =
    List.iter expr (W.own_exprs s);
    List.iter (List.iter stmt) (W.blocks s);
    match s.s with
    | A.Delete ts -> List.iter expr ts
    | A.Global ns | A.Nonlocal ns -> List.iter (fun n -> add n; add n; add n) ns
    | A.Import als | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> add (Option.value a.asname ~default:a.aname)) als
    | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter add h.hname; Option.iter expr h.htype) hs
    | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter add (W.pattern_names c.pattern)) cases
    | A.FunctionDef f ->
      add f.fname;
      List.iter expr (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
      List.iter (fun (x : A.arg) -> add x.name) (f.fargs.posonlyargs @ f.fargs.args @ Option.to_list f.fargs.vararg @ f.fargs.kwonlyargs @ Option.to_list f.fargs.kwarg);
      List.iter stmt f.body
    | A.ClassDef c -> add c.cname; List.iter expr (c.bases @ c.cdecorators @ List.map (fun (k : A.keyword) -> k.value) c.keywords); List.iter stmt c.cbody
    | _ -> () in
  List.iter stmt body;
  if !open_ then None else Some count

let held (s : A.stmt) = match s.s with
  | A.Assign ([ { desc = A.Name r; _ } ], { desc = A.Call ({ desc = A.Name "range"; _ } as f, args, []); loc }) ->
    (match args with
     | [ { desc = A.Starred _; _ } ] -> None
     | [ n ] | [ { desc = A.Constant (A.Int "0"); _ }; n ] when (match n.desc with A.Starred _ -> false | _ -> true) -> Some (r, f, n, loc)
     | _ -> None)
  | _ -> None

let in_function (f : A.funcdef) : A.funcdef =
  let rec any (b : A.stmt list) = List.exists (fun s -> held s <> None || List.exists any (W.blocks s)) b in
  if not (any f.body) then f
  else match mentions f.body with
    | None -> f
    | Some count ->
      let params = let a = f.fargs in List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
      let rec block (b : A.stmt list) = match b with
        | [] -> []
        | s :: rest ->
          match held s with
          | Some (r, range, n, loc) when Hashtbl.find_opt count r = Some 2 && not (List.mem r params)
                                         && List.exists (fun (s : A.stmt) -> match s.s with A.For (_, { desc = A.Name x; _ }, _, _) -> x = r | _ -> false) rest ->
            let rest = List.map (fun (s : A.stmt) -> match s.s with
                | A.For (t, ({ desc = A.Name x; _ } as it), x1, x2) when x = r -> { s with s = A.For (t, { it with desc = A.Call ({ range with loc = it.loc }, [ it ], []) }, x1, x2) }
                | _ -> s) rest in
            let target = match s.s with A.Assign (ts, _) -> ts | _ -> [] in
            { s with s = A.Assign (target, { A.desc = A.Call ({ range with desc = A.Name bound }, [ n ], []); loc }) } :: block rest
          | _ -> W.map_blocks block s :: block rest in
      { f with body = block f.body }

let module_ (m : A.module_) : A.module_ =
  let found = ref false in
  let rec look (s : A.stmt) =
    if held s <> None then found := true;
    (match s.s with A.FunctionDef f -> List.iter look f.body | A.ClassDef c -> List.iter look c.cbody | _ -> ());
    List.iter (List.iter look) (W.blocks s) in
  List.iter look m.body;
  if not !found || Implicit_import.binds "range" m.body || Hashtbl.mem (W.inner_names ~functions:true m.body) "range" then m
  else
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f -> { s with s = A.FunctionDef (in_function { f with body = List.map stmt f.body }) }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
      | _ -> W.map_blocks (List.map stmt) s in
    { A.body = List.map stmt m.body }

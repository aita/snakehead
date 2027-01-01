(* SPDX-License-Identifier: MIT *)
(* eval() and exec() of dynamic code whose text is written in the program: the expression, or the statements, stand in place of the call.

       k = eval("h.a + 1")          k = h.a + 1
       exec("def f(x): return x")   def f(x): return x

   The text is a literal, literals joined by `+`, an f-string without values, or a name that one statement at the module's top gives such a
   text. Only where the text means there what it means to CPython, which gives it the module's variables and a copy of the function's:

   - at the module's top, outside a class: any expression, and any statements;
   - in a function: an expression, or statements that are expressions, without `:=`, lambda, comprehension, await or yield (a scope inside
     the text does not see the function's variables), whose names are parameters, those that an assignment of the function's own
     block gave a value before, the module's or built-ins. Another that the function assigns may have no value there, and one of a function
     around it is none that the text sees.

   Every other use, a second argument too, stays the error that it is. *)

module A = Ast
module W = Ast_walk

let rec each f (e : A.expr) = f e; List.iter (each f) (W.children e)

(* Where a statement is; of a function, what hides a name of the module's, and the parameters that keep their values *)
type where = At_top | In_function of (string -> bool) * string list | In_class

let module_ (m : A.module_) : A.module_ =
  let named = Hashtbl.create 2 in
  let note (e : A.expr) = match e.desc with A.Call ({ desc = A.Name ("eval" | "exec" as n); _ }, _, _) -> Hashtbl.replace named n () | _ -> () in
  let rec every (s : A.stmt) =
    List.iter (fun e -> each note e) (W.own_exprs s);
    List.iter every (match s.s with
        | A.FunctionDef f -> List.iter (each note) (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults); f.body
        | A.ClassDef c -> c.cbody
        | _ -> List.concat (W.blocks s)) in
  List.iter every m.body;
  let assigned = W.assigned_names m.body in
  let rec imported (s : A.stmt) = W.import_names s @ List.concat_map (List.concat_map imported) (W.blocks s) in
  let defined = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some f.fname | A.ClassDef c -> Some c.cname | _ -> None) m.body in
  let own = List.concat_map imported m.body @ defined in
  let bound n = Hashtbl.mem assigned n || List.mem n own in
  if Hashtbl.length named = 0 || List.for_all bound (List.of_seq (Hashtbl.to_seq_keys named)) then m
  else begin
    (* the texts of the module's names *)
    let count = Hashtbl.create 16 and texts = Hashtbl.create 16 in
    let rec global_of (s : A.stmt) = match s.s with
      | A.Global ns -> List.iter (fun n -> Hashtbl.replace count n 2) ns
      | A.FunctionDef f -> List.iter global_of f.body
      | A.ClassDef c -> List.iter global_of c.cbody
      | _ -> List.iter (List.iter global_of) (W.blocks s) in
    List.iter global_of m.body;
    List.iter (fun (s : A.stmt) ->
        Hashtbl.iter (fun n _ -> Hashtbl.replace count n (1 + Option.value (Hashtbl.find_opt count n) ~default:0)) (W.assigned_names [ s ]);
        match s.s with
        | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Constant (A.Str t); _ })) -> Hashtbl.replace texts n (t, s.sloc.line)
        | _ -> ()) m.body;
    let rec text hides (e : A.expr) = match e.desc with
      | A.Constant (A.Str t) -> Some t
      | A.BinOp (a, A.Add, b) -> (match text hides a, text hides b with Some a, Some b -> Some (a ^ b) | _ -> None)
      | A.JoinedStr xs -> List.fold_left (fun t x -> match t, text hides x with Some t, Some x -> Some (t ^ x) | _ -> None) (Some "") xs
      | A.Name n when not (hides n) && Hashtbl.find_opt count n = Some 1 && not (List.mem n own) ->
        Option.bind (Hashtbl.find_opt texts n) (fun (t, line) -> if line < e.loc.line then Some t else None)
      | _ -> None in
    (* (each part has a place of its own, on the line of the call) *)
    let k = ref 60_000 in
    let here (at : A.loc) = incr k; { at with A.col = !k; end_line = at.line; end_col = !k } in
    let parsed_expr (at : A.loc) t =
      let lead = ref 0 in
      while !lead < String.length t && (t.[!lead] = ' ' || t.[!lead] = '\t') do incr lead done;
      match Parse.module_ (String.sub t !lead (String.length t - !lead)) with
      | { body = [ { s = A.Expr e; _ } ] } -> Some (Ctxmgr.map_expr (fun e -> { e with A.loc = here at }) e)
      | _ -> None
      | exception Diag.Error _ -> None in
    let rec place (at : A.loc) (s : A.stmt) =
      let sloc = here at in
      let s = match s.s with
        | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map (place at) f.body } }
        | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (place at) c.cbody } }
        | _ -> W.map_blocks (List.map (place at)) s in
      { s with sloc = { sloc with A.end_col = 99_999 } } in
    let parsed_stmts at t = match Parse.module_ t with
      | { body } -> Some (List.map (place at) (List.map (Ctxmgr.map_stmt (fun e -> { e with A.loc = here at })) body))
      | exception Diag.Error _ -> None in
    (* a text in a function: names that are [params], the module's or built-ins; no scope or binding of its own *)
    let plain ~hides ~params (e : A.expr) =
      not (W.exists_expr (fun (e : A.expr) -> match e.desc with
          | A.NamedExpr _ | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ | A.Await _ | A.Yield _ | A.YieldFrom _ -> true
          | A.Name n -> hides n && not (List.mem n params)
          | A.Call ({ desc = A.Name ("locals" | "globals" | "vars" | "dir" | "super" | "eval" | "exec"); _ }, _, _) -> true
          | _ -> false) e) in
    let at_top (e : A.expr) =
      not (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Await _ | A.Yield _ | A.YieldFrom _ -> true | _ -> false) e) in
    let found = Hashtbl.create 4 in   (* by the place of the call *)
    let expr where (e : A.expr) = match where, e.desc with
      | (At_top | In_function _), A.Call ({ desc = A.Name "eval"; _ }, [ t ], []) when not (bound "eval") ->
        let hides = match where with In_function (hides, _) -> hides | _ -> (fun _ -> false) in
        if not (hides "eval") then
          (match Option.bind (text hides t) (parsed_expr e.loc) with
           | Some x when (match where with In_function (hides, params) -> plain ~hides ~params x | _ -> at_top x) -> Hashtbl.replace found e.loc x
           | _ -> ())
      | _ -> () in
    (* (without those of a lambda or a comprehension: a scope of its own) *)
    let rec exprs where (e : A.expr) = match e.desc with
      | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> ()
      | _ -> expr where e; List.iter (exprs where) (W.children e) in
    let all_args (a : A.arguments) = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg) in
    let rec stmt around where (s : A.stmt) : A.stmt list = match s.s with
      | A.Expr ({ desc = A.Call ({ desc = A.Name "exec"; _ }, [ t ], []); _ } as e) when not (bound "exec") && (match where with In_class -> false | At_top | In_function _ -> true) ->
        let hides = match where with In_function (hides, _) -> hides | _ -> (fun _ -> false) in
        let fits (x : A.stmt) = match where, x.s with
          | At_top, _ -> true
          | In_function (hides, params), A.Expr e -> plain ~hides ~params e
          | _, A.Pass -> true
          | _ -> false in
        if hides "exec" then [ s ]
        else (match Option.bind (text hides t) (parsed_stmts e.loc) with
            | Some b when List.for_all fits b -> if b = [] then [ { s with s = A.Pass } ] else b
            | _ -> [ s ])
      | A.FunctionDef f ->
        let params = all_args f.fargs in
        let assigned = W.assigned_names f.body in
        let inner n = List.mem n params || Hashtbl.mem assigned n
                      || List.exists (fun (x : A.stmt) -> List.mem n (imported x) || (match x.s with A.FunctionDef g -> g.fname = n | A.ClassDef c -> c.cname = n | _ -> false)) f.body in
        let globals = List.map fst (W.global_decls f.body) in
        let hides n = not (List.mem n globals) && (inner n || around n) in
        (* (names that a `del` or the end of an except clause takes away) *)
        let lost = Hashtbl.create 4 in
        let rec lose (x : A.stmt) =
          (match x.s with
           | A.Delete ts -> List.iter (fun t -> List.iter (fun n -> Hashtbl.replace lost n ()) (W.target_names t)) ts
           | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter (fun n -> Hashtbl.replace lost n ()) h.hname) hs
           | _ -> ());
          List.iter (List.iter lose) (W.blocks x) in
        List.iter lose f.body;
        let kept = ref (List.filter (fun n -> not (Hashtbl.mem lost n)) params) in
        let body = List.concat_map (fun (x : A.stmt) ->
            let out = stmt hides (In_function (hides, !kept)) x in
            (match x.s with
             | A.Assign (ts, _) -> List.iter (fun t -> List.iter (fun n -> if not (Hashtbl.mem lost n) then kept := n :: !kept) (W.target_names t)) ts
             | _ -> ());
            out) f.body in
        [ { s with s = A.FunctionDef { f with body } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map (stmt around In_class) c.cbody } } ]
      | _ ->
        if (match where with In_class -> false | At_top | In_function _ -> true) then List.iter (exprs where) (W.own_exprs s);
        [ W.map_blocks (List.concat_map (stmt around where)) s ] in
    let body = List.concat_map (stmt (fun _ -> false) At_top) m.body in
    if Hashtbl.length found = 0 then { A.body }
    else { A.body = List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
        | A.Call ({ desc = A.Name "eval"; _ }, [ _ ], []) -> Option.value (Hashtbl.find_opt found e.loc) ~default:e
        | _ -> e)) body }
  end

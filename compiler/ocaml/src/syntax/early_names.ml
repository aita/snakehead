(* SPDX-License-Identifier: MIT *)
(* The names of a function that dynamic code may read while they are unbound, though what binds them gives a variable that
   cannot be (docs/design/microcontroller.md, dynamic code): CPython decides by the function's whole text that such a name is its own, and raises
   UnboundLocalError (in a function within, NameError) where a read comes first. Each is then declared an Any, as every name
   that an `x = v` binds (Semantic.Dynamic).

   - an except clause's `as` name that something outside the clause names;
   - a name with a hint, `n: int = 4`, and that of a def, where a read may come before: found by following the paths, on the
     safe side (a name too many has an Any for its hint). *)
module A = Ast
module W = Ast_walk
module S = Set.Make (String)

let names_in e = let rec go (e : A.expr) = (match e.desc with A.Name n -> [ n ] | _ -> []) @ List.concat_map go (W.children e) in go e

(* What a statement of its own evaluates or takes apart, without its blocks; a def's or class's body is not among it *)
let evaluated (s : A.stmt) = W.own_exprs s @ (match s.s with
    | A.Delete ts -> ts
    | A.FunctionDef f -> f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults
    | A.ClassDef c -> c.cdecorators @ c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords
    | A.Try (_, hs, _, _) -> List.filter_map (fun (h : A.handler) -> h.htype) hs
    | _ -> [])

(* Every name that a body says, those of the defs and classes in it too, but where [but] leaves a clause's own name out *)
let rec said ~clauses (body : A.stmt list) : S.t =
  List.fold_left (fun acc (s : A.stmt) ->
      let acc = S.union acc (S.of_list (List.concat_map names_in (evaluated s))) in
      match s.s with
      | A.FunctionDef f -> S.union acc (said ~clauses f.body)
      | A.ClassDef c -> S.union acc (said ~clauses c.cbody)
      | A.Try (b, hs, o, f) ->
        List.fold_left (fun acc (h : A.handler) ->
            let inner = said ~clauses h.hbody in
            S.union acc (match h.hname with
                (* (a clause inside this one that has the name too unbinds it for the rest of this one) *)
                | Some n when clauses && not (Hashtbl.mem (W.handler_names h.hbody) n) -> S.remove n inner
                | _ -> inner)) (S.union acc (said ~clauses (b @ o @ f))) hs
      | _ -> List.fold_left (fun acc b -> S.union acc (said ~clauses b)) acc (W.blocks s)) S.empty body

let clause_names (body : A.stmt list) =
  let clauses = W.handler_names body in
  if Hashtbl.length clauses = 0 then S.empty
  else
    let said = said ~clauses:true body in
    Hashtbl.fold (fun n () acc -> if S.mem n said then S.add n acc else acc) clauses S.empty

(* The names that a hinted assignment or a def of the function's own scope binds *)
let rec bound_so (body : A.stmt list) =
  List.fold_left (fun acc (s : A.stmt) -> match s.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> S.add n acc
      | A.FunctionDef f -> S.add f.fname acc
      | _ -> List.fold_left (fun acc b -> S.union acc (bound_so b)) acc (W.blocks s)) S.empty body

(* Those of [names] that a read may come before *)
let read_first names (body : A.stmt list) =
  let early = ref S.empty in
  (* (one that a statement of the body itself binds: what a def before it reads is its later value, as far as the checker follows) *)
  let later = List.fold_left (fun acc (s : A.stmt) -> match s.s with
      | A.FunctionDef f -> S.add f.fname acc
      | A.Assign (ts, _) -> S.union acc (S.of_list (List.concat_map W.target_names ts))
      | A.AnnAssign (t, _, Some _, _) -> S.union acc (S.of_list (W.target_names t))
      | _ -> acc) S.empty body in
  let read st n = if S.mem n names && not (S.mem n st) then early := S.add n !early in
  let rec expr st (e : A.expr) = match e.desc with
    | A.Name n -> read st n
    | A.Lambda (a, b) ->
      List.iter (expr st) (a.defaults @ List.filter_map Fun.id a.kw_defaults);
      let own = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
      List.iter (fun n -> if not (S.mem n later || List.mem n own) then read st n) (names_in b)
    | _ -> List.iter (expr st) (W.children e) in
  let eval st es =
    List.iter (expr st) es;
    List.fold_left (fun st e -> S.union st (S.of_list (W.walrus_in e))) st es in
  let join a b = match a, b with None, x | x, None -> x | Some a, Some b -> Some (S.inter a b) in
  let bind st t = S.union st (S.of_list (W.target_names t)) in
  (* (a target's own parts, `xs[n]`) *)
  let parts (t : A.expr) = let rec go (t : A.expr) = match t.desc with
      | A.Name _ -> [] | A.Tuple ts | A.List ts -> List.concat_map go ts | A.Starred t -> go t | _ -> [ t ] in go t in
  let rec block st body = List.fold_left (fun st s -> match st with None -> None | Some st -> stmt st s) (Some st) body
  and stmt st (s : A.stmt) = match s.s with
    | A.Assign (ts, v) -> let st = eval st [ v ] in Some (List.fold_left (fun st t -> bind (eval st (parts t)) t) st ts)
    | A.AugAssign (t, _, v) -> let st = eval st [ t; v ] in Some (bind st t)
    | A.AnnAssign (t, _, v, _) -> let st = eval st (Option.to_list v @ parts t) in Some (if v = None then st else bind st t)
    | A.Return v -> ignore (eval st (Option.to_list v)); None
    | A.Raise _ -> ignore (eval st (evaluated s)); None
    | A.Break | A.Continue -> None
    | A.Delete ts -> let st = eval st ts in Some (List.fold_left (fun st t -> List.fold_left (fun st n -> S.remove n st) st (W.target_names t)) st ts)
    | A.If (c, a, b) -> let st = eval st [ c ] in join (block st a) (block st b)
    | A.While (c, a, b) -> let st = eval st [ c ] in ignore (block (without st a) a); join (Some (without st a)) (block (without st a) b)
    | A.For (t, it, a, b) ->
      let st = without (eval st [ it ]) a in
      ignore (block (bind (eval st (parts t)) t) a); join (Some st) (block st b)
    | A.With (items, a) ->
      let st = List.fold_left (fun st (i : A.withitem) ->
          let st = eval st [ i.context_expr ] in
          match i.optional_vars with Some t -> bind (eval st (parts t)) t | None -> st) st items in
      (* (an __exit__ may take an exception of anywhere in it) *)
      join (block st a) (Some (without st a))
    | A.Try (a, hs, b, f) ->
      let st = eval st (evaluated s) in
      let from = without st a in
      let after = match block st a with Some x -> block x b | None -> None in
      let after = List.fold_left (fun acc (h : A.handler) ->
          let own = Option.to_list h.hname in
          let x = block (S.union from (S.of_list own)) h.hbody in
          join acc (Option.map (fun x -> List.fold_left (fun x n -> S.remove n x) x own) x)) after hs in
      let last = without from (List.concat_map (fun (h : A.handler) -> h.hbody) hs @ b) in
      (match after, block last f with
       | Some x, Some y -> Some (S.union x (S.diff y last))
       | _ -> None)
    | A.Match (x, cases) ->
      let st = eval st [ x ] in
      List.iter (fun (c : A.match_case) -> List.iter (expr st) (W.pattern_exprs c.pattern)) cases;
      List.fold_left (fun acc (c : A.match_case) ->
          let st = S.union st (S.of_list (W.pattern_names c.pattern)) in
          join acc (block (eval st (Option.to_list c.guard)) c.mbody)) (Some st) cases
    | A.FunctionDef f ->
      let st = eval st (evaluated s) in
      let st = S.add f.fname st in
      S.iter (fun n -> if not (S.mem n later || Hashtbl.mem (W.assigned_names f.body) n || List.exists (fun (x : A.arg) -> x.name = n) (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs @ Option.to_list f.fargs.vararg @ Option.to_list f.fargs.kwarg))
                 then read st n) (said ~clauses:false f.body);
      Some st
    | A.ClassDef c -> let st = eval st (evaluated s) in S.iter (read st) (said ~clauses:false c.cbody); Some (S.add c.cname st)
    | A.Import _ | A.ImportFrom _ -> Some (S.union st (S.of_list (W.import_names s)))
    | A.Expr _ | A.Assert _ -> Some (eval st (evaluated s))
    | A.Global _ | A.Nonlocal _ | A.Pass -> Some st
  (* (less what the body unbinds, on the way to its next pass or to a handler) *)
  and without st body =
    let gone = W.handler_names body in
    List.iter (fun n -> Hashtbl.replace gone n ()) (W.deleted_names body);
    S.filter (fun n -> not (Hashtbl.mem gone n)) st in
  ignore (block S.empty body);
  !early

(* The names to declare as Anys, and among them those whose hints and defs give way *)
let of_function (f : A.funcdef) =
  let a = f.fargs in
  let not_own = S.of_list (List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)
                           @ List.map fst (W.global_decls f.body) @ W.nonlocal_names f.body) in
  let clauses = S.diff (clause_names f.body) not_own in
  let so = S.diff (bound_so f.body) not_own in
  let first = if S.is_empty so then so else read_first so f.body in
  (S.union clauses first, first)

(* The names that the defs and classes among these say and do not bind themselves *)
let rec free (body : A.stmt list) =
  List.fold_left (fun acc (s : A.stmt) ->
      S.union acc (match s.s with
          | A.FunctionDef f ->
            let a = f.fargs in
            let own = S.of_list (Hashtbl.fold (fun n () l -> n :: l) (W.assigned_names f.body) []
                                 @ List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)) in
            S.union (S.of_list (List.concat_map names_in (evaluated s))) (S.diff (said ~clauses:false f.body) (S.diff own (S.of_list (List.map fst (W.global_decls f.body)))))
          | A.ClassDef c -> S.union (S.of_list (List.concat_map names_in (evaluated s))) (free c.cbody)
          | _ -> said ~clauses:false [ s ])) S.empty body

(* The built-ins that a module's top gives another value (`tuple = int`) after it may have run a function of the module that
   names them, or has named them itself: until then CPython finds the built-in. Not where nothing of the module's runs before
   (`input = sys.stdin.readline` below the imports). [known]: those that can be asked for *)
let built_ins_first ~known (body : A.stmt list) =
  let def_name (s : A.stmt) = match s.s with A.FunctionDef f -> Some f.fname | A.ClassDef c -> Some c.cname | _ -> None in
  let assigned (s : A.stmt) = List.filter known (if def_name s <> None || W.import_names s <> [] then [] else Hashtbl.fold (fun n () l -> n :: l) (W.assigned_names [ s ]) []) in
  if List.for_all (fun s -> assigned s = []) body then []
  else begin
    let defs = List.filter (fun (s : A.stmt) -> def_name s <> None) body in
    let own = S.of_list (List.filter_map def_name defs) and in_defs = lazy (free defs) in
    (* (a def or an import of the name: as it is) *)
    let elsewhere n = List.exists (fun (s : A.stmt) -> def_name s = Some n || List.mem n (W.import_names s)) body in
    let rec go before = function
      | [] -> []
      | (s : A.stmt) :: rest ->
        let here = if def_name s <> None then S.of_list (List.concat_map names_in (evaluated s)) else said ~clauses:false [ s ] in
        let ran = S.union before here in
        List.filter (fun n -> not (elsewhere n) && (S.mem n ran || (not (S.disjoint own ran) && S.mem n (Lazy.force in_defs)))) (assigned s)
        @ go ran rest in
    List.sort_uniq compare (go S.empty body)
  end

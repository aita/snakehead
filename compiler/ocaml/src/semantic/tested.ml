(* SPDX-License-Identifier: MIT *)
(* Where a module's tree has tested the type of a name (x, self.a) with isinstance() or a class pattern on every way
   to a place: for Unchecked. The checker gives such a name its type in most cases; in dynamic code it leaves an Any
   what was tested to be a dict (whose keys may be of any type), a tuple, a set or one of several types. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module Names = Map.Make (String)

(* A name tested: to be a container, by its type's name, whose items are Anys still; "" for another type *)
type known = string Names.t

let containers = [ "dict"; "list"; "tuple"; "set"; "frozenset" ]

let rec path (e : A.expr) = match e.desc with
  | A.Name n -> Some n
  | A.Attribute (o, x) -> Option.map (fun p -> p ^ "." ^ x) (path o)
  | A.NamedExpr (t, _) -> path t
  | _ -> None

let both a b = Names.merge (fun _ x y -> match x, y with Some x, Some y -> Some (if x = "" then y else x) | _ -> None) a b
let either a b = Names.union (fun _ x y -> Some (if y = "" then x else y)) a b

(* The type that a test names *)
let rec container (t : A.expr) = match t.desc with
  | A.Name n -> if List.mem n containers then n else ""
  | A.Tuple ts -> List.fold_left (fun found t -> if found <> "" then found else container t) "" ts
  | A.BinOp (a, A.BitOr, b) -> let c = container a in if c <> "" then c else container b
  | _ -> ""

(* What a condition says where it holds, and where it does not *)
let rec says (e : A.expr) : known * known =
  let none = Names.empty in
  match e.desc with
  | A.Call ({ desc = A.Name "isinstance"; _ }, [ _; { desc = A.Name "object"; _ } ], _) -> (none, none)
  | A.Call ({ desc = A.Name "isinstance"; _ }, [ x; t ], _) ->
    ((match path x with Some p -> Names.singleton p (container t) | None -> none), none)
  | A.UnaryOp (A.Not, x) -> let yes, no = says x in (no, yes)
  | A.BoolOp (A.And, xs) ->
    let all = List.map says xs in
    (List.fold_left (fun k (y, _) -> either k y) none all,
     match all with (_, n) :: rest -> List.fold_left (fun k (_, n) -> both k n) n rest | [] -> none)
  | A.BoolOp (A.Or, xs) ->
    let all = List.map says xs in
    ((match all with (y, _) :: rest -> List.fold_left (fun k (y, _) -> both k y) y rest | [] -> none),
     List.fold_left (fun k (_, n) -> either k n) none all)
  | _ -> (none, none)

(* Without what an assignment to [p] makes unknown: it and its attributes *)
let forget p known = Names.filter (fun n _ -> n <> p && not (String.starts_with ~prefix:(p ^ ".") n)) known
let rec bound (t : A.expr) = match t.desc with
  | A.Tuple ts | A.List ts -> List.concat_map bound ts
  | A.Starred t -> bound t
  | _ -> Option.to_list (path t)

(* Whether a loop over [e] goes over a tested container by what gives its items: x.items(), enumerate(x) *)
let over_tested k (e : A.expr) =
  let tested x = match Option.bind (path x) (fun p -> Names.find_opt p k) with Some c -> c <> "" | None -> false in
  match e.desc with
  | A.Call ({ desc = A.Attribute (o, ("items" | "keys" | "values")); _ }, [], []) -> tested o
  | A.Call ({ desc = A.Name ("enumerate" | "zip" | "reversed"); _ }, args, _) -> List.exists tested args
  | _ -> false

(* The expressions, by their places, that read a tested name there *)
let places (m : A.module_) : (A.loc, string) Hashtbl.t =
  let out = Hashtbl.create 64 in
  (* a loop's target takes what such a call gives: the pair is one, its parts are Anys *)
  let loop k (t : A.expr) (it : A.expr) =
    match t.desc with A.Tuple _ | A.List _ when over_tested k it -> Hashtbl.replace out t.loc "" | _ -> () in
  let rec expr (k : known) (e : A.expr) =
    (match path e with
     | Some p when (match e.desc with A.NamedExpr _ -> false | _ -> true) ->
       Option.iter (fun c -> Hashtbl.replace out e.loc c) (Names.find_opt p k)
     (* (a dict's keys are hashed and compared, its values may be anything) *)
     | _ when over_tested k e -> Hashtbl.replace out e.loc (match e.desc with A.Call ({ desc = A.Attribute (_, "keys"); _ }, _, _) -> "" | _ -> "list")
     | _ -> ());
    match e.desc with
    | A.BoolOp (op, xs) ->
      ignore (List.fold_left (fun k x -> expr k x; let yes, no = says x in either k (if op = A.And then yes else no)) k xs)
    | A.IfExp (c, a, b) -> expr k c; let yes, no = says c in expr (either k yes) a; expr (either k no) b
    | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) -> expr (comprehension k gs) x
    | A.DictComp (a, b, gs) -> let k = comprehension k gs in expr k a; expr k b
    | A.Lambda (a, b) ->
      List.iter (expr k) (a.defaults @ List.filter_map Fun.id a.kw_defaults);
      expr (List.fold_left (fun k (x : A.arg) -> forget x.name k) k (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)) b
    | _ -> List.iter (expr k) (W.children e)
  and comprehension k gs =
    List.fold_left (fun k (g : A.comprehension) ->
        expr k g.iter; loop k g.target g.iter;
        let k = List.fold_left (fun k p -> forget p k) k (bound g.target) in
        List.fold_left (fun k c -> expr k c; either k (fst (says c))) k g.ifs) k gs in
  (* the names a pattern tests: its subject, and those it binds beside a class *)
  let rec pattern subject (p : A.pattern) : known = match p.p with
    | A.MatchClass (c, _, _, _) -> (match subject with Some s -> Names.singleton s (container c) | None -> Names.empty)
    | A.MatchSequence _ -> (match subject with Some s -> Names.singleton s "list" | None -> Names.empty)
    | A.MatchMapping _ -> (match subject with Some s -> Names.singleton s "dict" | None -> Names.empty)
    | A.MatchOr (q :: qs) -> List.fold_left (fun k q -> both k (pattern subject q)) (pattern subject q) qs
    | A.MatchAs (Some q, n) -> List.fold_left (fun k s -> either k (pattern (Some s) q)) (pattern subject q) (Option.to_list n)
    | _ -> Names.empty in
  (* the state after a statement; None: what follows it is not reached from it *)
  let join a b = match a, b with Some a, Some b -> Some (both a b) | None, k | k, None -> k in
  let assigned ss k = Hashtbl.fold (fun n () k -> forget n k) (W.assigned_names ss) k in
  let rec attributes (s : A.stmt) = (* self.x = ... in the blocks of a loop *)
    (match s.s with
     | A.Assign (ts, _) -> List.concat_map bound ts
     | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> bound t
     | _ -> []) @ List.concat_map (List.concat_map attributes) (W.blocks s) in
  let changed ss k = List.fold_left (fun k p -> forget p k) (assigned ss k) (List.concat_map attributes ss) in
  let rec block k ss = List.fold_left (fun k s -> match k with
      | None -> stmt Names.empty s |> ignore; None
      | Some k -> stmt k s) (Some k) ss
  and stmt k (s : A.stmt) : known option =
    match s.s with
    | A.FunctionDef f ->
      List.iter (expr k) (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
      ignore (block Names.empty f.body); Some (forget f.fname k)
    | A.ClassDef c -> List.iter (expr k) (c.bases @ c.cdecorators); ignore (block Names.empty c.cbody); Some (forget c.cname k)
    | A.If (c, a, b) -> expr k c; let yes, no = says c in join (block (either k yes) a) (block (either k no) b)
    | A.While (c, a, b) ->
      let k = changed [ s ] k in
      expr k c;
      let yes, no = says c in
      ignore (block (either k yes) a);
      let left = block (either k no) b in
      if List.exists breaks a then Some k else left
    | A.For (t, it, a, b) ->
      expr k it; loop k t it;
      let k = changed [ s ] k in
      expr k t; ignore (block k a); ignore (block k b); Some k
    | A.Try (a, hs, b, f) ->
      let after = block k a in
      let any = changed [ s ] k in
      let ends = List.fold_left (fun j (h : A.handler) -> Option.iter (expr any) h.htype; join j (block any h.hbody))
          (match after with Some k -> block k b | None -> None) hs in
      if f = [] then ends else (ignore (block any f); Option.map (changed f) ends)
    | A.With (items, b) ->
      let k = List.fold_left (fun k (w : A.withitem) ->
          expr k w.context_expr; List.fold_left (fun k p -> forget p k) k (List.concat_map bound (Option.to_list w.optional_vars))) k items in
      (* (its __exit__ may end an exception that the block raises) *)
      (match block k b with Some k -> Some k | None -> Some (changed b k))
    | A.Match (x, cases) ->
      expr k x;
      List.fold_left (fun j (c : A.match_case) ->
          let k = either (assigned [ { s with s = A.Match (x, [ { c with mbody = [] } ]) } ] k) (pattern (path x) c.pattern) in
          List.iter (expr k) (W.pattern_exprs c.pattern @ Option.to_list c.guard);
          let k = match c.guard with Some g -> either k (fst (says g)) | None -> k in
          join j (block k c.mbody)) (Some (changed [ s ] k)) cases
    | A.Assert (c, m) -> expr k c; let yes, no = says c in Option.iter (expr (either k no)) m; Some (either k yes)
    | A.Return _ | A.Raise _ -> List.iter (expr k) (W.own_exprs s); None
    | A.Break | A.Continue -> None
    | A.Assign (ts, v) ->
      expr k v; List.iter (expr k) ts;
      let was = Option.bind (path v) (fun p -> Names.find_opt p k) in
      let k = List.fold_left (fun k p -> forget p k) k (List.concat_map bound ts) in
      Some (match was, ts with
          | Some c, _ -> List.fold_left (fun k t -> match path t with Some p -> Names.add p c k | None -> k) k ts
          | None, _ -> k)
    | _ ->
      List.iter (expr k) (W.own_exprs s);
      Some (List.fold_left (fun k p -> forget p k) k (attributes s))
  and breaks (s : A.stmt) = match s.s with
    | A.Break -> true
    | A.For _ | A.While _ | A.FunctionDef _ | A.ClassDef _ -> false
    | _ -> List.exists (List.exists breaks) (W.blocks s) in
  ignore (block Names.empty m.body);
  out

(* Where the patterns of the match statements are *)
let patterns (m : A.module_) : A.loc list =
  let rec stmt (s : A.stmt) = match s.s with
    | A.Match (_, cases) -> List.concat_map (fun (c : A.match_case) -> c.pattern.ploc :: List.concat_map stmt c.mbody) cases
    | A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.concat_map stmt body
    | _ -> List.concat_map (List.concat_map stmt) (W.blocks s) in
  List.concat_map stmt m.body

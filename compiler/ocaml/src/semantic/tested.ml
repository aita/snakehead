(* SPDX-License-Identifier: MIT *)
(* Which types a module's tree has tested a name for (x, self.a), with isinstance() or a pattern, on every way to a
   place: for Unchecked. The checker gives such a name its type in most cases; in dynamic code it leaves an Any what was
   tested to be a dict (whose keys may be of any type), a tuple, a set or one of several types. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module Names = Map.Make (String)

(* The types that a value may be of, by the names the program has for them ("int", "Point", "None"); "?" for one
   that is written otherwise (a tuple held in a name). The items of a container are Anys still. *)
type types = string list
type known = types Names.t

let rec path (e : A.expr) = match e.desc with
  | A.Name n -> Some n
  | A.Attribute (o, x) -> Option.map (fun p -> p ^ "." ^ x) (path o)
  | A.NamedExpr (t, _) -> path t
  | _ -> None

let find e k = Option.bind (path e) (fun p -> Names.find_opt p k)
let set p (ts : types) k = Names.add p (List.sort_uniq compare ts) k
let both a b = Names.merge (fun _ x y -> match x, y with Some x, Some y -> Some (List.sort_uniq compare (x @ y)) | _ -> None) a b
(* (None: the place is not reached) *)
let join a b = match a, b with Some a, Some b -> Some (both a b) | None, k | k, None -> k

(* Without what an assignment to [p] makes unknown: it and its attributes *)
let forget p known = Names.filter (fun n _ -> n <> p && not (String.starts_with ~prefix:(p ^ ".") n)) known
let give t (ts : types option) k = match path t with
  | None -> k
  | Some p -> let k = forget p k in (match ts with Some ts -> set p ts k | None -> k)

(* The types that a test names; None: it says nothing (object is every value's) *)
let rec named (t : A.expr) : types option = match t.desc with
  | A.Name ("object" | "Any") -> None
  | A.Name n -> Some [ n ]
  | A.Constant A.None_ -> Some [ "None" ]
  | A.Tuple ts -> together (List.map named ts)
  | A.BinOp (a, A.BitOr, b) -> together [ named a; named b ]
  | _ -> Some [ "?" ]
and together ts = if List.mem None ts then None else Some (List.sort_uniq compare (List.concat_map Option.get ts))

(* The types that a hint names; None for one that says less than a type, or more (list[int]) *)
let rec hinted (e : A.expr) : types option = match e.desc with
  | A.Name n when List.mem n [ "int"; "float"; "bool"; "str"; "bytes"; "bytearray" ] -> Some [ n ]
  | A.Constant A.None_ -> Some [ "None" ]
  | A.BinOp (a, A.BitOr, b) -> together [ hinted a; hinted b ]
  | _ -> None

let constant : A.constant -> types option = function
  | A.Int _ -> Some [ "int" ] | Float _ -> Some [ "float" ] | Str _ -> Some [ "str" ] | Bytes _ -> Some [ "bytes" ]
  | Bool _ -> Some [ "bool" ] | None_ -> Some [ "None" ] | Imag _ | Ellipsis -> None

let numeric ts = ts <> [] && List.for_all (fun t -> List.mem t [ "int"; "float"; "bool" ]) ts

(* The types of a [op] b for numbers. A power of two ints is a float where the exponent is negative, which no test could
   tell before: "?" *)
let arithmetic (op : A.binop) (x : types) (y : types) : types option =
  match op with
  | A.Add | Sub | Mult | FloorDiv | Mod ->
    (* a float where one of the two is: always, or it may be *)
    let always = x = [ "float" ] || y = [ "float" ] and may = List.mem "float" (x @ y) in
    Some (if always then [ "float" ] else if may then [ "float"; "int" ] else [ "int" ])
  | Div -> Some [ "float" ]
  | Pow -> Some (if x = [ "float" ] || y = [ "float" ] then [ "float" ] else [ "?" ])
  | MatMult -> None
  | LShift | RShift | BitOr | BitXor | BitAnd -> if List.mem "float" (x @ y) then None else Some [ "int" ]

(* The types of what an expression gives, where the tests before it say so *)
let rec types_of (k : known) (e : A.expr) : types option =
  match e.desc with
  | A.Constant c -> constant c
  | A.JoinedStr _ -> Some [ "str" ]
  | A.NamedExpr (_, v) -> types_of k v
  | A.IfExp (_, a, b) -> together [ types_of k a; types_of k b ]
  | A.UnaryOp ((A.USub | A.UAdd), x) -> (match types_of k x with Some ts when numeric ts -> Some (List.map (fun t -> if t = "bool" then "int" else t) ts) | _ -> None)
  | A.BinOp (a, op, b) -> (
    match types_of k a, types_of k b with
    | Some x, Some y when numeric x && numeric y -> arithmetic op x y
    | _ -> None)
  | A.Name _ | A.Attribute _ -> find e k
  | A.UnaryOp (A.Not, _) | A.Call ({ desc = A.Name "isinstance"; _ }, _, _) | A.Compare (_, [ (A.Is | A.IsNot | A.In | A.NotIn) ], _) -> Some [ "bool" ]
  | _ -> None

(* The names bound by a target, x and self.x *)
let rec bound (t : A.expr) : A.expr list = match t.desc with
  | A.Tuple ts | A.List ts -> List.concat_map bound ts
  | A.Starred t -> bound t
  | A.Name _ | A.Attribute _ -> [ t ]
  | _ -> []
let unbind ts k = List.fold_left (fun k t -> give t None k) k (List.concat_map bound ts)

(* What `:=` binds in an expression, a comprehension's too, but not a lambda's *)
let rec walrus (e : A.expr) = match e.desc with
  | A.Lambda _ -> []
  | A.NamedExpr (t, v) -> t :: walrus v
  | _ -> List.concat_map walrus (W.children e)

(* A list as over x.items() and enumerate(x), of a tested container x: what gives its items, which are Anys *)
let over_tested k (e : A.expr) =
  let tested x = match find x k with Some ts -> List.exists (fun t -> List.mem t [ "dict"; "list"; "tuple"; "set"; "frozenset" ]) ts | None -> false in
  match e.desc with
  | A.Call ({ desc = A.Attribute (o, "keys"); _ }, [], []) when tested o -> Some [ "?" ]   (* (a dict's keys are hashed and compared) *)
  | A.Call ({ desc = A.Attribute (o, ("items" | "values")); _ }, [], []) when tested o -> Some [ "list" ]
  | A.Call ({ desc = A.Name ("enumerate" | "zip" | "reversed"); _ }, args, _) when List.exists tested args -> Some [ "list" ]
  | _ -> None

(* What a pattern says of the value it matches, and the names it binds *)
let rec pattern (k : known) (value : types option) (p : A.pattern) : types option * known =
  let binding n ts k = match ts with Some ts -> set n ts (forget n k) | None -> forget n k in
  let parts k ps = List.fold_left (fun k p -> snd (pattern k None p)) k ps in
  match p.p with
  | A.MatchValue ({ desc = A.UnaryOp (_, { desc = A.Constant c; _ }) | A.Constant c; _ }) -> (constant c, k)
  | A.MatchValue _ -> (value, k)
  | A.MatchSingleton c -> (constant c, k)
  | A.MatchClass (c, [ sub ], [], _) when (match c.desc with A.Name ("int" | "str" | "float" | "bool" | "bytes" | "dict" | "list" | "tuple" | "set" | "frozenset" | "bytearray") -> true | _ -> false) ->
    let ts = named c in (ts, snd (pattern k ts sub))   (* int(v): v is the value itself *)
  | A.MatchClass (c, ps, _, kps) -> ((match named c with None -> value | ts -> ts), parts k (ps @ kps))
  | A.MatchSequence ps -> (Some [ "list"; "tuple" ], parts k ps)
  | A.MatchMapping (_, ps, rest) ->
    let k = parts k ps in (Some [ "dict" ], match rest with Some n -> binding n (Some [ "dict" ]) k | None -> k)
  | A.MatchStar n -> (None, match n with Some n -> binding n (Some [ "list" ]) k | None -> k)
  | A.MatchAs (None, n) -> (value, match n with Some n -> binding n value k | None -> k)
  | A.MatchAs (Some q, n) -> let ts, k = pattern k value q in (ts, match n with Some n -> binding n ts k | None -> k)
  | A.MatchOr [] -> (value, k)
  | A.MatchOr (q :: qs) ->
    List.fold_left (fun (ts, k') q -> let t, k'' = pattern k value q in (together [ ts; t ], both k' k'')) (pattern k value q) qs

(* The types all of whose values a pattern matches; [ "*" ]: every value *)
let rec matches_all (p : A.pattern) : types = match p.p with
  | A.MatchAs (None, _) -> [ "*" ]
  | A.MatchAs (Some q, _) -> matches_all q
  | A.MatchOr qs -> List.concat_map matches_all qs
  | A.MatchClass (c, [], _, []) -> Option.value (named c) ~default:[ "*" ]
  | A.MatchClass ({ desc = A.Name _; _ } as c, [ { p = A.MatchAs (None, _); _ } ], _, []) -> (match pattern Names.empty None p with Some ts, _ when Some ts = named c && List.mem (List.hd ts) [ "int"; "str"; "float"; "bool"; "bytes"; "dict"; "list"; "tuple"; "set" ] -> ts | _ -> [])
  | A.MatchSingleton A.None_ -> [ "None" ]
  | _ -> []

(* The types left where the value is none of [ts]; None: none is left *)
let rule_out ts (known : types option) = match known with
  | Some known when not (List.mem "?" ts) ->
    (match List.filter (fun t -> not (List.mem t ts || (t = "bool" && List.mem "int" ts))) known with [] -> None | left -> Some left)
  | known -> known

(* How often a function binds each name, in a loop twice *)
let bindings (f : A.funcdef) =
  let n = Hashtbl.create 16 in
  let add times p = Hashtbl.replace n p (times + Option.value (Hashtbl.find_opt n p) ~default:0) in
  let targets times ts = List.iter (fun t -> Option.iter (add times) (path t)) (List.concat_map bound ts) in
  let a = f.fargs in
  List.iter (fun (x : A.arg) -> add 1 x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
  let rec stmt times (s : A.stmt) =
    let inner = match s.s with A.For _ | A.While _ -> 2 | _ -> times in
    List.iter (fun e -> targets inner (walrus e)) (W.own_exprs s);
    (match s.s with
     | A.Assign (ts, _) -> targets times ts
     | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> targets inner [ t ]
     | A.With (items, _) -> List.iter (fun (w : A.withitem) -> targets times (Option.to_list w.optional_vars)) items
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter (add times) (W.pattern_names c.pattern)) cases
     | A.Global ns | A.Nonlocal ns -> List.iter (add 2) ns
     | _ -> ());
    List.iter (List.iter (stmt inner)) (W.blocks s) in
  List.iter (stmt 1) f.body; n

(* A module being looked at *)
type walk = {
  type_is : string -> types option;  (** what a function of the module's names tells of its first argument, by its result TypeIs[T] *)
  out : (A.loc, types) Hashtbl.t;  (** what was tested of each expression, by its place *)
  changing : (string, int) Hashtbl.t ref;  (** the names that the function around binds more than once: a lambda may run after the next *)
}

(* An expression where [k] is known *)
let rec expr (walk : walk) (k : known) (e : A.expr) : known =
  let { out; changing; _ } = walk in
  let note k ts = match ts with Some ts -> Hashtbl.replace out e.loc ts | None -> ignore k in
  match e.desc with
  | A.Name _ -> note k (find e k); k
  | A.Attribute (o, _) -> note k (find e k); expr walk k o
  | A.NamedExpr (t, v) ->
    let k' = expr walk k v in
    let ts = types_of k v in
    note k ts; give t ts k'
  | A.BoolOp _ | A.UnaryOp (A.Not, _) -> let yes, no = says walk k e in both yes no
  | A.IfExp (c, a, b) ->
    let yes, no = says walk k c in
    let ts = together [ types_of yes a; types_of no b ] in
    let k = both (expr walk yes a) (expr walk no b) in
    note k ts; k
  | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) -> let k = unbind (walrus e) k in ignore (expr walk (comprehension walk k gs) x); k
  | A.DictComp (a, b, gs) -> let k = unbind (walrus e) k in let inner = comprehension walk k gs in ignore (expr walk (expr walk inner a) b); k
  | A.Lambda (a, b) ->
    let k = List.fold_left (expr walk) k (a.defaults @ List.filter_map Fun.id a.kw_defaults) in
    let own = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
    ignore (expr walk (Names.filter (fun n _ -> not (String.contains n '.' || List.mem n own) && Hashtbl.find_opt !changing n = Some 1) k) b); k
  | _ ->
    note k (match over_tested k e with None -> types_of k e | ts -> ts);
    List.fold_left (expr walk) k (W.children e)

(* ... a comprehension, whose loops are read in their order *)
and comprehension (walk : walk) k gs =
  List.fold_left (fun k (g : A.comprehension) ->
      let k = expr walk k g.iter in
      loop walk k g.target g.iter;
      List.fold_left (fun k c -> fst (says walk k c)) (unbind [ g.target ] k) g.ifs) k gs

(* a loop's target takes what such a call gives: the pair is one, its parts are Anys *)
and loop (walk : walk) k (t : A.expr) (it : A.expr) =
  match t.desc with A.Tuple _ | A.List _ when over_tested k it <> None -> Hashtbl.replace walk.out t.loc [ "tuple" ] | _ -> ()

(* a condition, evaluated: what is known where it holds, and where it does not *)
and says (walk : walk) k (e : A.expr) : known * known =
  let { type_is; out; _ } = walk in
  (match types_of k e with Some [ "bool" ] -> Hashtbl.replace out e.loc [ "bool" ] | _ -> ());
  let test = match e.desc with
    | A.Call ({ desc = A.Name "isinstance"; _ }, [ x; t ], []) -> Some (x, [], named t)
    | A.Call ({ desc = A.Name f; _ }, x :: rest, kws) ->
      Option.map (fun ts -> (x, rest @ List.map (fun (w : A.keyword) -> w.value) kws, Some ts)) (type_is f)
    | _ -> None in
  match test, e.desc with
  | Some (x, others, ts), _ -> (
    let k = List.fold_left (expr walk) k (x :: others) in
    match path x, ts with
    | Some p, Some ts ->
      let was = Names.find_opt p k in
      (* (what is known already and is one of them is more) *)
      let now = match was with
        | Some was when List.exists (fun t -> List.mem t ts) was -> List.filter (fun t -> List.mem t ts || (t = "bool" && List.mem "int" ts)) was
        | _ -> ts in
      (set p now k, match rule_out ts was with Some left -> set p left k | None -> Names.remove p k)
    | _ -> (k, k))
  | _, A.Compare (x, [ (A.Is | A.IsNot) as op ], [ { desc = A.Constant A.None_; _ } ]) ->
    let k = expr walk k x in
    let no = match path x with
      | Some p -> (match rule_out [ "None" ] (Names.find_opt p k) with Some left -> set p left k | None -> Names.remove p k)
      | None -> k in
    if op = A.Is then (k, no) else (no, k)
  | _, A.UnaryOp (A.Not, x) -> let yes, no = says walk k x in (no, yes)
  | _, A.BoolOp (op, x :: rest) ->
    List.fold_left (fun (yes, no) x -> match op with
        | A.And -> let y, n = says walk yes x in (y, both no n)
        | A.Or -> let y, n = says walk no x in (both yes y, n)) (says walk k x) rest
  | _ -> let k = expr walk k e in (k, k)

(* [k] without the names that the statements [ss] assign *)
let assigned ss k = Hashtbl.fold (fun n () k -> forget n k) (W.assigned_names ss) k

(* The names and attributes that a statement binds, with those inside it *)
let rec attributes (s : A.stmt) =   (* self.x = ... in the blocks of a loop *)
  (match s.s with
   | A.Assign (ts, _) -> List.concat_map bound ts
   | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> bound t
   | A.Delete ts -> List.concat_map bound ts
   | _ -> []) @ List.concat_map walrus (W.own_exprs s) @ List.concat_map (List.concat_map attributes) (W.blocks s)

(* [k] once the statements [ss] may have run *)
let changed ss k = unbind (List.concat_map attributes ss) (assigned ss k)

(* Statements, one after the other *)
let rec block (walk : walk) k ss = List.fold_left (fun k s -> match k with
    | None -> ignore (stmt walk Names.empty s); None
    | Some k -> stmt walk k s) (Some k) ss

(* A body of its own: nothing is known where it starts *)
and scope (walk : walk) ?(f : A.funcdef option) ss =
  let { changing; _ } = walk in
  let was = !changing in
  changing := (match f with Some f -> bindings f | None -> Hashtbl.create 1);
  (* (a parameter with a hint is an Any too in a module that is compiled alone, whose callers are not seen) *)
  let k = match f with
    | None -> Names.empty
    | Some { fargs = a; _ } -> List.fold_left (fun k (x : A.arg) -> match Option.bind x.annotation hinted with
        | Some ts -> set x.name ts k
        | None -> k) Names.empty (a.posonlyargs @ a.args @ a.kwonlyargs) in
  ignore (block walk k ss); changing := was

(* the state after a statement; None: what follows it is not reached from it *)
and stmt (walk : walk) k (s : A.stmt) : known option =
  match s.s with
  | A.FunctionDef f ->
    let k = List.fold_left (expr walk) k (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults) in
    scope walk ~f f.body; Some (forget f.fname k)
  | A.ClassDef c -> let k = List.fold_left (expr walk) k (c.bases @ c.cdecorators) in scope walk c.cbody; Some (forget c.cname k)
  | A.If (c, a, b) -> let yes, no = says walk k c in join (block walk yes a) (block walk no b)
  | A.While (c, a, b) ->
    let k = changed [ s ] k in
    let yes, no = says walk k c in
    ignore (block walk yes a);
    let left = block walk no b in
    if W.breaks a then Some k else left
  | A.For (t, it, a, b) ->
    let k = expr walk k it in
    loop walk k t it;
    let k = changed [ s ] k in
    let k = expr walk k t in
    ignore (block walk k a); ignore (block walk k b); Some k
  | A.Try (a, hs, b, f) ->
    let after = block walk k a in
    let any = changed [ s ] k in
    let ends = List.fold_left (fun j (h : A.handler) -> Option.iter (fun t -> ignore (expr walk any t)) h.htype; join j (block walk any h.hbody))
        (match after with Some k -> block walk k b | None -> None) hs in
    if f = [] then ends else (ignore (block walk any f); Option.map (changed f) ends)
  | A.With (items, b) ->
    let k = List.fold_left (fun k (w : A.withitem) -> unbind (Option.to_list w.optional_vars) (expr walk k w.context_expr)) k items in
    (* (its __exit__ may end an exception that the block raises) *)
    (match block walk k b with Some k -> Some k | None -> Some (changed b k))
  | A.Match (x, cases) ->
    let subject = types_of k x in
    let k = expr walk k x in
    let name = path x in
    let here ts k = match name with Some p -> (match ts with Some ts -> set p ts k | None -> k) | None -> k in
    (* what is left of the subject's types after the cases before; None: no value comes this far *)
    let ends, _ = List.fold_left (fun (ends, left) (c : A.match_case) ->
        let before = match left with Some l -> l | None -> None in
        let ts, k' = pattern k before c.pattern in
        let ts = match before, ts with
          | Some b, Some t when List.exists (fun x -> List.mem x t) b -> Some (List.filter (fun x -> List.mem x t) b)
          | b, None -> b | _, ts -> ts in
        let k' = here ts k' in
        List.iter (fun e -> ignore (expr walk k' e)) (W.pattern_exprs c.pattern);
        let k' = match c.guard with Some g -> fst (says walk k' g) | None -> k' in
        let all = if c.guard = None then matches_all c.pattern else [] in
        let left = if List.mem "*" all then None else match left with
          | None -> None
          | Some before -> (match before, rule_out all before with Some _, None -> None | _, l -> Some l) in
        (join ends (block walk k' c.mbody), left)) (None, Some subject) cases in
    let falls = not (List.exists (fun (c : A.match_case) -> c.guard = None && List.mem "*" (matches_all c.pattern)) cases) in
    if falls then join ends (Some (match subject with
        | Some _ ->
          let left = List.fold_left (fun l (c : A.match_case) -> if c.guard = None then rule_out (matches_all c.pattern) l else l) subject cases in
          here left (changed [ s ] k)
        | None -> changed [ s ] k)) else ends
  | A.Assert (c, m) -> let yes, no = says walk k c in Option.iter (fun m -> ignore (expr walk no m)) m; Some yes
  | A.Return _ | A.Raise _ -> ignore (List.fold_left (expr walk) k (W.own_exprs s)); None
  | A.Break | A.Continue -> None
  | A.Assign (ts, v) ->
    let given = types_of k v in
    let k = List.fold_left (expr walk) (expr walk k v) ts in
    let k = unbind ts k in
    Some (match given, ts with
        | Some _, _ -> List.fold_left (fun k (t : A.expr) -> match t.desc with A.Name _ | A.Attribute _ -> give t given k | _ -> k) k ts
        | None, _ -> k)
  | A.AugAssign (t, op, v) ->
    let given = types_of k { t with desc = A.BinOp (t, op, v) } in
    let k = expr walk (expr walk k t) v in
    Some (match t.desc with A.Name _ | A.Attribute _ -> give t given k | _ -> k)
  | _ -> let k = List.fold_left (expr walk) k (W.own_exprs s) in Some (unbind (attributes s) k)

(* [type_is]: what a function of the module's names tells of its first argument, by its result TypeIs[T] *)
let places ~(type_is : string -> types option) (m : A.module_) : (A.loc, types) Hashtbl.t =
  let out = Hashtbl.create 64 in
  (* the names that the function around binds more than once: a lambda may run after the next *)
  let changing : (string, int) Hashtbl.t ref = ref (Hashtbl.create 1) in
  let walk = { type_is; out; changing } in
  scope walk m.body;
  out

(* Where the patterns of the match statements are *)
let patterns (m : A.module_) : A.loc list =
  let rec stmt (s : A.stmt) = match s.s with
    | A.Match (_, cases) -> List.concat_map (fun (c : A.match_case) -> c.pattern.ploc :: List.concat_map stmt c.mbody) cases
    | A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.concat_map stmt body
    | _ -> List.concat_map (List.concat_map stmt) (W.blocks s) in
  List.concat_map stmt m.body

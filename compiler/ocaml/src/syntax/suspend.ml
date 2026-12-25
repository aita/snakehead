(* SPDX-License-Identifier: MIT *)
(* Suspensions inside larger expressions: `total += yield n`, `print(await fetch(k))`,
   `if (await ready()) and x:`. The checker and the lowering take a suspension (yield, yield
   from, await) only as a statement or as the whole value of an assignment to a name (or of
   a return); this pass, run on each module right after it is parsed, rewrites the other
   forms into those, keeping Python's order of evaluation:

     f(self.a, await g(), h())   =>   operand_1 = self.a
                                      awaited_2 = await g()
                                      f(operand_1, awaited_2, h())

   What Python evaluates before a suspension is evaluated into a local before it, unless
   reading it later gives the same (a constant, a name, a lambda, a literal of those): a
   field may change while the generator or coroutine is suspended. What comes after it stays
   where it is. A suspension evaluated only sometimes (in a later operand of `and`, `or` or a
   comparison chain, in a branch of a conditional expression, in an assert's message) is
   rejected, as is one in an assignment target or a format spec. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

let is_susp (e : A.expr) = match e.desc with A.Yield _ | A.YieldFrom _ | A.Await _ -> true | _ -> false

(* Whether a suspension is in [e], not counting lambdas and comprehensions (scopes of their
   own, which the checker rejects a suspension in). *)
let rec has_susp (e : A.expr) =
  is_susp e
  || (match e.desc with
      | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> false
      | _ -> List.exists has_susp (W.children e))

(* Reading [e] after a suspension gives what reading it before gives ([bound]: the names a `:=`
   evaluated between the two binds). *)
let rec stable ~bound (e : A.expr) =
  let stable = stable ~bound in
  match e.desc with
  | A.Name n -> not (List.mem n bound)
  | A.Constant _ -> true
  | A.Lambda _ -> bound = []
  | A.Call ({ desc = A.Name "super"; _ }, [], []) -> true
  | A.UnaryOp ((A.USub | A.UAdd), { desc = A.Constant _; _ }) -> true
  | A.List xs | A.Tuple xs | A.Set xs -> List.for_all stable xs
  | A.Dict (ks, vs) -> List.for_all (function Some k -> stable k | None -> false) ks && List.for_all stable vs
  | _ -> false

type cx = {
  used : (string, unit) Hashtbl.t;  (* the names the function uses, and the temporaries made *)
  count : (string, int) Hashtbl.t;  (* the last number of each kind of temporary *)
  mutable pre : A.stmt list;  (* the statements before the one being rewritten, reversed *)
}

let fresh cx base =
  let rec go () =
    let k = 1 + Option.value (Hashtbl.find_opt cx.count base) ~default:0 in
    Hashtbl.replace cx.count base k;
    let n = Printf.sprintf "%s_%d" base k in
    if Hashtbl.mem cx.used n then go () else (Hashtbl.replace cx.used n (); n) in
  go ()

let emit cx (s : A.stmt) = cx.pre <- s :: cx.pre

let assign loc n (v : A.expr) = { A.s = A.Assign ([ A.mk (A.Name n) loc ], v); sloc = loc }

(* [e] into a local, unless it is stable. *)
let hoist ?(bound = []) cx (e : A.expr) =
  if stable ~bound e then e
  else begin
    let n = fresh cx "operand" in
    emit cx (assign e.loc n e);
    A.mk (A.Name n) e.loc
  end

let rec first_susp (x : A.expr) = if is_susp x then x else first_susp (List.find has_susp (W.children x))

let sometimes what (e : A.expr) =
  if has_susp e then
    error (first_susp e).loc "a yield or await %s (evaluated only sometimes) is not supported: compute it into a variable first" what

(* The residual of [e]: the statements evaluating its suspensions (and what Python evaluates
   before them) emitted, an expression without suspensions returned. *)
let rec anf cx (e : A.expr) : A.expr =
  if not (has_susp e) then e
  else
    let re desc = { e with desc } in
    match e.desc with
    | A.Yield _ | A.YieldFrom _ | A.Await _ ->
      let inner, base = match e.desc with
        | A.Yield v -> (re (A.Yield (Option.map (anf cx) v)), "sent")
        | A.YieldFrom g -> (re (A.YieldFrom (anf cx g)), "returned")
        | A.Await w -> (re (A.Await (anf cx w)), "awaited")
        | _ -> assert false in
      let n = fresh cx base in
      emit cx (assign e.loc n inner);
      A.mk (A.Name n) e.loc
    | A.BoolOp (op, x :: rest) ->
      List.iter (sometimes (if op = A.And then "in a later operand of `and`" else "in a later operand of `or`")) rest;
      re (A.BoolOp (op, anf cx x :: rest))
    | A.IfExp (t, b, o) ->
      sometimes "in a branch of a conditional expression" b;
      sometimes "in a branch of a conditional expression" o;
      re (A.IfExp (anf cx t, b, o))
    | A.Compare (a, ops, c :: cs) ->
      List.iter (sometimes "in a later operand of a comparison chain") cs;
      (match seq cx [ a; c ] with [ a'; c' ] -> re (A.Compare (a', ops, c' :: cs)) | _ -> assert false)
    | A.BinOp (a, op, b) -> (match seq cx [ a; b ] with [ a'; b' ] -> re (A.BinOp (a', op, b')) | _ -> assert false)
    | A.UnaryOp (op, a) -> re (A.UnaryOp (op, anf cx a))
    | A.NamedExpr (t, v) -> re (A.NamedExpr (t, anf cx v))
    | A.Attribute (a, n) -> re (A.Attribute (anf cx a, n))
    | A.Starred a -> re (A.Starred (anf cx a))
    | A.Subscript (o, { desc = A.Slice (a, b, c); loc }) ->
      let opt = Option.to_list in
      let xs = seq cx (o :: opt a @ opt b @ opt c) in
      let o' = List.hd xs in
      let rest = ref (List.tl xs) in
      let take = function None -> None | Some _ -> (match !rest with x :: r -> rest := r; Some x | [] -> assert false) in
      let a' = take a in
      let b' = take b in
      let c' = take c in
      re (A.Subscript (o', A.mk (A.Slice (a', b', c')) loc))
    | A.Subscript (o, i) -> (match seq cx [ o; i ] with [ o'; i' ] -> re (A.Subscript (o', i')) | _ -> assert false)
    | A.List xs -> re (A.List (seq cx xs))
    | A.Tuple xs -> re (A.Tuple (seq cx xs))
    | A.Set xs -> re (A.Set (seq cx xs))
    | A.Dict (ks, vs) ->
      if List.exists Option.is_none ks then error e.loc "** in a dict display is not supported";
      let pairs = List.concat (List.map2 (fun k v -> [ Option.get k; v ]) ks vs) in
      let rec split = function k :: v :: r -> let ks, vs = split r in (Some k :: ks, v :: vs) | [] -> ([], []) | _ -> assert false in
      let ks', vs' = split (seq cx pairs) in
      re (A.Dict (ks', vs'))
    | A.Call (f, args, kws) ->
      (* a method's receiver is evaluated before the arguments; the method itself is looked
         up then too, which reads nothing that may change *)
      let callee, rebuild = match f.desc with
        | A.Attribute (o, m) -> (o, fun o' -> { f with desc = A.Attribute (o', m) })
        | _ -> (f, fun f' -> f') in
      let xs = seq cx ((callee :: args) @ List.map (fun (k : A.keyword) -> k.value) kws) in
      let f' = rebuild (List.hd xs) in
      let rest = List.tl xs in
      let n = List.length args in
      let args' = List.filteri (fun i _ -> i < n) rest and kvs = List.filteri (fun i _ -> i >= n) rest in
      re (A.Call (f', args', List.map2 (fun (k : A.keyword) v -> { k with value = v }) kws kvs))
    | A.JoinedStr parts ->
      List.iter (fun (p : A.expr) -> match p.desc with
          | A.FormattedValue (_, _, Some spec) when has_susp spec -> error spec.loc "a yield or await in a format spec is not supported"
          | _ -> ()) parts;
      let values = List.filter_map (fun (p : A.expr) -> match p.desc with A.FormattedValue (v, _, _) -> Some v | _ -> None) parts in
      let rest = ref (seq cx values) in
      re (A.JoinedStr (List.map (fun (p : A.expr) -> match p.desc with
          | A.FormattedValue (_, c, s) -> (match !rest with v :: r -> rest := r; { p with desc = A.FormattedValue (v, c, s) } | [] -> assert false)
          | _ -> p) parts))
    | _ -> error e.loc "a yield or await here is not supported: compute it into a variable first"

(* Operands evaluated in order: those before the last one holding a suspension are
   evaluated into locals first (their suspensions too), that one's suspensions next, the rest
   stay. *)
and seq cx (xs : A.expr list) : A.expr list =
  let last = List.fold_left (fun (i, k) x -> (i + 1, if has_susp x then i else k)) (0, -1) xs |> snd in
  let rec go i = function
    | [] -> []
    | x :: rest ->
      let bound = List.concat_map W.walrus_in (List.filteri (fun j _ -> i + 1 + j <= last) rest) in
      let x' = if i < last then hoist ~bound cx (anf cx x) else if i = last then anf cx x else x in
      x' :: go (i + 1) rest in
  go 0 xs

(* The statements [f] needs before it (emitted while it runs), and what it returns. *)
let collect cx f =
  let saved = cx.pre in
  cx.pre <- [];
  let r = f () in
  let pre = List.rev cx.pre in
  cx.pre <- saved;
  (pre, r)

let no_susp what (e : A.expr) =
  if has_susp e then error e.loc "a yield or await %s is not supported" what

(* A suspension that is the statement itself: only what it is given is rewritten. *)
let operand cx (e : A.expr) =
  match e.desc with
  | A.Yield v -> { e with desc = A.Yield (Option.map (anf cx) v) }
  | A.YieldFrom g -> { e with desc = A.YieldFrom (anf cx g) }
  | A.Await w -> { e with desc = A.Await (anf cx w) }
  | _ -> anf cx e

let rec block cx (b : A.stmt list) = List.concat_map (stmt cx) b

and stmt cx (s : A.stmt) : A.stmt list =
  let with_pre f = let pre, d = collect cx f in pre @ [ { s with s = d } ] in
  match s.s with
  | A.FunctionDef f -> [ { s with s = A.FunctionDef (func f) } ]
  | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.map (fun (d : A.stmt) -> match d.s with
      | A.FunctionDef f -> { d with s = A.FunctionDef (func f) }
      | _ -> d) c.cbody } } ]
  | A.Expr e when is_susp e -> with_pre (fun () -> A.Expr (operand cx e))
  | A.Expr e -> with_pre (fun () -> A.Expr (anf cx e))
  | A.Assign ([ ({ desc = A.Name _; _ } as t) ], v) when is_susp v -> with_pre (fun () -> A.Assign ([ t ], operand cx v))
  | A.Assign (ts, v) ->
    List.iter (no_susp "in an assignment target") ts;
    with_pre (fun () -> A.Assign (ts, anf cx v))
  | A.AnnAssign (({ desc = A.Name _; _ } as t), a, Some v, simple) when is_susp v ->
    with_pre (fun () -> A.AnnAssign (t, a, Some (operand cx v), simple))
  | A.AnnAssign (t, a, Some v, simple) ->
    no_susp "in an assignment target" t;
    with_pre (fun () -> A.AnnAssign (t, a, Some (anf cx v), simple))
  | A.AugAssign (t, op, v) when has_susp v -> (
    (* Python reads the target before it evaluates the value: an item's or a field's current
       value is read into a local, updated there (in place, as += on a list does) and stored *)
    no_susp "in an assignment target" t;
    let bound = W.walrus_in v in
    match t.desc with
    | A.Name n when not (List.mem n bound) -> with_pre (fun () -> A.AugAssign (t, op, anf cx v))
    | A.Name _ | A.Attribute _ | A.Subscript _ ->
      let pre, (store, cur) = collect cx (fun () ->
          let target = match t.desc with
            | A.Attribute (o, n) -> { t with desc = A.Attribute (hoist ~bound cx o, n) }
            | A.Subscript (o, i) -> (match seq cx [ o; i ] with
                | [ o'; i' ] ->
                  let o'' = hoist ~bound cx o' in
                  let i'' = hoist ~bound cx i' in
                  { t with desc = A.Subscript (o'', i'') }
                | _ -> assert false)
            | _ -> t in
          let cur = fresh cx "current" in
          emit cx (assign t.loc cur target);
          let v' = anf cx v in
          emit cx { s with s = A.AugAssign (A.mk (A.Name cur) t.loc, op, v') };
          (target, cur)) in
      pre @ [ { s with s = A.Assign ([ store ], A.mk (A.Name cur) t.loc) } ]
    | _ -> [ s ])
  | A.Return (Some e) when (match e.desc with A.Await _ | A.YieldFrom _ -> true | _ -> false) ->
    with_pre (fun () -> A.Return (Some (operand cx e)))
  | A.Return (Some e) -> with_pre (fun () -> A.Return (Some (anf cx e)))
  | A.If (c, b, o) ->
    let pre, c' = collect cx (fun () -> anf cx c) in
    pre @ [ { s with s = A.If (c', block cx b, block cx o) } ]
  | A.While (c, b, o) when has_susp c ->
    (* the condition's statements run before each test: while True, and a break *)
    if o <> [] then error c.loc "a yield or await in the condition of a while with an else clause is not supported";
    let pre, c' = collect cx (fun () -> anf cx c) in
    let test = { A.s = A.If (c', [ { A.s = A.Pass; sloc = c.loc } ], [ { A.s = A.Break; sloc = c.loc } ]); sloc = c.loc } in
    [ { s with s = A.While (A.mk (A.Constant (A.Bool true)) c.loc, pre @ (test :: block cx b), []) } ]
  | A.While (c, b, o) -> [ { s with s = A.While (c, block cx b, block cx o) } ]
  | A.For (t, it, b, o) ->
    no_susp "in a for loop's target" t;
    let pre, it' = collect cx (fun () -> anf cx it) in
    pre @ [ { s with s = A.For (t, it', block cx b, block cx o) } ]
  | A.With (first :: (_ :: _ as rest), b) when List.exists (fun (i : A.withitem) -> has_susp i.context_expr) rest ->
    (* with a, b: is with a: with b: (b is evaluated after a's __enter__) *)
    stmt cx { s with s = A.With ([ first ], [ { s with s = A.With (rest, b) } ]) }
  | A.With (items, b) ->
    List.iter (fun (i : A.withitem) -> Option.iter (no_susp "in a with target") i.optional_vars) items;
    let pre, items' = collect cx (fun () -> match items with
        | i :: rest -> { i with context_expr = anf cx i.context_expr } :: rest
        | [] -> []) in
    pre @ [ { s with s = A.With (items', block cx b) } ]
  | A.Raise (x, y) ->
    let opt = Option.to_list in
    with_pre (fun () ->
        match seq cx (opt x @ opt y) with
        | [ x'; y' ] -> A.Raise (Some x', Some y')
        | [ x' ] -> if x <> None then A.Raise (Some x', y) else A.Raise (None, Some x')
        | _ -> A.Raise (x, y))
  | A.Assert (x, m) ->
    Option.iter (sometimes "in an assert's message") m;
    with_pre (fun () -> A.Assert (anf cx x, m))
  | A.Try (b, hs, o, f) ->
    [ { s with s = A.Try (block cx b, List.map (fun (h : A.handler) -> { h with hbody = block cx h.hbody }) hs, block cx o, block cx f) } ]
  | A.Delete ts -> List.iter (no_susp "in a del") ts; [ s ]
  | _ -> [ s ]

(* A function: the names it uses, so that a temporary takes none of them. *)
and func (f : A.funcdef) =
  let used = Hashtbl.create 32 in
  W.names_in_stmt used { A.s = A.FunctionDef f; sloc = A.no_loc };
  let a = f.fargs in
  List.iter (fun (x : A.arg) -> Hashtbl.replace used x.name ())
    (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
  let rec handlers (b : A.stmt list) =
    List.iter (fun (s : A.stmt) ->
        (match s.s with
         | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter (fun n -> Hashtbl.replace used n ()) h.hname) hs
         | A.Nonlocal ns | A.Global ns -> List.iter (fun n -> Hashtbl.replace used n ()) ns
         | A.FunctionDef g -> Hashtbl.replace used g.fname ()
         | A.ClassDef c -> Hashtbl.replace used c.cname ()
         | _ -> ());
        List.iter handlers (W.blocks s)) b in
  handlers f.body;
  let cx = { used; count = Hashtbl.create 4; pre = [] } in
  let body = block cx f.body in
  if body = f.body then f else { f with body }

(* The functions and methods of a module (a suspension outside a function is the checker's
   error, left as it is). *)
let rec defs (b : A.stmt list) =
  List.map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> { s with s = A.FunctionDef (func f) }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = defs c.cbody } }
      | A.If (c, b, o) -> { s with s = A.If (c, defs b, defs o) }
      | _ -> s) b

let module_ (m : A.module_) : A.module_ =
  let body = defs m.body in
  if body = m.body then m else { A.body }

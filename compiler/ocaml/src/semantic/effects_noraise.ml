(* SPDX-License-Identifier: MIT *)
(* Effects (Effects): where a function may raise, for the error that says so of one that claims @noraise. *)

open Hir
open Effects_stack
open Effects_raises
open Effects_noalloc

(* -- @noraise (SPEC.md 4.5) ---------------------------------------------------------------- *)

(* What a @noraise claim covers of a raise set: all of it but RecursionError, which every call of
   the program's code may raise (4.3, counts_func). Decision 4, option (a): the claim does
   not cover it, as it does not cover the interrupt checks (4.6: nor their KeyboardInterrupt, 4.5
   "judged on the shipping build's shape"); one that leaves a @noraise function is reported by
   the host that could not propagate it (4.8). Nor the texts' two (unwritten, too_long). *)
let claimed_raises rs = List.filter (fun c -> not (List.memq c counted_raises)) rs

let class_names (cs : cls list) = String.concat ", " (List.map (fun (c : cls) -> c.cname) cs)

(* The first site found in a function's body for some of its classes, by function and classes;
   and the functions being searched (a call back into one of them names the call alone). One
   program's, from claims_and_rules on. *)
let raise_sites : (string, unsafe option) Hashtbl.t = Hashtbl.create 64
let raise_busy : (string, unit) Hashtbl.t = Hashtbl.create 8

(* What a statement's own operation raises (not its expressions' or its blocks'): as stmt_raises
   counts it. *)
let stmt_own_raises (s : stmt) =
  union (stmt_op_raises s)
    (match s.s with
     | Raise (Some { ty = TClass c; _ }, _) | Raise (None, Some { vty = TClass c; _ }) -> [ c ]
     | Raise (None, None) -> [ Exceptions.base_exc ]
     | ForIter (_, g, _) | YieldFrom (g, _) -> resumed_raises g
     | Yield (_, Some v) when not (holds_none v.vty) -> [ Exceptions.type_error ]
     | Await (w, _) -> (
       match w.ty with TCoro _ -> resumed_raises w | _ -> union !any_generator_raises (host_exceptions ()))
     | With (_, _, enter, exit, _) -> union (callee_raises (Method enter)) (exit_raises exit)
     | BaseInit (m, _, _) -> (match base_init_runs m with Some r -> r.mraises | None -> [])
     | _ -> [])

(* What relations would have to prove for the operation not to raise one of [cs] (Relations):
   the inequality missing for an index, or that a divisor is not 0, a count not negative *)
let missing_index (l : expr) cs =
  match (l.ty, Relations.index l) with
  | (TList _ | TStr | TBytes | TByteArray | TTupleOf _), Relations.Kept why when why <> Relations.not_analysed && List.memq Exceptions.index_error cs -> ": " ^ why
  | _ -> ""

let missing_operand (op : Syntax.Ast.binop) (b : expr) cs =
  let quoted () = (Option.value (Hashtbl.find_opt mod_texts !cur_mod) ~default:(fun _ -> "the operand")) b.loc in
  match op with
  | Div | FloorDiv | Mod when List.memq Exceptions.zero_division cs -> Printf.sprintf ": `%s != 0` is not proven" (quoted ())
  | LShift | RShift when List.memq Exceptions.value_error cs -> Printf.sprintf ": `%s >= 0` is not proven" (quoted ())
  | _ -> ""

(* The first site of [body], in source order, that one of the classes [want] may leave [body]
   from (not caught by a try around it inside [body]), with the call path down to the operation
   or raise statement that raises it. *)
let rec block_raise_site want body = if want = [] then None else first_of (stmt_raise_site want) body

and stmt_raise_site want (s : stmt) =
  match s.s with
  | Try (b, hs, o, f) ->
    let uncaught = List.filter (fun c -> not (List.exists (fun h -> handles h c) hs)) want in
    first (block_raise_site uncaught b) (lazy (first_of (block_raise_site want) (List.filter_map (fun h -> if idle_handler (block_raises b) h then None else Some h.hbody) hs @ [ o; f ])))
  | _ ->
    first (first_of (expr_raise_site want) (stmt_exprs s)) (lazy (
        match List.filter (fun c -> List.memq c want) (stmt_own_raises s) with
        | [] -> first_of (block_raise_site want) (stmt_blocks s)
        | cs ->
          let what = match s.s with Raise _ -> "raises " | ForIter _ | YieldFrom _ -> "resumes a generator, which may raise " | _ -> "may raise " in
          let missing = match s.s with
            | SetIndex (l, _, _) -> missing_index l cs
            | AugIndex (l, _, op, x) -> (match missing_index l cs with "" -> missing_operand op x cs | w -> w)
            | AugLocal (_, op, x) | AugField (_, _, _, op, x) -> missing_operand op x cs
            | _ -> "" in
          Some (site s.sloc (what ^ class_names cs ^ missing))))

and expr_raise_site want (e : expr) =
  let keep rs = List.filter (fun c -> List.memq c want) rs in
  let here why cs = match keep cs with [] -> None | cs -> Some (site e.loc (why ^ class_names cs)) in
  match e.e with
  | Comp (b, _) -> block_raise_site want b
  | _ ->
    first (first_of (expr_raise_site want) (children e)) (lazy (
        let own = Option.map (fun (u : unsafe) ->
            let cs = keep (op_raises e) in
            { u with root = u.root ^ match e.e with Index (l, _) -> missing_index l cs | Arith (op, _, b) -> missing_operand op b cs | _ -> "" })
            (here "may raise " (union (op_raises e) (runtime_calls_raises e))) in
        first own (lazy (
            match e.e with
            | Call ((Builtin { bk = GenOp "throw"; _ } as t), [ _; { ty = TClass c; _ } ], _) -> here "may raise " (union (callee_raises t) [ c ])
            | Call (c, xs, _) when claimed_host c xs <> None ->
              (* the argument that may not fit, asked of the ranges of this function's ints too *)
              let m, xs = Option.get (claimed_host c xs) in
              let known x = match !cur_ranges with Some r -> Ranges.width (Ranges.of_expr (Lazy.force r) x) = Ranges.H64 | None -> false in
              List.find_map (fun ((p : param), x) ->
                  if fits_host ~known x then None
                  else here (Printf.sprintf "gives %s of the host method %s an int that may be past 64 bits, which raises " p.pname (meth_name m)) (host_own_raises m))
                (List.combine m.msig.params xs)
            | Call (c, xs, _) -> if call_cannot_raise c xs then None else callee_raise_site want e.loc c
            | Operator (_, _, m, _, _) -> callee_raise_site want e.loc (Method m)
            | CallValue (c, _, _) -> here "calls a function value, which may raise " (value_raises c.ty)
            | _ -> None))))

(* A call at [at] of [name] ([key]), whose raise set is [rs] and body [body]: where in the body
   the classes of [want] among [rs] come from. Of an int given to a host's method alone ([converted]),
   None where the ranges of [params] and the body show that each fits. *)
and body_raise_site want at name key ~in_mod params rs body =
  match List.filter (fun c -> List.memq c want) rs with
  | [] -> None
  | cs ->
    let k = key ^ ":" ^ class_names cs in
    let inner =
      match Hashtbl.find_opt raise_sites k with
      | Some r -> r
      | None when Hashtbl.mem raise_busy k -> None
      | None ->
        Hashtbl.replace raise_busy k ();
        (* (its sites quote its own module's source) *)
        let caller = !cur_mod in
        cur_mod := in_mod;
        let r = Fun.protect ~finally:(fun () -> cur_mod := caller) (fun () -> with_ranges params body (fun () -> block_raise_site cs body)) in
        Hashtbl.remove raise_busy k;
        (* (None inside a cycle may be another's still being searched) *)
        if r <> None || Hashtbl.length raise_busy = 0 then Hashtbl.replace raise_sites k r;
        r in
    match inner with
    | Some u -> Some (via at name u)
    | None when List.for_all (fun c -> c == converted) cs -> None
    | None -> Some (site at (Printf.sprintf "calls %s, which may raise %s" name (class_names cs)))

and meth_raise_site want at (m : meth) =
  match m.mhost with
  | Some _ ->
    (match List.filter (fun c -> List.memq c want) (host_own_raises m) with
     | [] -> None
     | cs -> Some (site at (Printf.sprintf "calls the host method %s, which may raise %s" (meth_name m) (class_names cs))))
  | None -> body_raise_site want at (meth_name m) (meth_key m) ~in_mod:m.mcls.cmod m.msig.params m.mraises m.mbody

and callee_raise_site want at (c : callee) =
  match c with
  | Func ({ extern = None; generator = None; _ } as f) | Generic (({ extern = None; generator = None; _ } as f), _) ->
    body_raise_site want at f.name (func_key f) ~in_mod:f.fmod f.fsig.params f.raises f.body
  | Func ({ extern = Some _; _ } as f) | Generic (({ extern = Some _; _ } as f), _) -> (
    match List.filter (fun c -> List.memq c want) (callee_raises c) with
    | [] -> None
    | cs -> Some (site at (Printf.sprintf "calls the host function %s, which may raise %s" f.name (class_names cs))))
  | Method m ->
    first (meth_raise_site want at m) (lazy (first (first_of (meth_raise_site want at) (all_overrides m)) (lazy (
        (* a default __format__ or __str__: what it runs *)
        first_of (function Callgraph.V r when r != m -> callee_raise_site want at (Method r) | _ -> None) (default_runs m)))))
  | GenericMethod (m, _) | Super m -> meth_raise_site want at m
  | Ctor (k, _) -> Option.bind (ctor_meth k) (meth_raise_site want at)
  | _ -> (
    match List.filter (fun c -> List.memq c want) (callee_raises c) with
    | [] -> None
    | cs -> Some (site at ("may raise " ^ class_names cs)))

(* What breaks a @noraise claim of a body whose raise set is [raises], if anything does *)
let broken_claim loc params raises body =
  match List.partition (fun c -> c == converted) (claimed_raises raises) with
  | [], [] -> None
  | _ :: _, [] -> with_ranges params body (fun () -> block_raise_site [ converted ] body)
  | _, cs -> Some (match block_raise_site cs body with Some u -> u | None -> site loc ("may raise " ^ class_names cs))

(* The @noraise claims: no exception but RecursionError leaves a claimed function, nor any
   override of a claimed method. The error names the first site and the call path down to what
   raises. *)
let check_noraise funcs meths =
  let check what (claim : loc) loc params raises body =
    Option.iter (fun (u : unsafe) -> Syntax.Diag.error u.at "%s (line %d), but this %s" what claim.line (describe u))
      (broken_claim loc params raises body)
  in
  List.iter (fun (f : func) -> enter_mod f.fmod;
      Option.iter (fun claim -> check (f.name ^ " is claimed @noraise") claim f.floc_ f.fsig.params f.raises f.body) f.noraise) funcs;
  List.iter (fun (m : meth) -> enter_mod m.mcls.cmod;
      Option.iter (fun claim ->
          check (meth_name m ^ " is claimed @noraise") claim m.mloc m.msig.params m.mraises m.mbody;
          List.iter (fun (o : meth) -> enter_mod o.mcls.cmod;
              check (Printf.sprintf "%s overrides %s, which is claimed @noraise" (meth_name o) (meth_name m)) claim o.mloc o.msig.params o.mraises o.mbody)
            (all_overrides m)) m.mnoraise) meths

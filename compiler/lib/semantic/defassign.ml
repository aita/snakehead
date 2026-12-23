(* SPDX-License-Identifier: MIT *)
(* Definite assignment: every read of a local is preceded by an assignment on
   every path (CPython would raise UnboundLocalError otherwise).

   A match statement's flag (Context.Hidden.matched: whether a case that is no `elif` has
   matched) is followed through the paths: `if not matched:` runs where no case matched, so a
   match whose every case returns (or assigns a name) is seen to, as the match statement
   itself would be. A state is the sets of locals assigned on the paths reaching a point, one
   per value of the flags known there. *)

open Hir

module S = Set.Make (Int)

(* The paths reaching a point: for each valuation of the match flags known on them (flag
   variable id -> value, sorted), the locals assigned on all of them. [] when the point is
   unreachable (after return, raise, break...). *)
type state = (S.t * (int * bool) list) list

let normalise (st : state) : state =
  let keys = List.sort_uniq compare (List.map snd st) in
  List.map (fun k ->
      let sets = List.filter_map (fun (s, k') -> if k' = k then Some s else None) st in
      (List.fold_left S.inter (List.hd sets) (List.tl sets), k)) keys

let join (a : state) (b : state) = normalise (a @ b)

(* What every path has assigned. *)
let assigned (st : state) =
  match st with [] -> S.empty | (s, _) :: rest -> List.fold_left (fun acc (s, _) -> S.inter acc s) s rest

let is_flag (v : var) = Context.Hidden.is_matched v.vname

let add v (st : state) = List.map (fun (s, k) -> (S.add v.vid s, k)) st

let set_flag (v : var) b (st : state) =
  normalise (List.map (fun (s, k) -> (S.add v.vid s, List.sort compare ((v.vid, b) :: List.remove_assoc v.vid k))) st)

(* A break that leaves this loop (not one of a nested loop). *)
let rec breaks (body : stmt list) =
  List.exists (fun (s : stmt) ->
      match s.s with
      | Break -> true
      | If (_, a, b) -> breaks a || breaks b
      | Try (a, hs, b, f) -> breaks a || List.exists (fun h -> breaks h.hbody) hs || breaks b || breaks f
      | With (_, _, _, _, a) -> breaks a
      | _ -> false) body

(* Only following the paths (completes): reads are not checked. *)
let quiet = ref false

(* The module whose initialisation is checked: its variables' reads there are checked as a
   local's; elsewhere a module variable is assigned by the initialisation that ran before. *)
let init_of : string option ref = ref None

(* The locals an except clause's end unbinds (handler.hunbind), by id: the clause's line, for
   the message. *)
let unbound_by : (int, Syntax.Ast.loc) Hashtbl.t = Hashtbl.create 8

(* The states at the breaks of the innermost loop, so far. *)
let at_breaks : state ref = ref []

(* Dynamic code's: a local's first value, "unbound" (Dynamic.local_declaration), is no assignment;
   a read that may come before one is recorded (by its variable and place) for the VM to check,
   where typed code's is an error *)
let dynamic_fn = ref false
let maybe_unbound : (int * Syntax.Ast.loc, unit) Hashtbl.t = Hashtbl.create 8
let is_unbound_value (e : expr) = match e.e with Call (Builtin { bk = Dyn "builtin:unbound"; _ }, [], _) -> true | _ -> false

(* A read, where [set] is assigned. *)
let rec read (set : S.t) (e : expr) =
  match e.e with
  | _ when !quiet -> ()
  | Local v when !dynamic_fn && v.vglobal = None && not (S.mem v.vid set) -> Hashtbl.replace maybe_unbound (v.vid, e.loc) ()
  | Local v when v.vglobal <> None && v.vglobal <> !init_of -> ()
  | Local v when not (S.mem v.vid set) && Hashtbl.mem unbound_by v.vid ->
    (* a compile-time difference: CPython raises UnboundLocalError only where the read runs after
       the clause ran *)
    Syntax.Diag.error e.loc
      "%s may be unbound here: the except clause at line %d deletes its `as` name %s at its end, as CPython does (CPython raises UnboundLocalError when this read runs after the clause); use another name in the clause, or assign %s again before this read"
      v.vname (Hashtbl.find unbound_by v.vid).line v.vname v.vname
  | Local v ->
    if not (S.mem v.vid set) then
      Syntax.Diag.error e.loc "%s may be used before it is assigned" v.vname
  | Closure f ->
    (* read when it is made; a nested function calling itself reads its own cell later *)
    List.iter (fun (v : var) -> if not (v.boxed && (v.vname = f.name || v.vforward <> None)) then read set (mk (Local v) v.vty e.loc)) f.captures
  | _ -> ()

(* The locals assigned after an expression, given those assigned before it: its operands in the
   order they run (Hir.evaluated), each after what the earlier ones assign (`:=`). *)
let rec expr (set : S.t) (e : expr) : S.t =
  match e.e with
  | Local _ | Closure _ -> read set e; set
  | Comp (b, _) -> assigned_or set (block [ (set, []) ] b)
  | And _ | Or _ | Not _ -> let t, f = cond set e in S.inter t f
  | IfExp (c, a, b) -> let t, f = cond set c in S.inter (expr t a) (expr f b)
  | Chain (a :: b :: rest, _) ->
    (* a later operand runs only where the comparisons before it hold *)
    let two = expr (expr set a) b in
    ignore (List.fold_left expr two rest);
    two
  | _ -> List.fold_left expr set (evaluated e)

(* The same for a condition: after it where it holds, and where it does not. *)
and cond (set : S.t) (e : expr) : S.t * S.t =
  match e.e with
  | Not x -> let t, f = cond set x in (f, t)
  | Truth x when x.ty = TBool -> cond set x
  | And (x :: rest) ->
    List.fold_left (fun (t, f) y -> let t', f' = cond t y in (t', S.inter f f')) (cond set x) rest
  | Or (x :: rest) ->
    List.fold_left (fun (t, f) y -> let t', f' = cond f y in (S.inter t t', f')) (cond set x) rest
  | Chain (a :: b :: rest, _) ->
    let two = expr (expr set a) b in
    (List.fold_left expr two rest, two)
  | Comp (b, r) when (match List.rev b with { s = Assign (v, { ty = TBool; _ }); _ } :: _ -> v == r | _ -> false) ->
    (* a test held in a local (Check.check_cond) *)
    let last, first = match List.rev b with l :: before -> (l, List.rev before) | [] -> assert false in
    let set = assigned_or set (block [ (set, []) ] first) in
    (match last.s with
     | Assign (v, x) -> let t, f = cond set x in (S.add v.vid t, S.add v.vid f)
     | _ -> assert false)
  | _ -> let s = expr set e in (s, s)

(* (a comprehension's statements always run on, or raise) *)
and assigned_or set (st : state) = if st = [] then set else S.union set (assigned st)

and block (st : state) (body : stmt list) : state = List.fold_left stmt st body

(* a loop's walk [f], with the breaks met in it its own *)
and in_loop f =
  let saved = !at_breaks in
  at_breaks := [];
  Fun.protect ~finally:(fun () -> at_breaks := saved) f

and stmt (st : state) (s : stmt) : state =
  match st with
  | [] -> []
  | _ -> (
    let set = assigned st in
    (* what expressions assign (`:=`), on every path *)
    let after set' = if S.equal set' set then st else List.map (fun (s, k) -> (S.union s set', k)) st in
    let e x = after (expr set x) in
    let es xs = after (List.fold_left expr set xs) in
    match s.s with
    | Assign (v, { e = Bool b; _ }) when is_flag v -> set_flag v b st
    | Assign (_, x) when is_unbound_value x -> st
    | Assign (v, x) -> add v (e x)
    | ExprStmt { e = Call (Builtin { bk = AssertFail; _ }, xs, _); _ } -> ignore (es xs); []   (* assert_never(): unreachable *)
    | SetField _ | SetIndex _ | AugField _ | AugIndex _ | ExprStmt _ | BaseInit _ -> es (stmt_operands s)
    | AugLocal (v, _, x) -> es [ mk (Local v) v.vty s.sloc; x ]
    | Unpack (vs, x) -> List.fold_left (fun acc v -> add v acc) (e x) vs
    | Yield (x, v) | YieldFrom (x, v) | Await (x, v) -> let st = e x in (match v with Some v -> add v st | None -> st)
    | If ({ e = Not { e = Local v; _ }; _ }, b, o) when is_flag v ->
      (* `if not matched:`: the paths where no case matched run it, the others skip it *)
      let runs = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some true) st in
      let skips = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some false) st in
      join (block runs b) (block skips o)
    | If ({ e = Local v; _ }, b, o) when is_flag v ->
      (* `if matched_alt:`, the last test of a | pattern's flag: its value is not kept after it *)
      let runs = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some false) st in
      let skips = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some true) st in
      let after = join (block runs b) (block skips o) in
      normalise (List.map (fun (s, k) -> (s, List.remove_assoc v.vid k)) after)
    | If (c, b, o) -> let t, f = cond set c in join (block (after t) b) (block (after f) o)
    | While ({ e = Bool true; _ }, b) when not (breaks b) -> ignore (block st b); []   (* while True without break *)
    | While ({ e = Bool true; _ }, b) ->
      (* left only by a break: what every one of them has assigned *)
      in_loop (fun () -> ignore (block st b); if !at_breaks = [] then st else !at_breaks)
    | While (c, b) -> in_loop @@ fun () ->
      (* left where the test fails, or by a break of the body, which runs where it held *)
      let t, f = cond set c in
      ignore (block (after t) b);
      after (if breaks b then S.inter t f else f)
    | ForRange (v, a, b, _, body) -> in_loop @@ fun () -> let st = es [ a; b ] in ignore (block (add v st) body); st
    | ForList (v, l, body) -> in_loop @@ fun () -> let st = e l in ignore (block (add v st) body); st
    | ForIter (v, g, body) -> in_loop @@ fun () -> let st = e g in ignore (block (add v st) body); st
    | Return x -> Option.iter (fun x -> ignore (e x)) x; []
    | Break -> at_breaks := join !at_breaks st; []
    | Continue -> []
    | Pass | SuperInit -> st
    | Raise (x, _) -> Option.iter (fun x -> ignore (e x)) x; []
    | Try (b, hs, o, f) ->
      let normal = block (block st b) o in
      let ends = List.fold_left (fun acc h ->
          let start = match h.hvar with Some v -> add v st | None -> st in
          let before = !at_breaks in
          at_breaks := [];
          let after = block start h.hbody in
          (* (a break in the clause leaves it, so its name is deleted there too) *)
          let left = match h.hunbind with
            | Some v -> List.map (fun (s, k) -> (S.remove v.vid s, k)) !at_breaks
            | None -> !at_breaks in
          at_breaks := join before left;
          (* the clause's end deletes the `as` name: the local of that name is unbound after it *)
          let after = match h.hunbind with
            | Some v ->
              if not !quiet then Hashtbl.replace unbound_by v.vid h.hloc;
              List.map (fun (s, k) -> (S.remove v.vid s, k)) after
            | None -> after in
          join acc after) normal hs in
      (* the finally runs on every path; it may assume only what held before the try, less the
         locals a clause's end unbinds *)
      let unbound = List.filter_map (fun h -> h.hunbind) hs in
      let fin = block (List.map (fun (s, k) -> (List.fold_left (fun s (v : var) -> S.remove v.vid s) s unbound, k)) st) f in
      (match (ends, fin) with
       | [], _ | _, [] -> []
       | _ -> let extra = assigned fin in List.map (fun (s, k) -> (S.union s extra, k)) ends)
    | With (m, v, _, exit, body) ->
      let st = e m in
      let start = match v with Some v -> add v st | None -> st in
      let after = block start body in
      (* an __exit__ that can return True may swallow an exception anywhere in the body, which
         runs after the `as` name is bound (__exit__ is not called when __enter__ raises) *)
      if exit.msig.ret = TBool then join after start else after)

(* Whether a path runs on past the end of [body]. *)
let completes (body : stmt list) =
  quiet := true;
  Fun.protect ~finally:(fun () -> quiet := false) (fun () -> block [ (S.empty, []) ] body <> [])

let params (ps : param list) = List.fold_left (fun acc p -> S.add p.pvar.vid acc) S.empty ps

(* A function returning a value may not reach its end (CPython would return None). *)
let check_end ~ret ~(loc : Syntax.Ast.loc) ~what (st : state) =
  if st <> [] && ret <> TNone then
    Syntax.Diag.error loc "%s can reach its end without returning a %s" what (ty_name ret)

let check_func (f : func) =
  (* a closure's captures were assigned when it was made *)
  let assigned = List.fold_left (fun s (v : var) -> S.add v.vid s) (params f.fsig.params) f.captures in
  init_of := (if f.name = Names.hidden "init" then Some f.fmod else None);
  dynamic_fn := Hashtbl.mem Types.dynamic_mods f.fmod;
  let st = Fun.protect ~finally:(fun () -> init_of := None; dynamic_fn := false) (fun () -> block [ (assigned, []) ] f.body) in
  if f.generator = None then check_end ~ret:f.fsig.ret ~loc:f.floc_ ~what:f.name st

let check_meth (m : meth) =
  if m.mcls.ckind = CKProtocol then () else
  let () = dynamic_fn := Hashtbl.mem Types.dynamic_mods m.mcls.cmod in
  let st = Fun.protect ~finally:(fun () -> dynamic_fn := false) (fun () -> block [ (params m.msig.params, []) ] m.mbody) in
  (* __exit__ -> bool too, as mypy asks (a missing return): its end returns None, a false *)
  if m.mname <> "__init__" then check_end ~ret:m.msig.ret ~loc:m.mloc ~what:m.mname st

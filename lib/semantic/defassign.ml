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

let rec expr (set : S.t) (e : expr) =
  match e.e with
  | _ when !quiet -> ()
  | Local v when v.vglobal <> None && v.vglobal <> !init_of -> ()
  | Local v ->
    if not (S.mem v.vid set) then
      Syntax.Diag.error e.loc "%s may be used before it is assigned" v.vname
  | Closure f ->
    (* read when it is made; a nested function calling itself reads its own cell later *)
    List.iter (fun (v : var) -> if not (v.boxed && v.vname = f.name) then expr set (mk (Local v) v.vty e.loc)) f.captures
  | Comp (b, _) -> ignore (block [ (set, []) ] b)
  | _ -> List.iter (expr set) (children e)

and block (st : state) (body : stmt list) : state = List.fold_left stmt st body

and stmt (st : state) (s : stmt) : state =
  match st with
  | [] -> []
  | _ -> (
    let set = assigned st in
    let e = expr set in
    match s.s with
    | Assign (v, { e = Bool b; _ }) when is_flag v -> set_flag v b st
    | Assign (v, x) -> e x; add v st
    | ExprStmt { e = Call (Builtin { bk = AssertFail; _ }, xs, _); _ } -> List.iter e xs; []   (* assert_never(): unreachable *)
    | ExprStmt { e = Call (Builtin { info = { bcall = CFunc f; _ }; _ }, xs, _); _ } when String.starts_with ~prefix:"snakehead::raise_fault<" f ->
      List.iter e xs; []   (* a standard module's raise of a built-in exception (Check.check_raise) *)
    | SetField _ | SetIndex _ | AugField _ | AugIndex _ | ExprStmt _ | BaseInit _ -> List.iter e (stmt_exprs s); st
    | AugLocal (v, _, x) -> e (mk (Local v) v.vty s.sloc); e x; st
    | Unpack (vs, x) -> e x; List.fold_left (fun acc v -> add v acc) st vs
    | Yield (x, v) | YieldFrom (x, v) | Await (x, v) -> e x; (match v with Some v -> add v st | None -> st)
    | If ({ e = Not { e = Local v; _ }; _ }, b, o) when is_flag v ->
      (* `if not matched:`: the paths where no case matched run it, the others skip it *)
      let runs = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some true) st in
      let skips = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some false) st in
      join (block runs b) (block skips o)
    | If (c, b, o) -> e c; join (block st b) (block st o)
    | While ({ e = Bool true; _ }, b) when not (breaks b) -> ignore (block st b); []   (* while True without break *)
    | While (c, b) -> e c; ignore (block st b); st
    | ForRange (v, a, b, _, body) -> e a; e b; ignore (block (add v st) body); st
    | ForList (v, l, body) -> e l; ignore (block (add v st) body); st
    | ForIter (v, g, body) -> e g; ignore (block (add v st) body); st
    | Return x -> Option.iter e x; []
    | Break | Continue -> []
    | Pass | SuperInit -> st
    | Raise (x, _) -> Option.iter e x; []
    | Try (b, hs, o, f) ->
      let normal = block (block st b) o in
      let ends = List.fold_left (fun acc h ->
          let start = match h.hvar with Some v -> add v st | None -> st in
          join acc (block start h.hbody)) normal hs in
      (* the finally runs on every path; it may assume only what held before the try *)
      let fin = block st f in
      (match (ends, fin) with
       | [], _ | _, [] -> []
       | _ -> let extra = assigned fin in List.map (fun (s, k) -> (S.union s extra, k)) ends)
    | With (m, v, _, exit, body) ->
      e m;
      let start = match v with Some v -> add v st | None -> st in
      let after = block start body in
      (* an __exit__ that can return True may swallow an exception anywhere in the body *)
      if exit.msig.ret = TBool then join after st else after)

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
  let st = Fun.protect ~finally:(fun () -> init_of := None) (fun () -> block [ (assigned, []) ] f.body) in
  if f.generator = None then check_end ~ret:f.fsig.ret ~loc:f.floc_ ~what:f.name st

let check_meth (m : meth) =
  if m.mcls.ckind = CKProtocol then () else
  let st = block [ (params m.msig.params, []) ] m.mbody in
  if m.mname <> "__init__" && m.mname <> "__exit__" then check_end ~ret:m.msig.ret ~loc:m.mloc ~what:m.mname st

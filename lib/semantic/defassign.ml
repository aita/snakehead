(* Definite assignment: every read of a local is preceded by an assignment on
   every path (CPython would raise UnboundLocalError otherwise). *)

open Hir

module S = Set.Make (Int)

(* None: the end of the block is unreachable (after return, raise, break...). *)
type state = S.t option

let join a b =
  match (a, b) with None, x | x, None -> x | Some x, Some y -> Some (S.inter x y)

(* the block analysis, for a comprehension inside an expression (set below) *)
let block_ref : (state -> stmt list -> state) ref = ref (fun st _ -> st)

let rec expr (set : S.t) (e : expr) =
  let go = expr set in
  match e.e with
  | Local v ->
    if not (S.mem v.vid set) then
      Syntax.Diag.error e.loc "%s may be used before it is assigned" v.vname
  | Int _ | Float _ | Bool _ | Str _ | None_ | Const _ | Self | EnumMember _ -> ()
  | Field (x, _, _) | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> go x
  | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> List.iter go xs
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> go a; go b
  | IfExp (a, b, c) -> go a; go b; go c
  | Format parts -> List.iter (function FLit _ -> () | FValue x | FFixed (x, _) -> go x) parts
  | Closure f ->
    (* read when it is made; a nested function calling itself reads its own cell later *)
    List.iter (fun (v : var) -> if not (v.boxed && v.vname = f.name) then go (mk (Local v) v.vty e.loc)) f.captures
  | FuncRef _ | GenericRef _ -> ()
  | BoundMethod (x, _) | NotNone x -> go x
  | CallValue (c, xs) -> go c; List.iter go xs
  | Comp (b, _) -> ignore (!block_ref (Some set) b)

(* A break that leaves this loop (not one of a nested loop). *)
let rec breaks (body : stmt list) =
  List.exists (fun (s : stmt) ->
      match s.s with
      | Break -> true
      | If (_, a, b) -> breaks a || breaks b
      | Try (a, hs, b, f) -> breaks a || List.exists (fun h -> breaks h.hbody) hs || breaks b || breaks f
      | With (_, _, _, _, a) -> breaks a
      | _ -> false) body

let rec block (st : state) (body : stmt list) : state = List.fold_left stmt st body

and stmt (st : state) (s : stmt) : state =
  match st with
  | None -> None
  | Some set -> (
    let e = expr set in
    let add v = Some (S.add v.vid set) in
    match s.s with
    | Assign (v, x) -> e x; add v
    | SetField (o, _, _, x) -> e o; e x; st
    | SetIndex (l, i, x) -> e l; e i; e x; st
    | AugLocal (v, _, x) -> e (mk (Local v) v.vty s.sloc); e x; st
    | AugField (o, _, _, _, x) -> e o; e x; st
    | AugIndex (l, i, _, x) -> e l; e i; e x; st
    | Unpack (vs, x) -> e x; Some (List.fold_left (fun acc v -> S.add v.vid acc) set vs)
    | ExprStmt x -> e x; st
    | Yield (x, v) | YieldFrom (x, v) | Await (x, v) -> e x; (match v with Some v -> add v | None -> st)
    | BaseInit (_, xs, _) -> List.iter e xs; st
    | If (c, b, o) -> e c; join (block st b) (block st o)
    | While ({ e = Bool true; _ }, b) when not (breaks b) -> ignore (block st b); None   (* while True without break *)
    | While (c, b) -> e c; ignore (block st b); st
    | ForRange (v, a, b, _, body) -> e a; e b; ignore (block (add v) body); st
    | ForList (v, l, body) -> e l; ignore (block (add v) body); st
    | ForIter (v, g, body) -> e g; ignore (block (add v) body); st
    | Return x -> Option.iter e x; None
    | Break | Continue -> None
    | Pass | SuperInit -> st
    | Raise (x, _) -> Option.iter e x; None
    | Try (b, hs, o, f) ->
      let normal = block (block st b) o in
      let ends = List.fold_left (fun acc h ->
          let start = match h.hvar with Some v -> Some (S.add v.vid set) | None -> st in
          join acc (block start h.hbody)) normal hs in
      (* the finally runs on every path; it may assume only what held before the try *)
      let fin = block st f in
      (match (ends, fin) with
       | None, _ | _, None -> None
       | Some x, Some y -> Some (S.union x y))
    | With (m, v, _, exit, body) ->
      e m;
      let start = match v with Some v -> add v | None -> st in
      let after = block start body in
      (* an __exit__ that can return True may swallow an exception anywhere in the body *)
      if exit.msig.ret = TBool then join after st else after)

let () = block_ref := block

let params (ps : param list) = List.fold_left (fun acc p -> S.add p.pvar.vid acc) S.empty ps

(* A function returning a value may not reach its end (CPython would return None). *)
let check_end ~ret ~(loc : Syntax.Ast.loc) ~what (st : state) =
  if st <> None && ret <> TNone then
    Syntax.Diag.error loc "%s can reach its end without returning a %s" what (ty_name ret)

let check_func (f : func) =
  (* a closure's captures were assigned when it was made *)
  let assigned = List.fold_left (fun s (v : var) -> S.add v.vid s) (params f.fsig.params) f.captures in
  let st = block (Some assigned) f.body in
  if f.generator = None then check_end ~ret:f.fsig.ret ~loc:f.floc_ ~what:f.name st

let check_meth (m : meth) =
  let st = block (Some (params m.msig.params)) m.mbody in
  if m.mname <> "__init__" && m.mname <> "__exit__" then check_end ~ret:m.msig.ret ~loc:m.mloc ~what:m.mname st

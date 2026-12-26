(* SPDX-License-Identifier: MIT *)
(* The narrowed reads of a field that need no second test. After `if self.v is None: ... else:` each read of self.v as its
   member is tested again where it is made (Effects.op_tested), since a call may have stored to the field meanwhile
   (SPEC.md 4.3 row 11). Where nothing between the test and the read can have, the C++ has the read alone.

   The rule is inside one function: a test, a store or a tested read says what a field of self or of a local holds, until
   something may store to a field of that name: such a store itself, a yield, or an operation that may run the program's code
   (Touches, with any call of a function of the program as unknown). A loop begins without what its body may undo, and so do an
   except and a finally, which a statement in the middle may lead to. Where another thread may run the program's code (its own
   threads, or the host's: Relations.alone) nothing is proven.

   For the C++ alone: what a function may raise (Effects) counts these reads as before. *)

open Hir

module Phys = Hashtbl.Make (struct
    type t = expr
    let equal = ( == )
    let hash (x : expr) = Hashtbl.hash x.loc
  end)

(* The reads met, and whether each was proven every time. Lifetime: one program ([program]) *)
let met : bool Phys.t = Phys.create 64
let read x ok = Phys.replace met x (ok && Option.value (Phys.find_opt met x) ~default:true)
let proven (x : expr) = Option.value (Phys.find_opt met x) ~default:false

(* -- the places and what is known of them ------------------------------------------------ *)

(* a field of self or of a local that no nested def shares: whose, and its name *)
type place = { base : int; field : string }   (* (base: the local's number, -1 for self) *)

let place (x : expr) =
  match x.e with
  | Field (o, c, f) when not (Touches.foreign c f || is_protocol c) -> (   (* (a Protocol's attribute may be a property) *)
    match o.e with
    | Self -> Some { base = -1; field = f.fname }
    | Local v when not (may_change o) && v.vglobal = None -> Some { base = v.vid; field = f.fname }
    | _ -> None)
  | _ -> None

type fact = Some_ | Member of int   (* not None; the union's member *)

(* None: no way leads here *)
type state = (place * fact) list option

let without (p : place) st = List.filter (fun (q, _) -> q <> p) st
let add p f st = (p, f) :: without p st
let join (a : state) (b : state) : state =
  match a, b with
  | None, s | s, None -> s
  | Some a, Some b -> Some (List.filter (fun x -> List.mem x b) a)

(* what a piece of the program may undo: every fact, or those of some field names and locals *)
type undone = { every : bool; fields : Touches.Names.t; locals : int list }

let undo u (st : state) : state =
  if u.every then Option.map (fun _ -> []) st
  else Option.map (List.filter (fun (p, _) -> not (Touches.Names.mem p.field u.fields || List.mem p.base u.locals))) st

let touched (b : stmt list) = Touches.block ~known:(fun _ -> Touches.all) ~own:true b

let undone_by (b : stmt list) =
  let locals = ref [] in
  List.iter (iter_stmt (fun s -> List.iter (fun (v : var) -> locals := v.vid :: !locals) (binds s))) b;
  let t = touched b in
  { every = t.all; fields = t.fields; locals = !locals }

let has_break (b : stmt list) =
  let rec here (s : stmt) =
    match s.s with
    | Break -> true
    | While _ | ForRange _ | ForList _ | ForIter _ -> false
    | _ -> List.exists (List.exists here) (stmt_blocks s) in
  List.exists here b

(* -- expressions, in the order they are evaluated ----------------------------------------- *)

(* the member that the fact says a read of x as its member k takes *)
let holds (x : expr) k = function
  | Member m -> m = k
  | Some_ -> (match x.ty with TUnion [ _; TNone ] -> k = 0 | TUnion [ TNone; _ ] -> k = 1 | _ -> false)

let rec expr (st : state) (x : expr) : state =
  match x.e with
  | And _ | Or _ | Not _ -> let t, f = cond st x in join t f
  | IfExp (c, a, b) -> let t, f = cond st c in join (expr t a) (expr f b)
  | Comp (b, _) -> block st b
  | Closure _ -> st
  | UnionGet (y, k) when place y <> None ->
    let p = Option.get (place y) in
    let known = match st with Some st -> List.assoc_opt p st | None -> None in
    read x (match known with Some f -> holds y k f | None -> false);
    Option.map (add p (Member k)) st
  | NotNone (y, _) when place y <> None ->
    let p = Option.get (place y) in
    let known = match st with Some st -> List.mem_assoc p st | None -> false in
    read x known;
    if known then st else Option.map (add p Some_) st
  | _ ->
    let after = List.fold_left expr st (evaluated x) in
    if (match x.e with Local _ | Self | Field _ | Int _ | Str _ | None_ | Bool _ | Float _ | UnionGet _ | NotNone _ | IsNone _ -> false | _ -> true)
       && (touched [ { s = ExprStmt x; id = 0; sloc = x.loc } ]).all
    then undo { every = true; fields = Touches.Names.empty; locals = [] } after
    else after

(* where the condition is true, and where it is false *)
and cond (st : state) (x : expr) : state * state =
  match x.e with
  | Not y -> let t, f = cond st y in (f, t)
  | And xs -> List.fold_left (fun (t, f) y -> let t', f' = cond t y in (t', join f f')) (st, None) xs
  | Or xs -> List.fold_left (fun (t, f) y -> let t', f' = cond f y in (join t t', f')) (None, st) xs
  | IsNone (y, is) when place y <> None ->
    let p = Option.get (place y) in
    let none = Option.map (without p) st in
    let some = Option.map (fun st -> if List.mem_assoc p st then st else add p Some_ st) st in
    if is then (none, some) else (some, none)
  | IsInstance (y, k) when place y <> None -> (Option.map (add (Option.get (place y)) (Member k)) st, st)
  | InstanceOf (y, _) when place y <> None ->
    let p = Option.get (place y) in
    (Option.map (fun st -> if List.mem_assoc p st then st else add p Some_ st) st, st)
  | _ -> let after = expr st x in (after, after)

(* -- statements ---------------------------------------------------------------------------- *)

and block (st : state) (b : stmt list) : state = List.fold_left stmt st b

(* (what follows a return is walked too, knowing nothing: it may be met on another way) *)
and stmt (st : state) (s : stmt) : state =
  let st = match st with None -> Some [] | st -> st in
  let head () = List.fold_left expr st (stmt_operands s) in
  match s.s with
  | If (c, a, b) -> let t, f = cond st c in join (block t a) (block f b)
  | While (c, b) ->
    let st = undo (undone_by [ s ]) st in
    let t, f = cond st c in
    ignore (block t b);
    if has_break b then st else f
  | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) ->
    let st = undo (undone_by [ s ]) (head ()) in
    ignore (block st b);
    st
  | Try (b, hs, o, f) ->
    let after_body = block st b in
    let thrown = undo (undone_by b) st in
    let ends = List.fold_left (fun acc (h : handler) -> join acc (block thrown h.hbody)) (block after_body o) hs in
    if f = [] then ends
    else begin
      (* (it runs after an end of any of them, and after an exception out of any) *)
      let u = undone_by [ { s with s = Try (b, hs, o, []) } ] in
      ignore (block (undo u st) f);
      undo (undone_by f) ends
    end
  | With (_, _, _, _, b) ->
    ignore (block (undo { every = true; fields = Touches.Names.empty; locals = [] } (head ())) b);
    Some []
  | SetField (o, c, f, x) ->
    let after = undo { every = Touches.foreign c f; fields = Touches.Names.singleton f.fname; locals = [] } (head ()) in
    let fact = match x.e, x.ty with
      | ToUnion (k, y), _ when y.ty <> TNone -> Some (Member k)
      | _, (TClass _ | TList _ | TStr | TDict _) when x.ty <> TNone -> (match f.fty with TOptional _ -> Some Some_ | _ -> None)
      | _ -> None in
    (match place { x with e = Field (o, c, f); ty = f.fty }, fact with
     | Some p, Some fact -> Option.map (add p fact) after
     | _ -> after)
  | Return _ | Raise _ | Break | Continue -> ignore (head ()); None
  | _ ->
    let after = head () in
    undo (undone_by [ s ]) after

(* -- the program ----------------------------------------------------------------------------- *)

(* (only a function with such a read is walked) *)
let asks (b : stmt list) =
  List.exists (exists_expr (fun (x : expr) -> match x.e with UnionGet (y, _) | NotNone (y, _) -> place y <> None | _ -> false)) (block_exprs b)

let program (p : program) =
  Phys.reset met;
  if !Relations.alone then begin
    let body b = if asks b then ignore (block (Some []) b) in
    List.iter (fun (f : func) -> body f.body) (program_funcs p);
    List.iter (fun (m : meth) -> body m.mbody) (program_meths p)
  end

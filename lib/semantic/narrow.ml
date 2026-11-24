(* Narrowing: what a test tells of a local or a field where it holds and where it does not
   (`x is not None`, isinstance(x, T) of a union), how a narrowed value is read, and what an
   assignment or a block that may assign undoes. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir
open Context

(* Narrowings of fields (`if self.target is not None`, `isinstance(p.value, int)`) are kept
   with those of locals, under negative ids: one per base (a local's id, 0 for self) and
   field name, for the whole program (as variable ids are). *)
let path_ids : (int * string, int) Hashtbl.t = Hashtbl.create 16

let path_info : (int, int * string) Hashtbl.t = Hashtbl.create 16

let path_id base f =
  match Hashtbl.find_opt path_ids (base, f) with
  | Some id -> id
  | None ->
    let id = -(Hashtbl.length path_ids + 1) in
    Hashtbl.replace path_ids (base, f) id;
    Hashtbl.replace path_info id (base, f);
    id

(* The narrowing key of a local or of a field of a local or self. *)
let narrow_key (x : expr) =
  match x.e with
  | Local v -> Some v.vid
  | Field ({ e = Local v; _ }, _, f) -> Some (path_id v.vid f.fname)
  | Field ({ e = Self; _ }, _, f) -> Some (path_id 0 f.fname)
  | _ -> None

(* Narrowings without those of a local [vid] and of its fields. *)
let drop_var vid narrowed =
  List.filter (fun (id, _) -> id <> vid && (match Hashtbl.find_opt path_info id with Some (b, _) -> b <> vid | None -> true)) narrowed

(* Narrowings without those of fields named [f], of any object (an assignment to one may
   change another's, through another name). *)
let drop_field f narrowed =
  List.filter (fun (id, _) -> match Hashtbl.find_opt path_info id with Some (_, g) -> g <> f | None -> true) narrowed

(* The place of member [t] among a union's members [ts]. *)
let member_index ts t =
  let rec index i = function [] -> assert false | m :: rest -> if equal_ty m t then i else index (i + 1) rest in
  index 0 ts

(* A read of local [v]: as what a test narrowed it to. *)
let local_expr fs (v : var) loc =
  let ty = match List.assoc_opt v.vid fs.narrowed with Some t -> t | None -> v.vty in
  match (v.vty, ty) with
  | TUnion _, TUnion _ ->
    (* narrowed to some members: still the union, which converts to theirs where expected *)
    let x = mk (Local v) v.vty loc in
    fctx.narrowed_reads <- (x, ty) :: fctx.narrowed_reads;
    x
  | TUnion ts, _ ->
    (* narrowed to one member: that member's value *)
    mk (UnionGet (mk (Local v) v.vty loc, member_index ts ty)) ty loc
  | _ -> mk (Local v) ty loc

(* A field read where a test narrowed it: as the member left (an `is not None` one checked
   again, a union one's member checked again: a call since the test may have changed it). *)
let narrowed_field fs (x : expr) =
  match narrow_key x with
  | Some id when id < 0 -> (
    match (List.assoc_opt id fs.narrowed, x.ty) with
    | Some t, TOptional _ -> mk (NotNone x) t x.loc
    | Some (TUnion _ as t), TUnion _ -> fctx.narrowed_reads <- (x, t) :: fctx.narrowed_reads; x
    | Some t, TUnion ts ->
      mk (UnionGet (x, member_index ts t)) t x.loc
    | _ -> x)
  | _ -> x

(* What a condition narrows, where it holds and where it does not: `x is not None` of an
   optional local; isinstance(x, T) and `x is None` of a union local, to the one member left. *)
let rec narrowings fs (c : expr) =
  (* a union local narrows to the members it may still hold: one is read as that member; more
     (or None alone) are kept as a TUnion of them, which only later tests read *)
  let to_members id = function
    | [] -> []
    | [ t ] when t <> TNone -> [ (id, t) ]
    | ts -> [ (id, TUnion ts) ] in
  let possible id ts = match List.assoc_opt id fs.narrowed with
    | Some (TUnion us) -> us
    | Some t when List.exists (equal_ty t) ts -> [ t ]   (* narrowed to one member, tested again *)
    | _ -> ts in
  let split_in id ts ms =
    let ps = possible id ts in
    let inn p = List.exists (equal_ty p) ms in
    (to_members id (List.filter inn ps), to_members id (List.filter (fun p -> not (inn p)) ps)) in
  let split id ts m = split_in id ts [ m ] in
  match c.e with
  | IsNone (({ ty = TOptional t; _ } as x), is) when narrow_key x <> None ->
    let id = Option.get (narrow_key x) in
    if is then ([], [ (id, t) ]) else ([ (id, t) ], [])
  | IsNone (({ ty = TUnion ts; _ } as x), is) when narrow_key x <> None ->
    let none, other = split (Option.get (narrow_key x)) ts TNone in
    if is then (none, other) else (other, none)
  | IsInstance (({ ty = TUnion ts; _ } as x), k) when narrow_key x <> None -> split (Option.get (narrow_key x)) ts (List.nth ts k)
  | Or (({ e = IsInstance (({ ty = TUnion ts; _ } as x), _); _ } :: _) as xs)
    when narrow_key x <> None
         && List.for_all (fun (y : expr) -> match y.e with IsInstance (z, _) -> narrow_key z = narrow_key x | _ -> false) xs ->
    (* isinstance(x, (A, B)) *)
    let ms = List.map (fun (y : expr) -> match y.e with IsInstance (_, k) -> List.nth ts k | _ -> assert false) xs in
    split_in (Option.get (narrow_key x)) ts ms
  | Not x -> let a, b = narrowings fs x in (b, a)
  (* each operand under what the earlier ones narrow (as it was checked), its narrowings first *)
  | And xs -> (in_turn fs fst xs, [])
  | Or xs -> ([], in_turn fs snd xs)
  | _ -> ([], [])

and in_turn fs side xs =
  let saved = fs.narrowed in
  let all = List.fold_left (fun acc x -> fs.narrowed <- acc @ saved; side (narrowings fs x) @ acc) [] xs in
  fs.narrowed <- saved;
  all

(* A block that never runs on past its end: it ends in return, raise, break or continue. *)
let rec exits (body : A.stmt list) =
  match List.rev body with
  | { A.s = A.Return _ | A.Raise _ | A.Break | A.Continue; _ } :: _ -> true
  | { A.s = A.If (_, b, o); _ } :: _ -> exits b && exits o
  | _ -> false

(* Narrowings that survive a block: those of variables the block does not assign. *)
let kill_assigned fs narrowed (body : A.stmt list) =
  let names = W.assigned_names body in
  let narrowed = List.filter (fun (id, _) ->
      not (Hashtbl.fold (fun n () acc -> acc || (match lookup_local fs n with Some v -> v.vid = id | None -> false)) names false))
      narrowed in
  (* fields of those locals, and fields of the names assigned there *)
  let narrowed = Hashtbl.fold (fun n () acc -> match lookup_local fs n with Some v -> drop_var v.vid acc | None -> acc) names narrowed in
  List.fold_left (fun acc f -> drop_field f acc) narrowed (W.assigned_fields body)

(* What holds where paths meet, from what holds at the end of each path that runs on ([ends]):
   the narrowings all of them have, to the same type. *)
let meet ends =
  match ends with
  | [] -> []
  | first :: rest ->
    List.filter (fun (id, t) ->
        List.for_all (fun e -> match List.assoc_opt id e with Some u -> equal_ty t u | None -> false) rest) first

(* [narrowed] and, after it, those of [more] for ids it has not *)
let add_missing narrowed more =
  narrowed @ List.filter (fun (id, _) -> not (List.mem_assoc id narrowed)) more

(* What an assignment of a value of type [given] (its type before it becomes the field's) to a
   field of type [fty] narrows the field to, as mypy does: the optional's value, or the union's
   member it is. None for a value that may be None or is no one member. *)
let assigned_narrowing fty given =
  match (fty, given) with
  | _, (TNone | TOptional _ | TUnion _) -> None
  | TOptional t, _ -> Some t
  | TUnion ts, _ when List.exists (equal_ty given) ts -> Some given
  | _ -> None

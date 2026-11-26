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
let rec narrow_key (x : expr) =
  match x.e with
  | Local v -> Some v.vid
  | Field ({ e = Local v; _ }, _, f) -> Some (path_id v.vid f.fname)
  | Field ({ e = Self; _ }, _, f) -> Some (path_id 0 f.fname)
  | NarrowedAs (y, _, None) | NotNone y -> narrow_key y   (* a narrowed field, tested again *)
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

(* An Any narrowed to [t] by isinstance, read as a [t]. *)
let any_get (x : expr) t = Builtin_facts.call_ (AnyGet t) t x.loc [ x ] [ 0 ]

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
  | TAny, t when t <> TAny -> any_get (mk (Local v) TAny loc) t
  | _ -> mk (Local v) ty loc

(* A field read where a test narrowed it: as the member left (an `is not None` one checked
   again, a union one's member checked again: a call since the test may have changed it). *)
let narrowed_field fs (x : expr) =
  match narrow_key x with
  | Some id when id < 0 -> (
    match (List.assoc_opt id fs.narrowed, x.ty) with
    | Some (TClass d), (TClass b | TOptional (TClass b)) when d != b && not d.value ->
      (* narrowed to a subclass by isinstance() or `type(x) is C`: checked again where it is read *)
      mk (NarrowedAs (x, d, None)) (TClass d) x.loc
    | Some t, TOptional _ -> mk (NotNone x) t x.loc
    | Some (TUnion _ as t), TUnion _ -> fctx.narrowed_reads <- (x, t) :: fctx.narrowed_reads; x
    | Some t, TUnion ts ->
      mk (UnionGet (x, member_index ts t)) t x.loc
    | Some t, TAny when t <> TAny -> any_get x t   (* checked again: a call may have changed the field *)
    | _ -> x)
  | _ -> x

(* `x == v` of a local x of a Literal type, or of an Enum (whose members are its Literal
   values, as mypy reads it), and a constant v: x's id, its type, the values it may hold and v. *)
let lit_test (a : expr) (b : expr) =
  let side (x : expr) (k : expr) =
    let inner = match x.e with Widen y -> y | _ -> x in
    match (inner.e, inner.ty, Types.lit_of_expr k) with
    | Local v, TLiteral (base, ls), Some (t, l) when equal_ty t base -> Some (v.vid, base, ls, l)
    | Local v, (TEnum en as base), Some (_, (LEnum _ as l)) when not (is_flag en) ->
      Some (v.vid, base, List.init (List.length en.members) (fun i -> LEnum i), l)
    | _ -> None in
  match side a b with Some r -> Some r | None -> side b a

(* `x == a or x == b` (what `x in (a, b)` is) and `x != a and x != b` (`x not in (a, b)`):
   the narrowings where it holds and where it does not. *)
let lit_group op (xs : expr list) =
  let tests = List.map (fun (x : expr) ->
      match x.e with Compare (o, a, b) when o = op -> lit_test a b | _ -> None) xs in
  match tests with
  | Some (id, base, ps, _) :: _ when List.for_all (function Some (id', _, _, _) -> id' = id | None -> false) tests ->
    let vs = List.filter_map (Option.map (fun (_, _, _, l) -> l)) tests in
    let inn = List.filter (fun p -> List.mem p vs) ps and out = List.filter (fun p -> not (List.mem p vs)) ps in
    Some ([ (id, TLiteral (base, inn)) ], [ (id, TLiteral (base, out)) ])
  | _ -> None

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
  (* isinstance(x, T) of an Any: a T where it holds; nothing where it does not (still an Any) *)
  | Call (Builtin { bk = AnyIs t; _ }, [ x ], _) when narrow_key x <> None -> ([ (Option.get (narrow_key x), t) ], [])
  | InstanceOf (x, d) when narrow_key x <> None -> ([ (Option.get (narrow_key x), TClass d) ], [])
  | Or (({ e = InstanceOf (x, _); _ } :: _) as xs)
    when narrow_key x <> None
         && List.for_all (fun (y : expr) -> match y.e with InstanceOf (z, _) -> narrow_key z = narrow_key x | _ -> false) xs -> (
    (* isinstance(x, (C, D)): to the nearest class both derive from, when it is below x's own *)
    let ds = List.map (fun (y : expr) -> match y.e with InstanceOf (_, d) -> d | _ -> assert false) xs in
    let common a b = match List.find_opt (fun k -> subclass b k) (a :: strict_ancestors a) with Some k -> k | None -> a in
    let j = List.fold_left common (List.hd ds) (List.tl ds) in
    match x.ty with
    | TClass c | TOptional (TClass c) when j != c && subclass j c -> ([ (Option.get (narrow_key x), TClass j) ], [])
    | _ -> ([], []))
  | Compare (((Syntax.Ast.Eq | NotEq) as op), a, b) when type_test a b <> None ->
    (* type(x) is C: x is a C, exactly *)
    let id, d = Option.get (type_test a b) in
    if op = Syntax.Ast.Eq then ([ (id, TClass d) ], []) else ([], [ (id, TClass d) ])
  | Compare ((A.Eq | A.NotEq) as op, a, b) when lit_test a b <> None ->
    (* a Literal's (an Enum's) value compared with one of them *)
    let id, base, ps, l = Option.get (lit_test a b) in
    let yes = [ (id, TLiteral (base, List.filter (( = ) l) ps)) ] and no = [ (id, TLiteral (base, List.filter (( <> ) l) ps)) ] in
    if op = A.Eq then (yes, no) else (no, yes)
  | Or xs when lit_group A.Eq xs <> None -> Option.get (lit_group A.Eq xs)
  | And xs when lit_group A.NotEq xs <> None ->
    (* `not in` narrows only where it does not hold, as mypy does *)
    let a, _ = Option.get (lit_group A.NotEq xs) in ([], a)
  | Not x -> let a, b = narrowings fs x in (b, a)
  (* each operand under what the earlier ones narrow (as it was checked), its narrowings first *)
  | And xs -> (in_turn fs fst xs, [])
  | Or xs -> ([], in_turn fs snd xs)
  | _ -> ([], [])

(* `type(x) is C` (either way round) of an object x a narrowing key names, C a class below x's
   own (or x's own, of an optional x): x's key and C. *)
and type_test (a : expr) (b : expr) =
  let one (t : expr) (r : expr) =
    match (t.e, r.e) with
    | TypeOf x, TypeRef (TClass d) when narrow_key x <> None && not d.value -> (
      match x.ty with
      | TClass c when d != c && subclass d c -> Some (Option.get (narrow_key x), d)
      | TOptional (TClass c) when subclass d c -> Some (Option.get (narrow_key x), d)
      | _ -> None)
    | _ -> None in
  match one a b with Some r -> Some r | None -> one b a

and in_turn fs side xs =
  let saved = fs.narrowed in
  let all = List.fold_left (fun acc x -> fs.narrowed <- acc @ saved; side (narrowings fs x) @ acc) [] xs in
  fs.narrowed <- saved;
  all

(* A block that never runs on past its end: it ends in return, raise, break or continue. *)
let rec exits (body : A.stmt list) =
  match List.rev body with
  | { A.s = A.Return _ | A.Raise _ | A.Break | A.Continue; _ } :: _ -> true
  | { A.s = A.Expr { desc = A.Call ({ desc = A.Name "assert_never"; _ }, _, _); _ }; _ } :: _ -> true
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

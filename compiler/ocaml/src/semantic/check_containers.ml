(* SPDX-License-Identifier: MIT *)
(* Checking displays (`[..]`, `{..}`, f-strings) and indexes and slices. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_comprehensions
open Check_inferred
open Check_dunders
open Check_classes
open Check_text
open Check_operators
module A = H1.Tree
module W = H1.Walk

(* Color["RED"]: an Enum's member by name *)
let enum_subscript fs loc (en : enum_) (i : A.expr) =
  match i.desc with
  | A.Constant (A.Str n) -> (
    match List.find_index (fun (m, _) -> m = n) en.members with
    | Some k -> mk (EnumMember (en, k)) (TEnum en) loc
    | None -> (
      match List.assoc_opt n en.ealiases with
      | Some k -> mk (EnumMember (en, k)) (TEnum en) loc   (* an alias *)
      | None -> error i.loc "%s has no member %s" en.ename n))
  | _ ->
    let x = check_expr fs i in
    if x.ty <> TStr then error i.loc "%s[...] takes a member's name (a str)" en.ename;
    call_builtin (EnumNamed en) (TEnum en) loc [ x ]

(* The bounds and step of a slice of an Any: None where omitted *)
let dyn_slice_bounds fs loc (lo : A.expr option) (hi : A.expr option) (st : A.expr option) =
  List.map (function
      | None -> mk None_ TNone loc
      | Some (b : A.expr) -> as_bound (check_any fs b)) [ lo; hi; st ]

(* a typed list or bytearray of dynamic code as the Any that holds it, where a bound of the slice changed is an Any *)
let sliced_by_any fs loc (l : expr) (bounds : A.expr option list) =
  if dynamic_now () && (match l.ty with TList _ | TByteArray -> true | _ -> false) && dyn_boxable [ l ]
     && List.exists (function Some b -> (check_expr fs b).ty = TAny | None -> false) bounds then to_any loc l
  else l
(* The Any [x] of dynamic code where [other], a dynamic operation on it, gives an int or raises CPython's error: an
   int as it is *)
let any_as_int fs name (x : expr) other =
  bind_first fs name x.loc x (fun x ->
      mk (IfExp (call_builtin (AnyIs TInt) TBool x.loc [ x ], dyn_to x.loc ~target:TInt x, dyn_to x.loc ~target:TInt (other x))) TInt x.loc)
(* ... as a byte stored into a bytearray *)
let any_as_byte fs (x : expr) = any_as_int fs "byte" x (fun x -> dyn "builtin:index_of" TAny x.loc [ x ])
(* ... as an index of a typed str, list, tuple, bytes or bytearray: an int as it is, else what its
   __index__ gives, or CPython's TypeError *)
let dyn_index fs (t : ty) (i : expr) =
  let what = match t with TStr -> "string" | TList _ -> "list" | TBytes -> "byte" | TByteArray -> "bytearray" | _ -> "tuple" in
  any_as_int fs "index" i (fun i -> dyn "builtin:seq_index" TAny i.loc [ i; mk (Str what) TStr i.loc ])
(* v[lo:hi] of a typed v in dynamic code, a bound of it an Any: the bounds as ints, once each is evaluated, and [build]
   given them; None where no bound is an Any, or where a step says which way an omitted bound lies *)
let sliced_by_ints fs (v : expr) (lo : A.expr option) (hi : A.expr option) (st : A.expr option) (build : expr -> expr -> expr -> expr) =
  let forward = match st with None | Some { A.desc = A.Constant A.None_; _ } -> true | _ -> false in
  let bound = Option.map (fun (b : A.expr) -> as_bound (check_any fs b)) in
  if not (dynamic_now () && forward) then None
  else
    let lo = bound lo and hi = bound hi in
    let is_any = function Some (b : expr) -> b.ty = TAny | None -> false in
    if not ((is_any lo || is_any hi) && List.for_all (function Some (b : expr) -> b.ty = TAny || b.ty = TInt | None -> true) [ lo; hi ]) then None
    else
      let hold name (b : expr option) k = match b with
        | None -> k None
        | Some b when b.ty = TInt && (match b.e with Int _ -> true | _ -> false) -> k (Some b)
        | Some b -> bind_first fs name b.loc b (fun b -> k (Some b)) in
      let as_int name default = function
        | None -> mk (Int default) TInt v.loc
        | Some (b : expr) when b.ty = TInt -> b
        | Some b -> any_as_int fs name b (fun b -> dyn "builtin:slice_bound" TAny b.loc [ b; mk (Int default) TInt b.loc ]) in
      let raises = match v.e with NotNone (_, Raises _) -> true | _ -> false in   (* (before a bound is converted) *)
      Some (bind_first ~always:raises fs "sliced" v.loc v (fun v ->
          hold "from" lo (fun lo -> hold "to" hi (fun hi ->
              build v (as_int "from" 0L lo) (as_int "to" (Syntax.Int_mode.max_value ()) hi)))))

(* An index, or a slice's bounds, evaluated into hidden locals: the statements, and the index of those *)
let held_index fs loc (i : A.expr) =
  let part k (e : A.expr) =
    if is_quiet fs e then ([], e)
    else let v, s = hold_none fs loc (Printf.sprintf "index%d" k) e.loc (as_bound (check_expr fs e)) in ([ s ], a_name v.vname e.loc) in
  match i.desc with
  | A.Slice (a, b, c) ->
    let one k = function None -> ([], None) | Some e -> let s, e = part k e in (s, Some e) in
    let s, a = one 0 a in let t, b = one 1 b in let u, c = one 2 c in
    (s @ t @ u, { i with desc = A.Slice (a, b, c) })
  | _ -> part 0 i

(* A value in a hidden local of its own, and its name *)
let held_part fs loc what (at : A.loc) (x : expr) =
  let n = Hidden.part what at in
  let var = new_var n x.ty in
  Hashtbl.replace fs.vars n var;
  (a_name n at, mk_stmt (Assign (var, x)) loc)

(* The key of the dict [d], of type [k], that is equal to the Any [key]: itself, where it is one of that type. Else what a dict of the
   same keys that holds them as Anys has for it, which is asked as any other of dynamic code: 1 for 1.0, the str for an object that says
   it is equal to it; or the KeyError, the TypeError of what has no hash *)
let equal_key fs loc (d : A.expr) (key : A.expr) k =
  let x = check_expr fs key in
  (* (the keys, each beside itself: two lists would be two comprehensions at one place) *)
  let n = a_name (Hidden.part "key" loc) loc in
  let pairs = to_any loc (check_expr fs ~expected:TAny
    (A.mk (A.Comp (`List, [ A.mk (A.Tuple [ n; n ]) loc ], [ { A.target = n; iter = d; ifs = [] } ])) loc)) in
  let table = dyn "builtin:dict" TAny loc [ pairs ] in
  mk (IfExp (call_builtin (AnyIs k) TBool loc [ x ], dyn_to loc ~target:k x, dyn_to loc ~target:k (dyn "getitem" TAny loc [ table; x ]))) k loc

(* An index: a bool is the int it is, ("no", "yes")[ok] *)
let check_index fs (i : A.expr) =
  let x = check_expr fs i in
  if x.ty = TBool then check_expr fs (a_call (own_builtin fs "int") [ i ] i.loc) else x

(* The class of the built-in slice (stdlib/snakehead_slice.py), where a module of the program names it *)
let slice_class () =
  match Option.bind (Hashtbl.find_opt pctx.module_globals "snakehead_slice") (fun g -> Hashtbl.find_opt g "slice") with
  | Some (GClass c) when Stdmods.is_std_module "snakehead_slice" -> Some c
  | _ -> None

(* Whether an index is a slice object: `xs[k]` of a `k: slice` *)
let is_slice_object fs (i : A.expr) =
  match slice_class (), i.desc with
  | None, _ | _, (A.Constant _ | A.Slice _ | A.BinOp _ | A.UnaryOp _ | A.Tuple _ | A.Lambda _) -> false
  | Some c, _ -> (match (check_expr fs i).ty with TClass k -> k == c | _ -> false)

let dynamic_slice_class loc =
  Class_consts.need_slices ();
  match Option.bind (Hashtbl.find_opt pctx.module_globals "_dyn_slice") (fun g -> Hashtbl.find_opt g "slice") with
  | Some (GClass c) -> c
  | _ -> error loc "slices are not supported yet"

(* The class of dynamic code's slice objects (stdlib/_dyn_slice.py), where a class of the program has one of the
   methods [names], which may take one; the module imports it when the program is loaded again *)
let slice_maker fs loc names =
  (* (one of the standard library's too, whose module asks for a slice by the name: xml.etree's Element) *)
  let of_slices md = match Option.bind (Hashtbl.find_opt pctx.module_globals md) (fun g -> Hashtbl.find_opt g "slice") with
    | Some (GClass c) -> c.cmod = "_dyn_slice"
    | _ -> false in
  let takes (c : cls) = not c.cbuiltin && (not (Stdmods.is_std_module c.cmod) || of_slices c.cmod) && List.exists (fun (m : meth) -> List.mem m.mname names) c.methods in
  if Stdmods.in_std_module () || not (!Dynamic.late_names || List.exists takes !all_classes) then None else Some (to_any loc (mk (TypeRef (TClass (dynamic_slice_class loc))) (TType (TClass (dynamic_slice_class loc))) loc))
let slices_in_use () = Hashtbl.mem pctx.module_globals "_dyn_slice" && not (Stdmods.in_std_module ())

let dynamic_slice fs loc (lo : A.expr option) (hi : A.expr option) (st : A.expr option) =
  let bound = function Some x -> x | None -> A.mk (A.Constant A.None_) loc in
  construct fs loc (dynamic_slice_class loc) [ bound lo; bound hi; bound st ] []

(* a:b:c given to a class's __getitem__, __setitem__ or __delitem__: the slice object *)
let slice_object fs (i : A.expr) name owner =
  match i.desc, slice_class () with
  | A.Slice (lo, hi, st), _ when dynamic_now () && not (Stdmods.in_std_module ()) -> dynamic_slice fs i.loc lo hi st
  | A.Slice (lo, hi, st), Some c ->
    let bound = function Some x -> x | None -> A.mk (A.Constant A.None_) i.loc in
    construct fs i.loc c [ bound lo; bound hi; bound st ] []
  | _ -> error i.loc "a slice of a %s: its %s takes no slice (its parameter would be annotated `slice`, or `int | slice`)" owner name

(* The bounds of a memoryview's slice, None where one is left out: _part's and _put_part's *)
let view_bounds (lo : A.expr option) (hi : A.expr option) (st : A.expr option) loc =
  (match st with
   | Some (s : A.expr) when s.desc <> A.Constant A.None_ -> error s.loc "a slice of a memoryview with a step is not supported (CPython gives a view of every k-th item)"
   | _ -> ());
  let bound = function Some x -> x | None -> A.mk (A.Constant A.None_) loc in
  [ bound lo; bound hi ]

(* [v], a list, a str, a tuple or bytes, and the slice object [i]: the statements that hold them (in this order) and the
   slice's bounds for its length, and v[a:b:c] of those *)
let sliced_by fs loc (v : expr) (i : A.expr) =
  let hold what x = held_part fs loc what i.loc x in
  let whole, first = hold "sliced" v in
  let by, second = hold "slice" (check_expr fs i) in
  let bounds, third = hold "slice_bounds" (check_expr fs (A.mk (A.Call (A.mk (A.Attribute (by, "_snk_bounds")) i.loc, [ a_call (own_builtin fs "len") [ whole ] i.loc ], [])) i.loc)) in
  let bound k = Some (A.mk (A.Subscript (bounds, a_int k i.loc)) i.loc) in
  ([ first; second; third ], A.mk (A.Subscript (whole, A.mk (A.Slice (bound 0, bound 1, bound 2)) i.loc)) loc)

(* The one set (dict) type of a union that is expected, for set() or dict() *)
let empty_one_of n expected =
  let own = function TSet _ -> n = "set" | TDict _ -> n = "dict" | _ -> false in
  match expected with
  | Some (TOptional t) when own t -> Some t
  | Some (TUnion ts) -> (match List.filter own ts with [ t ] -> Some t | _ -> None)
  | _ -> None

(* The first item of a display without a type expected, whose type is the display's: a variable that
   its last assignment alone made one member of its union (`v = 5`, then [v, "b"]) as it is
   declared, where another item, a name or a constant, is of another type *)
let first_item fs (f : expr) (rest : A.expr list) =
  let other (x : A.expr) = match x.desc with
    | A.Constant _ | A.Name _ -> let t = (check_expr fs x).ty in not (assignable ~target:f.ty t)
    | _ -> false in
  if assigned_read fs f <> None && List.exists other rest then whole f else f

(* The type of a display's items, the first [f]'s, or with a `T | Any` (Hir.TMaybe) among them that *)
let join_maybe (f : expr) (xs : expr list) =
  match List.find_map (fun x -> maybe_joined f x) xs with Some m -> m | None -> f.ty

(* The items of a list or set literal without a type expected whose first item is an object of
   a class or None: their join (mypy's: the nearest common base class, T | None) is the element
   type, [Square(), Circle()] a list[Shape], [None, Square()] a list[Square | None]; whose first
   item is an int, with a float among them: a list[float], each int converted (SPEC.md 8.1 item
   14). None where the first item is of another type. *)
let joined_items fs (first : A.expr) (f : expr) (rest : A.expr list) : (ty * expr list) option =
  let classy = function TClass c -> not c.cbuiltin && c.tparams = [] | _ -> false in
  match f.ty with
  | (TClass _ | TNone) when rest <> [] && (f.ty = TNone || classy f.ty) ->
    let xs = List.map (fun (x : A.expr) -> (x.loc, unwiden (check_expr fs x))) rest in
    let all = (first.loc, f) :: xs in
    let t = match List.fold_left (fun acc (_, (x : expr)) -> Option.bind acc (fun a -> Implicit.join a x.ty)) (Some f.ty) xs with
      | Some TNone -> error first.loc "a list of None is not supported"
      | Some j -> j
      | None ->
        let tys = List.map (fun (_, (x : expr)) -> match x.ty with TOptional t -> t | t -> t) all in
        if List.for_all (fun t -> classy t || t = TNone) tys then
          error first.loc "these items' classes have no common base but object: mypy infers a list of object, which Snakehead does not support (a compile-time difference); annotate it with their union, e.g. list[%s]"
            (String.concat " | " (List.sort_uniq compare (List.map ty_name (List.filter (fun t -> t <> TNone) tys))))
        else if f.ty = TNone then
          error first.loc "these items have no common type (T | None, a common base class): annotate the list"
        else f.ty in   (* no join: the first item's type, which an item does not have (the error) *)
    Some (t, List.map (fun (l, x) -> expect_ty l ~target:t x) all)
  | TInt when rest <> [] && fixed_int_of f = None ->
    (* [1, 2.5]: checked as they are written; a float among ints makes the list's floats *)
    let xs = List.map (fun (x : A.expr) -> (x.loc, check_expr fs x)) rest in
    let floats = List.exists (fun (_, (x : expr)) -> x.ty = TFloat) xs
                 && List.for_all (fun (_, (x : expr)) -> (x.ty = TInt && fixed_int_of x = None) || x.ty = TFloat) xs in
    let t = if floats then TFloat else TInt in
    Some (t, List.map (fun (l, x) -> expect_ty l ~target:t x) ((first.loc, f) :: xs))
  | _ -> None

(* [a, b, ...]: of the element type expected, or of the first element's *)
let rec list_lit fs ?expected loc (elts : A.expr list) =
  let expected = match one_list expected with
    | Some TAny -> Some (TList TAny)   (* stored as Any: a list[Any], the list an Any can hold *)
    | expected -> expected in
  match (expected, elts) with
  | Some (TList t), _ ->
    let es = List.map (fun x -> let x' = check_expr fs ~expected:t x in expect_ty x.A.loc ~target:t x') elts in
    mk (ListLit es) (TList t) loc
  | _, [] -> (
    match empty_part fs ?expected loc `List with
    | Some x -> x
    | None -> error loc "an empty list needs a type: annotate the variable (xs: list[int] = [])")
  | _, first :: rest ->
    match optional_items fs elts with
    | Some t -> list_lit fs ~expected:(TList t) loc elts
    | None ->
    (* the first element checked once: its type is the list's *)
    let f = first_item fs (unwiden (check_expr fs first)) rest in   (* [i32(1), i32(2)]: a list[i32], as mypy infers *)
    if f.ty = TNone && rest = [] then error first.loc "a list of None is not supported";
    match joined_items fs first f rest with
    | Some (t, es) -> mk (ListLit es) (TList t) loc
    | None ->
    let es = List.map (fun x -> (x.A.loc, check_expr fs ~expected:f.ty x)) rest in
    let t = join_maybe f (List.map snd es) in
    mk (ListLit (expect_ty first.loc ~target:t f :: List.map (fun (l, x) -> expect_ty l ~target:t x) es)) (TList t) loc

(* [a, *xs, b]: a list made of the first items, then extended by each part where it is written: a
   list a star names as it is, what another iterable gives as [x for x in it] *)
let starred_list fs ?expected loc (elts : A.expr list) =
  (* the list is made before its parts: its statement id comes first (placement goes by ids) *)
  let init_id = fresh_id () in
  Hashtbl.replace pctx.stmt_ids init_id loc;
  let rec parts = function
    | [] -> []
    | ({ A.desc = A.Starred x; _ } : A.expr) :: rest -> (true, enum_as_list fs x) :: parts rest
    | x :: rest ->
      (match parts rest with
       | (false, { A.desc = A.List xs; _ }) :: more -> (false, A.mk (A.List (x :: xs)) x.loc) :: more
       | more -> (false, A.mk (A.List [ x ]) x.loc) :: more) in
  let parts = parts elts in
  let expected = match expected with
    | Some (TUnion ts) -> (match List.filter (function TList _ -> true | _ -> false) ts with [ l ] -> Some l | _ -> None)
    | Some TAny -> Some (TList TAny)
    | Some (TList _) -> expected
    | _ -> None in
  let check ?expected (star, (p : A.expr)) =
    let copied (iter : A.expr) =
      let v = A.mk (A.Name (Hidden.elt, A.Made)) p.loc in
      check_expr fs ?expected (A.mk (A.Comp (`List, [ v ], [ { A.target = v; iter; ifs = [] } ])) p.loc) in
    if not star then check_expr fs ?expected p
    else match p.desc with
      | A.Comp (`Gen, _, _) -> check_expr fs ?expected (genexp_as_list p)
      | A.Name _ | A.Attribute _ | A.List _ | A.Comp (`List, _, _) ->
        let x = check_expr fs ?expected:(match p.desc with A.Name _ | A.Attribute _ -> None | _ -> expected) p in
        (match (x.ty, expected) with
         | TList _, None -> x
         | TList _, Some t when equal_ty x.ty t -> x
         | _ -> copied p)
      | _ -> copied p in
  let checked = List.map (fun p -> check ?expected p) parts in
  let ty = match expected with
    | Some t -> t
    | None ->
      (* the first part's type which the others' items fit *)
      let tys = List.map (fun (x : expr) -> x.ty) checked in
      let elt = function TList t -> t | t -> t in
      match List.find_opt (fun t -> List.for_all (fun u -> equal_ty t u || assignable ~target:(elt t) (elt u)) tys) tys with
      | Some t -> t
      | None -> error loc "the items of this list are of several types (%s): annotate the variable (xs: list[A | B] = ...)"
                  (String.concat ", " (List.sort_uniq compare (List.map (fun t -> ty_name (elt t)) tys))) in
  let checked = List.map2 (fun ((_, (p : A.expr)) as part) (x : expr) ->
      expect_ty p.loc ~target:ty (if equal_ty x.ty ty then x else check ~expected:ty part)) parts checked in
  let first, rest = match (parts, checked) with
    | (false, _) :: _, x :: rest when not (exists_expr (fun (y : expr) -> match y.e with Comp _ -> true | _ -> false) x) -> (x, rest)
    | _ -> (mk (ListLit []) ty loc, checked) in
  let v = new_var (Hidden.part "display" loc) ty in
  Hashtbl.replace fs.vars v.vname v;
  let extend (x : expr) =
    mk_stmt (ExprStmt (call_rt_ (container_method_info ty "extend" ~nargs:1 ~ret:TNone ~writes:true ~fails:false) TNone loc
                         [ mk (Local v) ty loc; x ] [ 0; 1 ])) loc in
  mk (Comp ({ s = Assign (v, first); id = init_id; sloc = loc } :: List.map extend rest, v)) ty loc

(* Whether the text of a [t] shows an Any that a dataclass holds, for which its generated __repr__ has no text *)
let rec shows_any ?(seen = []) (t : ty) =
  let any = shows_any ~seen in
  match t with
  | TClass c ->
    (* (a class below a dataclass has its __repr__) *)
    let rec nearest (k : cls) = if k.dataclass && k.drepr then Some k else if k.dataclass then None else Option.bind k.base nearest in
    (not (List.memq c seen)) && find_method c "__repr__" = None
    && (match nearest c with
        | Some k -> List.exists (fun (f : field) -> f.fopts.frepr && (mentions_any f.fty || shows_any ~seen:(c :: seen) f.fty)) (dc_fields k)
        | None -> false)
  | TOptional t | TList t | TTupleOf t | TDict (_, t) -> any t
  | TTuple ts | TUnion ts -> List.exists any ts
  | _ -> false

(* An object of a class of the program, or one of a few other values: its text may be a method that raises, which the runtime's text of
   a union has no place for, and dynamic code's has *)
let may_be_object (t : ty) = match t with
  | TOptional (TClass c) -> not c.cbuiltin
  | TUnion ts -> List.exists (function TClass c -> not c.cbuiltin | _ -> false) ts
  | _ -> false

(* In dynamic code, a display of Anys ([a, "x"], (a, 1)) or an object with one in it where its text is made: an Any, whose
   text the runtime makes *)
let boxed_anys (x : expr) =
  match x.ty with
  | (TList _ | TTuple _ | TTupleOf _ | TDict _) as t when dynamic_now () && mentions_any t && dyn_boxable [ x ] -> to_any x.loc x
  | t when dynamic_now () && (shows_any t || may_be_object t) && dyn_boxable [ x ] -> to_any x.loc x
  | t when !typed_only && may_be_object t -> ignore (known_when_run x.loc "what the text of a union raises"); x
  | _ -> x

(* f"...": its literal parts and replacement fields *)
let fstring fs loc (parts : A.expr list) =
  let rec part (p : A.expr) =
    match p.desc with
    | A.Constant (A.Str s) -> FLit s
    | A.FormattedValue (v, conv, spec) ->
      if conv = 97 then error v.loc "f-string conversion !a is not supported";
      let v' = boxed_anys (as_bound (check_any fs v)) in
      (* the spec: written out, or made when the program runs from its fields (f"{x:{w}}") *)
      let spec = match spec with
        | None | Some { desc = A.JoinedStr []; _ } -> `None
        | Some { desc = A.JoinedStr [ { desc = A.Constant (A.Str s); _ } ]; _ } -> `Lit s
        | Some { desc = A.JoinedStr qs; _ } ->
          (* a field of the spec is an f-string field too, its own spec included
             (f"{x:{w:{n}}}"), as CPython nests them *)
          `Dyn (List.map part qs)
        | Some s -> error s.loc "unsupported format spec" in
      format_field v.loc v' conv spec
    | _ -> error p.loc "unsupported f-string part"
  in
  (* each piece's text is made before the next piece is evaluated: the text of an int may raise
     (past 4300 digits), so where a later piece may have effects or raise too, the int is tested,
     and a container, an Optional, a union or a dataclass that may hold one turned into text, in
     its place *)
  let rec plain (x : expr) = match x.e with
    | Int _ | BigInt _ | Str _ | Float _ | Bool _ | None_ | Local _ | Const _ | Self | EnumMember _ -> true
    | Call (Builtin { bk = EnumName | EnumValue | Len; _ }, [ y ], _) -> plain y
    | Field (o, _, _) -> plain o   (* (one not set yet raises: which of the two errors comes first is not kept) *)
    | Widen y | ToFloat y | Neg y -> plain y
    | Arith ((A.Add | A.Sub | A.Mult), a, b) -> plain a && plain b
    | _ -> false in
  let rec ordered = function
    | FValue v :: rest when !Syntax.Int_mode.bigint && List.exists (function FValue y | FFixed (y, _) -> not (plain y) | FLit _ -> false) rest ->
      let v = match (v.ty, v.e) with
        | TInt, (Int _ | Widen { ty = TFixed _; _ } | Call (Builtin { bk = EnumValue | Len; _ }, _, _)) -> v
        | TInt, _ -> call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::int_text")) TInt v.loc [ v ]
        | (TList _ | TDict _ | TTuple _ | TTupleOf _ | TSet _ | TFrozenSet _ | TOptional _ | TUnion _ | TClass _ | TVar _), _
          when Effects.int_in_text v.ty -> str_builtin v.loc v
        | _ -> v in
      FValue v :: ordered rest
    | p :: rest -> p :: ordered rest
    | [] -> [] in
  let parts = ordered (List.map part parts) in
  if List.exists (function FValue v -> Runtime_calls.runs_text v.ty | FLit _ | FFixed _ -> false) parts || Hold.changed_later parts then Hold.any_text := true;
  mk (Format parts) TStr loc

let dict_lit fs loc ?first kt vt (keys : A.expr list) (vs : A.expr list) =
  let items = List.concat (List.mapi (fun i ((k : A.expr), (v : A.expr)) ->
      let k', v' = match first with
        | Some kv when i = 0 -> kv   (* checked already, for the dict's types *)
        | _ -> let k' = check_expr fs ~expected:kt k in (k', check_expr fs ~expected:vt v) in
      [ expect_ty k.loc ~target:kt k'; expect_ty v.loc ~target:vt v' ]) (List.combine keys vs)) in
  call_builtin_ DictLit (TDict (kt, vt)) loc items (List.mapi (fun i _ -> i) items)

(* {**d, "k": v, ...}: CPython copies the unpacked dict at its place and merges the entries in
   order, a later key winning. Checked as a chain of merges: an empty dict, then each unpacked
   dict's copy and each literal entry in source order, so an expression that changes a dict
   unpacked before it is seen as CPython sees it. *)
let dict_unpack_lit fs ?expected loc (ks : A.expr option list) (vs : A.expr list) =
  let entries = List.combine ks vs in
  let kt, vt, first = match expected with
    | Some (TDict (kt, vt)) -> (kt, vt, None)
    | Some (TClass c) when is_typeddict c ->
      error loc "a dict display with ** building a TypedDict is not supported yet: write its keys out"
    | _ -> (
      match entries with
      | (Some k, v) :: _ ->
        (* its types are the dict's, as for a display without ** *)
        let k' = unwiden (check_expr fs k) in
        let v' = unwiden (check_expr fs v) in
        require_hashable `Key k.loc k'.ty;
        (k'.ty, v'.ty, Some (`Entry (k', v')))
      | (None, v) :: _ -> (
        let d' = check_expr fs v in
        match d'.ty with
        | TDict (kt, vt) -> (kt, vt, Some (`Unpack d'))
        | TAny -> error v.loc "an Any value cannot be unpacked in a dict display: narrow it to a dict first"
        | t -> error v.loc "unpacking ** in a dict display takes a dict, not a %s" (ty_name t))
      | [] -> error loc "an empty dict needs a type: annotate the variable (d: dict[str, int] = {})") in
  let dict = TDict (kt, vt) in
  let acc = ref (call_builtin DictLit dict loc []) in
  let merge other = acc := call_builtin DictMerge dict loc [ !acc; other ] in
  List.iteri (fun i (k, v) ->
      match k with
      | Some k ->
        let k', v' = match first with
          | Some (`Entry (k0, v0)) when i = 0 -> (k0, v0)
          | _ -> (check_expr fs ~expected:kt k, check_expr fs ~expected:vt v) in
        let k' = expect_ty k.loc ~target:kt k' and v' = expect_ty v.loc ~target:vt v' in
        merge (call_builtin DictLit dict loc [ k'; v' ])
      | None ->
        let d' = match first with
          | Some (`Unpack d0) when i = 0 -> d0
          | _ -> check_expr fs ~expected:dict v in
        let d' = expect_ty v.loc ~target:dict d' in
        (* the copy here, before the entries after it are evaluated, as CPython's unpack is *)
        let copy = call_rt (container_method_info dict "copy" ~nargs:0 ~ret:dict ~writes:false ~fails:false) dict v.loc [ d' ] in
        merge copy) entries;
  !acc

(* {k: v, ...}: of the types expected, or of the first item's *)
let dict_expr fs ?expected loc (ks : A.expr option list) (vs : A.expr list) =
  let expected = match expected with
    | Some (TUnion ts) -> (match List.filter (function TDict _ -> true | _ -> false) ts with [ d ] -> Some d | _ -> expected)
    | Some TAny -> Some (TDict (TStr, TAny))   (* stored as Any: a dict[str, Any], the dict an Any can hold *)
    | _ -> expected in
  if List.exists (function None -> true | _ -> false) ks then dict_unpack_lit fs ?expected loc ks vs
  else
  let keys = List.map (function Some k -> k | None -> assert false) ks in
  match expected with
  | Some (TClass c) when is_typeddict c ->
    (* {"title": "x", "year": 1} where a TypedDict is expected *)
    td_make fs loc c (List.map2 (fun (k : A.expr) v ->
        match k.desc with
        | A.Constant (A.Str n) -> (n, k.loc, v)
        | _ -> error k.loc "a TypedDict's keys are written as str literals") keys vs)
  | Some (TDict (kt, vt)) -> dict_lit fs loc kt vt keys vs
  | _ when keys = [] -> (
    match empty_part fs ?expected loc `Dict with
    | Some x -> x
    | None -> error loc "an empty dict needs a type: annotate the variable (d: dict[str, int] = {})")
  | _ ->
    let k = List.hd keys in
    match optional_items fs vs with
    | Some vt ->
      let k' = first_item fs (unwiden (check_expr fs k)) (List.tl keys) in
      require_hashable `Key k.loc k'.ty;
      dict_lit fs loc k'.ty vt keys vs
    | None ->
    (* the first item checked once: its types are the dict's ({u32(3): ...} a dict[u32, ...], as
       mypy infers) *)
    let k' = unwiden (check_expr fs k) in
    let k' = first_item fs k' (List.tl keys) in
    let v' = first_item fs (unwiden (check_expr fs (List.hd vs))) (List.tl vs) in
    require_hashable `Key k.loc k'.ty;
    (* (a display among the others is of no `T | Any` type) *)
    let others = List.filter_map (fun (v : A.expr) -> match v.desc with
        | A.Constant _ | A.List _ | A.Dict _ | A.Set _ | A.Tuple _ | A.Comp (`List, _, _) -> None
        | _ -> Some (check_expr fs ~expected:v'.ty v)) (List.tl vs) in
    let vt = join_maybe v' others in
    (* ({"a": Circle(), "b": Square()}: their nearest base, as a list's items (joined_items); {"a": 1, "b": 2.5}: floats) *)
    let vt = match vt with
      | (TClass _ | TInt) when not (dynamic_now ()) && List.length vs > 1 && fixed_int_of v' = None ->
        let tys = List.map (fun (v : A.expr) -> let x = check_expr fs v in if fixed_int_of x = None then x.ty else TNone) (List.tl vs) in
        if vt = TInt then if List.mem TFloat tys && List.for_all (fun t -> t = TInt || t = TFloat) tys then TFloat else vt
        else List.fold_left (fun acc t -> Option.value (joined_classes acc t) ~default:acc) vt tys
      | t -> t in
    dict_lit fs loc ~first:(k', expect_ty (List.hd vs).loc ~target:vt v') k'.ty vt keys vs

(* A set display's elements, and whether CPython keeps it as one frozenset constant, which it
   merges into a new set (another order than adding the elements in turn gives): then in the
   order its module first writes that constant in (Ast_walk.shared_sets). Those equal to an
   element before them come last: they add nothing but their types. *)
let set_display (elts : A.expr list) : A.expr list * bool =
  (* (of more than 30, its STACK_USE_GUIDELINE, it adds each element in turn) *)
  match if List.length elts > 30 then None else W.constant_set elts with
  | None -> (elts, false)
  | Some (key, kept, dropped) ->
    let shared = match Hashtbl.find_opt module_sets !cur_mod with
      | Some t -> t
      | None ->
        let t = match Hashtbl.find_opt module_bodies !cur_mod with Some b -> W.shared_sets b | None -> Hashtbl.create 1 in
        Hashtbl.replace module_sets !cur_mod t;
        t in
    let first = Option.value (Hashtbl.find_opt shared key) ~default:kept in
    (List.map2 (fun (x : A.expr) (own : A.expr) -> { x with loc = own.loc }) first kept @ dropped, true)

(* {a, b, ...} *)
let set_lit fs ?expected loc (elts : A.expr list) =
  let elts, constant = set_display elts in
  (* without a type expected, the first element checked once: its type is the set's, or the
     join of the elements' where it is an instance of a class (joined_items) *)
  let lit et es =
    require_hashable `Elt loc et;
    let info = info_of SetLit (TSet et) in
    let info = if constant then { info with bcall = CFunc "snakehead::set_constant" } else info in
    mk (Call (Builtin { bk = SetLit; info }, es, List.mapi (fun i _ -> i) es)) (TSet et) loc in
  match (expected, elts) with
  | Some (TSet t), _ -> lit t (List.map (fun x -> expect_ty x.A.loc ~target:t (check_expr fs ~expected:t x)) elts)
  | _, first :: rest -> (
    let f = first_item fs (unwiden (check_expr fs first)) rest in   (* {u8(1)}: a set[u8] *)
    match joined_items fs first f rest with
    | Some (t, es) -> lit t es
    | None -> lit f.ty (expect_ty first.loc ~target:f.ty f :: List.map (fun x -> expect_ty x.A.loc ~target:f.ty (check_expr fs ~expected:f.ty x)) rest))
  | _, [] -> error loc "unexpected empty set"

(* What array.array(), extend() and the like take: a tuple display, a range() or a generator as a
   list of its items *)
let array_source fs (e : A.expr) = match e.desc with
  | A.Tuple xs -> { e with desc = A.List xs }
  | A.Call ({ desc = A.Name ("range", _); _ }, _, []) when builtin_name fs "range" ->
    let v = A.mk (A.Name (Hidden.elt, A.Made)) e.loc in
    { e with desc = A.Comp (`List, [ v ], [ { A.target = v; iter = e; ifs = [] } ]) }
  | _ -> as_list_arg fs e

let array_new fs loc (args : A.expr list) (kws : A.keyword list) = Array_check.construct (fun ?expected a -> check_expr fs ?expected a) loc (List.map (array_source fs) args) kws

(* -- the special methods the language calls (Dunders) ------------------------------------ *)

(* o.__name__(args) as an operation of the language calls it, the arguments not checked yet:
   each against its parameter's type. [order]: Python's order of evaluation (o is 0). *)
let dunder fs loc (b : expr) (c : cls) name (args : A.expr list) ~order =
  let m = Option.get (find_method c name) in
  let check ?expected (a : A.expr) = match a.desc with A.Slice _ -> slice_object fs a name c.cname | _ -> check_expr fs ?expected a in
  let xs =
    if implicit_meth m || method_overloads c m <> None || List.length m.msig.params < List.length args then List.map (fun (a : A.expr) -> (a.loc, check a)) args
    else List.mapi (fun i (a : A.expr) -> (a.loc, check ~expected:(member_ty c (List.nth m.msig.params i).pty) a)) args in
  dunder_of fs loc b c name xs ~order

let slice_bound fs (b : A.expr option) =
  match b with
  | None | Some { desc = A.Constant A.None_; _ } -> mk None_ TNone (match b with Some x -> x.loc | None -> A.no_loc)
  | Some x -> let x' = check_expr fs x in if x'.ty <> TInt then error x.loc "a slice bound must be an int"; x'

(* A bound of a slice with a step: an int, or None when omitted (or written None). *)
let array_bounds fs (lo : A.expr option) (hi : A.expr option) (st : A.expr option) =
  [ slice_bound fs lo; slice_bound fs hi ]
  @ match st with
  | None -> []
  | Some (s : A.expr) -> let x = check_expr fs s in if x.ty <> TInt then error s.loc "a slice step must be an int"; [ x ]

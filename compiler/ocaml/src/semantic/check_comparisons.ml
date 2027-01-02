(* SPDX-License-Identifier: MIT *)
(* Checking comparisons, `in`, `is` and equality, and what orders values: sorted(), min(), max(), sum(). *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_names
open Check_comprehensions
open Check_dunders
open Check_functions
open Check_arguments
open Check_attributes
open Check_operators
module A = H1.Tree

(* `x in flags`, found inside check_compare's `in` case *)
exception Flag_in of expr

(* Whether the members of an Enum order as their values do (an IntEnum's, a StrEnum's), by which
   sorted(), min() and max() of them take the key below *)
let value_ordered = function
  | TEnum en -> (en.ekind = EIntEnum || en.ekind = EStrEnum)
                && not (List.exists (fun (n, _) -> List.mem n [ "__lt__"; "__gt__" ]) en.emethods)
  | _ -> false

let value_key loc =
  let x = { A.name = Hidden.key; annotation = None; aloc = loc } in
  let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  { A.arg = Some "key"; kloc = loc; value = A.mk (A.Lambda (args, A.mk (A.Attribute (A.mk (A.Name (Hidden.key, A.Made)) loc, "value")) loc)) loc }

(* A FrameSummary compared with a tuple, which CPython compares as (filename, lineno, name, line) *)
let frame_summary_tuple loc (x : expr) (y : expr) =
  match (x.ty, y.ty) with
  | TClass c, TTuple _ | TTuple _, TClass c when is_frame_summary c ->
    traceback_not_yet ~hint:"compare its attributes" loc "comparing a FrameSummary with a tuple"
  | _ -> ()

(* [x], a union of classes below [k] (or one of them), as a [k], or as a [k] | None *)
let as_family fs loc (k : cls) (x : expr) =
  match x.ty with
  | TUnion ts ->
    let target = if List.mem TNone ts then TOptional (TClass k) else TClass k in
    bind_first fs "operand" loc x (fun x ->
        let member i = expect_ty loc ~target (mk (UnionGet (x, i)) (List.nth ts i) loc) in
        let rec chain = function
          | [] -> assert false
          | [ (i, t) ] -> if t = TNone then expect_ty loc ~target (mk None_ TNone loc) else member i
          | (i, t) :: rest ->
            let test = mk (match t with TNone -> IsNone (x, true) | _ -> IsInstance (x, i)) TBool loc in
            mk (IfExp (test, (if t = TNone then expect_ty loc ~target (mk None_ TNone loc) else member i), chain rest)) target loc in
        chain (List.mapi (fun i t -> (i, t)) ts))
  | TOptional (TClass _) -> { x with ty = TOptional (TClass k) }
  | TClass _ -> { x with ty = TClass k }
  | _ -> x

(* x == y of two dicts of one type *)
let check_dicts loc op (x : expr) (y : expr) =
  if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
  comparing x.ty (fun () -> error loc "== on %s is not supported yet: a value's type cannot be compared as CPython does" (ty_name x.ty));
  mk (Compare (op, x, y)) TBool loc

(* `a == b` of those: the objects' == where neither is None, else whether both are (the class's __eq__
   must begin by answering NotImplemented or False for None, which CPython asks it) *)
let compare_optional fs loc op (x : expr) (y : expr) =
  let hold k (e : expr) =
    let v = new_var (Hidden.part (Printf.sprintf "compared_%d" k) loc) e.ty in
    Hashtbl.replace fs.vars v.vname v;
    Hashtbl.replace fs.local_names v.vname ();
    (v, if e.e = None_ then [] else [ mk_stmt (Assign (v, e)) loc ]) in
  let may_be_none (t : ty) = match t with TOptional _ | TUnion _ -> true | _ -> false in
  List.iter (fun (t : ty) ->
      match t with
      | TClass c | TOptional (TClass c) | TUnion ([ TClass c; TNone ] | [ TNone; TClass c ]) ->
        Closed_world.check (Printf.sprintf "eq:%s:None:%s" c.cname c.cmod) (fun () ->
            Option.iter (fun (k : cls) ->
                error loc "%s with a value that may be None asks %s.__eq__, which is not known to answer NotImplemented or False for None: not supported yet (begin it with `if not isinstance(other, %s): return NotImplemented`)"
                  (if op = A.Eq then "==" else "!=") k.cname k.cname) (Dunders.eq_other_type (TClass c) TNone))
      | _ -> ()) [ x.ty; y.ty ];
  let a, first = hold 0 x in
  let b, second = hold 1 y in
  let name (v : var) = a_name v.vname loc in
  let none = A.mk (A.Constant A.None_) loc in
  let is_none v = a_cmp (name v) A.Is none loc in
  let test (v : var) (e : expr) = if e.ty = TNone then A.mk (A.Constant (A.Bool true)) loc else if may_be_none e.ty then is_none v else A.mk (A.Constant (A.Bool false)) loc in
  let nones = a_cmp (test a x) op (test b y) loc in
  let answer =
    if x.ty = TNone || y.ty = TNone then nones
    else
      let either = List.filter_map (fun (v, (e : expr)) -> if may_be_none e.ty then Some (is_none v) else None) [ (a, x); (b, y) ] in
      A.mk (A.IfExp (a_or either loc, nones, a_cmp (name a) op (name b) loc)) loc in
  let saved = fs.narrowed in
  let r, last = hold 2 (check_expr fs answer) in
  fs.narrowed <- saved;
  mk (Comp (first @ second @ last, r)) TBool loc

(* a < b < c of dynamic code: each pair is an operation, which may raise and run code; b is evaluated once, and c only
   where a < b *)
let dyn_chain fs loc xs ops =
  let pair op x y = dyn (dyn_cmpop op) TBool loc [ x; y ] in
  let rec go k prev xs ops = match xs, ops with
    | [ x ], [ op ] -> pair op prev x
    | x :: xs, op :: ops ->
      bind_first fs (Printf.sprintf "chained_%d" k) loc x (fun x -> mk (And [ pair op prev x; go (k + 1) x xs ops ]) TBool loc)
    | _ -> assert false in
  let rec plain (x : expr) = plain_read x || match x.e with
    | Int _ | Float _ | Bool _ | Str _ | None_ -> true
    | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> plain y
    | _ -> false in
  match List.map (fun (x : expr) -> to_any x.loc x) xs with
  | first :: ((_ :: _ :: _) as rest) when not (plain first && List.for_all plain rest) -> bind_first fs "chained_0" loc first (fun first -> go 1 first rest ops)
  | first :: rest -> go 1 first rest ops
  | [] -> assert false

(* Whether [a] and [b], one an object of a class with an __eq__, are types no value has both of *)
let eq_apart (a : ty) (b : ty) =
  let script = function TClass c -> not (c.cbuiltin || c.chost <> None || is_protocol c || is_typeddict c || is_namedtuple c || is_frame_summary c || Dunders.as_dict (TClass c) <> None) | _ -> false in
  let compares t = match t with TClass c -> script t && (Dunders.find t "__eq__" <> None || c.dataclass || has_gen_eq c) | _ -> false in
  let plain = function TInt | TFloat | TBool | TStr | TBytes | TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TEnum _ -> true | t -> script t in
  let related = match (a, b) with
    | TClass c, TClass d -> let c = generic_of c and d = generic_of d in subclass c d || subclass d c
    | _ -> false in
  (not (dynamic_now ())) && (compares a || compares b) && plain a && plain b && not related

(* x == y (x != y) by those: the first one's answer, the other's where it declines, and False where that does too *)
let eq_asked fs loc op (x : expr) (y : expr) (first, second) =
  bind_first ~always:true fs "compared" loc x (fun x ->
      bind_first ~always:true fs "compared_with" loc y (fun y ->
          let ask (m : meth) (a : expr) (b : expr) otherwise =
            Eq_object.asked := m.mcls :: !Eq_object.asked;
            let b = if b.ty = TBool && Eq_object.bool_as_int m then mk (IfExp (b, mk (Int 1L) TInt loc, mk (Int 0L) TInt loc)) TInt loc else b in
            let call = mk (Call (Method m, [ a; to_any loc b ], [ 0; 1 ])) m.msig.ret loc in
            bind_first ~always:true fs "asked" loc call (fun r ->
                let member = match m.msig.ret with TUnion ts -> Option.get (List.find_index (( = ) TBool) ts) | _ -> assert false in
                mk (IfExp (mk (IsNone (r, true)) TBool loc, otherwise (), mk (UnionGet (r, member)) TBool loc)) TBool loc) in
          let no () = mk (Bool false) TBool loc in
          let equal = match first, second with
            | Some m, Some k -> ask m x y (fun () -> ask k y x no)
            | Some m, None -> ask m x y no
            | None, Some k -> ask k y x no
            | None, None -> no () in
          if op = A.NotEq then mk (Not equal) TBool loc else equal))

(* The methods `a == b` asks, of an [a] and a [b] no object is both of, in their order: the $eq_object (Eq_object) of the
   classes whose __eq__ may answer for a value of the other type; None where there is none, or one is not asked so yet *)
let eq_asks ~ne (a : ty) (b : ty) =
  let one t other = match t with
    | TClass c -> (
      let written = Dunders.eq_written c in
      if written = [] || List.for_all (fun (_, m) -> Dunders.declines_type other m) written then `Declines
      else if List.for_all (fun (_, m) -> Dunders.declines_type ~or_false:true other m) written then `No
      else match find_method c Eq_object.name with
        | Some m when not (ne && Dunders.rop_methods c "__ne__" <> []) && not (List.exists (fun (k, _) -> Eq_object.related k c) !Eq_object.failed) -> `Ask m
        | _ -> `Other)
    | _ -> `Declines in
  match one a b, one b a with
  | `Ask m, (`Declines | `No) -> Some (Some m, None)
  | `Ask m, `Ask k -> Some (Some m, Some k)
  | `Declines, `Ask k -> Some (None, Some k)
  | `No, `Ask _ -> Some (None, None)   (* (False is an answer: the other is not asked) *)
  | _ -> None

(* A class of the program whose objects are compared by identity: no __eq__ and no __ne__ written or generated *)
let plain_identity (c : cls) =
  not (c.cbuiltin || c.chost <> None || c.value || is_protocol c || is_typeddict c || is_namedtuple c || has_gen_eq c)
  && find_method c "__eq__" = None && find_method c "__ne__" = None

(* The family (Types.eq_family) both sides of an == are compared as objects of, where one is a union of
   several of its classes, with None or not *)
let family_of_union (a : ty) (b : ty) =
  let members = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ] in
  let several = function TUnion ts -> List.length (List.filter (fun t -> t <> TNone) ts) > 1 | _ -> false in
  if (several a || several b) && not (dynamic_now ()) then
    match union_family ~none:true (List.filter (fun t -> t <> TNone) (members a @ members b)) with
    | Some k when List.for_all (function TClass _ | TNone -> true | _ -> false) (members a @ members b) -> Some k
    | _ -> None
  else None

(* A container `is` compares by identity: one that can change, so that which object it is shows
   (CPython may give one object for two equal frozensets or tuples). One that may be None is a
   union's value, not one pointer *)
let has_container_identity (t : ty) = match t with TList _ | TDict _ | TSet _ | TByteArray | TArray _ -> true | _ -> false

(* The class of a value `is` compares by identity: an object of a script or host class, maybe
   None (a value struct, a TypedDict and a Protocol value are not one pointer) *)
let identity_class (t : ty) =
  match t with
  | TClass c | TOptional (TClass c) when not c.value && not (is_typeddict c) && not (is_protocol c) -> Some c
  | _ -> None

(* x op y, an order, of an x of class [c], which has a method for it: x.__lt__(y), or y's mirrored
   y.__gt__(x) where y's class turns out to be a proper subclass of x's, even one that only inherits
   it (snakehead::reflected_first asks, as == does: Cnames.reflects_eq) *)
let object_order_of fs loc op (x : expr) (c : cls) (y : expr) =
  let call (a : expr) (k : cls) name b =
    let r = dunder_of fs loc a k name [ (loc, b) ] ~order:[ 0; 1 ] in
    if r.ty <> TBool then error loc "%s of %s must be annotated -> bool" name k.cname;
    r in
  let name = Dunders.order op and other = Dunders.order (Dunders.mirrored op) in
  let script (k : cls) = not (k.cbuiltin || k.chost <> None || k.value) in
  let swapped = match y.ty with
    | TClass d when script c && script d && Dunders.find y.ty other <> None
                    && (let c = generic_of c and d = generic_of d in subclass c d || subclass d c) -> Some d
    | _ -> None in
  let asked () =
    if script c then
      Closed_world.check (Printf.sprintf "%s:%s:%s:%s" name c.cmod (ty_name x.ty) (ty_name y.ty)) (fun () ->
          Dunders.check_order loc c y.ty op ~swapped:(swapped <> None)) in
  (* (dynamic code's asks as it runs where more than one method may answer) *)
  if dynamic_now () && dyn_boxable [ x; y ] && (match asked () with () -> false | exception Syntax.Diag.Error _ -> Anys.suspect := None; true) then
    dyn (dyn_cmpop op) TBool loc [ to_any x.loc x; to_any y.loc y ]
  else
  let () = asked () in
  match swapped with
  | None -> call x c name y
  | Some d ->
    Dunders.any_reflected := true;
    let ask x y =
      let first = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc Dunders.reflected_first)) TBool loc [ x; y ] in
      mk (IfExp (first, call y d other x, call x c name y)) TBool loc in
    if plain_read x && plain_read y then ask x y
    else begin
      let a, first = hold_hidden fs loc "ordered" loc x in
      let b, second = hold_hidden fs loc "ordered_with" loc y in
      let r, last = hold_hidden fs loc "order" loc (ask (mk (Local a) a.vty loc) (mk (Local b) b.vty loc)) in
      mk (Comp ([ first; second; last ], r)) TBool loc
    end

(* Whether [a] and [b] are objects of one class with an __eq__ of its own (or of one below the
   other), one of them maybe None (or None) *)
let optional_eq (a : ty) (b : ty) =
  let part = function
    | TClass c -> Some (Some c, false)
    | TOptional (TClass c) | TUnion ([ TClass c; TNone ] | [ TNone; TClass c ]) -> Some (Some c, true)
    | TNone -> Some (None, true)
    | _ -> None in
  let own (c : cls) = not (c.cbuiltin || c.chost <> None || is_protocol c || is_typeddict c) && Dunders.rop_methods c "__eq__" <> [] in
  (not (dynamic_now ()))
  && match (part a, part b) with
  | Some (Some c, o), Some (Some d, o') -> (o || o') && (own c || own d) && (let c = generic_of c and d = generic_of d in subclass c d || subclass d c)
  | Some (Some c, _), Some (None, _) | Some (None, _), Some (Some c, _) -> own c
  | _ -> false

(* < <= > >= of @dataclass(order=True): the fields compared as a tuple, of types C++ orders as
   CPython does; the methods generated for it and for the dataclasses it holds. *)
let order_check loc (c : cls) =
  let rec ok (k : cls) =
    let g = generic_of k in
    if g.tparams <> [] then error loc "order comparison of a generic dataclass is not supported yet";
    Closed_world.check ("order:" ^ g.cmod ^ "." ^ g.cname) (fun () -> if g.subclasses <> [] then
      error loc "order comparison of %s, a class with subclasses, is not supported yet (CPython compares only objects of one class)" k.cname);
    List.iter (fun f ->
        match f.fty with
        | TInt | TFloat | TBool | TStr | TFixed _ | TEnum { ekind = EIntEnum | EIntFlag; _ } -> ()
        | TClass d when is_namedtuple d && nt_ordered (generic_of d) ->
          (* a NamedTuple's tuple order: the order method of each op calls the field's *)
          List.iter (fun m -> Hashtbl.replace nt_order_used (d.cmod, d.cname, m) ()) [ "lt_"; "le_"; "gt_"; "ge_" ];
          mark_compared (TClass d)
        | TClass d when d.dataclass && d.dorder -> ok d
        | t -> error loc "order comparison of %s: its field %s is a %s, which is not supported yet" k.cname f.fname (ty_name t))
      (List.filter (fun f -> f.fopts.fcompare) (dc_fields g));
    if not g.ordered then (Implicit.touch (); g.ordered <- true);
    mark_compared (TClass g) in
  ok c

(* Whether one side of a comparison is a union with a class whose own __eq__ a value of another member, or of the other
   side, is given to: compared member by member *)
let union_asks (a : ty) (b : ty) =
  let members = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ] in
  let several = function TUnion ts -> List.length (List.filter (fun t -> t <> TNone) ts) > 1 | _ -> false in
  (several a || several b) && not (dynamic_now ())
  && (match (a, b) with (TAny, _ | _, TAny) -> false | _ -> true)
  && List.exists (function TClass c -> find_method c "__eq__" <> None && not (c.cbuiltin || c.chost <> None || is_protocol c) | _ -> false) (members a @ members b)

(* The same of operands already checked *)
let rec compare_checked fs loc ops xs =
  let xs = match xs with
    | _ when not (List.for_all (fun op -> op = A.Eq || op = A.NotEq) ops) -> xs
    | [ { ty = (TClass _ | TAny); _ }; _ ] | [ _; { ty = (TClass _ | TAny); _ } ] -> xs
    | [ x; y ] when as_none x != x && as_none y == y -> [ y; as_none x ]   (* (None's own == says nothing: the other is asked, as here) *)
    | [ x; y ] when as_none y != y && as_none x == x -> [ x; as_none y ]
    | _ -> xs in
  let one s = [ mk_stmt s loc ] in
  List.iteri (fun k op -> match op with
      | A.Is | A.IsNot ->
        let tuple (x : expr) = Types.may_be_tuple x.ty && !Types.holds_tuple !cur_mod x.loc in
        if tuple (List.nth xs k) && tuple (List.nth xs (k + 1)) then Types.note_identity ()
      | _ -> ()) ops;
  match (ops, xs) with
  | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ x; y ] when Cdata_check.is_cdata x.ty || Cdata_check.is_cdata y.ty ->
    Cdata_check.compare loc op x y
  | [ (A.Is | A.IsNot) ], [ x; y ]
    when mixed_now () && (let typed (x : expr) = match (x.ty, x.e) with (TTuple _ | TTupleOf _), TupleLit _ -> false | (TTuple _ | TTupleOf _), _ -> true | _ -> false in
                          typed x || typed y) ->
    error loc "`is` of a tuple with a type, which is no object"   (* (made into an Any it is a new one each time) *)
  (* (an object of a class of the program, or None, beside an Any or another such: the pointers alone, and no Any is made) *)
  | [ (A.Is | A.IsNot) as op ], [ x; y ]
    when dynamic_now () && (match (x.ty, y.ty) with
        | TAny, TAny -> false
        | TAny, t | t, TAny -> plain_object t
        | t, u -> plain_object t && plain_object u && (match (identity_class t, identity_class u) with
            | Some a, Some b -> subclass a b || subclass b a
            | _ -> false)) ->
    let same = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::same_object")) TBool loc [ x; y ] in
    if op = A.IsNot then mk (Not same) TBool loc else same
  | [ (A.Is | A.IsNot) as op ], [ x; y ] when x.ty = TAny || y.ty = TAny ->
    (* x is obj of an Any and an object: whether the box holds that very object *)
    let x = param_any x and y = param_any y in
    let other = if x.ty = TAny then y else x in
    if by_reference other || (dynamic_now () && (match other.ty with TTraceback | TOptional TTraceback -> true | _ -> false)) || (match other.ty with TNone | TClass _ | TOptional _ | TType _ -> false | _ -> dyn_boxable [ other ]) then dyn (dyn_cmpop op) TBool loc [ to_any loc x; to_any loc y ] else begin
    (match other.ty with
     | TClass c | TOptional (TClass c) when not c.value -> ()
     | TType _ | TOptional (TType _) -> ()   (* a type object (step 2) *)
     | TAny -> error loc "`is` between two Any values is not supported: CPython's answer for ints and strs depends on its caches; narrow them first"
     | t -> error loc "`is` between an Any and %s is not supported (an Any is compared with `is` to None or to an object)" (ty_name t));
    let same = call_rt (runtime ~allocates:nothing (CFunc "snakehead::any_is")) TBool loc [ to_any x.loc x; to_any y.loc y ] in
    if op = A.IsNot then mk (Not same) TBool loc else same end
  (* `x == NOTHING` of an object or None and a variable that is None and nothing else, where no __eq__ is asked: whether x
     is None, as with None itself *)
  | [ (A.Eq | A.NotEq) as op ], [ x; y ]
    when (match (x, y) with
        | { ty = TNone; e = Local _; _ }, { ty = (TClass c | TOptional (TClass c)); _ } | { ty = (TClass c | TOptional (TClass c)); _ }, { ty = TNone; e = Local _; _ } ->
          let rec above (k : cls) = k :: (match k.base with Some b -> above b | None -> []) and below (k : cls) = List.concat_map (fun d -> d :: below d) k.subclasses in
          c.ckind = CKPlain && not c.value && c.chost = None && c.targs = [] && c.tparams = []
          && not (List.exists (fun (k : cls) -> k.chost <> None || List.exists (fun (m : meth) -> m.mname = "__eq__" || m.mname = "__ne__") k.methods) (above c @ below c))
          && not (dynamic_now () && (Dynamic.is_stored "__eq__" || Dynamic.is_stored "__ne__"))
        | _ -> false) ->
    let target = match (x.ty, y.ty) with (TClass _ as t), _ | _, (TClass _ as t) -> TOptional t | TNone, t | t, _ -> t in
    let same = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::same_object")) TBool loc
        (List.map (fun (e : expr) -> if e.ty = TNone then expect_ty loc ~target e else e) [ x; y ]) in
    if op = A.NotEq then mk (Not same) TBool loc else same
  | [ op ], [ x; y ] when dyn_any xs -> dyn (dyn_cmpop op) TBool loc [ x; y ]
  | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ x; y ]
    when dynamic_now () && (num_union x.ty || num_union y.ty || not (number x.ty && number y.ty)) && number_or_none x.ty && number_or_none y.ty ->
    dyn_number (dyn_cmpop op) TBool loc [ x; y ]
  | _ when dynamic_now () && List.exists (fun (x : expr) -> num_union x.ty) xs && dyn_boxable xs -> dyn_chain fs loc xs ops
  (* objects of a dataclass with a field that is an Any, and lists of them: as the runtime compares two Anys *)
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when dynamic_now () && dyn_boxable xs && not (eq_comparable x.ty && eq_comparable y.ty) -> dyn (dyn_cmpop op) TBool loc [ x; y ]
  (* objects of two classes, or one and another value, in dynamic code: what the classes say when it runs *)
  | [ op ], [ x; y ] when (dyn_object x || dyn_object y) && x.ty <> TNone && y.ty <> TNone && not (equal_ty x.ty y.ty) && dyn_boxable xs ->
    dyn (dyn_cmpop op) TBool loc [ x; y ]
  (* functions of dynamic code (f is g, f == g), whatever their types *)
  | [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ { ty = TFunc _; _ }; { ty = TFunc _; _ } ] when dynamic_now () -> dyn (dyn_cmpop op) TBool loc xs
  | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ x; y ]
    when (of_dynamic_class x || of_dynamic_class y) && x.ty <> TAny && y.ty <> TAny
         && not ((op = A.Eq || op = A.NotEq) && equal_ty x.ty y.ty) && for_dynamic (fun () -> dyn_boxable xs) ->
    for_dynamic (fun () -> dyn (dyn_cmpop op) TBool loc [ x; y ])
  (* lists and tuples of Anys in dynamic code ([1] < [2], (a, b) == t): compared as Anys *)
  | _ when dynamic_now () && dyn_boxable xs
           && List.exists (fun (x : expr) -> match x.ty with TList TAny | TDict (TStr, TAny) | TTuple _ -> true | _ -> false) xs ->
    dyn_chain fs loc xs ops
  | _ when List.exists (fun (x : expr) -> x.ty = TAny) xs ->
    (* a < b < c in dynamic code: each pair compared as Anys (the VM's Chain runs a dynamic
       comparison for operands of type Any) *)
    if dynamic_now () then dyn_chain fs loc xs ops
    else any_use loc "comparing it"
  | [ (A.Is | A.IsNot) as op ], [ x; y ] when identity_class x.ty <> None && identity_class y.ty <> None ->
    (* a is b of objects: the same object (pointers compared; __eq__ is not called) *)
    let a = Option.get (identity_class x.ty) and b = Option.get (identity_class y.ty) in
    if not (subclass a b || subclass b a) then
      error loc "`is` between a %s and a %s, classes neither of which derives from the other, is always False (mypy --strict rejects it too)" a.cname b.cname;
    let same = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::same_object")) TBool loc [ x; y ] in
    if op = A.IsNot then mk (Not same) TBool loc else same
  | [ (A.Is | A.IsNot) as op ], [ x; y ] when has_container_identity x.ty && has_container_identity y.ty ->
    (* and of lists, dicts, sets and bytearrays *)
    if not (equal_ty x.ty y.ty) then
      error loc "`is` between a %s and a %s is always False (mypy --strict rejects it too)" (ty_name x.ty) (ty_name y.ty);
    let same = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::same_object")) TBool loc [ x; y ] in
    if op = A.IsNot then mk (Not same) TBool loc else same
  | [ (A.Is | A.IsNot) ], [ x; y ] when (match (x.ty, y.ty) with (TClass c | TOptional (TClass c)), _ | _, (TClass c | TOptional (TClass c)) -> c.value | _ -> false) ->
    error loc "`is` on a frozen dataclass of values is not supported: it is a value here, with no identity of its own (compare with ==)"
  | [ (A.Eq | A.NotEq) as op ], [ x; y ]
    when (match (x.ty, y.ty) with TClass _, TNone | TNone, TClass _ -> not (dynamic_now ()) && eq_asks ~ne:(op = A.NotEq) x.ty y.ty <> None | _ -> false) ->
    eq_asked fs loc op x y (Option.get (eq_asks ~ne:(op = A.NotEq) x.ty y.ty))
  (* objects or containers with an Any in them, in dynamic code: compared as it compares them *)
  | [ (A.Eq | A.NotEq) as op ], [ x; y ]
    when dynamic_now () && x.ty <> TNone && y.ty <> TNone && not (eq_comparable x.ty && eq_comparable y.ty) && for_dynamic (fun () -> dyn_boxable xs) ->
    for_dynamic (fun () -> dyn (dyn_cmpop op) TBool loc [ x; y ])
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when optional_eq x.ty y.ty -> compare_optional fs loc op x y
  (* objects of classes that share a base's __eq__, on a side one of several of them: as that base's *)
  | [ (A.Eq | A.NotEq) ], [ x; y ] when family_of_union x.ty y.ty <> None ->
    let k = Option.get (family_of_union x.ty y.ty) in
    bind_first ~always:true fs "left" loc (as_family fs loc k x) (fun x ->
        bind_first ~always:true fs "right" loc (as_family fs loc k y) (fun y -> compare_checked fs loc ops [ x; y ]))
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when union_asks x.ty y.ty -> eq_of_members fs loc op x y
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when compared_as_union x.ty y.ty <> None ->
    let u = union_operands loc ~ne:(op = A.NotEq) x.ty y.ty in
    let x = as_union fs loc u x in
    let y = as_union fs loc u y in
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when (Bytes_check.is_view x.ty && Bytes_check.is_byte_seq y.ty) || (Bytes_check.is_byte_seq x.ty && Bytes_check.is_view y.ty) ->
    (* a memoryview and a bytes or a bytearray, by their items (a released view is equal to none); a bytearray on the
       left compares the bytes, as CPython's does *)
    let view, other, name, order = if Bytes_check.is_view x.ty then (x, y, "_same_bytes", [ 0; 1 ]) else (y, x, "_same_as_left", [ 1; 0 ]) in
    let c = match view.ty with TClass c -> c | _ -> assert false in
    let same = dunder_of fs loc view c name [ (other.loc, other) ] ~order in
    if op = A.Eq then same else mk (Not same) TBool loc
  | [ (A.Eq | A.NotEq) as op ], [ ({ ty = TClass c; _ } as x); y ] when c.dataclass && find_method c "__eq__" = None && not (has_gen_eq c) ->
    (* @dataclass(eq=False): object's __eq__, identity *)
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    if c.value then error loc "== on %s (eq=False) compares identity, which a frozen dataclass (a value) does not have: not supported" c.cname;
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Eq | A.NotEq) ], [ ({ ty = TClass c; _ } as x); ({ ty = TClass c'; _ } as y) ]
    when generic_of c != generic_of c' && Dunders.as_dict x.ty <> None && Dunders.as_dict y.ty <> None ->
    (* two of different classes (a Counter and an OrderedDict): as dicts too *)
    check_dicts loc (List.hd ops) (dunder_of fs loc x c "_as_dict" [] ~order:[ 0 ]) (dunder_of fs loc y c' "_as_dict" [] ~order:[ 0 ])
  | [ (A.Eq | A.NotEq) ], [ ({ ty = (TClass _ as t); _ } as x); ({ ty = TDict _; _ } as y) ] when Dunders.as_dict t <> None ->
    (* a Counter, a defaultdict or an OrderedDict and a dict: compared as dicts, as CPython's are *)
    check_dicts loc (List.hd ops) (dunder_of fs loc x (Option.get (Dunders.as_dict t)) "_as_dict" [] ~order:[ 0 ]) y
  | [ (A.Eq | A.NotEq) ], [ ({ ty = TDict _; _ } as x); ({ ty = (TClass _ as t); _ } as y) ] when Dunders.as_dict t <> None ->
    check_dicts loc (List.hd ops) x (dunder_of fs loc y (Option.get (Dunders.as_dict t)) "_as_dict" [] ~order:[ 0 ])
  (* an object whose class defines an __eq__ of any object and a value of another type: not equal *)
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when eq_apart x.ty y.ty && eq_asks ~ne:(op = A.NotEq) x.ty y.ty <> None ->
    eq_asked fs loc op x y (Option.get (eq_asks ~ne:(op = A.NotEq) x.ty y.ty))
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when eq_apart x.ty y.ty ->
    let refuse () = match Dunders.eq_other_type x.ty y.ty with
      | Some k -> error loc "%s of %s and %s asks %s.__eq__, which is not known to answer NotImplemented or False for a value of another type: not supported yet (begin it with `if not isinstance(other, %s): return NotImplemented`)"
                    (if op = A.Eq then "==" else "!=") (ty_name x.ty) (ty_name y.ty) k.cname k.cname
      | None -> () in
    Closed_world.check (Printf.sprintf "eq:%s:%s:%s" (ty_name x.ty) (ty_name y.ty) !cur_mod) refuse;
    let answer = mk (Bool (op = A.NotEq)) TBool loc in
    if plain_read x && plain_read y then answer
    else begin
      (* both evaluated *)
      let hold k (e : expr) =
        let v = new_var (Hidden.part (Printf.sprintf "compared_%d" k) loc) e.ty in
        Hashtbl.replace fs.vars v.vname v;
        (v, mk_stmt (Assign (v, e)) loc) in
      let _, first = hold 0 x in
      let _, second = hold 1 y in
      let r, last = hold 2 answer in
      mk (Comp ([ first; second; last ], r)) TBool loc
    end
  | [ (A.Eq | A.NotEq) as op ], [ ({ ty = TClass c0; _ } as x); y ] when c0.dataclass || find_method c0 "__eq__" <> None || has_gen_eq c0 ->
    (* an object of a subclass compared as one of its base (eq_ dispatches to its class's) *)
    let x, y = match (x.ty, y.ty) with
      | TClass a, TClass b when a != b && subclass a b -> ({ x with ty = y.ty }, y)
      | TClass a, TClass b when a != b && subclass b a -> (x, { y with ty = x.ty })
      | _ -> (x, y) in
    let c = match x.ty with TClass c -> c | _ -> c0 in
    frame_summary_tuple loc x y;
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    if op = A.NotEq && is_namedtuple c && find_method c "__eq__" <> None && find_method c "__ne__" = None then
      error loc "!= on %s, a NamedTuple with its own __eq__ and no __ne__, is not supported: CPython compares the tuples there, without calling __eq__ (write a __ne__, or not (a == b))" c.cname;
    comparing x.ty (fun () ->
        if find_method c "__eq__" = None && not (dc_eq_dispatches c) then
          error loc "== on %s, a dataclass with a subclass that has an __eq__ written there, is not supported yet" c.cname;
        error loc "== on %s is not supported yet: a field's type cannot be compared as CPython does" c.cname);
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TTuple ts; _ } as x); y ] ->
    (* a tuple's order: item by item, as CPython compares them (a tuple of another length is
       not ordered here yet) *)
    if not (equal_ty x.ty y.ty) then
      error loc "comparing %s and %s is not supported yet: a tuple is ordered against a tuple of the same item types" (ty_name x.ty) (ty_name y.ty);
    let rec ordered = function
      | TInt | TFloat | TStr | TBool | TLiteral ((TInt | TFloat | TStr | TBool), _) -> true
      | TTuple us -> List.for_all ordered us
      | _ -> false in
    if not (List.for_all ordered ts) then
      error loc "ordering %s is supported when its items are ints, floats, strs, bools or such tuples yet" (ty_name x.ty);
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TList _ | TTupleOf _; _ } as x); y ] ->
    (* a list's (a tuple[T, ...]'s) order: the first items that differ, else the lengths, as
       CPython compares them (snakehead::list's <) *)
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    if not (sortable x.ty) then
      error loc "ordering %s is supported when its items are ints, floats, strs, bools, or tuples or lists of those yet" (ty_name x.ty);
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when (match (x.ty, y.ty) with TDictView _, _ | _, TDictView _ -> true | _ -> false) ->
    (* dict views as CPython compares them: a keys or items view as a set (with another view of
       its kind, a set or a frozenset), a values view by identity (d.values() == d.values() is
       False) *)
    let set_elt (t : ty) = match t with
      | TDictView ((VKeys | VItems) as w, k, v) -> Some (dview_elt w k v)
      | TSet t | TFrozenSet t -> Some t
      | _ -> None in
    let ok = match (x.ty, y.ty) with
      | TDictView (VValues, _, _), TDictView (VValues, _, _) -> equal_ty x.ty y.ty
      | TDictView (VValues, _, _), _ | _, TDictView (VValues, _, _) -> false
      | TDictView (w, _, _), TDictView (w', _, _) -> w = w' && equal_ty x.ty y.ty
      | a, b -> (match (set_elt a, set_elt b) with Some s, Some t -> equal_ty s t | _ -> false) in
    if not ok then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    (match x.ty, y.ty with
     | TDictView (VItems, _, v), _ | _, TDictView (VItems, _, v) ->
       comparing v (fun () -> error loc "== on %s is not supported yet: a value's type cannot be compared as CPython does" (ty_name x.ty))
     | _ -> ());
    let same = call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::view_eq")) TBool loc [ x; y ] in
    if op = A.NotEq then mk (Not same) TBool loc else same
  | [ (A.Eq | A.NotEq) as op ], [ ({ ty = TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _; _ } as x); y ] ->
    (* lists, dicts and tuples item by item, sets by their elements, as CPython compares them *)
    frame_summary_tuple loc x y;
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    comparing x.ty (fun () -> error loc "== on %s is not supported yet: an item's type cannot be compared as CPython does" (ty_name x.ty));
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Eq | A.NotEq) as op ], [ x; y ] when (match (x.ty, y.ty) with TUnion _, _ | _, TUnion _ -> true | _ -> false) ->
    (* a union of ints, strs, bools, None and plain Enums (plain_union): the
       member, then its value, as CPython finds them equal; the other operand as the union *)
    let u = match (x.ty, y.ty) with TUnion _, _ -> x.ty | _ -> y.ty in
    let x = expect_ty loc ~target:u x and y = expect_ty loc ~target:u y in
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TClass c; _ } as x); y ] when is_namedtuple c ->
    (* tuple order: field by field *)
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    if not (nt_ordered (generic_of c)) then
      error loc "ordering %s is supported when its fields are ints, floats, strs or bools yet" c.cname;
    Hashtbl.replace nt_order_used (c.cmod, c.cname, (match op with A.Lt -> "lt_" | A.LtE -> "le_" | A.Gt -> "gt_" | _ -> "ge_")) ();
    mk (Compare (op, x, y)) TBool loc
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TClass c; _ } as x); y ] when Dunders.find x.ty (Dunders.order op) <> None ->
    object_order_of fs loc op x c y
  (* no method of x's for it: y's mirrored one, x > y as y.__lt__(x) *)
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ x; ({ ty = TClass c; _ } as y) ]
    when Dunders.find y.ty (Dunders.order (Dunders.mirrored op)) <> None
         && (match x.ty with TClass k -> not (k.dorder || is_namedtuple k) | TInt | TFloat | TStr | TBool | TList _ | TTuple _ -> true | _ -> false) ->
    let name = Dunders.order (Dunders.mirrored op) in
    (match x.ty with
     | TClass k when not k.cbuiltin ->
       Closed_world.check (Printf.sprintf "%s:%s.%s:%s" (Dunders.order op) k.cmod k.cname (ty_name y.ty)) (fun () ->
           match List.find_opt (fun (_, m) -> not (Dunders.declines_type y.ty m)) (Dunders.own_below k (Dunders.order op)) with
           | Some (d, _) ->
             error loc "%s, a class below %s, defines %s, which CPython calls before %s's %s: not supported yet (define %s in %s too)"
               (Dunders.below_name d k) k.cname (Dunders.order op) c.cname name (Dunders.order op) k.cname
           | None -> ())
     | _ -> ());
    let r = dunder_of fs loc y c name [ (loc, x) ] ~order:[ 1; 0 ] in
    if r.ty <> TBool then error loc "%s of %s must be annotated -> bool" name c.cname;
    r
  | [ (A.Lt | A.LtE | A.Gt | A.GtE) as op ], [ ({ ty = TClass c; _ } as x); y ] when c.dataclass ->
    let sym = match op with A.Lt -> "<" | A.LtE -> "<=" | A.Gt -> ">" | _ -> ">=" in
    if not c.dorder then
      error loc "'%s' is not supported between instances of %s (CPython raises TypeError): give it @dataclass(order=True)" sym c.cname;
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    order_check loc c;
    mk (Compare (op, x, y)) TBool loc
  (* ... or None *)
  | [ (A.Is | A.IsNot) as op ], [ x; y ]
    when (let member (t : ty) = match t with
          | TEnum e | TOptional (TEnum e) | TMaybe (TEnum e) | TUnion ([ TEnum e; TNone ] | [ TNone; TEnum e ]) -> Some e
          | _ -> None in
        (match (x.ty, y.ty) with TEnum _, TEnum _ -> false | _ -> true) && match (member x.ty, member y.ty) with Some a, Some b -> a == b | _ -> false) ->
    compare_checked fs loc [ (if op = A.Is then A.Eq else A.NotEq) ] xs
  | [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ ({ ty = TEnum en; _ } as x); y ]
    when en.ekind = EPlain || equal_ty x.ty y.ty ->
    if not (equal_ty x.ty y.ty) then error loc "comparing %s and %s is not supported" (ty_name x.ty) (ty_name y.ty);
    (* members are singletons: identity is equality *)
    mk (Compare ((match op with A.Is | A.Eq -> A.Eq | _ -> A.NotEq), x, y)) TBool loc
  (* True and False are singletons *)
  | [ (A.Is | A.IsNot) as op ], [ ({ ty = TBool; _ } as x); { e = Bool b; _ } ] ->
    if b = (op = A.Is) then x else mk (Not x) TBool loc
  | [ (A.Is | A.IsNot) as op ], [ ({ ty = TBool; _ } as x); ({ ty = TBool; _ } as y) ] ->
    mk (Compare ((if op = A.Is then A.Eq else A.NotEq), x, y)) TBool loc
  (* dynamic code: of two ints, strs and the like as of two Anys (a list or a tuple would be copied for it) *)
  | [ (A.Is | A.IsNot) as op ], [ x; y ]
    when dynamic_now () && List.for_all (fun (x : expr) -> number_or_none x.ty || List.mem x.ty [ TBool; TStr; TBytes; TNone; TAny ] || by_reference x) xs ->
    dyn (dyn_cmpop op) TBool loc [ to_any x.loc x; to_any y.loc y ]
  | _ ->
    List.iter (fun op -> match op with
        | A.Is | A.IsNot -> error loc "`is` is only supported as `is None` / `is not None`, and between two objects, lists, dicts, sets or bytearrays"
        | _ -> ()) ops;
    let xs = List.map enum_as_value xs in
    (* values of one constrained type parameter: comparable as each of its types *)
    (match xs with
     | { ty = TVar n; _ } :: _ when List.for_all (fun (x : expr) -> x.ty = TVar n) xs ->
       (match bound_of n with
        | Some (TConstraints cs) ->
          List.iter (fun c ->
              match c with
              | TInt | TFloat | TStr -> ()
              | TBool when List.for_all (fun o -> o = A.Eq || o = A.NotEq) ops -> ()
              | c -> error loc "comparing values of %s, which may be %s, is not supported yet" n (ty_name c)) cs
        | Some TOrdered -> ()
        (* (dynamic code: as an item of a list[T] is, by what the parameter stands for in each instance) *)
        | None when types_looked_for () && written_param n && List.for_all (fun o -> o = A.Eq || o = A.NotEq) ops -> mark_compared (TVar n)
        | _ -> error loc "comparing values of the type parameter %s is not supported (give it constraints: def f[T: (int, str)])" n)
     | _ -> ());
    (* bools among ints and floats, or ordered (5 > 3 == True, True < 2, False < True): their ints,
       as CPython compares them *)
    match (let xs =
      if List.for_all (fun (x : expr) -> x.ty = TInt || x.ty = TFloat || x.ty = TBool) xs
         && List.exists (fun (x : expr) -> x.ty = TBool) xs
         && (List.exists (fun (x : expr) -> x.ty <> TBool) xs || List.exists (fun o -> o <> A.Eq && o <> A.NotEq) ops)
      then List.map bool_int xs
      else xs in
    (* a < b < c of lists (tuple[T, ...]s) of one type: ordered item by item (snakehead::list's <) *)
    let lists_ok = (match xs with
        | { ty = (TList _ | TTupleOf _) as t; _ } :: _ ->
          List.for_all (fun (x : expr) -> equal_ty x.ty t) xs && sortable t
          && List.for_all (fun o -> o <> A.Eq && o <> A.NotEq) ops
        | _ -> false) in
    let tvar_ok = lists_ok || (match xs with { ty = TVar _; _ } :: _ -> List.for_all (fun (x : expr) -> equal_ty x.ty (List.hd xs).ty) xs | _ -> false) in
    let numeric = List.for_all (fun (x : expr) -> x.ty = TInt || x.ty = TFloat) xs in
    let xs =
      if tvar_ok then xs
      else if numeric then xs
      else if List.for_all (fun (x : expr) -> x.ty = TBool) xs
           && List.for_all (fun o -> o = A.Eq || o = A.NotEq) ops then xs
      else if List.for_all (fun (x : expr) -> x.ty = TStr) xs then xs   (* code-point order *)
      else if List.for_all (fun (x : expr) -> Bytes_check.is_byte_seq x.ty) xs then xs   (* byte order, bytes and bytearray alike *)
      else if List.for_all (fun (x : expr) -> match x.ty with TArray _ -> equal_ty x.ty (List.hd xs).ty | _ -> false) xs then xs   (* arrays: item by item *)
      else if List.for_all (fun (x : expr) -> match x.ty with TFrozenSet _ -> equal_ty x.ty (List.hd xs).ty | _ -> false) xs then xs
        (* frozensets: == and != by their elements, < <= > >= as subsets *)
      else if dyn_boxable xs then raise Exit   (* 3 < "a" in dynamic code: a TypeError when it runs *)
      else error loc "comparing %s is not supported yet"
          (String.concat " and " (List.sort_uniq compare (List.map (fun (x : expr) -> ty_name x.ty) xs)))
    in
    (match (xs, ops) with
     | [ x; y ], [ op ] -> mk (Compare (op, x, y)) TBool loc
     (* lo <= x < hi of a type parameter that may be a class: two at a time (Ordered_args takes no chain) *)
     | { ty = TVar n; _ } :: rest, _ when bound_of n = Some TOrdered && List.for_all plain_read (List.filteri (fun i _ -> i < List.length rest - 1) rest) ->
       let rec pairs xs ops = match xs, ops with
         | x :: (y :: _ as more), op :: later -> mk (Compare (op, x, y)) TBool loc :: pairs more later
         | _ -> [] in
       mk (And (pairs xs ops)) TBool loc
     | _ -> mk (Chain (xs, ops)) TBool loc)) with
    | r -> r
    | exception Exit -> dyn_chain fs loc xs ops

and eq_of_members fs loc op (x : expr) (y : expr) =
  let each (x : expr) k = match x.ty with
    | TUnion ts ->
      let member i t = if t = TNone then mk None_ TNone loc else mk (UnionGet (x, i)) t loc in
      let rec chain = function
        | [] -> assert false
        | [ (i, t) ] -> k (member i t)
        | (i, t) :: rest ->
          let test = mk (match t with TNone -> IsNone (x, true) | _ -> IsInstance (x, i)) TBool loc in
          mk (IfExp (test, k (member i t), chain rest)) TBool loc in
      chain (List.mapi (fun i t -> (i, t)) ts)
    | _ -> k x in
  let number = function TInt | TFloat | TBool -> true | _ -> false in
  let builtin = function TInt | TFloat | TBool | TStr | TBytes | TNone -> true | _ -> false in
  bind_first ~always:true fs "left" loc x (fun x ->
      bind_first ~always:true fs "right" loc y (fun y ->
          each x (fun a -> each y (fun b ->
              if a.ty = TNone && b.ty = TNone then mk (Bool (op = A.Eq)) TBool loc
              else if builtin a.ty && builtin b.ty && not (equal_ty a.ty b.ty || (number a.ty && number b.ty)) then mk (Bool (op = A.NotEq)) TBool loc
              else match a.ty, b.ty with
                | TClass c, TClass d when plain_identity c && plain_identity d ->
                  (* object's __eq__: the same object *)
                  List.iter (fun t -> compared_by_identity t (fun () ->
                      error loc "== on %s is not supported yet: a class below it defines __eq__, which would compare them" (ty_name t))) [ a.ty; b.ty ];
                  if subclass c d || subclass d c then
                    let same = call_rt (runtime ~allocates:nothing ~level:Pure ~escape:ArgsPrinted (CFunc "snakehead::same_object")) TBool loc [ a; b ] in
                    if op = A.NotEq then mk (Not same) TBool loc else same
                  else mk (Bool (op = A.NotEq)) TBool loc
                | _ -> compare_checked fs loc [ op ] [ a; b ]))))

(* The operands of < <= > >= where they are of a type `T | Any` (Hir.TMaybe): Ts, None raising
   CPython's TypeError (== and != compare None too) *)
let none_ordered ops (xs : expr list) =
  let sign = function A.Lt -> Some "<" | A.LtE -> Some "<=" | A.Gt -> Some ">" | A.GtE -> Some ">=" | _ -> None in
  if not (List.exists maybe_none xs) then xs
  else begin
    let xs = Array.of_list xs in
    let word (x : expr) = match x.e with Widen { ty = TMaybe t; _ } -> type_word t | _ -> type_word x.ty in
    let words = Array.map word xs in
    let use k op a b = Option.iter (fun s ->
        xs.(k) <- settle (Raises (Printf.sprintf "'%s' not supported between instances of '%s' and '%s'" s a b)) xs.(k)) (sign op) in
    List.iteri (fun i op ->
        use i op "NoneType" words.(i + 1);
        use (i + 1) op words.(i) "NoneType") ops;
    Array.to_list xs
  end

(* a < b, a == b, a < b <= c...: values of one comparable type *)
let check_chain fs loc (a : A.expr) ops (cs : A.expr list) =
  let one s = [ mk_stmt s loc ] in
  List.iter (fun op -> match op with
      | A.In | A.NotIn -> error loc "`in` in a comparison chain is not supported yet"
      | _ -> ()) ops;
  let first = as_bound (check_any fs a) in
  (* d == {"k": v} of a TypedDict d: the literal is one too *)
  let expected = match first.ty with TClass c when is_typeddict c -> Some first.ty | _ -> None in
  (* xs == [b] of a list[A] xs: the display is a list[A] too, as mypy types it from the context;
     so is a tuple's, t == ("a", None) *)
  let list_expected = match first.ty with TList (TClass _ | TUnion _ | TTuple _) | TTuple _ when not (dynamic_now ()) -> Some first.ty | _ -> None in
  let xs = first :: List.map (fun (x : A.expr) ->
      match (x.desc, expected, list_expected) with
      | A.Dict _, Some _, _ -> as_bound (check_expr fs ?expected x)
      | A.List _, _, Some (TList _) | A.Tuple _, _, Some (TTuple _) -> as_bound (check_expr fs ?expected:list_expected x)
      | _ -> as_bound (check_any fs x)) cs in
  if List.length ops > 1 && List.exists may_be_none xs && List.for_all (is_quiet fs) (List.tl (List.rev cs)) then
    (* a < b < c of dynamic code's that may be None, b read twice: a < b and b < c *)
    let pairs = List.mapi (fun i (op, c) -> A.mk (A.Compare ((if i = 0 then a else List.nth cs (i - 1)), [ op ], [ c ])) loc) (List.combine ops cs) in
    check_expr fs (A.mk (A.BoolOp (A.And, pairs)) loc)
  else
  let xs = none_ordered ops xs in
  let text = match ops with [ A.Lt ] -> Some "<" | [ A.LtE ] -> Some "<=" | [ A.Gt ] -> Some ">" | [ A.GtE ] -> Some ">=" | _ -> None in
  (match text, xs with
   | Some s, [ a; b ] ->
     let text = Printf.sprintf "'%s' not supported between instances of '%s' and '%s'" s in
     none_checked fs loc ~texts:(fun wa wb -> (text "NoneType" wb, text wa "NoneType", text "NoneType" "NoneType")) a b
   | _ -> fun k -> match xs with a :: b :: _ -> k a b | _ -> assert false) @@ fun a b ->
  let xs = a :: b :: List.tl (List.tl xs) in
  (* a tuple[T, ...] compared with a fixed tuple of Ts: both tuple[T, ...]s, as mypy compares them *)
  let xs = match (ops, xs) with
    | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) ], [ ({ ty = TTupleOf _; _ } as x); ({ ty = TTuple _; _ } as y) ] ->
      [ x; tuple_of_operand loc x.ty y ]
    | [ (A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE) ], [ ({ ty = TTuple _; _ } as x); ({ ty = TTupleOf _; _ } as y) ] ->
      [ tuple_of_operand loc y.ty x; y ]
    | _ -> xs in
  (* `p = P()`, then p == None: the optional asked *)
  let xs = match (ops, xs) with
    | [ (A.Eq | A.NotEq) ], [ x; y ] when y.ty = TNone && assigned_read fs x <> None -> [ whole x; y ]
    | [ (A.Eq | A.NotEq) ], [ x; y ] when x.ty = TNone && assigned_read fs y <> None -> [ x; whole y ]
    | _ -> xs in
  compare_checked fs loc ops xs

let check_in_ fs loc op (a : A.expr) (c : A.expr) (x : expr) (c' : expr) =
  (* dynamic code compares the Anys of a list or a tuple *)
  let c' = match c'.ty with
    | TList TAny | TTupleOf TAny when dynamic_now () -> to_any c.loc c'
    | TList _ when dyn_any [ x ] && dyn_boxable [ c' ] -> to_any c.loc c'
    | TTuple (_ :: _) when dyn_boxable [ x; c' ] -> to_any c.loc c'
    | TList e | TTupleOf e when dynamic_now () && not (eq_comparable e) && dyn_boxable [ x; c' ] -> to_any c.loc c'
    | TBytes | TByteArray when (dynamic_now () || mixed_now ()) && dyn_any [ x ] -> to_any c.loc c'
    | _ -> c' in
  (* (what is no str is the TypeError of `in`, not of a conversion) *)
  let x = if c'.ty = TStr && dynamic_now () && dyn_any [ x ] then dyn "builtin:in_left" TStr a.loc [ as_bound x ] else x in
  if dyn_any [ c' ] then dyn (if op = A.NotIn then "notcontains" else "contains") TBool loc [ as_bound x; c' ] else
  let () = if Dunders.find c'.ty "__contains__" <> None then begin
    let cls = match c'.ty with TClass k -> k | _ -> assert false in
    let has = dunder_of fs loc c' cls "__contains__" [ (a.loc, x) ] ~order:[ 1; 0 ] in
    if has.ty <> TBool then error loc "__contains__ of %s must be annotated -> bool" cls.cname;
    raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
  end in
  let () = no_any c' "testing membership in it" in
  (match c'.ty with
   | TTuple [] ->
     (* x in (): never, whatever x is (its type is not read) *)
     if not (plain_read x) then error a.loc "`in ()` is supported with a name, a field or a literal yet";
     raise (Flag_in (mk (Bool (op = A.NotIn)) TBool loc))
   | _ -> ());
  (match c'.ty with
   | TEnum en when is_flag en ->
     (* a Flag value holds another when it has all its bits *)
     let x = expect_ty a.loc ~target:c'.ty x in
     let has = call_rt_ (runtime ~allocates:nothing (CFunc "enum_contains_")) TBool loc [ c'; x ] [ 1; 0 ] in
     raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
   | TBytes | TByteArray ->
     raise (Flag_in (Bytes_check.contains loc ~negated:(op = A.NotIn) c' (as_bound (widen x))))
   | TArray t -> raise (Flag_in (Array_check.contains loc ~negated:(op = A.NotIn) c' t (as_bound (widen x))))
   | _ -> ());
  (* (k, v) in d.items(): the entry of k looked up, its value compared *)
  (match c'.ty with
   | TDictView (VItems, k, v) when (match x.ty with TTuple [ a; b ] -> equal_ty a k && equal_ty b v | _ -> false) ->
     let has = call_rt_ (method_fact ~allocates:nothing ~writes:false ~fails:true "contains") TBool loc [ c'; x ] [ 1; 0 ] in
     raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
   | _ -> ());
  (* k in d.keys() is k in d; a values or items view is searched as the list of its elements *)
  let c' = match c'.ty with
    | TDictView (VKeys, k, v) -> call_rt (method_fact ~allocates:nothing ~writes:false ~fails:false "mapping") (TDict (k, v)) c'.loc [ c' ]
    | TDictView _ -> view_list c'
    | _ -> c' in
  let elt = match c'.ty with
    | TDict (k, _) -> k
    | TSet t | TFrozenSet t | TList t | TTupleOf t -> t
    | TStr -> TStr
    | TTuple (t :: rest) when List.for_all (equal_ty t) rest -> t   (* a fixed tuple of one type *)
    | TTuple _ as t -> error c.loc "`in` on a %s is not supported yet: only on a tuple whose items are all of one type" (ty_name t)
    | t when Dunders.host_container t <> None ->
      (* a host container: its items in turn, x and then the container evaluated first *)
      let _, _, at = Option.get (Dunders.host_container t) in
      let object_ = match at.msig.ret with TClass _ | TOptional _ -> true | _ -> false in
      (match x.ty with
       | TClass _ | TOptional _ | TNone -> ()
       | u when object_ -> error loc "comparing %s and %s is not supported" (ty_name u) (ty_name at.msig.ret)
       | _ -> ());
      let x = if object_ then x else expect_read a.loc ~target:at.msig.ret x in
      let hold name (v : expr) =
        Hashtbl.replace fs.local_names name ();
        mk_stmt (Assign (declare_var fs loc name v.ty, v)) loc in
      let sought = Hidden.host_sought loc and held = Hidden.taken loc in
      (* (None itself is no value to hold) *)
      let first = match x with
        | { e = None_; _ } -> []
        | { ty = TNone; _ } -> [ mk_stmt (ExprStmt x) loc ]
        | _ -> [ hold sought x ] in
      let first = first @ [ hold held c' ] in
      let item = a_name Hidden.elt loc in
      let object_ = object_ && not (compared_by_eq at.msig.ret) in
      let same = if x.ty = TNone then a_cmp item A.Is (A.mk (A.Constant A.None_) loc) loc
        else a_cmp item (if object_ then A.Is else A.Eq) (a_name sought loc) loc in
      let has = comp_of fs loc `Any [ same ] [ { A.target = item; iter = a_name held loc; ifs = [] } ] in
      let has = match has.e with Comp (pre, r) -> { has with e = Comp (first @ pre, r) } | _ -> assert false in
      raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
    | t when Dunders.find t "__iter__" <> None ->
      error c.loc "`in` on a %s without a __contains__ is not supported yet (CPython would iterate it): define __contains__" (ty_name t)
    | t -> error c.loc "`in` on a %s is not supported" (ty_name t) in
  if elt = TAny then
    error c.loc "`in` on a %s is not supported: its Any values must be narrowed before they are compared" (ty_name c'.ty);
  let c' = as_seq c' in
  let in_fixed_tuple = match c'.ty with TTuple _ -> true | _ -> false in
  if in_fixed_tuple && u64_as_int x && fixed_int_of x = Some U64 then
    error c.loc "`in` on a tuple with a u64 is not supported yet: compare int(x)";
  (* 3 in xs, of objects whose class's __eq__ answers for an int: each asked, in turn *)
  (match c'.ty with
   | (TList _ | TTuple _ | TTupleOf _) when eq_apart elt x.ty && eq_asks ~ne:false elt x.ty <> None ->
     let hold name (v : expr) =
       Hashtbl.replace fs.local_names name ();
       mk_stmt (Assign (declare_var fs loc name v.ty, v)) loc in
     let sought = Hidden.host_sought loc and held = Hidden.taken loc in
     let first = [ hold sought x ] in
     let first = first @ [ hold held c' ] in
     let item = a_name Hidden.elt loc in
     let has = comp_of fs loc `Any [ a_cmp item A.Eq (a_name sought loc) loc ] [ { A.target = item; iter = a_name held loc; ifs = [] } ] in
     let has = match has.e with Comp (pre, r) -> { has with e = Comp (first @ pre, r) } | _ -> assert false in
     raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
   | _ -> ());
  let x = expect_read a.loc ~target:elt x in
  let memo_key = match x.e with Local v -> v.vname = Syntax.Memo.key | _ -> false in
  if compared_by_eq elt && not memo_key && not (hashable_decl elt && (match c'.ty with TSet _ | TFrozenSet _ | TDict _ -> true | _ -> false)) then begin
    (* compared by __eq__, as CPython does *)
    (match c'.ty with
     | TList _ | TTuple _ | TTupleOf _ -> ()
     | t -> error c.loc "`in` on a %s of objects compared by __eq__ is not supported yet (on a list it is)" (ty_name t));
    comparing elt (fun () -> error c.loc "`in` on a %s is not supported yet: an element's field cannot be compared as CPython does" (ty_name c'.ty));
    let has =
      if own_eq elt then call_rt_ (runtime ~allocates:nothing ~fails:true ~level:Heap (CFunc "snakehead::py_contains")) TBool loc [ c'; x ] [ 1; 0 ]
      else call_rt_ (runtime ~allocates:nothing (CFunc "snakehead::py_contains")) TBool loc [ c'; x ] [ 1; 0 ] in
    raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
  end;
  compared_by_identity elt (fun () ->
      error c.loc "`in` on a %s is not supported yet: a class below the elements' defines __eq__, which would compare them" (ty_name c'.ty));
  if in_fixed_tuple && not (u64_as_int (expect_read a.loc ~target:elt x)) then begin
    (* x in (a, b): compared with each item by ==, as CPython's tuple containment does *)
    let has = call_rt_ (runtime ~allocates:nothing (CFunc "snakehead::py_contains")) TBool loc [ c'; x ] [ 1; 0 ] in
    raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
  end;
  if u64_as_int x then begin
    (* m in xs: a u64 compared by its value; above 2**63 - 1 no int equals it *)
    let has = call_rt_ (runtime ~allocates:nothing ~level:Pure (CFunc "snakehead::contains_u64")) TBool loc [ c'; unwiden x ] [ 1; 0 ] in
    raise (Flag_in (if op = A.NotIn then mk (Not has) TBool loc else has))
  end;
  (* x is evaluated first *)
  call_builtin_ (Contains (op = A.NotIn)) TBool loc [ c'; x ] [ 1; 0 ]

(* x of `x := e`, for what reads its operand again; any other operand itself *)
let walrus_name (e : A.expr) = match e.desc with A.NamedExpr (t, _) -> t | _ -> e

(* `x in (a, b)` of constants: `x == a or x == b`, which narrows a Literal (`not in`: `x != a
   and x != b`); x read again for each, so it must be a name or a field path from one
   (`self.cfg.mode`). *)
let in_tuple fs loc op (a : A.expr) (elts : A.expr list) =
  let rec path (e : A.expr) = match e.desc with A.Name _ -> true | A.Attribute (b, _) -> path b | _ -> false in
  if not (path (walrus_name a)) then error a.loc "`in` on a tuple is supported with a name or a field (x in (1, 2)) yet";
  List.iter (fun (x : A.expr) ->
      match x.desc with
      | A.Constant (A.Int _ | A.Str _ | A.Bytes _ | A.Bool _) | A.UnaryOp (A.USub, { desc = A.Constant (A.Int _); _ }) | A.Attribute ({ desc = A.Name _; _ }, _) -> ()
      | _ -> error x.loc "`in` on a tuple is supported with constants (x in (1, 2), x in (Color.RED,)) yet") elts;
  let cmp = if op = A.In then A.Eq else A.NotEq in
  let tests = List.mapi (fun i (x : A.expr) -> A.mk (A.Compare ((if i = 0 then a else walrus_name a), [ cmp ], [ x ])) x.loc) elts in
  check_expr fs (A.mk (A.BoolOp ((if op = A.In then A.Or else A.And), tests)) loc)

(* Whether a field in a tuple `x in (o.f, 1)` may be the same as x and not equal to it: a nan, or an object of a class with an
   __eq__ of its own. CPython asks for the same object first, as in every container *)
let same_before_equal fs (e : A.expr) =
  let rec may t = match t with
    | TFloat | TFixed F32 | TAny -> true
    | TOptional t | TMaybe t -> may t
    | TUnion ts -> List.exists may ts
    | t -> own_eq t in
  match e.desc with
  | A.Attribute _ -> may (check_expr fs e).ty
  | A.Constant _ | A.UnaryOp (_, { desc = A.Constant _; _ }) -> false
  | _ -> dynamic_now ()

(* x in c, x not in c *)
let check_in fs loc op (a : A.expr) (c : A.expr) =
  match c.desc with
  | A.Tuple (_ :: _ as elts) when (not (dynamic_now ()) || (match a.desc with A.Name _ | A.Attribute _ -> true | _ -> false)) && not (List.exists (same_before_equal fs) elts) ->
    in_tuple fs loc op a elts
  | _ when (match a.desc with A.Constant (A.Str _) -> true | _ -> false)
           && (match (check_expr fs c).ty with TClass k -> is_typeddict k | _ -> false) ->
    (* "k" in d of a TypedDict: always true for a required key *)
    let d = check_expr fs c in
    let k = match d.ty with TClass k -> k | _ -> assert false in
    let f, i = td_key k a in
    let has =
      if td_required k f.fname then begin
        td_simple d "`in`";
        mk (Bool true) TBool loc
      end
      else call_rt (td_fact ~level:Pure "snakehead::has_key") TBool loc [ d; mk (Int (Int64.of_int i)) TInt loc ] in
    if op = A.NotIn then mk (Not has) TBool loc else has
  | _ ->
  let x = check_expr fs a in
  let c' = enum_class_value fs (settle (Raises "argument of type 'NoneType' is not a container or iterable") (check_expr fs c)) in
  let c' = beside_any fs x c c' in
  let holds_none = match c'.ty with
    | TDict (t, _) | TDictView (VKeys, t, _) | TDictView (VValues, _, t) | TSet t | TFrozenSet t | TList t | TTupleOf t | TTuple (t :: _) -> takes_none t
    | TDictView _ -> false
    | _ -> true in
  if maybe_none x && c'.ty = TStr then
    raise (Flag_in (check_in_ fs loc op a c (settle (Raises "'in <string>' requires string as left operand, not NoneType") x) c'));
  if maybe_none x && not holds_none then begin
    (* None is in no container of Ts: `x is not None and x in c` *)
    let none is l = a_cmp l (if is then A.Is else A.IsNot) (A.mk (A.Constant A.None_) loc) loc in
    let test (l : A.expr) =
      let has = A.mk (A.Compare (l, [ op ], [ c ])) loc in
      check_expr fs (A.mk (if op = A.NotIn then A.BoolOp (A.Or, [ none true l; has ]) else A.BoolOp (A.And, [ none false l; has ])) loc) in
    raise (Flag_in (match a.desc with
        | A.Name (n, _) when lookup_local fs n <> None -> test a
        | _ ->
          let v = new_var (Hidden.part "member" a.loc) x.ty in
          Hashtbl.replace fs.vars v.vname v;
          let first = mk_stmt (Assign (v, x)) a.loc in
          let has = test (A.mk (A.Name (v.vname, A.Made)) a.loc) in
          let r = new_var (Hidden.part "member_result" a.loc) TBool in
          mk (Comp ([ first; mk_stmt (Assign (r, has)) loc ], r)) TBool loc))
  end;
  check_in_ fs loc op a c x c'

let check_compare_ fs loc (a : A.expr) ops (cs : A.expr list) =
  match (ops, cs) with
  | [ ((A.Is | A.IsNot) as op) ], [ { desc = A.Constant A.None_; _ } ] ->
    let x = check_expr fs a in
    (* a value narrowed already (`a.next = b`, then `if a.next is not None`) is tested as itself,
       as mypy does *)
    let x = match x.e with
      | NotNone (({ e = Field _ | Local _; _ } as y), _) | UnionGet (({ e = Field _ | Local _; _ } as y), _) -> y
      | Call (Builtin { bk = AnyGet _; _ }, [ y ], _) -> y   (* an Any narrowed already: the box *)
      | NarrowedAs (({ e = Field _ | Local _; _ } as y), _, None, _) -> y
      | Local ({ vty = TMaybe t; _ }) -> { x with ty = or_none t }
      | Local v when (match v.vty with TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false) ->
        { x with ty = v.vty }
      (* (x := e) of an e narrowed already (`(node := node.next) is not None` after such a test of
         node.next): x itself *)
      | Comp (({ s = Assign (_, given); _ } :: _) as b, _)
        when (let none = function TOptional _ -> true | TUnion ts -> List.mem TNone ts | _ -> false in
              (match walrus_var x with Some v -> none v.vty | None -> false)
              && (match given.e with NotNone _ | UnionGet _ | NarrowedAs _ -> true | Local v -> none v.vty | _ -> false)) ->
        let v = Option.get (walrus_var x) in
        { x with e = Comp (b, v); ty = v.vty }
      | _ -> x in
    (match x.ty with
     | TOptional _ | TNone | TAny -> ()
     | TUnion ts when List.mem TNone ts -> ()
     (* an inference run types a call by the instance's own result (`b = to_base(Sub())` is a
        Sub) where the written signature joins every call's (Sub | None, with to_base(None)):
        the final check, on the written hints, says whether it is never None *)
     | _ when !Implicit.active -> ()
     | _ when dynamic_now () -> ()
     | _ -> error loc "this value is never None");
    mk (IsNone ((match x.ty with TUnion ts when dynamic_now () && not (List.mem TNone ts) -> to_any loc x | TOptional _ | TNone | TAny | TUnion _ -> x | _ when dynamic_now () -> to_any loc x | _ -> x), op = A.Is)) TBool loc
  | [ ((A.In | A.NotIn) as op) ], [ c ] -> check_in fs loc op a c
  | [ (A.Is | A.IsNot | A.Eq | A.NotEq) as op ], [ c ] when is_type_operand fs a || is_type_operand fs c ->
    (* type(x) is C: descriptors compared (a class has no metaclass: == is `is`) *)
    let x = type_value fs a and y = type_value fs c in
    if x.ty = TAny || y.ty = TAny then
      (* dynamic code: a type object as an Any, compared as CPython compares them *)
      dyn (dyn_cmpop op) TBool loc [ to_any x.loc x; to_any y.loc y ]
    else
    (* each instance of a generic class is a class of its own when compiled (a C++ class
       template's instance, or a constrained class's combination): CPython has one class (
       owner; SPEC.md 8.1) *)
    let generic = function
      | TType (TClass k | TOptional (TClass k)) -> if (generic_of k).tparams <> [] then Some (generic_of k) else None
      | _ -> None in
    (match (generic x.ty, generic y.ty) with
     | Some k, _ | None, Some k ->
       Syntax.Diag.warn Syntax.Diag.May_diff loc
         ~hint:"compare type(x).__name__, the same for every instance, where only the class matters"
         "type() of an object of the generic class %s is the class of its type arguments (%s[int] and %s[float] are two classes when compiled), so objects made with different type arguments do not have the same type() as they do in CPython"
         k.cname k.cname k.cname
     | None, None -> ());
    mk (Compare ((match op with A.Is | A.Eq -> A.Eq | _ -> A.NotEq), x, y)) TBool loc
  | _ -> check_chain fs loc a ops cs

(* Two reads of the same local or field (of the same object read the same way). *)
let rec same_place (a : expr) (b : expr) =
  match (a.e, b.e) with
  | Local v, Local w -> v == w
  | Self, Self -> true
  | Field (x, _, f), Field (y, _, g) -> f == g && same_place x y
  | _ -> false

let check_compare fs loc (a : A.expr) ops (cs : A.expr list) =
  let x = try check_compare_ fs loc a ops cs with Flag_in x -> x in
  match x.e with
  | Compare ((A.Eq | A.NotEq | A.Is | A.IsNot) as op, { e = EnumMember (en, k); _ }, { e = EnumMember (en', k'); _ }) when en == en' ->
    (* two members of one Enum (Color.RED == Color.RED): a constant, where the C++ comparison of
       two enumerators is a tautology the C++ compiler warns of (-Wtautological-compare) *)
    mk (Bool ((k = k') = (op = A.Eq || op = A.Is))) TBool loc
  | Compare ((A.Eq | A.NotEq | A.Is | A.IsNot) as op, a, b)
    when (match a.ty with
        | TEnum _ -> true
        (* an object compared by identity (no __eq__ of its own, a dataclass(eq=False)) *)
        | TClass c -> find_method c "__eq__" = None && not (has_gen_eq c)
        | _ -> false) && same_place a b ->
    (* c == c, self.c == self.c of an Enum value or an object compared by identity: the same (a
       C++ self-comparison, -Wtautological-compare); reading a local or a field runs no code *)
    mk (Bool (op = A.Eq || op = A.Is)) TBool loc
  | _ -> x

(* A class of stdlib/ whose objects sort by a key (pathlib's paths, by their parts): sorted() and
   sort() without one take its method _snk_sort_key, the order its __lt__ has *)
let own_sort_key loc (t : ty) (kws : A.keyword list) =
  match t with
  | TClass c when not (List.exists (fun (k : A.keyword) -> k.arg = Some "key") kws) && find_method c "_snk_sort_key" <> None ->
    let at desc = A.mk desc loc in
    let x = { A.name = Hidden.key; annotation = None; aloc = loc } in
    let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    { A.arg = Some "key"; kloc = loc;
      value = at (A.Lambda (args, at (A.Call (at (A.Attribute (at (A.Name (Hidden.key, A.Made)), "_snk_sort_key")), [], [])))) } :: kws
  | _ -> kws

(* The same of a type parameter bound by Ordered, which may stand for such a class (Ordered_args
   takes the function out again where the program gives it none) *)
let sorted_by_method (t : ty) =
  object_order t || (match t with TVar n -> bound_of n = Some TOrdered | _ -> false)

let order_fn fs (loc : A.loc) (t : ty) op = check_expr fs ~expected:(TFunc ([ t; t ], TBool)) (order_lambda loc op)

(* The argument of list() and sorted(): of an object of the program's with an __iter__ and a __len__, CPython takes the
   iterator and then asks for the length, to make room *)
let sized fs (e : A.expr) =
  let asks (t : ty) = match t with
    | TClass c when not (Dunders.trusted c) ->
      let own n = match find_method c n with Some m -> m.mcls.chost = None && not (Dunders.trusted m.mcls) | None -> false in
      own "__iter__" && own "__len__"
    | _ -> false in
  if Dunders.may_iterate ~builtin:(builtin_name fs) e && asks (check_expr fs e).ty then
    A.mk (A.Call (A.mk (A.Name (Hidden.builtin "iter and len", A.Made)) e.loc, [ e ], [])) e.loc
  else e

let bound_method_key fs n (b : A.expr) m =
  (* (self is neither a local nor a module's name) *)
  (lookup_local fs n <> None || (match global_of fs n with Some (GVar _) -> true | Some _ -> false | None -> fs.self_cls <> None && n = "self"))
  && (match (check_expr fs b).ty with
      | TDict _ -> m = "get"
      | TStr -> List.mem m [ "count"; "index"; "find"; "rindex"; "rfind" ]
      | TList _ | TTupleOf _ -> List.mem m [ "count"; "index" ]
      | TClass c -> find_method c m <> None
      | _ -> false)

(* key=f of sort(), sorted(), min() and max(): a function of one element. A lambda learns its
   parameter's type from the elements. *)
let key_fn fs (elt : ty) (k : A.expr) =
  let builtin = builtin_name fs in
  (* key=len, key=str.lower and the like: the lambda calling it *)
  let lambda body =
    let x = { A.name = Hidden.key; annotation = None; aloc = k.loc } in
    let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    A.mk (A.Lambda (args, body (A.mk (A.Name (Hidden.key, A.Made)) k.loc))) k.loc in
  let k = match k.desc with
    | A.Name (n, _) when builtin n && List.mem n [ "len"; "abs"; "str"; "int"; "float"; "ord"; "repr" ] ->
      lambda (fun x -> A.mk (A.Call (k, [ x ], [])) k.loc)
    | A.Attribute ({ desc = A.Name ("str", _); _ }, m) when builtin "str" ->
      lambda (fun x -> A.mk (A.Call (A.mk (A.Attribute (x, m)) k.loc, [], [])) k.loc)
    (* key=d.get, key=s.count, key=self.score: a method of an object that a name holds *)
    | A.Attribute ({ desc = A.Name (n, _); _ } as b, m) when bound_method_key fs n b m ->
      lambda (fun x -> A.mk (A.Call (k, [ x ], [])) k.loc)
    | _ -> k in
  let x = match k.desc with
    | A.Lambda (_, body) ->
      (* a key (or an item of a tuple of them) of a type `T | Any` (Hir.TMaybe) *)
      let use = Raises "'<' not supported between instances of 'NoneType' and '%T'" in
      let uses = (body, use) :: (match body.desc with A.Tuple xs -> List.map (fun x -> (x, use)) xs | _ -> []) in
      settling uses (fun () -> check_expr fs ~expected:(TFunc ([ elt ], TVar "K'")) k)
    | _ -> callable_wanted fs ~expected:(TFunc ([ elt ], TVar "K'")) (check_expr fs k) in
  match x.ty with
  | TFunc ([ p ], r) when equal_ty p elt ->
    if not (key_comparable r) then error k.loc "a key of type %s is not supported yet (ints, floats, strs, bools and tuples of those are)" (ty_name r);
    x
  | t -> error k.loc "key= must be a function of one %s (this is %s)" (ty_name elt) (ty_name t)

(* reverse=True of sort() and sorted(): a constant *)
let sort_reverse fs loc (kws : A.keyword list) =
  match kws with
  | [] -> mk (Bool false) TBool loc
  | [ { arg = Some "reverse"; value = { desc = A.Constant (A.Bool b); _ }; _ } ] -> mk (Bool b) TBool loc
  | [ { arg = Some "reverse"; value; _ } ] -> expect_ty value.loc ~target:TBool (check_expr fs value)
  | _ -> error loc "sorting takes only reverse=... here"

(* key= and reverse= of sort() and sorted(): the key, reverse, and their evaluation order (as
   the parameters 1 and 2 of the runtime function, in source order) *)
let sort_kws fs loc elt (kws : A.keyword list) =
  let key = ref None and reverse = ref None and order = ref [] in
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | Some "key" -> key := Some (key_fn fs elt k.value); order := !order @ [ 1 ]
      | Some "reverse" -> reverse := Some (sort_reverse fs loc [ k ]); order := !order @ [ 2 ]
      | _ -> error k.kloc "sorting takes only key=... and reverse=... here") kws;
  let reverse = match !reverse with Some r -> r | None -> order := !order @ [ 2 ]; mk (Bool false) TBool loc in
  (!key, reverse, !order)

let rec sorted_of fs loc (args : A.expr list) (kws : A.keyword list) =
  let items (x : expr) = match x.ty with
    | TStr -> items_taken fs x
    (* (a set's own order shows among items that a key makes equal; without a key those are the same) *)
    | TSet t | TFrozenSet t when set_sortable t && kws <> [] && List.for_all (fun (k : A.keyword) -> k.arg = Some "reverse") kws ->
      call_builtin Sorted (TList t) loc [ x ]
    | _ -> as_seq_keys x in
  match List.map items (simple_args fs loc "sorted" args [] 1) with
  | [ { ty = TSet (TEnum en) | TFrozenSet (TEnum en); _ } ] -> error loc "sorting %s members is not supported: an Enum has no order" en.ename
  | [ ({ ty = TSet t | TFrozenSet t; _ } as x) ] when set_sortable t ->
    if kws <> [] then error loc "sorted() of a set takes no keyword arguments yet";
    call_builtin Sorted (TList t) loc [ x ]
  | [ ({ ty = TList t; _ } as x) ] when List.exists (fun (k : A.keyword) -> k.arg = Some "key") (own_sort_key loc t kws) ->
    let key, reverse, order = sort_kws fs loc t (own_sort_key loc t kws) in
    call_rt_ (runtime ~fails:true ~allocates:(Some "allocates a list") (CFunc "snakehead::sorted_by")) (TList t) loc [ x; Option.get key; reverse ] (0 :: order)
  | [ ({ ty = TList t; _ } as x) ] when sorted_by_method t ->
    let less = order_fn fs loc t A.Lt in
    call_rt (key_runtime "snakehead::sorted_less") (TList t) loc [ x; less; sort_reverse fs loc kws ]
  | [ ({ ty = TList t; _ } as x) ] when sortable t ->
    call_rt (runtime ~allocates:(Some "allocates a list") (CFunc "snakehead::sorted")) (TList t) loc [ x; sort_reverse fs loc kws ]
  | [ { ty = TList t; _ } ] when value_ordered t -> sorted_of fs loc args (value_key loc :: kws)
  | [ x ] -> error loc "sorted() of a %s is not supported yet" (ty_name x.ty)
  | _ -> assert false

let builtin_sorted fs loc (args : A.expr list) (kws : A.keyword list) =
  match List.map (sized fs) args with
  | [ a ] when kws <> [] -> taken_after fs loc a (List.map (fun (k : A.keyword) -> k.value) kws) (fun a -> sorted_of fs loc [ a ] kws)
  | args -> sorted_of fs loc (List.map (as_list_arg fs) args) kws

let objects_min_max fs loc which t (xs : expr) default =
  let first = order_fn fs loc t (if which = "min" then A.Lt else A.Gt) in
  call_rt (key_runtime ("snakehead::list_" ^ which ^ "_less")) t loc (xs :: first :: default)

(* min() and max() with key= or default=, over one iterable or several arguments *)
let min_max_kws fs loc which (args : A.expr list) (kws : A.keyword list) =
  let key = ref None and default = ref None in
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | Some "key" -> key := Some k
      | Some "default" -> default := Some k
      | _ -> error k.kloc "%s() takes only key=... and default=... as keywords" which) kws;
  (* evaluated in source order: the arguments, then the keywords as written *)
  let kw_order = List.filter_map (fun (k : A.keyword) -> k.arg) kws in
  match args with
  | [ a ] -> (
    (match (a.desc, !key) with
     | A.Comp (`Gen, _, _), Some _ ->
       error a.loc "%s() of a generator expression with key= is not supported yet: CPython calls the key between the elements (pass a list comprehension)" which
     | _ -> ());
    taken_after fs loc a (List.map (fun (k : A.keyword) -> k.value) kws) @@ fun a ->
    let xs = check_expr fs a in
    let xs = match xs.ty with
      | TDict _ | TDictView _ -> as_seq_keys xs
      | TStr -> items_taken fs xs
      | _ -> as_seq xs in
    let t = match xs.ty with TList t -> t | t -> error a.loc "%s() of a %s is not supported yet" which (ty_name t) in
    let key_x = Option.map (fun (k : A.keyword) -> key_fn fs t k.value) !key in
    let default_x, ty = match !default with
      | None -> (None, t)
      | Some k -> (
        match k.value.desc with
        | A.Constant A.None_ when is_reference t -> (Some (mk None_ TNone k.value.loc), TOptional t)
        | _ ->
          let d = check_expr fs ~expected:t k.value in
          (Some (expect_ty k.value.loc ~target:t d), t)) in
    let pos name = match List.find_index (( = ) name) kw_order with Some i -> i | None -> 0 in
    match (key_x, default_x) with
    | None, None -> assert false
    | None, Some d when sorted_by_method t && equal_ty ty t -> objects_min_max fs loc which t xs [ d ]
    | None, Some d ->
      if not (sortable t) then error a.loc "%s() of a list[%s] is not supported yet" which (ty_name t);
      call_rt (runtime ~allocates:nothing (CFunc ("snakehead::list_" ^ which ^ "_or"))) ty loc [ xs; d ]
    | Some kx, None -> call_rt (key_runtime ("snakehead::list_" ^ which ^ "_by")) ty loc [ xs; kx ]
    | Some kx, Some d ->
      let order = if pos "key" < pos "default" then [ 0; 1; 2 ] else [ 0; 2; 1 ] in
      call_rt_ (key_runtime ("snakehead::list_" ^ which ^ "_by")) ty loc [ xs; kx; d ] order)
  | _ :: _ :: _ -> (
    if !default <> None then error loc "%s() with several arguments takes no default= (CPython raises TypeError)" which;
    let xs = List.map (check_expr fs) args in
    let t = (List.hd xs).ty in
    List.iter (fun (x : expr) -> if not (equal_ty x.ty t) then
                  error x.loc "%s() mixing %s and %s: CPython gives either type back" which (ty_name t) (ty_name x.ty)) xs;
    match !key with
    | Some k ->
      let kx = key_fn fs t k.value in
      let n = List.length xs in
      (* the key is the runtime function's first parameter, evaluated after the arguments *)
      call_rt_ (key_runtime ("snakehead::" ^ which ^ "_by")) t loc (kx :: xs) (List.init n (fun i -> i + 1) @ [ 0 ])
    | None -> assert false)
  | _ -> error loc "%s() needs arguments" which

(* min() and max() without keywords: of one list, or of several values *)
let builtin_min_max fs loc which (args : A.expr list) =
  let xs = match args with
    | [ a ] -> let x = check_expr fs (as_list_arg fs a) in [ (if x.ty = TStr then items_taken fs x else as_seq_keys x) ]
    | _ -> List.map (fun a -> check_expr fs a) args in   (* each argument kept as it is: max(t, u) gives t or u *)
  List.iter (fun x -> no_any x (Printf.sprintf "passing it to %s()" which)) xs;
  match xs with
  | [ ({ ty = TList t; _ } as x) ] when sorted_by_method t -> objects_min_max fs loc which t x []
  | first :: _ :: _ when sorted_by_method first.ty && List.for_all (fun (x : expr) -> equal_ty x.ty first.ty) xs ->
    (* min(a, b) as min([a, b]) *)
    objects_min_max fs loc which first.ty (mk (ListLit xs) (TList first.ty) loc) []
  | [ ({ ty = TList t; _ } as x) ] when sortable t ->
    call_rt (runtime ~allocates:nothing ~fails:true (CFunc ("snakehead::list_" ^ which))) t loc [ x ]
  | [ { ty = TList t; _ } ] when value_ordered t -> min_max_kws fs loc which args [ value_key loc ]
  | [ x ] -> error loc "%s() of a %s is not supported yet" which (ty_name x.ty)
  | [] -> error loc "%s() needs arguments" which
  | first :: _ when (match first.ty with TList _ | TTupleOf _ -> sortable first.ty | _ -> false) ->
    (* max(a, b) of lists: the first that compares greatest, as CPython walks them (T deduced) *)
    List.iter (fun (x : expr) -> if not (equal_ty x.ty first.ty) then
                  error x.loc "%s() mixing %s and %s is not supported" which (ty_name first.ty) (ty_name x.ty)) xs;
    let f = runtime ~allocates:nothing (CFunc ("snakehead::" ^ which ^ "_of")) in
    List.fold_left (fun acc x -> call_rt f first.ty loc [ acc; x ]) first (List.tl xs)
  | first :: _ when List.exists (fun x -> fixed_int_of x <> None) xs ->
    (* max(u8(200), u8(100)) is a u8: CPython gives the argument itself back *)
    let xs = List.map unwiden xs in
    let first = List.hd xs in
    List.iter (fun (x : expr) -> if not (equal_ty x.ty first.ty) then
                  error x.loc "%s() mixing %s and %s: CPython gives either object back, so convert one" which (ty_name first.ty) (ty_name x.ty)) xs;
    let f = runtime ~allocates:nothing (CFunc ("snakehead::" ^ which ^ "_of")) in   (* T deduced: both are the fixed type *)
    List.fold_left (fun acc x -> call_rt f first.ty loc [ acc; x ]) first (List.tl xs)
  | first :: _ ->
    (* CPython keeps the argument itself: mixed int and float would give either type *)
    if not (List.mem first.ty [ TInt; TFloat; TStr ]) then error loc "%s() of %s values is not supported yet" which (ty_name first.ty);
    List.iter (fun (x : expr) -> if not (equal_ty x.ty first.ty) then
                  error x.loc "%s() mixing %s and %s: CPython gives either type back" which (ty_name first.ty) (ty_name x.ty)) xs;
    let f = runtime ~allocates:nothing (CFunc ("snakehead::" ^ which ^ "_of<" ^ (match first.ty with TInt -> "snakehead::Int" | TFloat -> "double" | _ -> "snakehead::str") ^ ">")) in
    List.fold_left (fun acc x -> call_rt f first.ty loc [ acc; x ]) first (List.tl xs)

let sum_by_adding fs loc (x : expr) (start : expr option) =
  let hidden k = Hidden.part ("sum_" ^ k) loc in
  let items = hidden "items" and acc = hidden "of" and item = hidden "item" in
  List.iter (fun h -> Hashtbl.replace fs.local_names h ()) [ items; acc; item ];
  let name n = a_name n loc in
  let add a b = A.mk (A.BinOp (a, A.Add, b)) loc in
  let hold n (v : expr) ty = mk_stmt (Assign (declare_var fs loc n ty, expect_ty loc ~target:ty v)) loc in
  let held = hold items x x.ty in
  let loop value = check_stmt fs { A.s = A.For (name item, name items, [ a_assign acc value loc ], []); sloc = loc } in
  match start with
  | Some s ->
    let first = hold acc s s.ty in
    let steps = loop (add (name acc) (name item)) in
    mk (Comp ((held :: first :: steps), Option.get (lookup_local fs acc))) s.ty loc
  | None ->
    (* sum(xs) begins with the int 0: that, where there is nothing to add *)
    let t = match x.ty with TList t -> t | _ -> assert false in
    let first = hold acc (mk None_ TNone loc) (Types.union_ty loc [ (loc, t); (loc, TNone) ]) in
    let zero = A.mk (A.Constant (A.Int "0")) loc in
    let is_first = a_cmp (name acc) A.Is (A.mk (A.Constant A.None_) loc) loc in
    let steps = loop (A.mk (A.IfExp (is_first, add zero (name item), add (name acc) (name item))) loc) in
    let ty = Types.union_ty loc [ (loc, t); (loc, TInt) ] in
    let sum = expect_ty loc ~target:ty (check_expr fs ~expected:ty (A.mk (A.IfExp (is_first, zero, name acc)) loc)) in
    let out, last = hold_hidden fs loc "sum" loc sum in
    mk (Comp ((held :: first :: steps) @ [ last ], out)) ty loc

let sum_of fs loc (args : A.expr list) =
  let one a = let x = check_expr fs a in match x.ty with TArray _ -> as_seq_keys x | _ -> as_seq x in
  let xs = match args with
    | [ a; s ] when s.A.desc = A.List [] -> let x = one a in [ x; (match x.ty with TList (TList _ as t) -> check_expr fs ~expected:t s | _ -> one s) ]
    | _ -> List.map one args in
  (* (Literals, and typing.NewType's, as the numbers they are) *)
  let xs = List.map (fun (x : expr) -> match x.ty with TList (TLiteral (b, _)) -> { x with ty = TList b } | _ -> x) xs in
  match xs with
  (* of objects, by their class's __add__ (and the first by its __radd__, of the int 0), or of lists: added in turn, as CPython does *)
  | ({ ty = TList (TClass _ | TList _); _ } as x) :: start when List.length start < 2 && not (start = [] && (match x.ty with TList (TList _) -> true | _ -> false)) ->
    sum_by_adding fs loc x (List.nth_opt start 0)
  | [ ({ ty = TList TInt; _ } as x) ] -> call_rt (runtime ~allocates:nothing (CFunc "snakehead::list_sum")) TInt loc [ x ]
  | [ ({ ty = TList TInt; _ } as x); ({ ty = TInt; _ } as s) ] -> call_rt (runtime ~allocates:nothing (CFunc "snakehead::list_sum")) TInt loc [ x; s ]
  | [ ({ ty = TList TFloat; _ } as x); ({ ty = TFloat; _ } as s) ] ->
    call_rt (runtime ~allocates:nothing (CFunc "snakehead::list_fsum")) TFloat loc [ x; s ]
  | [ { ty = TList TFloat; _ } ] | [ { ty = TList TFloat; _ }; _ ] ->
    (* SPEC.md 4.3 row 6 (b): CPython's answer for an empty list is the int start (0), which
       a float result cannot hold *)
    error loc "sum() of floats needs a float start: write sum(xs, 0.0) (of an empty list CPython gives back the int start, which a float cannot hold)"
  | [ x ] | [ x; _ ] -> error loc "sum() of a %s is not supported yet (of a list of ints or floats it is)" (ty_name x.ty)
  | _ -> error loc "sum() takes one or two arguments"

let builtin_sum fs loc (args : A.expr list) (kws : A.keyword list) =
  let args = match (args, kws) with
    | [ a ], [ { arg = Some "start"; value; _ } ] -> [ a; value ]
    | _, [] -> args
    | _ -> error loc "sum() takes only start=... as a keyword" in
  match args with
  | a :: rest -> taken_after fs loc a rest (fun a -> sum_of fs loc (a :: rest))
  | [] -> sum_of fs loc []

(* key=None of sort(), sorted(), min() and max(): no key, as CPython takes it *)
let no_none_key (kws : A.keyword list) =
  List.filter (fun (k : A.keyword) -> not (k.arg = Some "key" && (match k.value.desc with A.Constant A.None_ -> true | _ -> false))) kws

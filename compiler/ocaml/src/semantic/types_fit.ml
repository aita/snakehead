(* SPDX-License-Identifier: MIT *)
(* Types (Types): the value that an expression is where a type is expected (expect_ty): converted, its None ruled out,
   or an error; and the types that a call's arguments give its type parameters (unify). *)

module A = Syntax.Ast
open Hir
open Context
open Types_generics
open Types_keys
open Types_hints
open Types_protocols
open Types_dynamic

(* A partial type in [target] settled by [t] (its first use): recorded, and the run starts over. *)
let settle_part loc (target : ty) (t : ty) =
  let rec go (p : ty) (t : ty) =
    match (p, t) with
    | TVar n, t -> (
      match Hashtbl.find_opt Implicit.placeholders n with
      | Some (Implicit.PPartial (key, kind)) when not (Implicit.mentions_placeholder t) && t <> TNone ->
        (* (a list of `list[Any] | None` would be copied to become an Any, as a function that fills one with what it gives itself
           makes it do: a list of Anys) *)
        let nested = match t with TList TAny | TDict (_, TAny) | TTupleOf TAny -> mixed_now () | _ -> false in
        let t = if kind = "none" then if nested then TAny else union_ty loc [ (loc, t); (loc, TNone) ] else t in
        if runs_on () then begin
          (* (settled by an earlier use of this run: at what both are, as a common base class, not at the last one's type) *)
          let t = match Hashtbl.find_opt Implicit.settled_as key with
            | Some was -> (match Implicit.join was t with Some TAny | None -> t | Some j -> j)
            | None -> t in
          Hashtbl.replace Implicit.settled_as key t;
          Implicit.set_partial key (ty_name t); Implicit.settled_some := true; raise Implicit.Settled
        end;
        Implicit.set_partial key (ty_name t);
        Implicit.settled_fields key t;
        Implicit.changed key
      (* (a function whose types are inferred, by its key) *)
      | Some (Implicit.PPartial (key, kind)) when not (runs_on ()) && Implicit.function_key t <> None ->
        Implicit.set_partial key ((if kind = "none" then "@fn?:" else "@fn:") ^ Option.get (Implicit.function_key t)); raise Implicit.Restart
      | Some (Implicit.PPartial (key, kind)) when not (runs_on ()) && Implicit.nests key && Implicit.mentions_placeholder t && not (List.mem key (Implicit.waits_on t)) -> (
        match (match t with TList _ -> Some "@list" | TSet _ -> Some "@set" | TDict _ -> Some "@dict" | _ -> None) with
        | Some text -> Implicit.set_partial key (if kind = "none" then text ^ "?" else text); raise Implicit.Restart
        | None -> ())
      | _ -> ())
    | (TList a, TList b | TSet a, TSet b | TOptional a, TOptional b | TIter a, TIter b | TJob a, TJob b) -> go a b
    | TOptional a, b when b <> TNone -> go a b   (* (an Iterable[T] | None given an Iterable[str]) *)
    | TUnion [ a; TNone ], t when t <> TNone -> go a (match t with TUnion [ b; TNone ] -> b | b -> b)
    | TDict (a, b), TDict (c, d) -> go a c; go b d
    | TTuple xs, TTuple ys when List.length xs = List.length ys -> List.iter2 go xs ys
    | TClass { origin = Some g; targs = xs; _ }, TClass { origin = Some h; targs = ys; _ } when g == h -> List.iter2 go xs ys
    | _ -> () in
  go target t

let expect_placeholder (loc : A.loc) ~target (e : expr) : expr =
  let bind what (cur : ty option) (set : ty -> unit) =
    let t = match e.e with Widen x -> x.ty | _ -> e.ty in
    match cur with
    | None -> set t; e
    | Some c when equal_ty c t -> e
    (* (`return []` and a filled one elsewhere: the empty one's type is the other's) *)
    | Some c when not (runs_on ()) && Implicit.mentions_placeholder c <> Implicit.mentions_placeholder t && same_container c t ->
      if Implicit.mentions_placeholder c then (settle_part loc c t; set t) else settle_part loc t c;
      e
    | Some c -> (
      match Implicit.join c t with
      | Some j -> set j; e
      | None ->
        let fix = match (c, t) with
          | (TInt, TFloat) | (TFloat, TInt) -> ": int and float do not join (write a float literal, 0.0, or float(x))"
          | _ -> "" in
        error loc "cannot infer one type for %s: %s here, %s before%s; add a hint" what (ty_name t) (ty_name c) fix) in
  match target with
  | TVar n when Hashtbl.mem Implicit.placeholders n -> (
    match Hashtbl.find Implicit.placeholders n with
    | Implicit.PRet i -> bind ("the result of " ^ Implicit.short i.fkey) i.binding (fun t -> i.binding <- Some t)
    | Implicit.PYield i -> bind ("what " ^ Implicit.short i.fkey ^ " yields") i.yields (fun t -> i.yields <- Some t)
    | Implicit.PPartial _ -> settle_part loc target e.ty; e
    | Implicit.PFunc _ -> (match e.ty with TVar m when m <> n -> ignore (Implicit.grouped n m) | _ -> ()); e)
  | TFunc (ps, r) when Implicit.is_placeholder e.ty -> (
    match e.ty with
    | TVar n -> (
      match Hashtbl.find_opt Implicit.placeholders n with
      | Some (Implicit.PFunc k) -> (
        match Hashtbl.find_opt Implicit.fvalues k with
        | Some fv ->
          let got = fv.fv_call loc ps in
          if not (Implicit.is_placeholder r) && not (equal_ty got r) && not (Implicit.mentions_placeholder got) then
            error loc "%s returns %s where a function returning %s is expected" fv.fv_name (ty_name got) (ty_name r);
          { e with ty = target }
        | None -> { e with ty = target })
      | _ -> { e with ty = target })
    | _ -> e)
  | _ when Implicit.mentions_placeholder target -> settle_part loc target e.ty; e
  | _ when Implicit.is_placeholder e.ty -> e
  (* (a container that nothing is in yet, `h = []`, given where a list[int] is expected) *)
  | _ ->
    (match target, e.ty with
     | (TList _ | TDict _ | TSet _), (TList _ | TDict _ | TSet _) -> settle_part loc e.ty target
     | TClass { origin = Some _; _ }, TClass { origin = Some _; _ } -> settle_part loc e.ty target
     | TOptional (TClass { origin = Some _; _ } as t), TClass { origin = Some _; _ } -> settle_part loc e.ty t
     | TOptional ((TList _ | TDict _ | TSet _) as t), (TList _ | TDict _ | TSet _) -> settle_part loc e.ty t
     | TUnion ts, (TList _ | TDict _ | TSet _) -> (
       match List.filter (same_container e.ty) ts with
       | [ t ] -> settle_part loc e.ty t
       | _ -> ())
     | _ -> ());
    e

(* An int where a float is expected (mypy's numeric promotion): a float,
   and a warning, since CPython keeps the int (2 prints as 2, not 2.0). *)
let int_as_float_text = "an int where a float is expected is converted to a float, which prints as one (2.0 where CPython keeps the int and prints 2)"
(* [f ()], checking [a], whose value (or each item, of a list) CPython converts to a C double too: no
   warning of that conversion *)
let to_c_double (a : A.expr) f =
  let rec items (a : A.expr) = match a.desc with
    | A.List xs | A.Tuple xs -> xs
    | A.ListComp (x, _) | A.GeneratorExp (x, _) -> [ x ]
    | A.BinOp (a, _, b) -> (a :: items a) @ (b :: items b)
    | A.IfExp (_, b, c) -> items b @ items c
    | _ -> [ a ] in
  let places = a.loc :: List.map (fun (x : A.expr) -> x.A.loc) (items a) in
  let before = !Syntax.Diag.warnings in
  let r = f () in
  Syntax.Diag.warnings := List.filter (fun (w : Syntax.Diag.warning) ->
      List.memq w before || not (w.what = int_as_float_text && List.mem w.wloc places)) !Syntax.Diag.warnings;
  r

let warn_int_as_float ~hint loc =
  if !into_hinted <> Hinted && (Hashtbl.mem marked_mods !cur_mod || !typed_only || mixed_mod ()) && not (as_typed ()) then begin
    suspect ();
    error loc "an int where only floats were seen: CPython keeps the int"
  end;
  Syntax.Diag.warn Syntax.Diag.Diff loc ~hint "%s" int_as_float_text

let int_as_float (e : expr) =
  let hint = match e.e with
    | Int n -> Printf.sprintf "write %Ld.0 (a float literal)" n
    | Neg { e = Int n; _ } -> Printf.sprintf "write -%Ld.0 (a float literal)" n
    | _ -> "write float(x) where the int becomes a float" in
  warn_int_as_float ~hint e.loc;
  mk (ToFloat e) TFloat e.loc

(* A real number where a complex one is expected (the promotion of int and float to complex): snakehead_complex's for it, and a warning,
   since CPython keeps what it is given. None where [target] is no complex number or the program has none *)
let is_complex (c : cls) = c.cname = "complex" && c.cmod = Syntax.Complex_forms.module_name && Stdmods.is_std_module c.cmod
let as_complex target (e : expr) =
  match target, e.ty with
  | TClass c, (TInt | TFloat | TBool) when is_complex c ->
    Option.bind (Hashtbl.find_opt pctx.module_globals c.cmod) (fun g ->
        match Hashtbl.find_opt g "snk_real_complex" with
        | Some (GFunc g) ->
          let x = match e.ty with
            | TFloat -> e
            | TBool -> mk (IfExp (e, mk (Float (1.0, "1.0")) TFloat e.loc, mk (Float (0.0, "0.0")) TFloat e.loc)) TFloat e.loc
            | _ -> mk (ToFloat e) TFloat e.loc in
          Some (mk (Call (Func g, [ x ], [ 0 ])) target e.loc)
        | _ -> None)
  | _ -> None
let real_as_complex target (e : expr) =
  let r = as_complex target e in
  if r <> None then begin
    if !into_hinted <> Hinted && (Hashtbl.mem marked_mods !cur_mod || !typed_only || mixed_mod ()) && not (as_typed ()) then begin
      suspect ();
      error e.loc "a real number where only complex ones were seen: CPython keeps it as it is"
    end;
    Syntax.Diag.warn Syntax.Diag.Diff e.loc ~hint:"write complex(x) where it becomes one"
      "%s where a complex is expected is converted to a complex number, which prints as one ((2+0j) where CPython keeps what it is given and prints 2)"
      (match e.ty with TFloat -> "a float" | TBool -> "a bool" | _ -> "an int")
  end;
  r

(* A bool where an int is expected (mypy accepts it, bool deriving from int): an int cannot
   hold a bool, which CPython keeps (it prints True), so it is rejected, saying how to write it. *)
let bool_as_int_hint (target : ty) (t : ty) =
  let rec takes_int = function
    | TInt -> true
    | TOptional t -> takes_int t
    | TUnion ts -> List.exists takes_int ts
    | _ -> false in
  if t = TBool && takes_int target then
    ": a bool where an int is expected is not supported yet (a compiled int cannot hold a bool, which CPython keeps and prints as True); write int(x), or annotate it bool"
  else ""

(* A file open() has just made that the program gives no name: what the expression does with it is
   all that is ever done, so it is closed then, where CPython's last reference goes
   (docs/design/files.md, 4). A method that uses it up has a twin in stdlib/io.py that closes the
   file after, by any way out *)
let rec unnamed_file (e : expr) =
  match e.e with
  | Call (Func f, _, _) -> Stdmods.is_std_module f.fmod && List.mem f.name [ "open"; "_snk_method_open" ]
  | Call (Builtin _, [ x ], _) -> (match e.ty with TClass _ -> unnamed_file x | _ -> false)   (* (open()'s union read as its member) *)
  | _ -> false

(* The overloaded function _snk_new_NAME of stdlib/ that a call of its generic class NAME means, in every
   other module: its overloads choose the type arguments from the arguments, as typeshed's overloads of
   __init__ do *)
let maker (c : cls) =
  if c.tparams = [] || not (Stdmods.is_std_module c.cmod) || !Hir.cur_mod = c.cmod then None else
  match Option.bind (Hashtbl.find_opt pctx.module_globals c.cmod) (fun g -> Hashtbl.find_opt g ("_snk_new_" ^ c.cname)) with
  | Some (GFunc f) -> Some f
  | _ -> None

let then_close name = "_snk_then_close_" ^ name

(* An object of a class with a __next__ as the iterator compiled code walks: a call of the
   generator method Syntax.Iterclass gave the class *)
let iterate_object (e : expr) : expr option =
  match e.ty with
  | TClass c when unnamed_file e && find_method c (then_close "iterate") <> None ->
    let m = Option.get (find_method c (then_close "iterate")) in
    Some (mk (Call (Method m, [ e ], [ 0 ])) (member_ty c m.msig.ret) e.loc)
  | TClass c when not (is_protocol c) -> (
    match find_method c Syntax.Iterclass.iterate_name with
    | Some m -> Some (mk (Call (Method m, [ e ], [ 0 ])) (member_ty c m.msig.ret) e.loc)
    | None -> None)
  | _ -> None
(* Whether the module's names without hints have types that are looked for: a dynamic module that is not all Anys *)
let types_looked_for () = !typed_only || mixed_mod () || Hashtbl.mem marked_mods !cur_mod

(* A `T | None` of dynamic code, whose operations are T's behind one test of None *)
let but_none = function TOptional t | TUnion [ t; TNone ] -> Some t | _ -> None
let may_be_none (e : expr) = types_looked_for () && but_none e.ty <> None

(* A value of type `T | Any` (TMaybe), read as the `T | None` it is held as *)
let maybe_none (e : expr) = match e.e with Widen { ty = TMaybe _; _ } -> true | _ -> false

(* ... where a T is needed: None there raises what [use] says. Another value as it is. *)
let settle (use : none_use) (e : expr) =
  match e.e with
  | Widen ({ ty = TMaybe t; _ } as x) -> mk (NotNone ({ x with ty = or_none t }, use)) t e.loc
  | _ -> match but_none e.ty with
    | Some t when may_be_none e -> mk (NotNone (e, use)) t e.loc
    | _ -> e

(* The scope being checked, for what expect_ty makes of a value there (settled_items) *)
let scope : fscope option ref = ref None

(* A container of `T | Any`s where one of Ts is expected, or the other way round (Check sets it) *)
let settled_items : (A.loc -> ty -> expr -> expr option) ref = ref (fun _ _ _ -> None)

(* Whether an Any read where another type is expected is read as one, its type tested when the
   program runs: in the items of a list[Any] a standard module's function gives (settled_items) *)
let any_checked = ref false

let std_result : (expr -> bool) ref = ref (fun _ -> false)

(* What an Any item is read as there *)
let rec any_item (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes -> true
  | TTuple ts -> List.for_all any_item ts
  | TTupleOf t | TMaybe t -> any_item t
  | _ -> false

(* Whether [t] is a container [target] is but for a `T | Any` in one where the other has a T *)
let rec items_settle ~target (t : ty) =
  let one a b = equal_ty a b || (match (a, b) with
      | TMaybe x, y | x, TMaybe y -> equal_ty x y
      | _ -> items_settle ~target:a b) in
  match (target, t) with
  | TList a, TList b | TTupleOf a, TTupleOf b -> (not (equal_ty a b)) && one a b
  | TTupleOf a, TTuple bs -> bs <> [] && (not (List.for_all (equal_ty a) bs)) && List.for_all (one a) bs
  | TTuple a, TTuple b -> List.length a = List.length b && (not (List.for_all2 equal_ty a b)) && List.for_all2 one a b
  | TDict (k, a), TDict (k', b) -> equal_ty k k' && (not (equal_ty a b)) && one a b
  | _ -> false

(* A tuple of numbers where dynamic code holds one of int | floats: each item the value it was *)
let widens_numbers ~target (t : ty) = match target, t with
  | TTuple ts, TTuple us -> List.length ts = List.length us && List.for_all2 (fun t u -> equal_ty t u || num_union t && number u) ts us
  | _ -> false

(* Whether a tuple of type [t] is one of type [target] whose items are held otherwise: a tuple[int, int] where a
   tuple[object, ...] is expected, a tuple[Dog, ...] where a tuple[Animal, ...] is. A tuple never changes, so a tuple
   of the converted items stands for it. (Not an int's as a float: CPython keeps the int.) *)
let rec tuple_fits ~target (t : ty) =
  let item a b =
    equal_ty a b || assignable ~target:a b || tuple_fits ~target:a b
    || (match a with
        | TAny -> b <> TAny && unboxable b = None
        | TOptional a -> b = TNone || assignable ~target:a b || tuple_fits ~target:a b
        | TUnion ts -> List.exists (fun a -> assignable ~target:a b || tuple_fits ~target:a b) ts
        | _ -> false) in
  match (target, t) with
  | TTupleOf a, TTupleOf b -> item a b
  | TTupleOf a, TTuple bs -> List.for_all (item a) bs
  | TTuple a, TTuple b -> List.length a = List.length b && List.for_all2 item a b
  | _ -> false

(* Whether a value of type [t] may be a [u] and no other type to a type checker too, for assert_type(). What the two
   do not tell apart alike is let through: an Any and an object are one type here, and a Literal or an Enum's member is
   its base where mypy's inference may have either. *)
let rec same_to_a_checker (t : ty) (u : ty) =
  let all a b = List.length a = List.length b && List.for_all2 same_to_a_checker a b in
  let members = function
    | TUnion ts -> Some ts
    | TOptional t -> Some [ t; TNone ]
    | TMaybe t -> Some [ t; TAny ]
    | _ -> None in
  equal_ty t u
  || match (t, u) with
  | TLiteral (a, xs), TLiteral (b, ys) -> equal_ty a b && List.for_all (fun x -> List.mem x ys) xs && List.for_all (fun y -> List.mem y xs) ys
  | TLiteral (a, _), b | b, TLiteral (a, _) when (match b with TUnion _ | TOptional _ -> false | _ -> true) -> same_to_a_checker a b
  | (TUnion _ | TOptional _ | TMaybe _), _ | _, (TUnion _ | TOptional _ | TMaybe _) ->
    let ts = Option.value (members t) ~default:[ t ] and us = Option.value (members u) ~default:[ u ] in
    List.for_all (fun t -> List.exists (same_to_a_checker t) us) ts && List.for_all (fun u -> List.exists (fun t -> same_to_a_checker t u) ts) us
  | TClass a, TClass b -> generic_of a == generic_of b && all a.targs b.targs
  | TList a, TList b | TSet a, TSet b | TFrozenSet a, TFrozenSet b | TTupleOf a, TTupleOf b | TIter a, TIter b | TType a, TType b
  | TCoro a, TCoro b | TJob a, TJob b -> same_to_a_checker a b
  | TDict (a, b), TDict (c, d) -> all [ a; b ] [ c; d ]
  | TTuple a, TTuple b -> all a b
  | TFunc (a, r), TFunc (b, s) -> all (r :: a) (s :: b)
  | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TAny | TClass _ | TEnum _ | TList _ | TSet _ | TFrozenSet _ | TDict _
    | TTuple _ | TTupleOf _ | TFunc _), (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TAny | TClass _ | TEnum _ | TList _
    | TSet _ | TFrozenSet _ | TDict _ | TTuple _ | TTupleOf _ | TFunc _) -> false
  | _ -> true

(* Whether None may be stored where a [target] is expected. *)
let takes_none t = match base_ty t with
  | TNone | TOptional _ | TMaybe _ | TAny -> true
  | TUnion ts -> List.mem TNone ts
  | _ -> false

(* A value held as the Protocol [p] (a wrapper of its object) where the union [ts] also has a class
   that conforms to it: what the object is of is not known here, and isinstance(x, C) of the union
   would answer by its member, False. [known]: the classes it was asked about before. *)
let good_as_text (c : cls) = c.cname = "PurePath" && Stdmods.is_std_module c.cmod

let no_hidden_member loc (ts : ty list) ?(known = []) (p : cls) =
  List.iter (function
      (* (a pure path is as good as its text, but for the separators of the other system's: pathlib,
         which alone asks what it is: may_be_hidden) *)
      | TClass c when good_as_text c -> ()
      | TClass c when not (is_protocol c) && not (List.exists (equal_ty (TClass c)) known) && conform_error c p = None ->
        error loc "a value held as the Protocol %s where %s is expected is not supported yet: it may be a %s, which isinstance() would not see"
          p.cname (ty_name (TUnion ts)) c.cname
      | _ -> ()) ts

(* isinstance() or narrow() of a value of the union [ts] with its member [c], or a class below it, in a program:
   an error where no_hidden_member let such an object be held as a Protocol of the union's *)
let may_be_hidden ?(what = "isinstance()") loc (ts : ty list) (c : cls) =
  if good_as_text c && not (Stdmods.in_std_module ()) then
    List.iter (function
        | TClass p when is_protocol p && conform_error c p = None ->
          error loc "%s of a %s with a %s is not supported yet: one may be held there as the Protocol %s, which it would not see"
            what (ty_name (TUnion ts)) c.cname p.cname
        | _ -> ()) ts

(* The members [us] of a union as [ts], which has more *)
let widened_union loc ts us =
  List.iter (function TClass p when is_protocol p -> no_hidden_member loc ts ~known:us p | _ -> ()) us

(* Whether items of type [u] can be spread into an *args of [t]: its own, or objects of a class below
   it. The items are read, each into an array or a tuple of the call's, so a list[Derived] is no
   list[Base] by it. *)
let spreads_as t u =
  equal_ty t u || (match (t, u) with TClass c, TClass d -> subclass d c | _ -> false)

(* (docs/design/flow-types.md, 10; SNAKEHEAD_FLOW_CONVERT=0: without it.) Whether the flow of types has proved that the
   expression at a place of a module gives nothing but values of a type (Flow). An Any there is then read as that type
   where only the type was seen, in place of making an Any of the name it goes to. *)
let proved : (string -> A.loc -> ty -> bool) ref = ref (fun _ _ _ -> false)
let converted = ref 0
(* Whether the expression at a place of a module may be an object to which a computed name that may be a given one is stored (setattr(o, n, v), vars(o)), as the flow of
   types has it *)
let stored_to_by_names : (string -> A.loc -> string -> bool) ref = ref (fun _ _ _ -> true)
(* What the solver says of a class below list: whether no class of its line, nor one below it, has another method of the name *)
let lists_own : (string -> string -> string -> bool) ref = ref (fun _ _ _ -> false)
(* The classes, each by its module and its name, that a local is ever an object of, and whether it is None too: by the place
   of its name as the variable of a for or among a tuple's targets. None: another value, or not known *)
let target_objects : (string -> A.loc -> ((string * string) list * bool) option) ref = ref (fun _ _ -> None)
(* Whether nothing comes to the expression at a place of a module: the side of `if x.is_point():` for what x never is *)
let never_comes : (string -> A.loc -> bool) ref = ref (fun _ _ -> false)
(* Whether None is among what the flow of types found that the expression there gives *)
let none_comes : (string -> A.loc -> ty -> bool) ref = ref (fun _ _ _ -> false)
let proved_why : (string -> A.loc -> string) ref = ref (fun _ _ -> "")   (* what is there, for SNAKEHEAD_DYNAMIC_WHY=1 *)
(* (the read is exact, an int is no float and a bool no int, and gives the object itself: a value that is not of the
   type, which would be a fault of the proof, is a TypeError, never another value) *)
let plain_class = function TClass c -> c.ckind = CKPlain && not c.value && c.chost = None && unboxable (TClass c) = None | _ -> false
let plain_object = function TOptional t | t -> plain_class t
(* The call of a function that gives nothing, of its None as a value of dynamic code (Check_names.none_of_call, check_expr_), for a place that
   wants no value: the return of another such function *)
let call_alone (e : expr) = match e.e with
  | Comp ([ { s = ExprStmt ({ ty = TNone; _ } as x); _ }; { s = Assign (v, _); _ } ], r)
    when v == r && (v.vname = Context.Hidden.none_result e.loc || v.vname = Context.Hidden.shorter_value e.loc) -> x
  | _ -> e
let read_as_proved ~target (e : expr) =
  let same_object = plain_class in
  let bk = match target with
    | TInt | TFloat | TBool | TStr | TBytes -> Some (AnyGet target)
    | TArray _ -> Some (DynTo (target, LKeep))
    | (TClass _ as t) | TOptional (TClass _ as t) when same_object t -> Some (DynTo (target, LKeep))
    | t when num_union t -> Some (DynTo (target, LKeep))
    (* (a new tuple, which only its identity would tell) *)
    | TTuple ts when List.for_all num_union ts && not !identity_asked -> tuples_made := true; Some (DynTo (target, LKeep))
    | TUnion ts when dyn_reads_as target && List.for_all (fun t -> t = TNone || t = TInt || t = TFloat || t = TStr || t = TBytes || same_object t) ts -> Some (DynTo (target, LKeep))
    | TByteArray | TOptional (TInt | TFloat | TStr | TBytes | TByteArray) -> Some (DynTo (target, LKeep))
    | (TTuple _ | TOptional (TTuple _)) when dyn_reads_as target && plain_tuple target && not !identity_asked -> tuples_made := true; Some (DynTo (target, LKeep))
    | _ -> None in
  (* (a parameter's default is no place for a read with a test: the variable of one that its def computes) *)
  let default = !Def_defaults.checking <> None
                || (match e.e with Local v -> Def_defaults.is_hidden v.vname || String.starts_with ~prefix:Syntax.Made.dyn_default v.vname | _ -> false) in
  match bk with
  | Some bk when not default && !proved !cur_mod e.loc target ->
    incr converted;
    if (match target with TUnion _ -> true | _ -> false) then Some (dyn_to e.loc ~target e) else
    (* (in a program with Enums of dynamic code the read takes an IntEnum's member as its int, a StrEnum's as its str) *)
    let e = match target with
      | (TInt | TStr) when objects_as_prims () -> dyn "builtin:exact" TAny e.loc [ e; mk (Str (ty_name target)) TStr e.loc ]
      | _ -> e in
    Some (Builtin_facts.call_ bk target e.loc [ e ] [ 0 ])
  (* (what the solver finds no way to: a base's __init__ that every class below replaces. Any type will do, and the test says one that comes) *)
  | None when not default && (match target with TList _ -> dyn_reads_as target | _ -> false) && !never_comes !cur_mod e.loc -> incr converted; Some (dyn_to e.loc ~target e)
  | _ -> (if !Dynamic.why then prerr_endline (Printf.sprintf "flow: not proved a %s at %s:%d:%d: %s" (ty_name target) !cur_mod e.loc.line (e.loc.col + 1) (!proved_why !cur_mod e.loc))); None

(* The number that a read is proved to be; none where it never runs: any type is proved of that, and it is wanted as one it is not *)
let read_as_number (e : expr) =
  if !proved !cur_mod e.loc TInt && !proved !cur_mod e.loc TFloat then None
  else List.find_map (fun target -> read_as_proved ~target e) [ TInt; TFloat ]

(* A value of python mode of which no hint that it is given to can be true, and no name of the program could make it an Any: a literal, or any
   value once every name of the module is an Any. CPython runs that far too: the value is tested, a TypeError (Hint_conflicts warns of it) *)
let rec literal (e : expr) = match e.e with
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ -> true
  | TupleLit xs | ListLit xs | Call (Builtin { bk = DictLit | SetLit; _ }, xs, _) -> List.for_all literal xs
  | Widen x -> literal x
  | _ -> false
(* ... and that value in an Any: a list's items each in one, as an Any holds a list[Any] *)
let rec in_any loc (e : expr) = match e.e with
  | ListLit xs when e.ty <> TList TAny && List.for_all (fun (x : expr) -> unboxable x.ty = None || (match x.e with ListLit _ -> true | _ -> false)) xs ->
    to_any loc { e with e = ListLit (List.map (in_any loc) xs); ty = TList TAny }
  | _ -> to_any loc e
let tested_misfit ~target (e : expr) =
  not !Syntax.Diag.probing && !Syntax.Plain_hints.on && dialect_of !cur_mod = Syntax.Dialect.Python && !into_hinted = Hinted && not !part_unsaid
  && dyn_reads_as target && (unboxable e.ty = None || (match e.e with ListLit _ -> literal e | _ -> false))
  && (literal e || (match Hashtbl.find_opt mod_files !cur_mod with Some f -> Hashtbl.mem Anys.whole f | None -> false))
(* Whether a value of type [t] may be an object of [target], a class below its own *)
let below ~target (t : ty) = match t with
  | TClass c ->
    let plain (k : cls) = not k.cbuiltin && k.tparams = [] && k.targs = [] && k.chost = None && not k.value && k.ckind = CKPlain in
    plain c && plain target && c != target && subclass target c
  | _ -> false

(* A module's variable of dynamic code whose hint says `C | None` and that never holds anything but None (`_NO_WORK: _Packet | None = None`), as
   the None it is: by what the flow of types found *)
let only_none : (string -> string -> bool) ref = ref (fun _ _ -> false)
let as_none (x : expr) = match x.e with
  | Local { vglobal = Some m; vname; vty = TOptional (TClass _); _ } when types_looked_for () && !only_none m vname -> mk None_ TNone x.loc
  | _ -> x

(* None where a [target] is expected *)
let none_where target = Printf.sprintf "expected %s, got NoneType" (ty_name target)

(* A `T | None` whose T is a [target], which None is not *)
let fits_but_none ~target (e : expr) =
  may_be_none e && not (takes_none target) && assignable ~target (Option.get (but_none e.ty))

(* The value [e] where a [target] is expected: an error when it does not fit. A fixed-width
   value read as an int (Widen) is stored as it is where the same type is expected. *)
let rec expect_ty (loc : A.loc) ~target (e : expr) =
  (* (a container of dynamic code under two hints, one of which has its items None by what came to them) *)
  (match target, e.ty with
   | (TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TOptional _ | TUnion [ _; TNone ]), (TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TOptional _ | TUnion [ _; TNone ])
     when Wider_hints.any () && not (equal_ty target e.ty) ->
     (match !hint_there with Some (h, t) when equal_ty t target -> widen_as h t e.ty | _ -> ());
     (* (the value's own hint by its items alone: a list goes where a list or None is expected as it is) *)
     let bare t = match but_none t with Some t -> t | None -> t in
     Option.iter (fun h -> widen_as h (bare e.ty) (bare target)) (place_hint e)
   | _ -> ());
  (* (an Any that the flow of types knows to be None at times; in a module whose every name is an Any, a `T | None` too, of which only an
     Any can be used there) *)
  (* (a None that is written there, as a default or an argument, also where the module may be an ordinary one yet) *)
  if e.ty = TNone && (!into_hinted = Hinted || !hint_there <> None) && (dynamic_now () || Hashtbl.mem marked_mods !cur_mod) && not (takes_none target) then (Wider_hints.note_written (); hint_too_narrow target);
  if !into_hinted <> Hinted && !hint_there <> None && dynamic_now () && fits_but_none ~target e && not (!proved !cur_mod e.loc target) then hint_too_narrow target;
  if !into_hinted = Hinted && !hint_there <> None && dynamic_now () && not (takes_none target)
     && (if e.ty = TAny then !none_comes !cur_mod e.loc target else but_none e.ty <> None && not (mixed_now ())) then hint_too_narrow target;
  if !Implicit.active && (Implicit.mentions_placeholder target || Implicit.mentions_placeholder e.ty) then expect_placeholder loc ~target e
  else
  match (target, e.e) with
  | TMaybe _, _ when (match e.ty with TMaybe _ -> true | _ -> false) -> e
  (* (a variable that is None and nothing else: a read of it stays, which may find it without a value yet) *)
  | TOptional _, Local _ when e.ty = TNone -> mk (Widen e) target e.loc
  | TMaybe _, Widen ({ ty = TMaybe _; _ } as x) -> x
  | TMaybe t, _ -> mk (Widen (expect_ty loc ~target:(or_none t) e)) target e.loc
  | TAny, _ -> to_any loc e
  (* a value of typing.NewType's type, read as its base, where it or None is expected *)
  | TUnion ts, Widen ({ ty = TLiteral (_, ls); _ } as x) when List.exists is_new_type ls && List.exists (equal_ty x.ty) ts -> expect_ty loc ~target x
  (* `return self` of a class with __next__ where an Iterator[T] is declared *)
  | TIter t, _ when (match iterate_object e with Some { ty = TIter u; _ } -> equal_ty t u | _ -> false) -> Option.get (iterate_object e)
  | _ when maybe_none e && not (takes_none target) ->
    if !into_hinted = Hinted && dynamic_now () then hint_too_narrow target;   (* (an ordinary program has the TypeError) *)
    expect_ty loc ~target (settle (Raises (none_where target)) e)
  (* a `T | None` of dynamic code where a hint says T: None there is found when it runs, as of an Any *)
  (* (... or where a name without one is given what the flow of types has proved to be no None) *)
  | _ when fits_but_none ~target e && (!into_hinted = Hinted || !proved !cur_mod e.loc target) ->
    if not (!proved !cur_mod e.loc target) then hint_too_narrow target;
    (match target with TVar n -> Type_args.(note_use unwrapped) loc n | _ -> ());
    expect_ty loc ~target (settle (Raises (none_where target)) e)
  (* (an int | None where a hint says float: the float that the int is, or None) *)
  | TOptional TFloat, _ when !into_hinted = Hinted && may_be_none e && e.ty = TOptional TInt && dynamic_now () -> dyn_to loc ~target (to_any loc e)
  | TFloat, _ when !into_hinted = Hinted && may_be_none e && e.ty = TOptional TInt && dynamic_now () ->
    if not (!proved !cur_mod e.loc TInt) then hint_too_narrow target;
    expect_ty loc ~target (to_any loc e)
  | (TClass c | TOptional (TClass c)), _ when e.ty = TAny && (is_protocol c || is_typeddict c) ->
    error loc "an Any value where %s is expected: an Any cannot become a %s (isinstance() with one is not supported); narrow it to a class first"
      (ty_name target) (if is_protocol c then "Protocol" else "TypedDict")
  | TInt, Widen { ty = TFixed k; _ } when not (fixed_is_float k) ->
    (* CPython would keep the object, an int whose arithmetic wraps, where Snakehead keeps an int *)
    error loc "%s %s where an int is expected: write int(x) (CPython would keep the %s, whose arithmetic wraps)"
      (match k with I8 | I16 | I32 | I64 -> "an" | _ -> "a") (fixed_name k) (fixed_name k)
  | (TInt | TFloat), _ when num_union e.ty && dynamic_now () -> expect_ty loc ~target (to_any loc e)
  | _ when e.ty = TAny && !into_hinted <> Hinted && mixed_mod () ->
    (match read_as_proved ~target e with
     | Some x -> x
     | None ->
       suspect ();
       error loc "an Any value where only %s was seen" (ty_name target))
  (* an object where a hint of dynamic code says a class below its own: tested when it runs, as an Any is *)
  | TClass d, _ when !into_hinted = Hinted && types_looked_for () && not !typed_only && below ~target:d e.ty -> mk (NarrowedAs (e, d, None, Passed)) target e.loc
  (* (an object of another class than the one that the solver found, where it found that nothing comes: read as that one, with the test) *)
  | (TClass _ | TOptional (TClass _)), _
    when (match e.ty with TClass _ -> true | _ -> false) && !into_hinted <> Hinted && (mixed_now () || dynamic_now ()) && unboxable e.ty = None
         && not (assignable ~target e.ty) && !never_comes !cur_mod e.loc -> expect_ty loc ~target (to_any loc e)
  (* a path of dynamic code, where a function takes a str or an os.PathLike[str]: a str, what else
     it takes (a file, None), or the str that an object's __fspath__ gives *)
  | TUnion ts, _ when e.ty = TAny && dynamic_now () && List.mem TStr ts
                      && List.exists (function TClass c -> c.cname = "PathLike" && Stdmods.is_std_module c.cmod | _ -> false) ts ->
    let tested = List.filter (function TClass c -> not (is_protocol c) | _ -> true) ts in
    expect_ty loc ~target (dyn_to loc ~target:(match tested with [ t ] -> t | ts -> TUnion ts) (dyn "builtin:fspath" TAny loc [ e ]))
  (* a union with a Protocol among its members (Fraction(x)): one of the others, else a TypeError as it runs *)
  | TUnion ts, _ when e.ty = TAny && dynamic_now () && not (dyn_reads_as target)
                      && (let tested = List.filter (function TClass c -> not (is_protocol c) | _ -> true) ts in
                          List.length tested < List.length ts && tested <> [] && List.for_all dyn_union_member tested) ->
    let tested = List.filter (function TClass c -> not (is_protocol c) | _ -> true) ts in
    expect_ty loc ~target (dyn_to loc ~target:(match tested with [ t ] -> t | ts -> TUnion ts) e)
  | (TIter TAny | TOptional (TIter TAny)), _ when e.ty = TAny && dynamic_now () && !scope <> None ->
    (match !settled_items loc target e with Some x -> x | None -> dyn_to loc ~target e)
  | _ when e.ty = TAny && dynamic_now () -> dyn_to loc ~target e
  (* an IntEnum's or a StrEnum's member of a dynamic module where an int or a str is expected *)
  | (TInt | TFloat | TStr), _ when (match e.ty with TClass c -> Hashtbl.mem dynamic_mods c.cmod && Dynamic.is_value_enum c | _ -> false) ->
    dyn_to loc ~target (to_any loc e)
  (* an Enum's member of typed code and of dynamic code (Enum_twins), where the other is expected *)
  | TEnum _, _ when twin_enum e.ty <> None -> dyn_to loc ~target (to_any loc e)
  | TUnion ts, _ when (match e.ty with TClass _ | TOptional (TClass _) -> true | _ -> false)
                      && (match twin_enum (match e.ty with TOptional t -> t | t -> t) with Some en -> List.exists (equal_ty (TEnum en)) ts | None -> false) ->
    dyn_to loc ~target (to_any loc e)
  | (TClass _ | TOptional (TClass _)), _
    when (match twin_enum (match target with TOptional t -> t | t -> t) with
        | Some en -> (match e.ty with TEnum x -> x == en | TUnion ts -> List.for_all (function TEnum x -> x == en | TNone -> true | _ -> false) ts | _ -> false)
        | None -> false) ->
    dyn_to loc ~target (to_any loc e)
  | (TTuple _ | TTupleOf _), _ when e.ty = TAny && !any_checked && target <> TTupleOf TAny ->
    expect_ty loc ~target (Builtin_facts.call_ (AnyGet (TTupleOf TAny)) (TTupleOf TAny) loc [ e ] [ 0 ])
  | _ when e.ty = TAny && !any_checked && any_reads_as target -> Builtin_facts.call_ (AnyGet target) target loc [ e ] [ 0 ]
  | _ when e.ty = TAny ->
    error loc "%s: narrow it first (%s); Any never flows into a typed place unchecked" (any_place_text target) (any_test target)
  | TClass { chost = Some _; _ }, _ when (match e.ty with TClass { chost = Some _; _ } -> not (equal_ty target e.ty) && !cdata_converted target e <> None | _ -> false) ->
    Option.get (!cdata_converted target e)
  | TOptional (TClass { chost = Some _; _ } as t), _ when (match e.ty with TClass { chost = Some _; _ } -> not (equal_ty t e.ty) && !cdata_converted t e <> None | _ -> false) ->
    expect_ty loc ~target (Option.get (!cdata_converted t e))
  | TOptional (TClass { chost = Some _; _ } as t), _
    when (match e.ty with TOptional (TClass { chost = Some _; _ } as u) -> not (equal_ty t u) && !cdata_converted t { e with ty = u } <> None | _ -> false) ->
    (* None stays None: both are the same nullable reference *)
    let u = match e.ty with TOptional u -> u | u -> u in
    { (Option.get (!cdata_converted t { e with ty = u })) with ty = target }
  | (TClass p | TOptional (TClass p)), _
    when is_protocol p && (match e.ty with TClass c -> c != p | TVar _ -> class_of_value e.ty <> None | _ -> false) -> (
    (* a value of a class (or a type parameter of one) that conforms, stored as the Protocol *)
    let c = Option.get (class_of_value e.ty) in
    match conform_error c p with
    | None -> expect_ty loc ~target (erase p e)
    | Some why -> error loc "%s does not conform to the Protocol %s: %s" (ty_name e.ty) p.cname why)
  | TUnion ts, _ when (match (e.ty, class_of_value e.ty) with
      | TVar _, Some p -> is_protocol p && List.exists (equal_ty (TClass p)) ts
      | _ -> false) ->
    (* a Protocol parameter's value (of the class the call gave) as the union's Protocol *)
    let p = Option.get (class_of_value e.ty) in
    no_hidden_member loc ts p;
    expect_ty loc ~target (erase p e)
  | _ when (match e.ty with TVar n -> not (equal_ty target e.ty) && not (equal_ty target (or_none e.ty)) && (match bound_of n with Some (TBound _) -> true | _ -> false) | _ -> false) ->
    expect_ty loc ~target (as_bound e)   (* a bounded type parameter's value where its bound is expected *)
  | (TInt | TStr), _ when (match e.ty with TEnum { ekind = EIntEnum | EStrEnum | EIntFlag; _ } -> true | _ -> false)
                          && equal_ty target (enum_as_value e).ty ->
    enum_as_value e
  | TFixed k, Widen x when x.ty = TFixed k -> x
  | (TList _ | TTupleOf _ | TTuple _ | TDict _), _
    when items_settle ~target e.ty || (match (target, e.ty) with
        | TList t, TList TAny -> any_item t && !std_result e
        | TList (TTuple ts), TList (TTupleOf t) -> List.for_all (equal_ty t) ts && !std_result e
        | TTuple ts, TTupleOf t -> !any_checked && (t = TAny || List.for_all (equal_ty t) ts)
        | TTupleOf _, TTupleOf TAny -> !any_checked
        | _ -> false) ->
    (match !settled_items loc target e with Some x -> x | None -> error loc "expected %s, got %s" (ty_name target) (ty_name e.ty))
  | TUnion ts, _ when (not (List.exists (equal_ty e.ty) ts)) && List.exists (fun t -> items_settle ~target:t e.ty) ts ->
    expect_ty loc ~target (expect_ty loc ~target:(List.find (fun t -> items_settle ~target:t e.ty) ts) e)
  | TTuple ts, TupleLit xs
    when List.length ts = List.length xs && not (equal_ty target e.ty)
         && List.for_all2 (fun t (x : expr) -> equal_ty t x.ty || (t = TFloat && x.ty = TInt)) ts xs ->
    (* (1, 2) where a tuple[float, float] is expected: each int converted *)
    mk (TupleLit (List.map2 (fun t x -> expect_ty loc ~target:t x) ts xs)) target e.loc
  (* a tuple[int, ...] of dynamic code where a hint says a tuple of anything *)
  | TTupleOf TAny, _ when dynamic_now () && (match e.ty with TTupleOf t -> t <> TAny | _ -> false) -> expect_ty loc ~target (to_any loc e)
  (* ... an iterator of ints or of what else where a hint says one of anything: one that walks it *)
  | TIter TAny, _ when dynamic_now () && (match e.ty with TIter t | TGen (t, _, _) -> t <> TAny | _ -> false) -> expect_ty loc ~target (to_any loc e)
  | TTupleOf t, TupleLit xs ->
    (* (1, 2) where a tuple[int, ...] is expected *)
    mk (Pack (List.map (fun x -> (expect_ty loc ~target:t x, false)) xs)) target e.loc
  | TTupleOf t, _ when (match e.ty with TTuple us -> List.for_all (equal_ty t) us | _ -> false) ->
    mk (Pack [ (e, true) ]) target e.loc
  | TTuple ts, TupleLit xs when (not (dynamic_now ()) || widens_numbers ~target e.ty) && not (equal_ty target e.ty) && tuple_fits ~target e.ty ->
    mk (TupleLit (List.map2 (fun t x -> expect_ty loc ~target:t x) ts xs)) target e.loc
  | (TTuple _ | TTupleOf _), _ when (not (dynamic_now ()) || widens_numbers ~target e.ty && not !identity_asked) && not (equal_ty target e.ty) && tuple_fits ~target e.ty ->
    if dynamic_now () then tuples_made := true;
    (match !settled_items loc target e with Some x -> x | None -> error loc "expected %s, got %s" (ty_name target) (ty_name e.ty))
  | TOptional t, _ when not (dynamic_now ()) && not (equal_ty t e.ty) && tuple_fits ~target:t e.ty ->
    expect_ty loc ~target (expect_ty loc ~target:t e)
  | TUnion ts, _ when not (dynamic_now ()) && not (List.exists (equal_ty e.ty) ts) && List.exists (fun t -> tuple_fits ~target:t e.ty) ts ->
    expect_ty loc ~target (expect_ty loc ~target:(List.find (fun t -> tuple_fits ~target:t e.ty) ts) e)
  | TLiteral (b, ls), _ -> (
    (* a value of a Literal type where one is expected: a constant among its values, or a value
       of a Literal type of some of them (read where a test narrowed it) *)
    match e.e with
    | Widen x when assignable ~target x.ty -> x
    | _ when assignable ~target e.ty -> { e with ty = target }
    | IfExp (c, a, b') -> mk (IfExp (c, expect_ty loc ~target a, expect_ty loc ~target b')) target e.loc
    | _ -> (
      match lit_of_expr e with
      | _ when List.exists is_new_type ls -> error loc "expected %s, got %s: write %s(...) of it" (ty_name target) (ty_name (match e.e with Widen x -> x.ty | _ -> e.ty)) (ty_name target)
      | Some (t, l) when equal_ty t b && List.mem l ls -> { e with ty = target }
      | Some (t, l) when equal_ty t b -> error loc "expected %s, got %s" (ty_name target) (ty_name (TLiteral (t, [ l ])))
      | _ -> error loc "expected %s, got %s" (ty_name target) (ty_name e.ty)))
  | TFixed _, IfExp (c, a, b) when (match (a.e, b.e) with Widen _, Widen _ -> true | _ -> false) ->
    mk (IfExp (c, expect_ty loc ~target a, expect_ty loc ~target b)) target e.loc
  | TUnion ts, _ when (match e.ty with
      | TClass c when not (is_protocol c) ->
        not (List.exists (function TClass d -> not (is_protocol d) && subclass c d | _ -> false) ts)
        && List.exists (function TClass d -> is_protocol d && conform_error c d = None | _ -> false) ts
      | _ -> false) ->
    (* an object where a union with a Protocol it conforms to is expected (str | os.PathLike[str]) *)
    let c = match e.ty with TClass c -> c | _ -> assert false in
    let p = List.find (function TClass d -> is_protocol d && conform_error c d = None | _ -> false) ts in
    expect_ty loc ~target (expect_ty loc ~target:p e)
  | TUnion _, UnionGet (({ e = Local { boxed = false; _ }; _ } as x), _) when equal_ty x.ty target -> x   (* a member of it, passed on as the union it is in *)
  | TUnion ts, _ when (match e.ty with TUnion us -> List.for_all (fun u -> List.exists (equal_ty u) ts) us && not (equal_ty target e.ty) | _ -> false) ->
    widened_union loc ts (match e.ty with TUnion us -> us | _ -> []);
    mk (WidenUnion e) target e.loc   (* a union of some of the members *)
  | TUnion ts, _ when (match List.assq_opt e fctx.narrowed_reads with
      | Some (TUnion us) -> List.for_all (fun u -> List.exists (equal_ty u) ts) us && not (equal_ty target e.ty)
      | _ -> false) ->
    (* narrowed to some members, which the union expected has: as that union *)
    let us = match List.assq_opt e fctx.narrowed_reads with Some (TUnion us) -> us | _ -> assert false in
    if List.for_all (fun t -> List.exists (equal_ty t) us) ts then mk (UnionCast e) target e.loc
    else begin
      widened_union loc ts us;
      mk (WidenUnion (mk (UnionCast e) (TUnion us) e.loc)) target e.loc
    end
  | TTuple ts, _ when (match e.ty with TClass c -> is_namedtuple c && nt_fits c ts | _ -> false) ->
    (* mypy allows it, but CPython keeps the NamedTuple (its repr is Point(x=1, y=2)), which a
       compiled tuple would not be *)
    error loc "a %s where a %s is expected is not supported: CPython keeps it a %s (printed as one), a compiled tuple would not be; build the tuple from its fields, or unpack it"
      (ty_name e.ty) (ty_name target) (ty_name e.ty)
  | TUnion ts, _ when not (equal_ty target e.ty) -> (
    (* a member's value (or a subclass's): as that member *)
    let rec find i = function
      | [] -> None
      | m :: rest -> if assignable ~target:m e.ty then Some (i, m) else find (i + 1) rest in
    (* (1, 2) where a tuple[float, float] | None is expected: its items converted, as above *)
    let converts = function
      | TTuple us -> (match e.e with
          | TupleLit xs -> List.length us = List.length xs && List.for_all2 (fun u (x : expr) -> equal_ty u x.ty || (u = TFloat && x.ty = TInt)) us xs
          | _ -> false)
      | TTupleOf u -> (match e.ty with TTuple us -> List.for_all (equal_ty u) us | _ -> false)
      | _ -> false in
    match find 0 ts with
    | Some (k, m) ->
      (match m with TClass p when is_protocol p -> no_hidden_member loc ts p | _ -> ());
      mk (ToUnion (k, expect_ty loc ~target:m e)) target e.loc
    | None when List.exists converts ts ->
      let k = Option.get (List.find_index converts ts) in
      mk (ToUnion (k, expect_ty loc ~target:(List.nth ts k) e)) target e.loc
    | None when e.ty = TInt && List.mem TFloat ts ->
      (* an int where float | ... is expected: converted, as below *)
      let k = Option.get (List.find_index (fun t -> t = TFloat) ts) in
      mk (ToUnion (k, int_as_float e)) target e.loc
    | None when List.exists (fun t -> as_complex t e <> None) ts ->
      let k = Option.get (List.find_index (fun t -> as_complex t e <> None) ts) in
      mk (ToUnion (k, Option.get (real_as_complex (List.nth ts k) e))) target e.loc
    | None when tested_misfit ~target e -> dyn_to loc ~target (in_any loc e)
    | None -> error loc "expected %s, got %s%s" (ty_name target) (ty_name e.ty) (bool_as_int_hint target e.ty))
  | TClass _, _ when as_complex target e <> None -> Option.get (real_as_complex target e)
  | TOptional t, _ when as_complex t e <> None -> expect_ty loc ~target (Option.get (real_as_complex t e))
  | _ when not (assignable ~target e.ty) && not (target = TFloat && e.ty = TInt) && tested_misfit ~target e -> dyn_to loc ~target (in_any loc e)
  | _ ->
    if not (assignable ~target e.ty) then begin
      match target with
      | TInt when e.ty = TFloat && !Implicit.active ->
        error loc "a float where an int is expected: int and float do not join; if it holds both, write its first value as a float (0.0) or float(x)"
      | TFloat when e.ty = TInt -> ()
      | TFixed k when equal_ty e.ty (widened k) ->
        error loc "a plain %s where %s is expected: write %s(x), which keeps x modulo the width" (ty_name e.ty) (fixed_name k)
          (fixed_name k)
      | _ when mentions_any target && not (mentions_any e.ty) ->
        error loc "expected %s, got %s: a container of Any holds boxes, so build it as %s (mypy would accept this, Snakehead does not)"
          (ty_name target) (ty_name e.ty) (ty_name target)
      | _ -> error loc "expected %s, got %s%s" (ty_name target) (ty_name e.ty) (bool_as_int_hint target e.ty)
    end;
    (* an int where a float is expected (mypy's promotion): converted to a float, which prints
       as one (2.0 where CPython, keeping the int, prints 2): COMPILER.md, differences *)
    if target = TFloat && e.ty = TInt then int_as_float e else e

(* A fixed-width value as what it reads as, and back where the type is inferred. *)
let widen (x : expr) =
  match x.ty with
  | TFixed k -> mk (Widen x) (widened k) x.loc
  | TLiteral (b, _) -> mk (Widen x) b x.loc   (* a Literal's value as its type's *)
  | TMaybe t -> mk (Widen x) (or_none t) x.loc
  | _ -> x

(* A widened fixed-width value as itself; int(u8(3)), a Widen of a widened value of the same
   type (Builtins.int_of), stays the plain int it reads as *)
let unwiden (x : expr) = match x.e with
  | Widen ({ ty = TMaybe _; _ } as y) -> y   (* (which equal_ty takes for the `T | None` it is held as) *)
  | Widen y when not (equal_ty y.ty x.ty) -> y
  | _ -> x

let to_float (e : expr) = match e.ty with TInt -> mk (ToFloat e) TFloat e.loc | _ -> e

(* [p], a type with type parameters to infer, matched against [t]: where [p] has one of them
   ([unknown n]) [bind n t] (which binds it, or checks what it is bound to); where the two
   differ otherwise, [leaf p t]. Instances of a generic class match by their type arguments,
   and the class itself (in its own methods) by its own type parameters. *)
let rec unify ~unknown ~bind ~leaf (p : ty) (t : ty) =
  let unify = unify ~unknown ~bind ~leaf in
  match (p, t) with
  | TVar n, _ when unknown n -> bind n t
  | (TList p, TList t | TTupleOf p, TTupleOf t | TSet p, TSet t | TFrozenSet p, TFrozenSet t | TOptional p, TOptional t | TMaybe p, TMaybe t | TIter p, TIter t | TJob p, TJob t | TType p, TType t) -> unify p t
  | TIter p, TGen (t, _, _) -> unify p t   (* a generator is an iterator *)
  | TDict (p, q), TDict (t, u) -> unify p t; unify q u
  | TDictView (w, p, q), TDictView (w', t, u) when w = w' -> unify p t; unify q u
  | (TTuple ps, TTuple ts | TUnion ps, TUnion ts) when List.length ps = List.length ts -> List.iter2 unify ps ts
  | TFunc (ps, r), TFunc (ts, s) when List.length ps = List.length ts -> List.iter2 unify ps ts; unify r s
  | TClass { origin = Some g; targs = ps; _ }, TClass ({ targs = ts; _ } as j)
    when generic_of j == g && List.length ps = List.length ts -> List.iter2 unify ps ts
  | (TMaybe _, _ | _, TMaybe _) when not (equal_ty p t) -> unify (match p with TMaybe p | p -> or_none p) (held t)
  | TClass { origin = Some g; targs = ps; _ }, TClass j when j == g ->
    List.iter2 unify ps (List.map (fun (p : A.type_param) -> TVar p.tname) g.tparams)
  (* an object of a class below an instance of it: IntBox(Box[int]) for Box[T] *)
  | TClass { origin = Some g; cself = false; _ }, TClass j when generic_of j != g && is_instance_cls (as_seen_from j g) ->
    unify p (TClass (as_seen_from j g))
  | _ -> leaf p t

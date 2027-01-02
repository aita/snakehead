(* SPDX-License-Identifier: MIT *)
(* The builtins' facts: the methods of list, dict, set and
   str, the math functions, the operators classes define, what sort() orders, what print
   shows, what == compares, and str() and repr() of a value. *)

module A = Syntax.Ast
open Hir
open Context
open Types

let error = Syntax.Diag.error

(* Whether the runtime hashes a set's element of type [t] as CPython does (snakehead::detail::
   element_hash), so that the set's order is CPython's: not a plain Enum's member, an IntEnum's or
   an object, whose sets are not printed yet. *)
let rec hashed_as_cpython = function
  | TInt | TFloat | TBool | TStr | TBytes | TFixed _ | TNone -> true
  | TLiteral (b, _) -> hashed_as_cpython b
  | TMaybe t -> hashed_as_cpython (or_none t)
  | TTuple ts | TUnion ts -> List.for_all hashed_as_cpython ts
  | TFrozenSet t -> hashed_as_cpython t
  | _ -> false

(* [try_]: whether it prints is only tried, and an error is not reported: it leaves no class marked.
   [as_repr]: its repr is asked, where a __str__ of its class's own does not count. *)
let rec printable_check ?(try_ = false) ?(as_repr = false) (loc : A.loc) (t : ty) =
  (* the classes below a dataclass print by their own generated __repr__: looked at again once
     every module is checked *)
  match List.filter (fun (c : cls) -> c.dataclass) (classes_in_ty [] t) with
  | [] -> printable_now ~try_ ~as_repr loc t
  | cs when try_ ->
    Closed_world.check ((if as_repr then "try to print, repr:" else "try to print:") ^ String.concat "," (List.map (fun (c : cls) -> c.cmod ^ "." ^ c.cname) cs) ^ ":" ^ ty_name t)
      (fun () -> try printable_now ~try_ ~as_repr loc t with Syntax.Diag.Error _ -> ())
  | cs ->
    Closed_world.check ((if as_repr then "print, repr:" else "print:") ^ String.concat "," (List.map (fun (c : cls) -> c.cmod ^ "." ^ c.cname) cs) ^ ":" ^ ty_name t)
      (fun () -> printable_now ~try_ ~as_repr loc t)

and printable_now ~try_ ~as_repr (loc : A.loc) (t : ty) =
  (* a dataclass met again on the way (one holding a list of itself) is printable if the rest is *)
  let seen = ref [] in
  (* the dataclasses whose repr_ the text needs *)
  let shown = ref [] in
  (* the first field of a dataclass on the way that has no text, for the message *)
  let blamed = ref None in
  (* the classes on the way that no class gives a text: object's (Class_consts.print_plain) *)
  let plain = ref [] in
  let rec ok = function
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TEnum _ -> true
    | TLiteral (b, _) -> ok b
    | TMaybe t -> ok (or_none t)
    | TFixed _ -> true
    | TClass c when find_method c "__repr__" <> None ->   (* its own __repr__ is its repr_ *)
      if List.exists has_type_var c.targs then ignore (Type_args.show ());
      Type_args.print loc c;
      true
    | TClass c when (not c.dataclass) && not c.cbuiltin && c.chost = None && c.ckind = CKPlain && c.base = None && not (Stdmods.is_std_module c.cmod) ->
      plain := generic_of c :: !plain; false
    | TClass c when (not c.dataclass) && not c.cbuiltin && (match c.base with Some b -> b.dataclass || not b.cbuiltin | None -> false) ->
      (* an ordinary class below a dataclass: printed by the dataclass's __repr__ *)
      (match c.base with Some b -> ok (TClass b) | None -> false)
    | TClass c when c.dataclass && List.memq (generic_of c) !seen -> true
    | TClass c when c.dataclass && c.drepr ->
      seen := generic_of c :: !seen;
      if c.subclasses <> [] then Type_args.print loc c;   (* (one below it may have a __repr__ of its own) *)
      (* the object may be of a subclass, whose repr_ (a dataclass's) overrides this one's *)
      shown := generic_of c :: !shown;
      let below = ref [] in
      let rec collect (k : cls) = below := k :: !below; List.iter collect k.subclasses in
      collect (generic_of c);
      (* a fixed-width field is read as an int or a float in its repr *)
      (* (a field of Any: Restrictions reports it, at the field; one of a type parameter's type is
         known where the class's or the function's arguments are) *)
      List.for_all (fun (k : cls) ->
          (not k.dataclass) || (not k.drepr) || find_method k "__repr__" <> None
          || List.for_all (fun f -> match member_ty c f.fty with
              | TFixed _ -> true
              (* a type parameter of the class itself: printed as each instance's type (repr_text) *)
              | TVar n when bound_of n = None -> ignore (Type_args.show ()); true
              | t ->
                (* (an Any inside: Passes says which field, at the class) *)
                let fine = mentions_any t || has_type_var t || ok t in
                if not fine && !blamed = None then blamed := Some (k, f, t);
                fine)
               (List.filter (fun f -> f.fopts.frepr) (dc_fields k))) (List.rev !below)   (* (the class itself first) *)
    | TType _ | TExcType -> true   (* <class 'mod.C'> *)
    | TTuple ts -> List.for_all ok ts
    | TUnion ts -> List.for_all (fun t -> t = TNone || ok t) ts   (* in a container: its member's text *)
    | TOptional t -> ok t   (* None, or the object's repr *)
    | TList t | TTupleOf t -> ok t
    | TDict (k, v) | TDictView (_, k, v) -> ok k && ok v   (* a view: dict_keys([...]), in the dict's order *)
    | TSet t | TFrozenSet t -> hashed_as_cpython t   (* its order comes from its elements' hashes *)
    | TVar n -> (
      (* a constrained type parameter: printable as each of its types *)
      match bound_of n with
      | Some (TBound b) -> ok b
      | Some (TConstraints cs) -> List.for_all (fun c -> match c with TClass _ -> false | c -> ok c) cs
      | Some TOrdered -> true   (* each type it admits prints *)
      | None -> Type_args.show ())   (* in a generic class's __repr__: checked at each instance (Passes) *)
    | _ -> false
  in
  (* a union only at the top: its text is chosen by the member it holds *)
  let ok_top = function
    | TUnion ts -> List.for_all (fun t -> t = TNone || ok t) ts
    (* an exception (or None): str(e), CPython's from its args or a __str__ of the program's *)
    | TClass c | TOptional (TClass c) when subclass c Exceptions.base_exc -> true
    (* print and str() call it; a default __str__ calls __repr__, which [ok] checks (a
       dataclass's is generated once it is printed) *)
    | TClass c when (not as_repr) && find_method c "__str__" <> None -> true
    | TType _ | TExcType -> true   (* <class 'mod.C'> *)
    | TOptional (TClass c) when (not as_repr) && find_method c "__str__" <> None -> true   (* None, or the __str__ of the one it is *)
    | TNone -> true   (* None itself *)
    | t -> ok t in
  let rec mark (k : cls) =
    if not k.printed then Implicit.touch ();
    k.printed <- true;
    List.iter mark k.subclasses in
  (* asked once: a class it has seen counts as printable the second time *)
  let fine = t = TAny || ok_top t in
  if not (fine || try_) then Class_consts.print_plain !plain;
  if fine || not try_ then List.iter mark !shown;
  if t = TAny then any_use loc "printing it"
  else if fine then ()
  else if mentions_any t then
    error loc "printing a %s is not supported: its Any values must be narrowed before they are printed" (ty_name t)
  else match !blamed with
    | Some (k, f, ((TClass c | TOptional (TClass c)) as ft)) when find_method c "__repr__" = None ->
      error loc "printing a %s is not supported yet: %s's field %s is a %s, and %s has no __repr__ (write one, or leave the field out with field(repr=False))"
        (ty_name t) k.cname f.fname (ty_name ft) c.cname
    | Some (k, f, ft) ->
      error loc "printing a %s is not supported yet: %s's field %s is a %s, which has no text yet (field(repr=False) leaves it out)"
        (ty_name t) k.cname f.fname (ty_name ft)
    | None -> error loc "printing a %s is not supported yet" (ty_name t)

(* Each built-in's facts (info_of), and the calls of built-ins that carry them *)
include Builtin_facts

let call_builtin_ = Builtin_facts.call_

let call_builtin = Builtin_facts.call

let operator_methods =
  [ (A.Add, "__add__", "+"); (A.Sub, "__sub__", "-"); (A.Mult, "__mul__", "*"); (A.Div, "__truediv__", "/") ]

let enum_value_ty (en : enum_) = match en.members with (_, EStr _) :: _ -> TStr | _ -> TInt

let builtin_const k ty loc v =
  let name = match k with SysArgv -> "sys.argv" | HostValue q -> q in
  mk (Const { kname = name; kty = ty; kvalue = v; kint = None; kmod = ""; kruntime = Some k; kcls = None }) ty loc

(* What a key function may give: values compared with < as CPython compares them. Of a tuple
   holding a float a nan is the same as one of its bits (snakehead::detail::ordered, SPEC.md 4.3 row 8). A type parameter bound by snakehead.Ordered
   stands for one of those (or a fixed-width number). *)
let key_comparable =
  let ordered_param = function TVar n -> bound_of n = Some TOrdered | _ -> false in
  let rec ok = function
    | TInt | TFloat | TStr | TBool -> true
    | TVar _ as t -> ordered_param t
    | TTuple ts -> List.for_all (function TInt | TFloat | TStr | TBool -> true | t -> ordered_param t) ts
    (* a list (a tuple[T, ...]) of such values: item by item, then by length, as CPython orders
       lists (snakehead::list's < and the others) *)
    | TList t | TTupleOf t -> (match t with TFixed _ -> true | t -> ok t)
    | _ -> false in
  ok

(* What sort(), sorted(), min() and max() order without a key: elements with < as CPython
   orders them, which are those a key may give (a missing key is the identity) and fixed-width
   numbers. *)
let sortable = function TFixed _ -> true | TLiteral (t, _) | t -> key_comparable t

(* What sorted() of a set orders: no objects, as in a list (their C++ values are pointers, whose
   < is that of addresses). *)
let rec set_sortable = function
  | TClass c -> c.value && c.ordered
  | TOptional _ | TUnion _ | TFunc _ | TNone | TAny | TBytes | TByteArray | TArray _ -> false
  | TTuple ts -> List.for_all set_sortable ts
  | TList t | TTupleOf t | TFrozenSet t -> set_sortable t
  | _ -> true

(* str() and repr() of a type object (type(x)): <class 'mod.C'>, as CPython writes it. *)
let type_repr loc (x : expr) =
  call_rt (runtime ~allocates:(Some "allocates a str") (CFunc "snakehead::type_repr")) TStr loc [ x ]

(* Something calls the default __str__ or __format__ [d] (Hir.cls.dstr, dfmt): its C++ is
   written, with what it calls (the default __format__ calls __str__; the default __str__ calls
   __repr__, which a dataclass generates once it is printed). *)
let rec use_default loc (d : meth) =
  let c = d.mcls in
  match c.dstr with
  | Some s when s == d -> c.dstr_used <- true; printable_check loc (TClass c)
  | _ -> (
    c.dfmt_used <- true;
    match str_method c with Some s when is_default_text s -> use_default loc s | _ -> ())

(* The classes a union or a `T | None` may hold, whose text the runtime makes (snakehead::str_text):
   their str_() written, and noted for the checks over the whole program (Effects.runtime_text). *)
let runtime_text loc ~formatted (t : ty) =
  let one = function
    | TClass c | TOptional (TClass c) ->
      (match str_method c with Some d when is_default_text d -> use_default loc d | _ -> ());
      Effects.note_runtime_text c ~formatted loc
    | _ -> () in
  match t with
  | TOptional _ -> one t
  | TUnion ts -> List.iter one ts
  | _ -> ()

(* The attributes every exception has (SPEC.md 4.2), read through the runtime: args (a
   tuple[Any, ...], as typeshed types it), __cause__, __context__, __suppress_context__ and
   __notes__ (CPython's AttributeError before add_note()) and __traceback__ (E3: a
   TracebackType | None, its jumps' frames resolved at the first read). *)
let exception_attributes = [ "args"; "__cause__"; "__context__"; "__suppress_context__"; "__notes__"; "__traceback__" ]

(* Whether an object of [c] has the attribute [f] in its built-in base's own place, which a store sets (no field of the class:
   where a class of the program has a method, a property or a value of the name, the store is of another) *)
let held_by_exception (c : cls) f =
  subclass c Exceptions.base_exc
  && (match f with
      | "args" | "__cause__" | "__context__" | "__suppress_context__" | "__traceback__" -> true
      | "code" -> subclass c (Exceptions.find "SystemExit")
      | "value" -> subclass c Exceptions.stop_iteration
      | "errno" | "strerror" | "filename" | "filename2" -> subclass c (Exceptions.find "OSError")
      | _ -> false)
  && find_method c f = None && const_owner c f = None

(* The built-in class above [c] whose str() shows its own attribute [f], which is not held here: a field of the name would not
   be in that text *)
let shown_by_exception (c : cls) f =
  let of_ names n = if List.mem f names && subclass c (Exceptions.find n) then Some n else None in
  let unicode = [ "encoding"; "object"; "start"; "end"; "reason" ] in
  if not (subclass c Exceptions.exc) || find_method c f <> None then None
  else List.find_map Fun.id
      [ of_ [ "msg" ] "ImportError"; of_ [ "msg"; "filename"; "lineno" ] "SyntaxError"; of_ unicode "UnicodeDecodeError";
        of_ unicode "UnicodeEncodeError"; of_ unicode "UnicodeTranslateError" ]

(* An exception class's (or None's), for str(e) and repr(e) *)
let exc_class (t : ty) =
  match t with
  | TClass c | TOptional (TClass c) when subclass c Exceptions.base_exc -> Some c
  | _ -> None

(* str(e) ([repr] false) or repr(e) of an exception, or of an exception or None (SPEC.md 4.2):
   the program's __str__ (__repr__) where the class or one above it defines one, a call that is
   virtual for overrides below; CPython's BaseException.__str__ (KeyError's) or __repr__ from args
   otherwise, the runtime's. Where a class below the static one defines it (except ValueError as
   e, the object a Bad with a __str__), the object's class chooses: a test of each such class. *)
let exc_text ~repr loc (x : expr) =
  let name = if repr then "__repr__" else "__str__" in
  let own (k : cls) = List.exists (fun (m : meth) -> m.mname = name) k.methods in
  let rt opt =
    let f = Printf.sprintf "snakehead::exception_%s%s" (if repr then "repr" else "str") (if opt then "_or_none" else "") in
    call_rt (runtime ~allocates:(Some "allocates a str") ~escape:ArgsPrinted (CFunc f)) TStr loc [ x ] in
  (* the classes below [c] defining it, the topmost of each branch *)
  let below (c : cls) =
    List.filter (fun (k : cls) ->
        k != c && (not k.cbuiltin) && own k && subclass k c
        && not (List.exists (fun (j : cls) -> j != k && j != c && own j && subclass k j && subclass j c) !all_classes))
      (List.rev !all_classes) in
  (* the __repr__ @dataclass generates is not made for an exception class: Ex(code=1), which the
     runtime would write Ex(1) *)
  let generated (c : cls) = repr && find_method c name = None && List.exists (fun (k : cls) -> k.dataclass && k.drepr) (c :: strict_ancestors c) in
  let simple = match x.e with Local _ | Self -> true | _ -> false in
  match x.ty with
  | (TClass c | TOptional (TClass c)) when generated c ->
    error loc "repr() of %s, an exception class made by @dataclass, is not supported yet: write its __repr__" c.cname
  (* (dynamic code: the object tells) *)
  | TOptional (TClass c) when dynamic_now () && (find_method c name <> None || below c <> []) -> dyn (if repr then "repr" else "str") TStr loc [ x ]
  | TClass c when dynamic_now () && not simple && find_method c name = None && below c <> [] -> dyn (if repr then "repr" else "str") TStr loc [ x ]
  | TClass c -> (
    match find_method c name with
    | Some m -> mk (Call (Method m, [ x ], [ 0 ])) TStr loc
    | None -> (
      match below c with
      | [] -> rt false
      | ks ->
        (match x.e with
         | Local _ | Self -> ()
         | _ -> error loc "%s() of this %s, whose subclass %s defines %s, is not supported yet: assign it to a variable first"
                  (if repr then "repr" else "str") c.cname (List.hd ks).cname name);
        List.fold_right (fun (k : cls) rest ->
            let m = Option.get (find_method k name) in
            let as_k = mk (NarrowedAs (x, k, None, Passed)) (TClass k) loc in
            mk (IfExp (mk (InstanceOf (x, k)) TBool loc, mk (Call (Method m, [ as_k ], [ 0 ])) TStr loc, rest)) TStr loc)
          ks (rt false)))
  | TOptional (TClass c) ->
    if find_method c name <> None || below c <> [] then
      error loc "%s() of a %s | None whose class defines %s is not supported yet: test `is not None` first"
        (if repr then "repr" else "str") c.cname name;
    rt true
  | _ -> invalid_arg "Builtins.exc_text"

(* A value as print and str() show it: through its class's __str__ where it has one (its own,
   an inherited one, or the default one above it, which calls __repr__: a virtual call). *)
let via_str (x : expr) =
  match x.ty with
  | TExcType -> type_repr x.loc x   (* __exit__'s exc_type, not None: a class *)
  | t when exc_class t <> None -> exc_text ~repr:false x.loc x
  | TType _ -> type_repr x.loc x
  | TEnum { estr = Some f; _ } -> mk (Call (Func f, [ x ], [ 0 ])) TStr x.loc   (* its own __str__ *)
  | TClass c -> (
    match str_method c with
    | Some m ->
      if is_default_text m then use_default x.loc m;
      mk (Call (Method m, [ x ], [ 0 ])) TStr x.loc
    | None -> x)
  | TOptional _ | TUnion _ -> runtime_text x.loc ~formatted:false x.ty; x
  | _ -> x

(* A value as f"{x}" and format(x) show it: through its class's __format__ with an empty spec
   (its own, an inherited one, or the default one above it, which is str(self):),
   otherwise as print shows it. *)
let via_format (x : expr) =
  match x.ty with
  | TClass c -> (
    match format_method c with
    | Some m ->
      if is_default_text m then use_default x.loc m;
      mk (Call (Method m, [ x; mk (Str "") TStr x.loc ], [ 0; 1 ])) TStr x.loc
    | None -> via_str x)
  | TOptional _ | TUnion _ -> runtime_text x.loc ~formatted:true x.ty; x
  | _ -> via_str x

(* str(None) and repr(None); a call returning None is no value (none_values in Passes) *)
let none_text loc (x : expr) =
  match x.e with
  | Call _ | CallValue _ ->
    Syntax.Diag.error x.loc "this call returns None, which is not a value: make the call a statement of its own"
  | _ -> mk (Str "None") TStr loc

(* str(x) and repr(x) of a checked value, as the builtins give them *)
let str_of loc (x : expr) =
  match x.ty with
  | TExcType -> type_repr x.loc x   (* __exit__'s exc_type, not None: a class *)
  | TStr -> x
  | t when exc_class t <> None -> exc_text ~repr:false loc x
  | TType _ -> type_repr loc x
  | TInt | TFloat | TBool | TEnum _ -> call_builtin_ StrOf TStr loc [ x ] [ 0 ]
  | TUnion _ -> printable_check loc x.ty; runtime_text loc ~formatted:false x.ty; call_builtin_ StrOf TStr loc [ x ] [ 0 ]
  | TClass c when str_method c <> None -> via_str x
  | TOptional (TClass c) when str_method c <> None ->
    (* None, or the __str__ of the one it is *)
    printable_check loc x.ty; runtime_text loc ~formatted:false x.ty; call_builtin_ StrOf TStr loc [ x ] [ 0 ]
  | TClass _ | TTuple _ | TList _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TOptional _ -> printable_check loc x.ty; call_builtin_ ReprOf TStr loc [ x ] [ 0 ]
  | TBytes | TByteArray | TArray _ -> call_builtin_ ReprOf TStr loc [ x ] [ 0 ]   (* str() of bytes is its repr *)
  | TNone -> none_text loc x
  | t -> error loc "str() of a %s is not supported yet" (ty_name t)

let repr_of loc (x : expr) =
  match x.ty with
  | TExcType -> type_repr x.loc x   (* __exit__'s exc_type, not None: a class *)
  | t when exc_class t <> None -> exc_text ~repr:true loc x
  | TStr | TBytes | TByteArray | TArray _ | TEnum _ -> call_builtin_ ReprOf TStr loc [ x ] [ 0 ]
  | TType _ -> type_repr loc x
  | TInt | TFloat | TBool -> call_builtin_ StrOf TStr loc [ x ] [ 0 ]
  | TUnion _ | TClass _ | TTuple _ | TList _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TOptional _ | TVar _ -> printable_check ~as_repr:true loc x.ty; call_builtin_ ReprOf TStr loc [ x ] [ 0 ]
  | TNone -> none_text loc x
  | t -> error loc "repr() of a %s is not supported yet" (ty_name t)

(* Whether a class below [c] has an __eq__, its own or the one @dataclass generates. *)
let rec eq_below (c : cls) =
  List.exists (fun (k : cls) -> List.exists (fun m -> m.mname = "__eq__") k.methods || gen_eq k || eq_below k) (generic_of c).subclasses

(* == between dataclasses compares their fields, as the __eq__ @dataclass makes: fields of
   types the generated code compares as CPython does (lists, dicts and tuples element by
   element, an object by its __eq__ or else its identity). *)
let eq_comparable t =
  (* an __eq__ of the program's in a union: the members' own (Types.union_family), or it answers False
     for every other member *)
  let own_eq_apart ts =
    union_family ts <> None
    || List.for_all (function
        | TClass c as t when find_method c "__eq__" <> None && not c.cbuiltin ->
          List.for_all (fun u -> u == t || u = TNone || Dunders.eq_other_type t u = None
                                 || (match u with TClass d -> union_family [ t; TClass d ] <> None | _ -> false)) ts
        | _ -> true) ts in
  (* a dataclass that holds itself (`kids: list["T"]`) is comparable if its other fields are:
     one met again is taken as comparable. Each class is looked at once, on whatever way it is
     met: a union of dataclasses that hold it has as many ways as orders of its members *)
  let seen : (string, cls) Hashtbl.t = Hashtbl.create 8 in
  let once (c : cls) fields_ok = List.memq c (Hashtbl.find_all seen c.cname) || (Hashtbl.add seen c.cname c; fields_ok ()) in
  let rec ok = function
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TEnum _ | TFixed _ -> true
    | TLiteral (b, _) -> ok b
    | TMaybe t -> ok (or_none t)
    | TClass c when find_method c "__eq__" <> None -> true   (* its own *)
    | TClass p when is_protocol p ->   (* that of the object it was made from *)
      List.for_all (fun (c : cls) -> c.cbuiltin || c.tparams <> [] || conform_error c p <> None || once c (fun () -> ok (TClass c))) !Type_args.classes
    | TClass c when c.dataclass && c.deq && is_instance_cls c ->
      (* an instance of a generic dataclass: its fields at the instance's type arguments *)
      once c (fun () -> List.for_all (fun f -> ok (member_ty c f.fty)) (List.filter (fun f -> f.fopts.fcompare) (dc_fields c)))
    | TClass c when has_gen_eq c ->
      (* the object may be of a dataclass below, whose eq_ overrides this one's; every eq_
         overriding the same one is generated with it *)
      dc_eq_dispatches c
      && once c (fun () ->
          List.for_all (fun (d : cls) ->
              (not (gen_eq d)) || List.for_all (fun f -> ok f.fty) (List.filter (fun f -> f.fopts.fcompare) (dc_fields d)))
            (subtree (eq_root c)))
    | TVar _ -> true   (* checked at each instance *)
    | TClass c -> not c.value && not (eq_below c)   (* identity *)
    | TList t | TTupleOf t | TOptional t -> ok t
    | TDict (_, v) -> ok v
    | TSet _ | TFrozenSet _ -> true   (* by their keys, which compare as CPython's *)
    | TTuple ts -> List.for_all ok ts
    | TUnion ts -> union_eq_ok ts && own_eq_apart ts && List.for_all ok (List.filter (fun t -> t <> TNone) ts)
    | _ -> false
  in
  ok t

(* The dataclasses a comparison reaches need their eq_ generated. *)
let rec mark_compared (t : ty) =
  match t with
  | TClass k when gen_eq k && is_instance_cls k && not k.compared ->
    (* an instance of a generic dataclass: the template's eq_, and what its fields hold at
       the instance's type arguments *)
    Implicit.touch ();
    k.compared <- true;
    List.iter (fun f -> mark_compared (member_ty k f.fty)) (dc_fields k);
    mark_compared (TClass (generic_of k))
  | TClass k when has_gen_eq k ->
    (* the eq_ of every class its objects may be of: they override one another (a class marked
       already may have one below it declared since) *)
    List.iter (fun (d : cls) ->
        if gen_eq d && not d.compared then begin
          Implicit.touch ();
          d.compared <- true;
          List.iter (fun f -> mark_compared f.fty) (dc_fields d)
        end) (subtree (eq_root k))
  | TList t | TTupleOf t | TOptional t | TMaybe t | TDict (_, t) | TSet t -> mark_compared t
  | TTuple ts | TUnion ts -> List.iter mark_compared ts
  | TVar _ -> Type_args.compared := true   (* the classes it stands for: Passes.check_type_args *)
  | TClass p when is_protocol p -> Type_args.compared := true
  | _ -> ()

(* Values of type [t] are compared by ==: [fail] reports a type that cannot be compared as CPython
   does; the methods it needs are marked. Now, and again when every module is checked. *)
let comparing (t : ty) (fail : unit -> unit) =
  let f () = if not (eq_comparable t) then fail (); mark_compared t in
  match classes_in_ty [] t with
  | [] -> f ()
  | cs -> Closed_world.check ("==:" ^ String.concat "," (List.map (fun (c : cls) -> c.cmod ^ "." ^ c.cname) cs) ^ ":" ^ ty_name t) f

(* Objects of a class without an __eq__ found by identity (`a in xs`, xs.index(a)): a class below
   it that has one would compare them. *)
let compared_by_identity (t : ty) (fail : unit -> unit) =
  match t with
  | TClass c | TOptional (TClass c) when not (compared_by_eq t || c.cbuiltin) ->
    Closed_world.check ("identity:" ^ c.cmod ^ "." ^ c.cname) (fun () -> if eq_below c then fail ())
  | _ -> ()

(* == and != with a union that holds objects or containers on a side (`a: TInt | TList`,
   `T | None` of an object): the members of both sides, each once, where the runtime compares
   them (snakehead::py_eq); None where another rule of Check_comparisons.check_chain compares the two. *)
let compared_as_union (a : ty) (b : ty) =
  let members = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ] in
  let union = function TUnion ts -> not (plain_union ts) | TOptional (TClass c) -> not (is_protocol c || is_typeddict c) | _ -> false in
  let has ts t = List.exists (fun m -> match (m, t) with
      | TClass c, TClass d -> subclass d c
      | TLiteral (x, _), y | y, TLiteral (x, _) -> equal_ty x y || equal_ty m t
      | _ -> equal_ty m t) ts in
  if union a || union b then begin
    let x = members a and y = members b in
    Some (x @ List.filter (fun t -> not (has x t)) y, List.exists (has x) y || List.exists (has y) x)
  end else None

(* The type both operands of such a comparison convert to; an error where the runtime does not
   compare its members as CPython does ([ne]: the operator is !=, which asks an __ne__ first). *)
let union_operands loc ~ne (a : ty) (b : ty) =
  let ts, overlap = Option.get (compared_as_union a b) in
  if not (overlap || List.mem TNone ts) then
    error loc "comparing %s and %s is not supported" (ty_name a) (ty_name b);
  (* (a side that holds every member is the type itself; otherwise the union of both) *)
  let whole = function TUnion us -> List.length us = List.length ts | TOptional _ -> List.length ts = 2 | _ -> false in
  let u = if whole a then a else if whole b then b else union_ty loc (List.map (fun t -> (loc, t)) ts) in
  (* an __eq__ written in a class may answer for an object of another member, which the runtime
     never asks it *)
  let verify () =
  List.iter (function
      | TClass c when ne && List.exists (fun d -> find_method d "__ne__" <> None) (c :: subtree (generic_of c)) ->
        error loc "!= on %s is not supported yet: %s, or a class derived from it, has an __ne__ of its own" (ty_name u) c.cname
      | TClass c when find_method c "__eq__" <> None ->
        error loc "== on %s is not supported yet: %s has an __eq__ of its own, which CPython calls with a value of another member" (ty_name u) c.cname
      | TClass c when is_protocol c -> error loc "== on %s is not supported yet: %s is a Protocol" (ty_name u) c.cname
      | TClass c when has_gen_eq c && not (dc_eq_dispatches c) ->
        error loc "== on %s, a dataclass with a subclass that has an __eq__ written there, is not supported yet" c.cname
      | TClass c when not (has_gen_eq c) && List.exists (fun d -> find_method d "__eq__" <> None) (subtree (generic_of c)) ->
        error loc "== on %s is not supported yet: a class derived from %s has an __eq__ of its own" (ty_name u) c.cname
      | TVar n when types_looked_for () && written_param n -> ()   (* (dynamic code: as in Check_comparisons.check_chain) *)
      | TVar n -> error loc "comparing values of the type parameter %s is not supported in a union" n
      | _ -> ()) ts;
  if not (eq_comparable u) then
    error loc "== on %s is not supported yet: a member's values cannot be compared as CPython does, or equal those of another" (ty_name u);
  mark_compared u in
  (* a class below a member's may come later *)
  (match classes_in_ty [] u with
   | [] -> verify ()
   | cs -> Closed_world.check ((if ne then "!=union:" else "==union:") ^ String.concat "," (List.map (fun (c : cls) -> c.cmod ^ "." ^ c.cname) cs) ^ ":" ^ ty_name u) verify);
  u

(* A type whose value is a C++ pointer: None is a null pointer in it too (Types.is_reference,
   without a function value, which is a C++ object of the runtime's fn<>). *)
let rec pointer_reference = function
  | TClass c -> not c.value
  | TExcType | TTraceback | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor -> true
  | TOptional t -> pointer_reference t
  | _ -> false

(* The result of d.get(k) and d.pop(k, None): the value's type with None. An object type is the same pointer
   (TOptional); a value is a union with None (a std::variant in C++). Only the value types
   Types.union_ty admits, and objects, have a representation the runtime can return. *)
let get_optional ?(what = "get() with one argument") loc (v : ty) =
  if pointer_reference v then union_ty loc [ (loc, v); (loc, TNone) ]
  else
    match v with
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TClass _ | TEnum _ | TVar _ ->
      union_ty loc [ (loc, v); (loc, TNone) ]
    (* a union without None (one with it: Check_expr.container_method_call gives None as the default) *)
    | TUnion ts when not (List.mem TNone ts) -> union_ty loc [ (loc, v); (loc, TNone) ]
    | _ ->
      error loc "%s of a dict whose values are %s is not supported yet: pass a default of the values' type"
        what (ty_name v)

(* The methods of dict, set and str Snakehead supports: by receiver, name and number of
   arguments, their parameter types, result, whether they write the receiver and
   whether they can fail. *)
let container_method ~loc t name nargs =
  match (t, name, nargs) with
  | TList t, "pop", 0 -> Some ([], t, true, true)
  | TList t, "pop", 1 -> Some ([ TInt ], t, true, true)
  | TList t, "insert", 2 -> Some ([ TInt; t ], TNone, true, false)
  | TList t, "extend", 1 -> Some ([ TList t ], TNone, true, false)
  | TList t, "remove", 1 -> Some ([ t ], TNone, true, true)
  | TList t, "index", 1 -> Some ([ t ], TInt, false, true)
  | TList t, "count", 1 -> Some ([ t ], TInt, false, false)
  | TList _, ("clear" | "reverse"), 0 -> Some ([], TNone, true, false)
  | TList t, "copy", 0 -> Some ([], TList t, false, false)
  | TDict (k, v), "get", 1 -> Some ([ k ], get_optional loc v, false, false)
  | TDict (k, v), "get", 2 -> Some ([ k; v ], v, false, false)
  | TDict (k, v), "update", 1 -> Some ([ TDict (k, v) ], TNone, true, false)
  | TDict (k, v), "copy", 0 -> Some ([], TDict (k, v), false, false)
  | TDict (k, v), "pop", 1 -> Some ([ k ], v, true, true)
  | TDict (k, v), "pop", 2 -> Some ([ k; v ], v, true, false)
  | TDict (k, v), "pop_or_none", 1 -> Some ([ k ], get_optional ~what:"pop() with None as the default" loc v, true, false)   (* d.pop(k, None) *)
  | TDict (k, v), "setdefault", 2 -> Some ([ k; v ], v, true, false)
  | TDict (k, v), "popitem", 0 -> Some ([], TTuple [ k; v ], true, true)
  | TDict (k, v), "keys", 0 -> Some ([], TDictView (VKeys, k, v), false, false)   (* live views *)
  | TDict (k, v), "values", 0 -> Some ([], TDictView (VValues, k, v), false, false)
  | TDict (k, v), "items", 0 -> Some ([], TDictView (VItems, k, v), false, false)
  | TDict _, "drop_first", 0 -> Some ([], TNone, true, false)   (* Syntax.Memo's alone (Check_expr.call_attribute) *)
  | TDict (k, _), "to_end", 1 -> Some ([ k ], TNone, true, false)   (* the same *)
  | TDict _, "clear", 0 -> Some ([], TNone, true, false)
  | TSet t, "add", 1 -> Some ([ t ], TNone, true, false)
  | TSet t, "remove", 1 -> Some ([ t ], TNone, true, true)
  | TSet t, "discard", 1 -> Some ([ t ], TNone, true, false)
  | TSet _, "clear", 0 -> Some ([], TNone, true, false)
  | TStr, ("startswith" | "endswith"), 1 -> Some ([ TStr ], TBool, false, false)
  | TStr, ("find" | "count"), 1 -> Some ([ TStr ], TInt, false, false)
  | TStr, "replace", 2 -> Some ([ TStr; TStr ], TStr, false, false)
  | TStr, ("upper" | "lower" | "capitalize" | "title" | "swapcase" | "casefold"), 0 -> Some ([], TStr, false, false)
  | TStr, ("isdigit" | "isdecimal" | "isnumeric" | "isalpha" | "isalnum" | "isupper" | "islower" | "istitle"
          | "isprintable" | "isidentifier" | "isspace" | "isascii"), 0 -> Some ([], TBool, false, false)
  | TStr, ("zfill" | "center" | "ljust" | "rjust"), 1 -> Some ([ TInt ], TStr, false, false)
  | TStr, ("center" | "ljust" | "rjust"), 2 -> Some ([ TInt; TStr ], TStr, false, true)   (* a fill of one character *)
  | TStr, "rfind", 1 -> Some ([ TStr ], TInt, false, false)
  | TStr, ("index" | "rindex"), 1 -> Some ([ TStr ], TInt, false, true)
  | TStr, ("strip" | "lstrip" | "rstrip"), 0 -> Some ([], TStr, false, false)
  | TStr, ("strip" | "lstrip" | "rstrip"), 1 -> Some ([ TStr ], TStr, false, false)
  | TStr, "split", 0 -> Some ([], TList TStr, false, false)
  | TStr, "split", 1 -> Some ([ TStr ], TList TStr, false, true)   (* an empty separator: ValueError *)
  | TStr, "join", 1 -> Some ([ TList TStr ], TStr, false, false)
  (* within s[start:end] *)
  | TStr, ("find" | "rfind" | "count"), (2 | 3) -> Some (TStr :: List.init (nargs - 1) (fun _ -> TInt), TInt, false, false)
  | TStr, ("index" | "rindex"), (2 | 3) -> Some (TStr :: List.init (nargs - 1) (fun _ -> TInt), TInt, false, true)
  | TStr, ("startswith" | "endswith"), (2 | 3) -> Some (TStr :: List.init (nargs - 1) (fun _ -> TInt), TBool, false, false)
  | TStr, "expandtabs", 0 -> Some ([], TStr, false, false)
  | TStr, "expandtabs", 1 -> Some ([ TInt ], TStr, false, true)   (* past a C int: OverflowError *)
  | TStr, ("removeprefix" | "removesuffix"), 1 -> Some ([ TStr ], TStr, false, false)
  | TStr, ("partition" | "rpartition"), 1 -> Some ([ TStr ], TTuple [ TStr; TStr; TStr ], false, true)   (* empty: ValueError *)
  | TStr, "replace", 3 -> Some ([ TStr; TStr; TInt ], TStr, false, false)
  | TStr, "split", 2 -> Some ([ TStr; TInt ], TList TStr, false, true)
  | TStr, "rsplit", 0 -> Some ([], TList TStr, false, false)
  | TStr, "rsplit", 1 -> Some ([ TStr ], TList TStr, false, true)
  | TStr, "rsplit", 2 -> Some ([ TStr; TInt ], TList TStr, false, true)
  | TStr, "splitlines", 0 -> Some ([], TList TStr, false, false)
  | TStr, "splitlines", 1 -> Some ([ TBool ], TList TStr, false, false)
  | _ -> None

(* Whether argument [i] of a container method is only read (compared, looked up, or an index or
   a width), not kept or given back: Check_operators.expect_read. *)
let container_arg_read t name nargs i =
  match (t, name, nargs, i) with
  | TList _, ("pop" | "remove" | "index" | "count"), 1, 0 | TList _, "insert", 2, 0 -> true
  | TDict _, ("get" | "pop" | "pop_or_none"), _, 0 -> true
  | TSet _, ("remove" | "discard"), 1, 0 -> true
  | TStr, ("zfill" | "center" | "ljust" | "rjust"), _, 0 -> true
  | _ -> false

(* The facts of a container method container_method accepts: what it allocates, and its C++
   name (str.isdigit() is isdigit_: the C library may define the names as macros). *)
let container_method_info t name ~nargs ~ret ~writes ~fails =
  let allocates = match (t, name) with
    | TDict _, "setdefault" -> Some "can insert into a dict, which can allocate"
    | TDict _, "update" -> Some "can insert into a dict, which can allocate"
    | TDict _, "copy" -> Some "allocates a dict"
    | TSet _, "add" -> Some "adds to a set, which can allocate"
    | TList _, ("insert" | "extend") -> Some "grows a list, which can allocate"
    | TList _, "copy" -> Some "allocates a list"
    | TStr, _ -> str_or_list ret
    | TList _, ("pop" | "remove" | "index" | "count" | "clear" | "reverse")
    | TDict _, ("get" | "pop" | "popitem" | "keys" | "values" | "items" | "drop_first" | "clear")
    | TSet _, ("remove" | "discard" | "clear") -> nothing
    | _ -> Some "may allocate" in   (* (a method added to container_method is judged here) *)
  let cpp = match (t, name, nargs) with
    | TDict _, "get", 1 -> "get_or_none"   (* d.get(k): None when the key is absent *)
    | TDict _, ("keys" | "values" | "items"), 0 -> name ^ "_view"   (* the live view as a value; for loops take d.keys() *)
    | _ when t = TStr && String.length name > 2 && String.sub name 0 2 = "is" -> name ^ "_"
    | _ -> name in
  method_fact ~allocates ~writes ~fails cpp

let base_exception menv =
  (* (by one below it where the program has a BaseException of its own) *)
  let rec root c = match c.base with Some b -> root b | None -> c in
  let known n = match Hashtbl.find_opt menv.globals n with Some (GClass c) when c.cbuiltin -> Some (root c) | _ -> None in
  Option.get (List.find_map known [ "BaseException"; "Exception"; "KeyboardInterrupt"; "SystemExit"; "GeneratorExit"; "ValueError"; "OSError" ])

(* -- the builtins of one value, checked --------------------------------------------- *)

(* A bool where its int is taken (True + True, -True, int(True), abs(True), 5 > 3 == True): the
   int 1 or 0, which CPython's bool operators give (bool derives from int); an int is never a bool
   again, so a bool flowing into an int stays rejected (bool_as_int_hint). *)
let bool_int (x : expr) =
  if x.ty = TBool then call_rt (runtime ~allocates:nothing ~level:Pure (CFunc "snakehead::Int")) TInt x.loc [ x ] else x

let int_of loc (x : expr) =
  match x.ty with
  | t when num_union t && dynamic_now () -> dyn_number "int" TInt loc [ x ]
  | TBool -> bool_int x
  | TStr -> call_builtin ParseInt TInt loc [ x ]
  | TFloat -> call_builtin FloatToInt TInt loc [ x ]
  | TInt -> (
    match x.e with
    | Widen { ty = TFixed k; _ } when not (fixed_is_float k) ->
      (* int(u8(3)): a plain int, which CPython's int() gives too; read as an int again, so
         that neither expect_ty (which wants int(x) here) nor unwiden (fixed arithmetic) sees
         the u8 *)
      mk (Widen x) TInt loc
    (* an Any narrowed to int, which may hold a bool: the int of it, not the box read again
       (to_any gives that back: int(True) would stay True) *)
    | Call (Builtin { bk = AnyGet _; _ }, [ y ], _) when dynamic_now () -> call_builtin (Dyn "int") TInt loc [ y ]
    | Call (Builtin { bk = AnyGet _; _ }, _, _) -> mk (Arith (A.Add, x, mk (Int 0L) TInt loc)) TInt loc
    | _ -> x)
  | _ -> error loc "int() of a %s is not supported yet" (ty_name x.ty)

(* int(s, base): base is an int (a constant the checker has already checked, or one the runtime
   checks as CPython does) *)
let int_base_of loc (base : expr) (x : expr) =
  match x.ty with
  | TStr -> call_builtin ParseIntBase TInt loc [ x; base ]
  | _ -> error loc "int(s, base) takes a str, not a %s" (ty_name x.ty)

let float_of loc (x : expr) =
  match x.ty with
  | t when num_union t && dynamic_now () -> known_as TFloat (for_dynamic (fun () -> to_any loc x))
  | TInt -> mk (ToFloat x) TFloat loc
  | TBool -> mk (ToFloat (bool_int x)) TFloat loc
  | TFloat -> x
  | TStr -> call_builtin ParseFloat TFloat loc [ x ]
  | _ -> error loc "float() of a %s is not supported yet" (ty_name x.ty)

let abs_of loc (x : expr) =
  match x.ty with
  | TFloat -> call_builtin Abs TFloat loc [ x ]
  | TInt -> call_rt (runtime ~allocates:nothing (CFunc "snakehead::abs_int")) TInt loc [ x ]   (* abs(-2**63) wraps *)
  | TBool -> bool_int x   (* abs(True) is the int 1 *)
  | _ -> error loc "abs() of %s is not supported yet" (ty_name x.ty)

(* str(x): through an Enum's own __str__, otherwise as str_of *)
let str_builtin loc (x : expr) =
  match x.ty with
  | TEnum { estr = Some _; _ } -> via_str x
  | _ -> str_of loc x

let bool_of loc (x : expr) =
  match x.ty with
  | TBool -> x
  | TEnum en when is_flag en ->
    mk (Compare (A.NotEq, call_builtin EnumValue TInt loc [ x ], mk (Int 0L) TInt loc)) TBool loc
  | TInt when (match x.e with Widen { ty = TFixed k; _ } -> not (fixed_is_float k) | _ -> false) ->
    (* bool(u64(...)): x != 0, which compares a u64 over its whole range, as a condition does *)
    mk (Compare (A.NotEq, x, mk (Int 0L) TInt loc)) TBool loc
  | TInt | TFloat | TStr | TBytes | TByteArray | TArray _ | TList _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TOptional _ -> mk (Truth x) TBool loc
  | t when num_union t && dynamic_now () -> dyn_number "truth" TBool loc [ x ]
  | _ -> error loc "bool() of a %s is not supported yet" (ty_name x.ty)

let ord_of loc (x : expr) =
  match x.ty with
  | TStr -> call_builtin Ord TInt loc [ x ]
  | _ -> error loc "ord() takes a str"

let chr_of loc (x : expr) =
  match x.ty with
  | TInt -> call_builtin Chr TStr loc [ x ]
  | _ -> error loc "chr() takes an int"

(* A constant float expression folded (+ - * / of float literals and ints): what double
   arithmetic gives, as in CPython. None for anything else, or a result that is not finite. *)
let rec const_float (e : expr) : float option =
  let r = match e.e with
    | Float (v, _) -> Some v
    | ToFloat x -> Option.map Int64.to_float (const_value x)
    | Neg x -> Option.map Float.neg (const_float x)
    | Arith (((A.Add | A.Sub | A.Mult | A.Div) as op), a, b) when e.ty = TFloat -> (
      match (const_float a, const_float b) with
      | Some _, Some 0.0 when op = A.Div -> None
      | Some x, Some y -> Some (match op with A.Add -> x +. y | A.Sub -> x -. y | A.Mult -> x *. y | _ -> x /. y)
      | _ -> None)
    | _ -> None in
  match r with Some v when Float.is_finite v -> Some v | _ -> None

(* The int of a float right inside a fixed-width conversion, i32(math.floor(x)): its low 64 bits,
   computed on the float (snakehead::floor_bits...), so that no big int is made, which @noalloc code may
   not and which costs. Whole as before with an int of 64 bits (it does not wrap, it fails); an int of 32 bits takes
   the float's bits too, as i64(math.floor(x)) is of values past it. *)
let float_bits (x : expr) =
  let bits name y = Some (call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc ("snakehead::" ^ name ^ "_bits"))) (TFixed I64) x.loc [ y ]) in
  if (not !Syntax.Int_mode.bigint) && not (Syntax.Int_mode.narrow ()) then None
  else match x.e with
    | Call (Builtin { bk = FloatToInt; _ }, [ y ], _) when y.ty = TFloat -> bits "trunc" y
    | Call (Builtin { bk = Round; _ }, [ y ], _) when y.ty = TFloat -> bits "round" y
    | Call (Func { fmod = "math"; name = ("floor" | "ceil" | "trunc") as name; _ }, [ { e = ToUnion (_, y); _ } ], _) when y.ty = TFloat -> bits name y
    | _ -> None

(* i32(x), f32(x), wrap_u8(x) and the like ([n]): a store into a fixed-width type, its range
   checked (a constant's here, as CPython would raise OverflowError), or a wrap into it. *)
let fixed_cast loc n (x : expr) =
  match (fixed_of_name n, wrap_of_name n) with
  | Some k, _ when fixed_is_float k ->
    let x = match x.ty with
      | TFloat -> x
      | TInt -> to_float x
      | t -> error loc "%s() of a %s is not supported" n (ty_name t) in
    (* f32(1.0 / 3.0): the constant folded, so that a module constant needs no check when it
       is made *)
    let x = match (x.e, const_float x) with
      | (Float _ | Neg { e = Float _; _ }), _ | _, None -> x
      | _, Some v ->
        let lit a = mk (Float (a, Syntax.Float_text.literal a)) TFloat x.loc in
        if v < 0.0 || (v = 0.0 && 1.0 /. v < 0.0) then mk (Neg (lit (Float.neg v))) TFloat x.loc else lit v in
    (* a literal beyond float's range: CPython would raise OverflowError *)
    (match x.e with
     | Float (v, _) | Neg { e = Float (v, _); _ } when k = F32 ->
       let r = Int32.float_of_bits (Int32.bits_of_float v) in
       if Float.abs r = Float.infinity && Float.abs v <> Float.infinity then
         error loc "%s does not fit in f32" (Printf.sprintf "%g" v)
     | _ -> ());
    call_builtin (StoreFixed k) (TFixed k) loc [ x ]
  | Some k, _ | None, Some k -> (
    (* i32(x) keeps x modulo the width, as wrap_i32(x) does: no
       OverflowError. A fixed-width value converts directly (a u64 above 2**63 - 1 too). *)
    match (unwiden x).ty with
    | TFixed k' when k' = k -> unwiden x
    | TFixed k' when not (fixed_is_float k') -> call_builtin (WrapFixed k) (TFixed k) loc [ unwiden x ]
    | TInt -> call_builtin (WrapFixed k) (TFixed k) loc [ Option.value (float_bits x) ~default:x ]
    | _ -> error loc "%s() of a %s is not supported" n (ty_name x.ty))
  | None, None -> assert false

(* -- Flag operators ------------------------------------------------------------------- *)

(* x | y, x & y, x ^ y with a Flag value: Flag values combine into a value of the Flag; an
   IntFlag's with an int too. *)
let flag_binop loc op (x : expr) (y : expr) =
  match (x.ty, y.ty) with
  | TEnum e1, TEnum e2 when e1 == e2 -> mk (Arith (op, x, y)) x.ty loc
  | TEnum ({ ekind = EIntFlag; _ } as en), TInt -> mk (Arith (op, x, call_builtin (EnumOf en) x.ty y.loc [ y ])) x.ty loc
  | TInt, TEnum ({ ekind = EIntFlag; _ } as en) -> mk (Arith (op, call_builtin (EnumOf en) y.ty x.loc [ x ], y)) y.ty loc
  | _ -> error loc "unsupported operand types %s and %s" (ty_name x.ty) (ty_name y.ty)

(* ~flag: the members' bits it lacks *)
let flag_invert loc (x : expr) = call_rt (runtime ~allocates:nothing (CFunc "enum_invert_")) x.ty loc [ x ]

(* -- the built-in exceptions ---------------------------------------------------------- *)

include Exceptions

(* -- operators ---------------------------------------------------------------------- *)

(* a op b of numbers whose right operand is a constant that makes it always raise: a zero
   divisor (ZeroDivisionError) or a negative shift count (ValueError). It raises when it runs,
   catchable, as in CPython; the compiler warns of it (always-raises).
   *)
let warn_always_raises loc op (b : expr) =
  let zero = match (b.ty, const_value b) with
    | TInt, Some 0L -> true
    | TFloat, _ -> (match b.e with Float (0.0, _) | Neg { e = Float (0.0, _); _ } -> true | _ -> false)
    | _ -> false in
  match op with
  | (A.Div | A.FloorDiv | A.Mod) when zero ->
    Syntax.Diag.warn Syntax.Diag.Raises loc ~hint:"divide by a value that is not zero"
      "the divisor is zero: ZeroDivisionError when it runs, as in CPython"
  | (A.LShift | A.RShift) when b.ty = TInt && (match const_value b with Some n -> Int64.compare n 0L < 0 | None -> false) ->
    Syntax.Diag.warn Syntax.Diag.Raises loc ~hint:"shift by a count that is not negative"
      "the shift count is negative: ValueError (negative shift count) when it runs, as in CPython"
  | _ -> ()

(* a op b of ints: an int (a float for /, and for ** of a negative constant exponent);
   constant operands are checked as CPython would raise for them, and a constant result that
   wraps (it does not fit in 64 bits) is a cpython-diff warning. *)
let rec int_binop loc op (a : expr) (b : expr) =
  let e = int_binop_ loc op a b in
  if e.ty = TInt then warn_wrapped e [ a; b ];
  e

and int_binop_ loc op (a : expr) (b : expr) =
  warn_always_raises loc op b;
  match op with
  | A.Add | A.Sub | A.Mult ->
    (match (const_int a, const_int b) with Some x, Some y -> ignore (fold_int loc op x y) | _ -> ());
    mk (Arith (op, a, b)) TInt loc
  | A.FloorDiv | A.Mod -> mk (Arith (op, a, b)) TInt loc   (* a zero divisor faults when it runs *)
  | A.Div -> mk (Arith (A.Div, a, b)) TFloat loc
  | A.Pow -> (
    (* CPython's result is an int for an exponent >= 0 and a float for a negative one: the
       compiler must know which, so the exponent is a constant *)
    match const_int b with
    | Some n when Int64.compare n 0L >= 0 -> mk (Arith (A.Pow, a, b)) TInt loc
    | Some _ -> mk (Arith (A.Pow, to_float a, to_float b)) TFloat loc
    (* (an int or a float: CPython's) *)
    | None when known_when_run ~hinted:(hinted_number a && hinted_number b) loc "whether ** of ints gives an int or a float" ->
      dyn (dyn_binop op) TAny loc [ a; b ]
    | None ->
      (* known only when it runs: an int, and a negative exponent (a float in CPython) is a
         ValueError *)
      mk (Arith (A.Pow, a, b)) TInt loc)
  | A.LShift | A.RShift -> mk (Arith (op, a, b)) TInt loc   (* a negative count faults when it runs *)
  | A.BitAnd | A.BitOr | A.BitXor -> mk (Arith (op, a, b)) TInt loc
  | A.MatMult -> error loc "@ is not supported"

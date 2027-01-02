(* SPDX-License-Identifier: MIT *)
(* Types (Types): which types have equality, an order and a hash, and so what may be a dict's key and a set's element. *)

module A = Syntax.Ast
open Hir
open Context
open Types_generics

(* The members of a union less those whose values may equal another member's and which the
   runtime's py_eq compares with it (std::variant's == does not): a float beside an int or a bool,
   a bytearray beside bytes *)
let less_met ts =
  List.filter (function
      | TFloat -> not (List.mem TInt ts || List.mem TBool ts)
      | TByteArray -> not (List.mem TBytes ts)
      | _ -> true) ts

(* Whether no value of one member of a union equals a value of another (True == 1, an IntEnum
   member equals its int, a StrEnum member its str), so that == compares the member held. *)
let members_apart ts =
  let one p = List.length (List.filter p ts) <= 1 in
  one (function TInt | TFloat | TBool | TFixed _ | TEnum { ekind = EIntEnum | EIntFlag; _ } -> true | _ -> false)
  && one (function TStr | TEnum { ekind = EStrEnum; _ } -> true | _ -> false)
  (* a NamedTuple equals the tuple of its fields, and another NamedTuple of equal ones *)
  && one (function TTuple _ | TTupleOf _ -> true | TClass c -> is_namedtuple c | _ -> false)
  && one (function TSet _ | TFrozenSet _ -> true | _ -> false)
  && one (function TBytes | TByteArray -> true | _ -> false)

(* A type whose == CPython takes from an __eq__ (a dataclass's or a class's own), where the
   generated code would compare objects by identity: `in`, index(), count() and remove() on a
   list of it call each element's __eq__ in order (snakehead::py_contains). *)
let rec compared_by_eq = function
  | TClass p when is_protocol p -> true   (* the object it was made from, which may have one *)
  | TClass k -> k.dataclass || has_gen_eq k || find_method k "__eq__" <> None
  | TVar n -> param_may_be_object n
  | TTuple ts -> List.exists compared_by_eq ts
  | TOptional t | TMaybe t -> compared_by_eq t
  | TUnion ts -> not (members_apart ts) || List.exists compared_by_eq ts
  (* a container in a list: compared item by item, which only the runtime's py_eq does *)
  | TList _ | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _ -> true
  | _ -> false

(* Whether comparing it may call a class's own __eq__, which may do anything (have effects,
   error): the runtime call comparing it is then ordered as a call and may fail. *)
let rec own_eq = function
  | TClass p when is_protocol p -> true
  | TClass k -> find_method k "__eq__" <> None
  | TVar n -> param_may_be_object n
  | TTuple ts | TUnion ts -> List.exists own_eq ts
  | TOptional t | TMaybe t -> own_eq t
  | TList t | TTupleOf t | TSet t | TFrozenSet t -> own_eq t
  | TDict (k, v) -> own_eq k || own_eq v
  | _ -> false

(* Whether a class has the __eq__ @dataclass generates (its eq_). *)
let gen_eq (c : cls) =
  let c = generic_of c in
  c.dataclass && c.deq && not (List.exists (fun m -> m.mname = "__eq__") (generic_of c).methods)

(* The topmost class above [c] (or [c]) with a generated eq_: the one whose objects eq_ takes,
   virtual there where a dataclass below generates its own. *)
let eq_root (c : cls) =
  let rec up (k : cls) best =
    match k.base with
    | Some b when (not b.cbuiltin) && b.chost = None -> up b (if gen_eq b then b else best)
    | _ -> best in
  up (generic_of c) (generic_of c)

(* [c] and the classes below it. *)
let rec subtree (c : cls) = c :: List.concat_map subtree (generic_of c).subclasses

(* Whether [c] is an adapter (Driver.Adapters) of a dataclass with an __eq__ that overrides the generated eq_ above *)
let replaces_gen_eq (c : cls) =
  Class_consts.is_adapter c.cmod && Option.fold ~none:false ~some:has_gen_eq c.base && List.exists (fun m -> m.mname = "__eq__") c.methods

(* Whether == on a dataclass's static type compares as CPython: no class below it has an
   __eq__ written there, which the generated eq_ would not dispatch to. *)
let dc_eq_dispatches (c : cls) =
  List.for_all (fun (s : cls) -> s == generic_of c || replaces_gen_eq s || not (List.exists (fun m -> m.mname = "__eq__") s.methods)) (subtree c)

(* A union == compares as CPython does: members apart, or those that py_eq compares *)
let union_eq_ok ts = members_apart (less_met ts)

(* A union of ints, strs, bools, None and plain Enum members: a std::variant C++'s == compares
   as it is. *)
let plain_union ts = List.for_all (function TInt | TStr | TBool | TNone | TEnum { ekind = EPlain; _ } -> true | _ -> false) ts

(* The class at the top of [c]'s bases with an __eq__ of its own, which takes an object of that class:
   what two objects of classes below it are compared as, whichever each is of. *)
let rec eq_family (c : cls) =
  let g = generic_of c in
  if g.cbuiltin || g.value || g.chost <> None || g.ckind <> CKPlain || g.tparams <> [] then None
  else match Option.bind g.base eq_family with
    | Some k -> Some k
    | None ->
      List.find_map (fun (m : meth) -> match m.msig.params with
          | [ { pty = TClass k; _ } ] when m.mname = "__eq__" && k == g -> Some g
          | _ -> None) g.methods

(* That class of a union's members, where they are all classes of one such family (and None, [none]) *)
let union_family ?(none = false) ts =
  match List.filter (fun t -> not (none && t = TNone)) ts with
  | TClass c :: rest ->
    (match eq_family c with
     | Some k when List.for_all (function TClass d -> (match eq_family d with Some k' -> k' == k | None -> false) | _ -> false) rest -> Some k
     | _ -> None)
  | _ -> None

(* An object hashed and compared by its fields, as @dataclass generates both. *)
let hashed_by_fields (c : cls) =
  (generic_of c).dhash && find_method c "__hash__" = None && find_method c "__eq__" = None && not (is_namedtuple c)

(* An object hashed and compared by its identity, as CPython does where no class of it has a
   __hash__ or an __eq__: a plain class of the program's, whose subclasses have none either
   (require_hashable). The class at the top of its bases, which has the hash_key of them all. *)
let rec identity_root (c : cls) =
  let g = generic_of c in
  if g.dataclass || g.value || g.cbuiltin || g.chost <> None || g.ckind <> CKPlain
  || List.exists (fun (m : meth) -> m.mname = "__eq__" || m.mname = "__hash__") g.methods then None
  else match g.base with
    | None -> Some g
    | Some b -> identity_root b

let rec hash_or_eq_below (c : cls) =
  List.exists (fun (k : cls) -> k.dataclass || hash_or_eq_below k
                                || List.exists (fun (m : meth) -> m.mname = "__eq__" || m.mname = "__hash__") k.methods) (generic_of c).subclasses

(* What can be a dict key or a set element yet: values whose CPython equality is what the
   runtime compares (a float nan by its bits); a
   tuple of them too, nested or not; an object by its own __hash__ (and __eq__); a union of
   members no value of one compares equal to a value of another (an IntEnum member equals its
   int, as 1 == 1.0). *)
(* (where errors make Anys: one is the error there, and not of the whole program, Passes.check_hashed) *)
let any_fields_unhashed = ref (fun () -> false)
let rec hashable = function
  | TClass c when (generic_of c).dhash && find_method c "__hash__" = None && !any_fields_unhashed () && List.exists (fun (f : field) -> f.fty = TAny) (generic_of c).fields -> false
  | TInt | TFloat | TStr | TBytes | TBool | TEnum _ | TFixed _ -> true
  | TLiteral (b, _) -> hashable b
  | TMaybe t -> hashable (or_none t)
  | TTuple ts ->
    List.for_all (function
        | TTuple _ | TTupleOf _ | TUnion _ | TOptional _ | TMaybe _ as t -> hashable t
        | TClass c -> hashed_by_fields c
        | TInt | TFloat | TStr | TBool | TEnum _ | TFixed _ -> true
        | _ -> false) ts
  | TTupleOf t -> hashable (TTuple [ t ])
  | TFrozenSet _ -> true   (* its elements are hashable already *)
  | TClass c when is_namedtuple c ->
    (* by its fields, as a tuple (snakehead::hash_key of its as_tuple_) *)
    List.for_all (fun f -> match base_ty (member_ty c f.fty) with TInt | TFloat | TStr | TBool | TEnum _ -> true | _ -> false) (generic_of c).fields
  | TClass c -> find_method c "__hash__" <> None || identity_root c <> None || (generic_of c).dhash   (* the __hash__ @dataclass generates *)
  (* of those values and of frozen dataclasses, each hashed by its fields *)
  | TUnion ts ->
    List.for_all (function TClass c -> hashed_by_fields c | t -> plain_union [ t ]) ts
    (* or of classes of one family, by the __eq__ and __hash__ of it *)
    || (union_family ts <> None && List.for_all (function TClass c -> find_method c "__hash__" <> None | _ -> false) ts)
  | TOptional (TClass c) -> hashed_by_fields c
  | _ -> false

(* What [hashable] accepts, for the messages. *)
let hashable_kinds =
  "int, float, str, bool, an Enum, a fixed-width number, a tuple of those, a frozenset, an object by its __hash__ or its identity, or a union of int, str, bool, None, plain Enums and frozen dataclasses, or of classes that share a base's __eq__"

(* a dict key or set element in a generic function: a type parameter too, checked where it is
   called (generic_call) *)
let hashable_decl = function TVar _ -> true | t -> hashable t

(* While an expression of a dynamic module with types inferred but for some names is checked as an ordinary module's
   (Check_expr.typed_first): nothing in it is an Any or becomes one, and an operation known only when it runs is an error, for
   which its caller takes dynamic code's *)
let typed_only = ref false

(* Whether an object of [c] may be of a class with an __eq__ and no __hash__ below one that has a __hash__. An ordinary
   module gives such a class one that raises (Decl.with_no_hash), dynamic code finds that it has none when it runs *)
let may_lose_hash (c : cls) =
  List.exists (fun (k : cls) ->
      let own n = List.exists (fun (m : meth) -> m.mname = n) k.methods in
      own "__eq__" && not (own "__hash__") && (k == c || List.memq c (strict_ancestors k)) && (match find_method k "__hash__" with Some m -> not m.mcls.cbuiltin | None -> false)) !all_classes

(* [t] as a dict key ([`Key]), a set element ([`Elt]) or either: an error where it cannot be
   one yet ([decl]: in a declaration, where a type parameter can be one). *)
let require_hashable ?(decl = false) what loc t =
  (* a dataclass hashed by its fields: its hash_key is generated (its fields checked once the
     module is: Check.check_hashed) *)
  let rec mark = function
    | TClass c as t when (generic_of c).dhash && find_method c "__hash__" = None && hashable t ->
      if not (generic_of c).hashed then Implicit.touch ();
      (generic_of c).hashed <- true
    (* a __hash__ of its own beside the __eq__ @dataclass generates, which finds the key (Passes.check_hashed) *)
    | TClass c when find_method c "__hash__" <> None && has_gen_eq c ->
      if not (generic_of c).hashed then Implicit.touch ();
      (generic_of c).hashed <- true
    | TClass c when find_method c "__hash__" = None && identity_root c <> None ->
      let root = Option.get (identity_root c) in
      if not root.hashed then Implicit.touch ();
      root.hashed <- true;
      Closed_world.check ("identity key:" ^ c.cmod ^ "." ^ c.cname) (fun () ->
          if hash_or_eq_below root then
            error loc "%s as a dict key or a set element, by its identity, is not supported yet where a class of the same family has a __hash__ or an __eq__: write them in %s" c.cname root.cname)
    | TTuple ts | TUnion ts -> List.iter mark ts
    | TTupleOf t | TOptional t | TMaybe t -> mark t
    | _ -> () in
  mark t;
  ignore decl;
  (match t with
   | TClass c when (match find_method c "__eq__" with Some m -> is_host_special m | None -> false) && find_method c "__hash__" = None ->
     error loc "a %s is unhashable (CPython: TypeError: unhashable type: '%s'): the host class has an __eq__ and no __hash__" c.cname c.cname
   | _ -> ());
  (match t with
   | TClass c when !typed_only && may_lose_hash c -> error loc "whether a %s has a __hash__ is known only when it runs" c.cname
   | _ -> ());
  if not (hashable_decl t) then
    match what with
    | `Key -> error loc "dict keys must be %s yet" hashable_kinds
    | `Elt -> error loc "set elements must be %s yet" hashable_kinds
    | `Either -> error loc "dict keys and set elements must be %s yet (here %s)" hashable_kinds (ty_name t)

(* The bounds that are no type of their own: Ordered and Hashable, and a Protocol of the program that names them
   among its bases (`class Key(Ordered, Hashable, Protocol)`): its traits, by module and name *)
type traits = { ordered : bool; hashed : bool; numeric : bool }
let no_traits = { ordered = false; hashed = false; numeric = false }
let protocol_traits : (string * string, traits) Hashtbl.t = Hashtbl.create 8
let traits_of (globals : (string, global) Hashtbl.t) (b : A.expr) =
  match b.desc with
  | A.Name n -> (match Hashtbl.find_opt globals n with
      | Some (GTyping "Ordered") -> { no_traits with ordered = true }
      | Some (GTyping "Hashable") -> { no_traits with hashed = true }
      | Some (GTyping "Numeric") -> { no_traits with numeric = true }
      | Some (GClass c) when is_protocol c -> Option.value (Hashtbl.find_opt protocol_traits (c.cmod, c.cname)) ~default:no_traits
      | _ -> no_traits)
  | A.Tuple [ _; { desc = A.Name n; _ } ] when n = Syntax.Read_params.numeric_mark -> { no_traits with numeric = true }
  | _ -> no_traits

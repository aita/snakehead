(* SPDX-License-Identifier: MIT *)
(* Types (Types): whether a value of a type may be stored where another is expected as it is (assignable), and whether
   a class has what a Protocol asks for. *)

module A = Syntax.Ast
open Hir
open Context
open Types_generics
open Types_hints

(* A `T | Any` (TMaybe) as the `T | None` it is held as *)
let held = function TMaybe t -> or_none t | t -> t

(* Whether a value of type [t] may be stored where a [target] is expected as it is. *)
let rec assignable ~target (t : ty) =
  equal_ty target t
  ||
  match (held target, held t) with
  | TOptional _, TNone -> true
  | TOptional a, TOptional b -> assignable ~target:a b   (* Sub | None where Base | None *)
  | TOptional a, b -> assignable ~target:a b
  | TClass d, TClass c -> subclass c d   (* a subclass where its base is expected *)
  | TType (TClass d), TType (TClass c) -> subclass c d   (* type[Sub] where type[Base] is *)
  | TType (TClass d), TType (TVar n) -> (match bound_of n with Some (TBound (TClass c)) -> subclass c d | _ -> false)
  | TType TAny, TType _ -> true
  | TIter a, TGen (b, _, _) -> equal_ty a b   (* a generator is an iterator *)
  | TExcType, TType (TClass c) ->
    (* an exception class's type object where a type[BaseException] is expected *)
    let rec root (k : cls) = match k.base with Some b -> root b | None -> k in
    let r = root c in
    r.cbuiltin && r.cname = "BaseException"
  | TLiteral (b, ls), TLiteral (b', ms) -> equal_ty b b' && List.for_all (fun m -> List.mem m ls) ms
  | b, TLiteral (b', _) -> equal_ty b b'   (* Literal['a'] where a str is expected *)
  | _ -> false

(* Whether a value of type [t] is stored in the union [target] as it is: a member's value (or a
   subclass's), or a union of some of the members. *)
let member_of_union ~target (t : ty) =
  match (held target, held t) with
  | TUnion ts, TUnion us -> List.for_all (fun u -> List.exists (fun m -> assignable ~target:m u) ts) us
  | TUnion ts, _ -> List.exists (fun m -> assignable ~target:m t) ts
  | _ -> false

(* -- Protocols ------------------------------------------------------------------------ *)

(* The methods of classes of dynamic code whose objects a Protocol of typed code takes, with other types than the Protocol's: by the class's module,
   its name and the method, the Protocol's module and name, and the signature where that names no class. The program is loaded again, with a
   bridge of the Protocol's signature over each (Decl.protocol_bridges). Lifetime: one program *)
let wanted_bridges : (string * string * string, string * string * signature option) Hashtbl.t = Hashtbl.create 4
let want_bridge (c : cls) (p : cls) (pm : meth) (cm : meth) =
  let c = generic_of c and key = (cm.mcls.cmod, cm.mcls.cname, cm.mname) in
  let open_ (s : signature) = List.exists Implicit.open_param s.params || Implicit.is_placeholder s.ret in
  let rec plain = function
    | TInt | TFloat | TBool | TStr | TBytes | TNone | TAny -> true
    | TList t | TOptional t | TTupleOf t | TSet t -> plain t
    | TTuple ts | TUnion ts -> List.for_all plain ts
    | TDict (k, v) -> plain k && plain v
    | _ -> false in
  if (Hashtbl.mem dynamic_mods c.cmod || Hashtbl.mem mixed_mods c.cmod) && Hashtbl.mem dynamic_mods cm.mcls.cmod && not (Hashtbl.mem wanted_bridges key)
     && not (open_ pm.msig || open_ cm.msig) then begin
    let shape = if List.for_all (fun (q : param) -> plain q.pty && q.pdefault = None) pm.msig.params && plain pm.msig.ret then Some pm.msig else None in
    Hashtbl.replace wanted_bridges key (p.cmod, p.cname, shape);
    raise Class_consts.Load_again
  end

(* Whether an object of [c] may have a value of its own, or of a class below, where [c] has the method [name] (Dynamic.given) *)
let own_value_over ?(known = false) (c : cls) name =
  (* (a name of the compiler's: no program stores it) *)
  not (String.starts_with ~prefix:own_prefix name) &&
  let dynamic (c : cls) = Hashtbl.mem dynamic_mods c.cmod in
  let rec above (c : cls) = dynamic c || (match c.base with Some b -> above b | None -> false) in
  Hashtbl.length dynamic_mods > 0 && Dynamic.is_stored name
  (* (a private one of a standard module's that CPython's class has not: what a program stores by that name is a member of its own) *)
  && not (has_ours c name || String.starts_with ~prefix:"_snk_" name)
  (* (nor the method behind a bridge, whose name no program has: the bridge calls it, Decl.is_bridge) *)
  && not (String.starts_with ~prefix:Hir.own_prefix name)
  && Dynamic.given ~first:(above c) ~known c.cname name

(* Why class [c] does not conform to Protocol [p] (None when it does): every attribute of p is
   one of c's of the same type (mypy's invariance), every method of p one of c's taking the same
   types and giving the same type (or a subclass of a class). A class conforms by its members
   alone (structural subtyping); each check that passes makes c's methods implementations of
   p's, which a call through p may run (the effects and escape analyses read them as
   overrides). *)
let conform_error (c : cls) (p : cls) : string option =
  if c == p then None
  else if c.value then Some (c.cname ^ " is a value struct (a frozen dataclass or NamedTuple of values), which cannot be used as a Protocol yet")
  else if c.chost <> None || c.cbuiltin then Some (c.cname ^ " is a host or built-in class, which cannot be used as a Protocol yet")
  else begin
    !ensure_fields_hook (generic_of c);
    let field_err (pf : field) =
      match find_field c pf.fname with
      | None when (match find_method c pf.fname with Some m -> is_property m | None -> false) ->
        Some (Printf.sprintf "its %s is a property, where %s's is an attribute, which can be assigned too (declare it in %s as a property to read it only)" pf.fname p.cname p.cname)
      | None -> Some (Printf.sprintf "it has no attribute %s" pf.fname)
      | Some _ when has_class_value c pf.fname -> Some (Printf.sprintf "its attribute %s is the class's where the object has none, which is not supported yet" pf.fname)
      | Some f ->
        let t = member_ty c f.fty in
        if equal_ty t pf.fty then None
        else Some (Printf.sprintf "its attribute %s is of type %s, where %s's is of type %s" pf.fname (ty_name t) p.cname (ty_name pf.fty)) in
    let sig_text ps r = "(" ^ String.concat ", " (List.map ty_name ps) ^ ") -> " ^ ty_name r in
    let gives t u = equal_ty t u || (match (u, t) with TClass b, TClass d -> not (is_protocol b) && subclass d b | _ -> false) in
    (* (what is only read: an object where one or None is expected too, the same pointer) *)
    let reads t u = gives t u || (match (u, t) with TOptional (TClass _ as b), (TClass _ as d | TOptional (TClass _ as d)) -> gives d b | _ -> false) in
    (* (a bridge of the Protocol's types over a method of dynamic code is what the call through the Protocol takes) *)
    let method_of n = match plain_method c n with Some m when List.mem_assq m !Hir.bridges -> Some m | _ -> find_method c n in
    let meth_err (pm : meth) =
      match method_of pm.mname with
      (* a property is only read: a property of the class or a field gives it, of its type or of a class below it *)
      | found when is_property pm ->
        let had what t =
          if reads t pm.msig.ret then None
          else Some (Printf.sprintf "its %s %s is of type %s, where %s's is of type %s" what pm.mname (ty_name t) p.cname (ty_name pm.msig.ret)) in
        (match found, find_field c pm.mname with
         | Some cm, _ when is_property cm -> had "property" (member_ty c cm.msig.ret)
         | Some _, _ -> Some (Printf.sprintf "its %s is a method, where %s's is a property" pm.mname p.cname)
         | None, Some _ when has_class_value c pm.mname ->
           Some (Printf.sprintf "its attribute %s is the class's where the object has none, which is not supported yet" pm.mname)
         | None, Some f -> had "attribute" (member_ty c f.fty)
         | None, None when const_owner c pm.mname <> None ->
           Some (Printf.sprintf "its %s is a value of the class, which is not supported as a Protocol's property yet" pm.mname)
         | None, None -> Some (Printf.sprintf "it has no attribute %s" pm.mname))
      | None -> Some (Printf.sprintf "it has no method %s" pm.mname)
      | Some _ when own_value_over ~known:true c pm.mname ->
        Some (Printf.sprintf "an object may have another value for its method %s, which dynamic code of the program stores: a call through a Protocol does not look it up yet" pm.mname)
      | Some cm ->
        let cps = List.map (fun q -> member_ty c q.pty) cm.msig.params and cr = member_ty c cm.msig.ret in
        let pps = List.map (fun q -> q.pty) pm.msig.params in
        let ret_ok = not (is_property cm) && gives cr pm.msig.ret in
        (* (whether the values are the same: Decl.check_protocol_calls, of the calls that leave one out) *)
        let other_default = if List.length cps <> List.length pps then None else
            List.find_opt (fun ((q : param), (r : param)) -> match q.pdefault, r.pdefault with
                | Some _, None -> true
                | _ -> false) (List.combine pm.msig.params cm.msig.params) in
        (* how a caller through the Protocol may give each: what the names are is asked where one is given by its name *)
        let kind_ok (q : param) (r : param) = match q.pkind, r.pkind with
          | (VarArgs | KwArgs), _ | _, (VarArgs | KwArgs) -> q.pkind = r.pkind
          | KwOnly, k -> k <> PosOnly
          | (Positional | PosOnly), k -> k <> KwOnly in
        let other_kind = if List.length cps <> List.length pps then None else
            List.find_opt (fun (q, r) -> not (kind_ok q r)) (List.combine pm.msig.params cm.msig.params) in
        if other_kind <> None then
          let q, r = Option.get other_kind in
          let kind (p : param) = match p.pkind with VarArgs | KwArgs -> "one of any number" | KwOnly -> "taken by keyword alone" | PosOnly -> "taken by position alone" | Positional -> "taken by position too" in
          Some (Printf.sprintf "the parameter %s of its method %s is %s, where %s's %s is %s" r.pname pm.mname (kind r) p.cname q.pname (kind q))
        else if List.length cps = List.length pps && List.for_all2 equal_ty cps pps && ret_ok then
          Option.map (fun ((q : param), (r : param)) ->
              Printf.sprintf "the parameter %s of its method %s has no default value, where %s's %s has one" r.pname pm.mname p.cname q.pname) other_default
        else begin
          want_bridge c p pm cm;
          Some (Printf.sprintf "its method %s is %s, where %s's is %s" pm.mname (sig_text cps cr) p.cname (sig_text pps pm.msig.ret))
        end in
    match List.find_map field_err p.fields with
    | Some e -> Some e
    | None -> (
      match List.find_map meth_err p.methods with
      | Some e -> Some e
      | None ->
        List.iter (fun (pm : meth) ->
            Implicit.touch ();
            pm.mvirtual <- true;
            (* (none: a field, which gives a property) *)
            Option.iter (fun cm -> if not (List.memq cm pm.moverrides) then pm.moverrides <- pm.moverrides @ [ cm ]) (method_of pm.mname)) p.methods;
        None)
  end

(* The class a value of type [t] is, for a conformance check: a class, or a type parameter's
   class bound (a Protocol parameter's own Protocol). *)
let class_of_value t =
  match t with
  | TClass c -> Some c
  | TVar n -> (match bound_of n with Some (TBound (TClass b)) -> Some b | _ -> None)
  | _ -> None

(* Protocol [p]'s wrapper P_of[T]: a heap object holding a T that conforms (its field obj),
   deriving from P; made once per Protocol. *)
let wrapper_name (p : cls) =
  match String.index_opt p.cname '[' with
  | Some i -> String.sub p.cname 0 i ^ "[of, " ^ String.sub p.cname (i + 1) (String.length p.cname - i - 1)   (* (Source_of_int_ in C++) *)
  | None -> p.cname ^ "_of"

let wrapper_of (p : cls) =
  match Hashtbl.find_opt erased (p.cmod, p.cname) with
  | Some w -> w
  | None ->
    let obj = { fname = "obj"; fty = TVar "T"; fdefault = None; floc = p.cloc; fopts = plain_fopts () } in
    let w = { (builtin_class (wrapper_name p) (Some p)) with
              cbuiltin = false; cloc = p.cloc; cmod = p.cmod; dataclass = true; ckind = CKErased p;
              tparams = [ { A.tname = "T"; tbound = None; tloc = p.cloc } ];
              fields = [ obj ]; dfields = [ obj ] } in
    Hashtbl.replace erased (p.cmod, p.cname) w;
    w

(* A value [e] of a class that conforms to Protocol [p], stored as a P: a new P_of[T] holding it
   (an allocation, which the escape analysis may put in the frame). *)
let erase (p : cls) (e : expr) =
  let i = instantiate (wrapper_of p) [ e.ty ] in
  mk (Call (Ctor (i, fresh_site ()), [ e ], [ 0 ])) (TClass p) e.loc

(* The types snakehead.Ordered admits: those sorted() orders without a key (Builtins.sortable),
   which C++ orders as CPython does. *)
let ordered = function
  | TInt | TFloat | TStr | TBool | TFixed _ | TLiteral ((TInt | TFloat | TStr), _) -> true
  | TTuple ts -> List.for_all (function TInt | TFloat | TStr | TBool -> true | _ -> false) ts
  | _ -> false

(* A class of the program whose objects snakehead.types.Ordered admits: one with the four order methods, each of
   an object of its own class or of one above it, or the order of @dataclass(order=True) or of a
   NamedTuple. *)
let order_methods = [ "__lt__"; "__le__"; "__gt__"; "__ge__" ]
let ordered_class (c : cls) =
  not (c.cbuiltin || c.chost <> None || is_protocol c || is_typeddict c) && c.targs = [] && c.tparams = []
  && (is_namedtuple c || c.dorder
      || List.for_all (fun n -> match find_method c n with
          | Some { msig = { params = [ { pty = TClass k; _ } ]; ret = TBool; _ }; mhost = None; _ } -> subclass c k
          | _ -> false) order_methods)

(* Those the program gives a type parameter *)
let ordered_classes () = List.filter ordered_class !Type_args.classes

(* Whether == or != (or, with [order], an order) of two values of a type parameter may run a method of such a class *)
let param_methods ?(order = false) () =
  ordered_classes () <> []
  || not order && List.exists (fun c -> has_gen_eq c || find_method c "__eq__" <> None || find_method c "__ne__" <> None) !Type_args.classes

(* Whether a type a call binds a type parameter to meets its bound or constraints: a subclass
   of a class bound; exactly int, float, str or bool for those (a bool for `T: int` would be a
   C++ bool where the body computes with ints); one of the constraints. A type parameter of the
   caller meets them through its own. *)
let rec satisfies (t : ty) (b : tbound) =
  match t with
  | TVar n -> (
    match bound_of n with
    | Some (TBound tb) -> satisfies tb b
    | Some (TConstraints cs) -> List.for_all (fun c -> satisfies c b) cs
    | Some TOrdered -> b = TOrdered
    | None -> false)
  | _ -> (
    match (t, b) with
    | TClass c, TOrdered -> ordered_class c
    | _, TOrdered -> ordered t
    | TClass c, TBound (TClass d) when is_protocol d -> conform_error c d = None
    | TClass c, TBound (TClass d) -> subclass c d
    | _, TBound b -> equal_ty t b
    | _, TConstraints cs -> List.exists (equal_ty t) cs)

let () = satisfies_hook := satisfies

(* An IntEnum or StrEnum member as its value (an int or a str); other values as they are. *)
let enum_as_value (e : expr) =
  match e.ty with
  | TEnum ({ ekind = EIntEnum | EStrEnum | EIntFlag; _ } as en) ->
    let ty = if en.ekind = EStrEnum then TStr else TInt in
    Builtin_facts.call_ EnumValue ty e.loc [ e ] [ 0 ]
  | _ -> e

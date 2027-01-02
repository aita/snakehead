(* SPDX-License-Identifier: MIT *)
(* Declarations (Decl): classes, with their bases, decorators, constants and methods. *)

open Hir
open Context
open Types
open Decl_defaults
open Decl_signatures
open Decl_shapes
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module Lower = H1.Lower

let error = Syntax.Diag.error

(* -- a module's declarations ------------------------------------------------------ *)

(* The Enums among a module's reachable definitions [ordered], declared (before the classes,
   so that annotations can name them); each comes back with its methods, which are checked
   as functions later. *)
let declare_enums menv ~check_value (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when enum_kind_of menv c <> None ->
        let en, ms = enum_decl menv ~check_value c s in
        Hashtbl.replace menv.globals c.cname (GEnum en);
        Some (en, ms)
      | _ -> None) ordered

(* The other classes: made, so that annotations can name them; filled in by class_header and
   class_members. *)
let declare_classes menv mod_name (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when enum_kind_of menv c = None ->
        let cls = { (builtin_class c.cname None) with cbuiltin = false; cloc = s.sloc; fields_done = false;
                                                      doc = W.docstring c.cbody; cmod = mod_name; tparams = c.ctype_params } in
        Hashtbl.replace menv.globals c.cname (GClass cls);
        all_classes := cls :: !all_classes;
        Some (cls, c, s)
      | _ -> None) ordered

(* The names of each class's `__slots__ = (...)`, mangled, by module and class. What an object holds stays as it is:
   what CPython refuses of such a class is refused when compiling (declare_slots, check_slots). *)
let slots : (string * string, string list) Hashtbl.t = Hashtbl.create 8

let slots_value (s : A.stmt) = match s.s with
  | A.Assign ([ { desc = A.Name ("__slots__", _); _ } ], v) | A.AnnAssign ({ desc = A.Name ("__slots__", _); _ }, _, Some v, _) -> Some v
  | _ -> None

let declared_slots (c : cls) = let g = generic_of c in Hashtbl.find_opt slots (g.cmod, g.cname)

(* What a class with slots has of its own by them: `__slots__`, and a descriptor for each *)
let slot_names (c : cls) =
  let g = generic_of c in
  match declared_slots g with
  | Some ns -> "__slots__" :: ns
  | None -> if g.dslots then "__slots__" :: List.map (fun (f : field) -> f.fname) g.dfields else []

(* Whether an object of [c] has a __dict__: a class above it, or it, says no slots (typing's Protocol and
   Generic and abc's ABC do) *)
let rec has_dict (c : cls) =
  let g = generic_of c in
  let bare = g.ckind = CKProtocol || (g.cname = "ABC" && Stdmods.is_std_module g.cmod) in
  g.chost <> None || g.cbuiltin
  || (declared_slots g = None && not g.dslots && not bare)
  || (match g.base with Some b -> has_dict b | None -> false)

(* Whether an object of [c], or of a class below it, has a __dict__ *)
let rec family_has_dict (c : cls) = has_dict c || List.exists family_has_dict (generic_of c).subclasses

let declare_slots (cls : cls) (c : A.classdef) =
  let key = (cls.cmod, cls.cname) in
  Hashtbl.remove slots key;
  (* (dynamic code's is a class attribute as well: Dynamic.class_attrs) *)
  match List.filter_map (fun s -> Option.map (fun v -> (s, v)) (slots_value s)) c.cbody with
  | [] -> ()
  | _ :: ((s : A.stmt), _) :: _ -> error s.sloc "__slots__ is given twice in class %s" cls.cname
  | [ (st, v) ] ->
    if cls.ckind <> CKPlain then error st.sloc "__slots__ in a NamedTuple, a TypedDict or a Protocol is not supported";
    let name (e : A.expr) = match e.desc with
      | A.Constant (A.Str n) -> (n, e.loc)
      | _ -> error e.loc "__slots__ takes a tuple or a list of names written out, or one name" in
    let names = match v.desc with
      | A.Tuple xs | A.List xs | A.Set xs -> List.map name xs
      | _ -> [ name v ] in
    let identifier n =
      let n = Syntax.Own_member.unmarked n in
      n <> "" && not (n.[0] >= '0' && n.[0] <= '9')
      && String.for_all (fun ch -> ch = '_' || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || Char.code ch >= 128) n in
    let bound = W.assigned_names (List.filter (fun s -> slots_value s = None && (match s.A.s with A.AnnAssign (_, _, None, _) -> false | _ -> true)) c.cbody) in
    List.iter (fun n -> Hashtbl.replace bound n ()) (W.other_bindings c.cbody);
    let names = List.map (fun (n, loc) ->
        if not (identifier n) then error loc "__slots__ must be identifiers (CPython raises TypeError)";
        if n = "__dict__" || n = "__weakref__" then error loc "%s in __slots__ is not supported yet" n;
        let m = Syntax.Mangle.mangle cls.cname n in
        if Hashtbl.mem bound m then error loc "'%s' in __slots__ conflicts with class variable (CPython raises ValueError)" m;
        m) names in
    if cls.dslots then error st.sloc "%s already specifies __slots__ (CPython raises TypeError): leave out slots=True or __slots__" cls.cname;
    Hashtbl.replace slots key names;
    cls.dslots <- true

(* Once the fields of [c] are known: one that no __slots__ of the class or above it names cannot be assigned *)
let check_slots (c : cls) =
  let c = generic_of c in
  if declared_slots c <> None && not (has_dict c) then
    List.iter (fun (f : field) ->
        let named (k : cls) =
          let g = generic_of k in
          match declared_slots g with Some ns -> List.mem f.fname ns | None -> g.dslots && List.exists (fun (h : field) -> h.fname = f.fname) g.fields in
        if not (List.exists named (c :: strict_ancestors c)) then
          error f.floc "%s is not in the __slots__ of %s: assigning it raises AttributeError ('%s' object has no attribute '%s' and no __dict__ for setting new attributes)"
            f.fname c.cname c.cname f.fname) c.fields

(* The dataclasses declared with unsafe_hash=True and with kw_only=True. *)
let dc_unsafe_hash : cls list ref = ref []
let dc_kw_only : cls list ref = ref []
(* ... of match_args=False: no __match_args__ of its own *)
let dc_no_match_args : cls list ref = ref []

(* `class IntBox(Box[int])`, `class Pair[T](Box[list[T]])`: the base is the instance the class names.
   A type parameter of the class and one of a generic class above it may share a name only where they
   are the same type (`class Sub[T](Box[T])`), since a member's type names its class's (Types.member_ty). *)
let generic_base menv (cls : cls) loc (b : S.expr) =
  let saved = fctx.type_vars and saved_b = fctx.type_bounds in
  fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) cls.tparams;
  fctx.type_bounds <- type_param_bounds menv cls.tparams;
  as_base := true;
  let t = Fun.protect ~finally:(fun () -> as_base := false; fctx.type_vars <- saved; fctx.type_bounds <- saved_b) (fun () -> ann_ty menv b) in
  match t with
  (* (a generic Protocol's instance, as a Protocol by its name) *)
  | TClass i when Types.instance_of_protocol i <> None -> cls.base <- Some i   (* (class_header leaves it out) *)
  | TClass ({ origin = Some g; _ } as i) ->
    if maker g <> None then error loc "deriving from %s is not supported: the arguments of its call choose its type parameter; hold one in a field" g.cname;
    if g == cls then error loc "%s cannot derive from itself" cls.cname;
    if g.ckind <> CKPlain then error loc "deriving from %s is not supported" (ty_name t);
    cls.base <- Some i;
    let named = Hashtbl.create 4 in
    let note n t =
      match Hashtbl.find_opt named n with
      | Some u when not (equal_ty t u) ->
        error loc "the type parameter %s names %s in one class of %s's chain and %s in another: not supported yet; give the type parameter of %s another name"
          n (ty_name t) cls.cname (ty_name u) cls.cname
      | _ -> Hashtbl.replace named n t in
    List.iter (fun (p : A.type_param) -> note p.tname (TVar p.tname)) cls.tparams;
    List.iter (fun (k : cls) ->
        if k.origin <> None then List.iter2 (fun (p : A.type_param) a -> note p.tname a) (generic_of k).tparams k.targs) (i :: strict_ancestors i)
  | t -> error loc "deriving from %s is not supported" (ty_name t)

(* The Protocols a Protocol names beside Protocol itself (`class ReadSeeker(Reader, Seeker, Protocol)`), with their
   places: it has the members of all of them (protocol_members) *)
let protocol_bases : (cls * (cls * A.loc) list) list ref = ref []

(* The Protocols that a class which is none names among its bases: the file, the place, the class and the Protocol. Lifetime: a load *)
let named_protocols : (string * A.loc * cls * cls) list ref = ref []

(* The methods that a class leaves out of a Protocol it names, whose bodies there give nothing: abstract ones of its own, so that an
   object of it cannot be made and a class below may have them, as mypy takes it. One that returns None is there as CPython's is. *)
let leave_out (cls : cls) =
  if not (Hashtbl.mem Types.dynamic_mods cls.cmod) then
    List.iter (fun (_, _, k, (p : cls)) ->
        if k == cls then List.iter (fun (pm : meth) ->
            if find_method cls pm.mname = None then begin
              let params = List.map (fun (q : param) -> { q with pvar = new_var q.pname q.pty }) pm.msig.params in
              let mast = if pm.msig.ret = TNone then { pm.mast with body = [ { A.s = A.Pass; sloc = pm.mloc } ] } else pm.mast in
              cls.methods <- cls.methods @ [ { pm with mcls = cls; mast; msig = { pm.msig with params }; moverrides = []; mvirtual = false } ];
              if pm.msig.ret <> TNone then begin
                Hashtbl.replace Stdmods.abstract (Stdmods.abstract_key cls pm.mname) ();
                Hashtbl.replace Stdmods.left_out (Stdmods.abstract_key cls pm.mname) p.cname
              end
            end) p.methods) (List.rev !named_protocols)

(* Where an object of a class that names Protocols, or of one below it, is made (Check_classes.construct): it must have their attributes *)
let made_of_named : (string * A.loc * cls) list ref = ref []
let note_made loc (c : cls) =
  let rec named (k : cls) = List.exists (fun (_, _, x, _) -> x == generic_of k) !named_protocols || (match k.base with Some b -> named b | None -> false) in
  if !named_protocols <> [] && named c then made_of_named := (!Syntax.Diag.file, loc, c) :: !made_of_named

let named_protocol menv (b : S.expr) = match b.desc with
  | S.Name n -> Hashtbl.find_opt menv.globals n = Some (GTyping "Protocol")
  | _ -> false
(* A class's base and decorators (@dataclass, @dataclass(frozen=True, order=True, ...)). *)
let class_header menv (cls, (c : A.classdef), (s : A.stmt)) =
  let structural = match c.bases with
    | [ { desc = S.Name b; _ } ] -> (
      match Hashtbl.find_opt menv.globals b with
      | Some (GTyping ("NamedTuple" | "TypedDict" | "Protocol" as k)) -> Some k
      | _ -> None)
    | bs when List.length bs > 1 && List.exists (named_protocol menv) bs -> Some "Protocol"
    | _ -> None in
  (* (below one of its own module: Syntax.Typing_forms) *)
  (match c.bases with
   | [ { desc = S.Name b; loc } ] when (match Hashtbl.find_opt menv.globals b with Some (GClass bc) -> bc != cls && is_typeddict bc | _ -> false) ->
     error loc "a TypedDict below %s, one of another module or one defined after it, is not supported yet: write its keys here too" b
   | _ -> ());
  if c.keywords <> [] && structural <> Some "TypedDict" then if !Dynamic.hooks_found then raise Class_consts.Load_again else error s.sloc "class keywords (metaclasses) are not supported";
  (match structural with
   | Some k ->
     if c.ctype_params <> [] && k <> "Protocol" then error s.sloc "a generic %s is not supported yet" k;
     List.iter (fun (d : A.expr) -> error d.loc "a decorator on a %s is not supported" k) c.cdecorators;
     (match k with
      | "NamedTuple" ->
        (* a frozen dataclass that is also a tuple (COMPILER.md, "Structural types") *)
        cls.ckind <- CKNamedTuple; cls.dataclass <- true; cls.frozen <- true
      | "Protocol" ->
        cls.ckind <- CKProtocol;
        let note_traits (t : Types.traits) =
          let k = (cls.cmod, cls.cname) in
          let u = Option.value (Hashtbl.find_opt Types.protocol_traits k) ~default:Types.no_traits in
          Hashtbl.replace Types.protocol_traits k { ordered = t.ordered || u.ordered; hashed = t.hashed || u.hashed; numeric = false } in
        Hashtbl.remove Types.protocol_traits (cls.cmod, cls.cname);   (* (a program compiled before) *)
        let above = List.filter_map (fun (b : S.expr) ->
            if named_protocol menv b then None
            else match b.desc with
              | S.Name _ when Types.traits_of menv.globals b <> Types.no_traits
                              && (match b.desc with S.Name n -> (match Hashtbl.find_opt menv.globals n with Some (GClass _) -> false | _ -> true) | _ -> false) ->
                if (Types.traits_of menv.globals b).numeric then error b.loc "Numeric among a Protocol's bases is not supported yet: it is the bound of a type parameter alone";
                note_traits (Types.traits_of menv.globals b);
                None
              | S.Name n -> (match Hashtbl.find_opt menv.globals n with
                  | Some (GClass p) when p != cls ->
                    if is_protocol p then note_traits (Types.traits_of menv.globals b);
                    Some (p, b.loc)
                  | _ -> error b.loc "a Protocol's bases are Protocols: %s is not one" n)
              | S.Subscript ({ desc = S.Name n; _ }, _) when (match Hashtbl.find_opt menv.globals n with Some (GClass p) -> is_protocol p && p.tparams <> [] | _ -> false) ->
                let saved = fctx.type_vars and saved_b = fctx.type_bounds in
                fctx.type_vars <- List.map (fun (t : S.type_param) -> t.tname) cls.tparams;
                fctx.type_bounds <- type_param_bounds menv cls.tparams;
                as_base := true;
                (match Fun.protect ~finally:(fun () -> as_base := false; fctx.type_vars <- saved; fctx.type_bounds <- saved_b) (fun () -> ann_ty menv b) with
                 | TClass p -> Some (p, b.loc)
                 | _ -> None)
              | _ -> error b.loc "a Protocol's base is the name of a Protocol, or a generic one with its type arguments") c.bases in
        if above <> [] then protocol_bases := (cls, above) :: !protocol_bases
      | _ ->
        let total = List.fold_left (fun _ (kw : A.keyword) ->
            match (kw.arg, kw.value.desc) with
            | Some "total", A.Constant (A.Bool b) -> b
            | _ -> error kw.kloc "only total=True or total=False is supported on a TypedDict") true c.keywords in
        (* the keys not required, filled in by class_members: all of them when total=False
           (marked by the empty name until then) *)
        cls.ckind <- CKTypedDict (if total then [] else [ "" ]);
        (* its keys are fields, made by its constructor (dict syntax), printed and compared as
           a dict: the dataclass machinery with a repr, an __eq__ and a constructor of its own *)
        cls.dataclass <- true)
   | None ->
  (* `class File(Reader, Source[str])`, Reader and Source Protocols: what CPython's class takes of them is their methods, which have no
     body here; so they are no bases, and the class is checked to have what they ask for (check_protocol_calls) *)
  let is_named_protocol (b : S.expr) = match b.desc with
    | S.Name n | S.Subscript ({ desc = S.Name n; _ }, _) -> (match Hashtbl.find_opt menv.globals n with Some (GClass p) -> is_protocol p && p != cls | _ -> false)
    | _ -> false in
  let protocols, bases = List.partition is_named_protocol c.bases in
  List.iter (fun (b : S.expr) ->
      let p = match b.desc with
        | S.Subscript _ -> generic_base menv cls b.loc b; let p = cls.base in cls.base <- None; p
        | _ -> (match ann_ty menv b with TClass p -> Some p | _ -> None) in
      Option.iter (fun p -> named_protocols := (!Syntax.Diag.file, b.loc, cls, p) :: !named_protocols) p) protocols;
  (match bases with
   | [] -> ()
   | [ { desc = S.Name b; loc } ] -> (
     match Hashtbl.find_opt menv.globals b with
     | Some (GClass bc) ->
       let rec reaches (k : cls) = k == cls || (match k.base with Some x -> reaches x | None -> false) in
       if reaches bc then error loc "%s cannot derive from itself" cls.cname;
       if bc.tparams <> [] then
         error loc "the generic class %s needs its type arguments here: %s[%s]" b b (String.concat ", " (List.map (fun (p : S.type_param) -> p.tname) bc.tparams));
       if Hashtbl.mem Types.dynamic_mods cls.cmod && cls.cmod <> Dynamic.enum_module && cls.cmod <> Syntax.Module_stores.re_flags && Dynamic.is_enum_base bc && not (Hashtbl.mem Dynamic.own_enums (!Syntax.Diag.file, cls.cname)) then
         error loc "an Enum derived from another module's (%s) is not supported in dynamic code yet: derive it from Enum" b;
       (* (by the names: a method that nothing is known to call is not declared) *)
       if not (Hashtbl.mem Types.dynamic_mods cls.cmod) then
         List.iter (fun (h, _) -> if Syntax.Attribute_hooks.above h bc.cname then
             error loc "a class of typed code below %s, which has a %s, is not supported yet: mark the module as dynamic code (# snakehead: mode=python)" b h)
           Syntax.Attribute_hooks.methods;
       cls.base <- Some bc
     | _ -> error loc "unknown base class %s" b)
   | [ ({ desc = S.Subscript _; loc } as b) ] -> generic_base menv cls loc b
   | _ -> error s.sloc "multiple inheritance is not supported");
  (match cls.base with Some b when not b.cbuiltin -> let b = generic_of b in b.subclasses <- b.subclasses @ [ cls ] | _ -> ());
  List.iter (fun (d : A.expr) ->
      cls.decorators <- cls.decorators @ [ d.loc ];
      match d.desc with
      | A.Name ("dataclass", _) -> cls.dataclass <- true
      | A.Name ("final", _) ->
        if Hashtbl.find_opt menv.globals "final" <> Some (GTyping "final") then error d.loc "@final needs `from typing import final`";
        Hashtbl.replace final_classes (Stdmods.abstract_key cls "") ()
      | A.Call ({ desc = A.Name ("dataclass", _); _ }, [], kws) ->
        cls.dataclass <- true;
        List.iter (fun (k : A.keyword) ->
            let flag () = match k.value.desc with
              | A.Constant (A.Bool b) -> b
              | _ -> error k.value.loc "@dataclass(%s=...) takes True or False" (Option.value k.arg ~default:"**") in
            match k.arg with
            | Some "frozen" -> cls.frozen <- flag ()
            | Some "eq" -> cls.deq <- flag ()
            | Some "order" -> cls.dorder <- flag ()
            | Some "repr" -> cls.drepr <- flag ()
            | Some "unsafe_hash" -> if flag () then dc_unsafe_hash := cls :: !dc_unsafe_hash
            | Some "kw_only" -> if flag () then dc_kw_only := cls :: !dc_kw_only
            (* __slots__ only keeps attributes outside the fields from being added, which the
               subset never does *)
            | Some "slots" -> cls.dslots <- flag ()   (* vars() of one is CPython's TypeError *)
            | Some "match_args" -> if not (flag ()) then dc_no_match_args := cls :: !dc_no_match_args
            | Some "init" -> cls.dnoinit <- not (flag ())
            | Some a -> error k.kloc "@dataclass(%s=...) is not supported" a
            | None -> error k.kloc "** arguments are not supported") kws
      | _ -> error d.loc "unsupported class decorator") c.cdecorators);
  declare_slots cls c;
  if cls.dorder && not cls.deq then error s.sloc "@dataclass(order=True) needs eq=True (CPython raises ValueError)";
  (* a generated __hash__ (an explicit one wins, class_members): eq and frozen, or unsafe_hash;
     a NamedTuple hashes as its tuple instead (Structural.nt_decls) *)
  cls.dhash <- cls.dataclass && cls.ckind = CKPlain && (List.memq cls !dc_unsafe_hash || (cls.deq && cls.frozen));
  (* the instances made of it already (a class above it derives from `Box[Item[int]]`) *)
  List.iter (fun (i : cls) ->
      if (match i.origin with Some g -> g == cls | None -> false) then begin
        i.base <- instance_base cls i.targs;
        i.dataclass <- cls.dataclass; i.frozen <- cls.frozen; i.deq <- cls.deq; i.dorder <- cls.dorder; i.drepr <- cls.drepr;
        i.dhash <- cls.dhash; i.dslots <- cls.dslots; i.dnoinit <- cls.dnoinit; i.ckind <- cls.ckind
      end) pctx.instances;
  if cls.dataclass && (match cls.base with Some b -> List.exists (fun (k : cls) -> k.origin <> None && k.dataclass) (b :: strict_ancestors b) | None -> false) then
    error s.sloc "a dataclass deriving from a generic dataclass is not supported yet"

(* The module's constants (NAME: Final = value of literals and constants); its other variables
   are the initialisation's (Check.module_init). *)
let declare_constants menv ~const mod_name (ordered : A.stmt list) =
  List.iter (fun (s : A.stmt) ->
      let define n v =
        let x = at_def_time (fun () -> unwiden (const menv v)) in   (* X: Final = i32(3): an i32 *)
        (* a str constant: one literal (of literals and other str constants joined by +), which
           each use reads as written there (Check_expr.check_name) *)
        let rec text (e : expr) = match e.e with
          | Str s -> Some s
          | Arith (A.Add, a, b) -> (match (text a, text b) with Some a, Some b -> Some (a ^ b) | _ -> None)
          | _ -> None in
        let x = match (x.ty, text x) with
          | TStr, Some s -> mk (Str s) TStr x.loc
          | TStr, None -> error x.loc "a str constant must be a literal, or literals and str constants joined by +"
          | _ -> x in
        (* with big integers, a constant folds exactly: one past 64 bits is a BigInt, which the
           lowering writes into the program's data (Types.exact_int_const) *)
        let x =
          if x.ty = TInt && !Syntax.Int_mode.bigint && const_value x = None then
            Option.value (exact_int_const x) ~default:x
          else x in
        (* a float past the largest one on the way (1e308 * 10): GCC and MSVC take no such constant expression, so its value is written *)
        let x =
          let passes = ref false in
          let seen f = if not (Float.is_finite f) then passes := true; f in
          let rec value (e : expr) = match e.e with
            | Float (f, _) -> f
            | Const k -> value k.kvalue
            | ToFloat i -> (match const_value i with Some v -> Int64.to_float v | None -> raise Exit)
            | Neg a -> -. (value a)
            | Arith (A.Add, a, b) -> let a = value a in seen (a +. value b)
            | Arith (A.Sub, a, b) -> let a = value a in seen (a -. value b)
            | Arith (A.Mult, a, b) -> let a = value a in seen (a *. value b)
            | _ -> raise Exit in
          if x.ty <> TFloat then x
          else match value x with
            | f when !passes -> mk (Float (f, Syntax.Pygram.ty_float_repr f)) TFloat x.loc
            | _ | exception Exit -> x in
        let kint = if x.ty = TInt then const_value x else None in
        (* an int constant is a constexpr std::int64_t: its value must fold (one past 64 bits
           wraps, Types.fold_int, with a warning; with big integers it is a BigInt). A
           fixed-width value read as an int is written as its C++ expression. *)
        let rec widens (e : expr) = match e.e with
          | Widen _ -> true
          | Arith (_, a, b) -> widens a || widens b
          | Neg a -> widens a
          | _ -> false in
        if x.ty = TInt && kint = None && not (widens x) && (match x.e with BigInt _ -> false | _ -> true) then
          error x.loc (if !Syntax.Int_mode.bigint then "constant expression does not fold to an int" else "constant expression does not fold to a 64-bit int");
        let k = { kname = n; kty = x.ty; kvalue = x; kint; kmod = mod_name; kruntime = None; kcls = None } in
        Hashtbl.replace menv.globals n (GConst k)
      in
      match s.s with
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, { desc = S.Name "Final"; _ }, Some v, _) when W.is_module_constant s -> define n v
      | _ when type_alias ordered s <> None -> ()
      | _ -> ()) ordered

(* What a dunder method must look like, and the methods a class may not define. *)
let check_special_method cls (s : A.stmt) (f : A.funcdef) (msig : signature) =
  if List.mem f.fname [ "__str__"; "__repr__" ] && (msig.params <> [] || msig.ret <> TStr) then
    error s.sloc "%s must be `def %s(self) -> str`" f.fname f.fname;
  (* the report of an uncaught exception and the traceback module call an exception class's own
     __str__ through a registration beside its descriptor, which a template has one of per
     instantiation (E3); so do str(e) and repr(e) where only the object tells the class *)
  if f.fname = "__str__" && cls.tparams <> [] && Hir.subclass cls Exceptions.base_exc then
    error s.sloc "a generic exception class's own __str__ is not supported by Snakehead yet: the report of an uncaught exception cannot call it (SPEC.md 4.2); define it on a class that is not generic";
  if f.fname = "__repr__" && cls.tparams <> [] && Hir.subclass cls Exceptions.base_exc then
    error s.sloc "a generic exception class's own __repr__ is not supported yet: repr(e) of a base class's variable cannot call it; define it on a class that is not generic";
  (* an exception in an f-string or format() shows its str() (Builtins.exc_text) *)
  if f.fname = "__format__" && Hir.subclass cls Exceptions.base_exc then
    error s.sloc "a __format__ of an exception class is not supported yet: an f-string and format() show an exception by its __str__";
  if f.fname = "__format__" && ((match msig.params with [ p ] -> p.pty <> TStr || p.pkind = KwOnly | _ -> true) || msig.ret <> TStr) then
    error s.sloc "__format__ must be `def __format__(self, spec: str) -> str`";
  if f.fname = "__post_init__" && not cls.dataclass then error s.sloc "__post_init__ outside a dataclass is never called";
  (* (Syntax.New_method knows the classes of one module) *)
  if f.fname = "__init__" && Option.bind cls.base (fun b -> find_method b Syntax.New_method.make) <> None then
    error s.sloc "__init__ of a class below %s, which has a __new__ and is another module's, is not supported yet"
      (Syntax.Made.written_name (Option.fold ~none:"" ~some:(fun (b : cls) -> b.cname) cls.base));
  (* its parameters are the InitVars, checked once the fields are known (dc_fields_of) *)
  if f.fname = "__post_init__" && msig.ret <> TNone then
    error s.sloc "__post_init__ must be annotated -> None";
  if f.fname = "__post_init__" && cls.frozen && not (dynamic_now ()) then error s.sloc "__post_init__ in a frozen dataclass is not supported yet";
  if f.fname = "__eq__" && (List.length msig.params <> 1 || (msig.ret <> TBool && not (Syntax.Diag.is_own_class cls.cname))) then
    error s.sloc "__eq__ must be `def __eq__(self, other: object) -> bool`";
  if f.fname = "__hash__" && (msig.params <> [] || msig.ret <> TInt) then
    error s.sloc "__hash__ must be `def __hash__(self) -> int`";
  if f.fname = "__init__" && (match f.returns with Some { desc = S.Constant S.None_; _ } -> false | _ -> true) then
    error s.sloc "__init__ must be annotated -> None";
  if f.fname = "__enter__" && List.length f.fargs.args <> 1 then error s.sloc "__enter__ takes only self";
  (* compiled code reads and sets a field where it lies: these would never be called *)
  if List.mem f.fname [ "__getattr__"; "__getattribute__"; "__setattr__"; "__delattr__" ] && not (f.fname = "__getattr__" && dynamic_now ()) then
    error s.sloc "%s is not supported: attributes are read and set directly, without calling it" f.fname;
  (* (a descriptor in a class body: what reads or sets the attribute would get or replace the object itself) *)
  if List.mem f.fname [ "__get__"; "__set__"; "__delete__"; "__set_name__" ] then
    error s.sloc "%s is not supported: an object in a class body is an attribute like others, and reading or setting it does not call it (a property does)" f.fname;
  (* CPython calls __del__ when the last reference goes; compiled objects are freed by
     the collector, which runs no user code (specification 5) *)
  if f.fname = "__del__" then
    error s.sloc "__del__ is not supported: compiled objects are freed without running user code; release resources in __exit__ (a with statement)"

(* The shapes of the calls of cls in a class method, or of `type(self)` ([of_self]). *)
let cls_calls ?(of_self = false) (f : A.funcdef) =
  let found = ref [] in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.Call (callee, args, kws)
       when (if of_self then type_self callee else A.is_name "cls" callee) && List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args
         && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws ->
       let shape = (List.length args, List.map (fun (k : A.keyword) -> Option.get k.arg) kws) in
       if not (List.mem shape !found) then found := !found @ [ shape ]
     | _ -> ());
    List.iter expr (W.children e) in
  let rec body b = List.iter (fun s -> List.iter expr (W.stmt_exprs s)) b; nested b
  and nested b = List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef g -> body g.body | _ -> List.iter nested (W.blocks s)) b in
  body f.body;
  !found

(* The shapes of the calls of cls that every call of the class method evaluates (or raises before):
   none of a generator's or a coroutine's, whose call runs nothing. *)
let sure_cls_calls (f : A.funcdef) =
  let found = ref [] in
  let rec expr (e : A.expr) =
    match e.desc with
    | A.Lambda _ | A.Comp _ -> ()
    | A.IfExp (c, _, _) -> expr c
    | A.BoolOp (_, x :: _) -> expr x
    | A.Compare (a, _, b :: _) -> expr a; expr b
    | A.Call ({ desc = A.Name ("cls", _); _ }, args, kws) ->
      if List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args
         && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws then
        found := (List.length args, List.map (fun (k : A.keyword) -> Option.get k.arg) kws) :: !found;
      List.iter expr (W.children e)
    | _ -> List.iter expr (W.children e) in
  let rec leaves (s : A.stmt) = match s.s with
    | A.Return _ | A.Raise _ -> true
    | A.FunctionDef _ -> false
    | _ -> List.exists (List.exists leaves) (W.blocks s) in
  let rec body = function
    | [] -> ()
    | (s : A.stmt) :: rest -> (
      match s.s with
      | A.Return _ | A.Raise _ -> List.iter expr (W.stmt_exprs s)
      | A.Expr _ | A.Assign _ | A.AnnAssign _ | A.AugAssign _ -> List.iter expr (W.stmt_exprs s); body rest
      | _ -> if not (leaves s) then body rest) in
  if not (f.is_async || W.contains_yield f.body) then body f.body;
  !found

(* Those of each class method, and of each method whose signature names Self, by Hir.meth_key (a generator's body moves to its function).
   Lifetime: the process; a program's classes set theirs as they are declared. *)
let class_method_calls : (string, (int * string list) list) Hashtbl.t = Hashtbl.create 8

(* One overload [f] of a function or a method whose implementation has the signature [impl]: its
   signature, its `...` defaults as defaults, checked against the implementation's, which takes
   every call: each parameter is one of the implementation's by name, of a type it accepts, and
   the result is the implementation's or part of it (a member of its union, its object where it
   may be None), which a call converts it to (COMPILER.md, "Overloads"). *)
let overload_signature menv ~const ~is_method (s : A.stmt) (f : A.funcdef) (impl : signature) : signature =
  let nd = List.length f.fargs.defaults in
  let sg = signature ~const ~loc:s.sloc ~none_params:true menv { f with fargs = { f.fargs with defaults = [] } } ~is_method in
  let n = List.length sg.params in
  (* the positional ones with a default, then the keyword-only ones *)
  let npos = n - List.length f.fargs.kwonlyargs in
  let optional i = if i < npos then i >= npos - nd else List.nth f.fargs.kw_defaults (i - npos) <> None in
  let params = List.mapi (fun i p ->
      if optional i then { p with pdefault = Some (mk None_ TNone s.sloc) } else { p with pdefault = None }) sg.params in
  List.iter (fun p ->
      match List.find_opt (fun (q : param) -> q.pname = p.pname) impl.params with
      | None -> error s.sloc "parameter %s of this overload is not a parameter of the implementation of %s" p.pname f.fname
      | Some q ->
        let probe = mk (Local p.pvar) p.pty s.sloc in
        (try Syntax.Diag.quietly (fun () -> ignore (expect_ty s.sloc ~target:q.pty probe)) with Syntax.Diag.Error _ ->
           error s.sloc "parameter %s of this overload is a %s, which the implementation's (%s) does not take" p.pname
             (ty_name p.pty) (ty_name q.pty))) params;
  List.iter (fun (q : param) ->
      if q.pdefault = None && not (List.exists (fun p -> p.pname = q.pname) params) then
        error s.sloc "this overload has no parameter %s, which the implementation needs" q.pname) impl.params;
  let ok_ret = equal_ty sg.ret impl.ret
               || (match impl.ret with
                   | TUnion ts -> List.exists (equal_ty sg.ret) ts
                                  || (match sg.ret with TUnion us -> List.for_all (fun u -> List.exists (equal_ty u) ts) us | _ -> false)
                   | TOptional t -> equal_ty t sg.ret
                   (* an implementation giving Any: its box read as the overload's type,
                      its tag checked (a TypeError if it holds another) *)
                   | TAny -> any_reads_as sg.ret || (match sg.ret with TOptional t -> any_reads_as t | TUnion ts -> List.for_all (fun t -> t = TNone || any_reads_as t) ts | _ -> false)
                     || (Hashtbl.mem Types.dynamic_mods !cur_mod && dyn_reads_as sg.ret)
                   | _ -> false) in
  if not ok_ret && impl.ret = TAny then
    error s.sloc "this overload gives a %s, which an Any the implementation returns cannot be read back as (int, float, bool, str, list[Any], dict[str, Any], a class or Any can)" (ty_name sg.ret);
  if not ok_ret then
    error s.sloc "this overload gives a %s, which is not the implementation's result (%s) nor part of it" (ty_name sg.ret) (ty_name impl.ret);
  { params; ret = sg.ret }

(* The overloads of method [m] (Syntax.Overloads), its def [f] *)
let declare_method_overloads menv ~const (m : meth) (f : A.funcdef) (stubs : A.stmt list) =
  let one (s : A.stmt) =
    match s.s with
    | A.FunctionDef o ->
      if Hashtbl.find_opt menv.globals "overload" <> Some (GTyping "overload") then
        error s.sloc "@overload needs `from typing import overload`";
      let kind = List.find_map (fun (d : A.expr) ->
          match d.desc with
          | A.Name (("staticmethod" | "classmethod" | "property" as k), _) -> Some ("@" ^ k)
          | _ -> None) (o.decorators @ f.decorators) in
      Option.iter (fun k -> error s.sloc "overloads of a %s are not supported yet" k) kind;
      List.iter (fun (d : A.expr) -> if not (is_overload_dec d) then error d.loc "an overload takes only the @overload decorator") o.decorators;
      if m.mname = "__init__" then error s.sloc "overloads of __init__ are not supported yet";
      if m.mcls.ckind = CKProtocol then error s.sloc "overloads in a Protocol are not supported yet";
      if o.type_params <> [] || f.type_params <> [] then error s.sloc "generic overloads are not supported yet";
      if W.contains_yield f.body then error s.sloc "overloads of a generator or coroutine are not supported yet";
      if o.is_async || f.is_async then error s.sloc "async overloads are not supported";
      let sg = overload_signature menv ~const ~is_method:true s o m.msig in
      if signature_names_self sg then error s.sloc "an overload that names Self is not supported yet: write %s" m.mcls.cname;
      (sg, s.sloc)
    | _ -> assert false in
  Hashtbl.replace overloads (meth_key m) (List.map one stubs)

(* A method of [cls], declared (its signature). A generator or async method becomes the
   generator function Class_method (self first), which the method calls: that function's
   class, statement, definition and name come back. *)
let declare_method menv ~const cls (s : A.stmt) (f : A.funcdef) =
  (* (a tuple's order is C++'s: nothing would ask the method) *)
  if is_namedtuple cls && List.mem f.fname Types.order_methods then
    error s.sloc "a NamedTuple's own %s is not supported yet: it is ordered as the tuple it is" f.fname;
  if is_namedtuple cls && List.mem f.fname [ "__len__"; "__iter__"; "__bool__"; "__getitem__"; "__contains__" ] then
    error s.sloc "a NamedTuple's own %s is not supported yet: its length, items and truth are the tuple's it is" f.fname;
  if cls.ckind = CKProtocol then begin
    (* a Protocol's method: a signature, its body `...` (or a docstring) *)
    if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" && f.fname <> "__fspath__" then error s.sloc "a Protocol's %s is not supported yet (plain methods are)" f.fname;
    if f.type_params <> [] then error s.sloc "a generic method in a Protocol is not supported yet";
    List.iter (fun (d : A.expr) -> match d.desc with
        | A.Name (("staticmethod" | "classmethod" as k), _) -> error d.loc "a @%s in a Protocol is not supported yet" k
        | _ -> ()) f.decorators;
    List.iter (fun (d : A.expr) -> if d.desc = A.Constant A.Ellipsis then
                  error d.loc "a Protocol's default value is written out here, as a call through the Protocol gives it: not `...`") f.fargs.defaults;
    if f.is_async || W.contains_yield f.body then error s.sloc "a generator or async method in a Protocol is not supported yet";
    List.iter (fun (st : A.stmt) ->
        match st.s with
        | A.Expr { desc = A.Constant (A.Ellipsis | A.Str _); _ } | A.Pass -> ()
        | _ -> error st.sloc "a Protocol's method has no body here: write `...`") f.body
  end;
  (* @abc.abstractmethod: recorded for the instantiation check (Stdmods) *)
  let abstract, decorators = List.partition (fun (d : A.expr) ->
      match d.desc with A.Name (n, _) -> Stdmods.is_abstractmethod (Hashtbl.find_opt menv.globals n) | _ -> false) f.decorators in
  if abstract <> [] then Hashtbl.replace Stdmods.abstract (Stdmods.abstract_key cls f.fname) ();
  (* @property: a read-only property (Hir.is_user_property reads it from the method's AST); not
     a generator, a coroutine or a generic method *)
  if List.exists (fun (d : A.expr) -> match d.desc with A.Name ("property", _) -> true | _ -> false) f.decorators
     && (f.is_async || W.contains_yield f.body || f.type_params <> []) then
    error s.sloc "a property that is a generator, a coroutine or generic is not supported";
  let decorators = List.filter (fun (d : A.expr) -> match d.desc with A.Name (("property" | "staticmethod" | "classmethod"), _) -> false | _ -> true) decorators in
  let claims = claims_of menv "method" decorators in
  let key = Stdmods.abstract_key cls f.fname in
  if claims.c_final <> None then Hashtbl.replace final_methods key ();
  if claims.c_override <> None then Hashtbl.replace override_methods key ();
  (* `other: object` of __eq__ is the class, or, in an override of a base's __eq__ that took it
     so, that base's class: the override keeps its base's signature, so that a == through the
     base calls it (an `other` of a subclass is then narrowed with isinstance). In dynamic code it
     is what `object` is anywhere else, an Any: == there has operands of every type *)
  fctx.eq_other <- (match Option.bind cls.base (fun b -> find_method b "__eq__") with
      | Some { mcls; msig = { params = [ { pty = TClass c; _ } ]; _ }; _ } when mcls.chost = None && not mcls.cbuiltin && subclass cls c -> Some c
      (* (an adapter's takes the place of the one that @dataclass generated above) *)
      | None when Class_consts.is_adapter cls.cmod && Option.fold ~none:false ~some:has_gen_eq cls.base -> Some (eq_root (Option.get cls.base))
      | _ -> if Hashtbl.mem Types.dynamic_mods cls.cmod then None else Some cls);
  let msig = Fun.protect ~finally:(fun () -> fctx.eq_other <- None) (fun () -> signature ~const ~loc:s.sloc menv f ~is_method:true) in
  let whole = f in
  let mdoc = W.docstring f.body in
  let gen = ref None in
  let msig, f =
    if W.contains_yield f.body || f.is_async then begin
      let gname = cls.cname ^ "_" ^ f.fname in
      if Hashtbl.mem menv.globals gname then error s.sloc "%s.%s would clash with the name %s" cls.cname f.fname gname;
      gen := Some (cls, s, f, gname);
      (* the generator function takes the method's parameters (self first) as they came *)
      let name (a : A.arg) = A.mk (A.Name ((if a.name = "cls" then Hidden.class_object else a.name), A.Made)) s.sloc in
      let names = List.map name (f.fargs.posonlyargs @ f.fargs.args)
                  @ List.map (fun a -> A.mk (A.Starred (name a)) s.sloc) (Option.to_list f.fargs.vararg) in
      let kws = List.map (fun (a : A.arg) -> { A.arg = Some a.name; value = name a; kloc = s.sloc }) f.fargs.kwonlyargs
                @ List.map (fun (a : A.arg) -> { A.arg = None; value = name a; kloc = s.sloc }) (Option.to_list f.fargs.kwarg) in
      let call = A.mk (A.Call (A.mk (A.Name (gname, A.Made)) s.sloc, names, kws)) s.sloc in
      ((if f.is_async then { msig with ret = TCoro msig.ret } else msig),
       { f with body = [ { A.s = A.Return (Some call); sloc = s.sloc } ]; is_async = false })
    end else (msig, f) in
  check_special_method cls s f msig;
  (if List.mem f.fname Dunders.host_container_own then
     match Option.bind cls.base (fun b -> Dunders.host_container (TClass b)) with
     | Some (_, _, at) ->
       error s.sloc "%s.%s: %s derives from the host container %s, whose items a loop reads through its C++: a %s of its own is not supported"
         cls.cname f.fname cls.cname at.mcls.cname f.fname
     | None -> ());
  (match (cls.base, List.find_opt (List.mem f.fname) Dunders.host_groups) with
   | Some b, Some group -> (
     match List.find_map (Dunders.host_special (TClass b)) group with
     | Some m when m.mname <> f.fname ->
       error s.sloc "%s.%s: the host class %s has a %s, and a call through it would not come here: a %s in a class deriving from it is not supported"
         cls.cname f.fname m.mcls.cname m.mname f.fname
     | _ -> ())
   | _ -> ());
  (* overriding a host class's function: only a virtual one, with the same signature *)
  (match Option.bind cls.base (fun b -> find_method b f.fname) with
   | Some bm when bm.mcls.chost <> None && f.fname <> "__init__" ->
     (match Option.bind bm.mhost (fun h -> Hashtbl.find_opt host_no_override h.cpp) with
      | Some why -> error s.sloc "%s.%s cannot be overridden in a compiled program: %s" bm.mcls.cname f.fname why
      | None -> ());
     if not bm.mvirtual then error s.sloc "%s.%s is not virtual: a script class cannot override it" bm.mcls.cname f.fname;
     if not (same_signature bm.msig msig) then error s.sloc "%s overrides %s.%s with a different signature" f.fname bm.mcls.cname f.fname
     else if not (defaults_compatible bm.msig msig) then
       error s.sloc "%s overrides %s.%s with different default argument values: not supported by Snakehead yet for a host class's method (a call through the host type would use the base's, where CPython uses the override's)" f.fname bm.mcls.cname f.fname
   | _ -> ());
  let m = { mname = f.fname; mcls = cls; msig; mbody = []; mloc = s.sloc; mdoc;
            mast = f; mraises = []; mfails = false; mvirtual = false; moverrides = [];
            mnoalloc = claims.c_noalloc; mnoraise = claims.c_noraise; munsafe = None; mhost = None; mmono = [] } in
  let of_self = not (is_class_level m) && signature_names_self msig in
  if is_class_method m || of_self then Hashtbl.replace class_method_calls (meth_key m) (cls_calls ~of_self whole);
  cls.methods <- cls.methods @ [ m ];
  (* (a standard module's of dynamic code: for the typed code that calls it, Check_tools.method_overloads) *)
  if not (Hashtbl.mem Types.dynamic_mods cls.cmod) || Stdmods.is_std_module cls.cmod then
    Option.iter (declare_method_overloads menv ~const m whole) (Option.map Lower.of_body (Hashtbl.find_opt Syntax.Overloads.of_methods (cls.cmod, s.sloc)));
  !gen

(* A property's setter (`@x.setter`), a method under a hidden name (Hir.property_setter): one
   value, of the type the getter gives, and no result. *)
let declare_setter menv ~const cls (s : A.stmt) (f : A.funcdef) =
  if cls.ckind = CKProtocol then error s.sloc "a property's setter in a Protocol is not supported yet: declare an attribute, `%s: T`, for what is assigned too" f.fname;
  if cls.frozen then error s.sloc "a property's setter in a frozen dataclass is not supported";
  if f.is_async || W.contains_yield f.body then error s.sloc "a property's setter that is a generator or a coroutine is not supported";
  (match f.returns with
   | Some { desc = S.Constant S.None_; _ } -> ()
   | None when !Implicit.active -> ()
   | _ -> error s.sloc "a property's setter must be annotated -> None");
  Hashtbl.replace Syntax.Diag.shown_names (setter_prefix ^ f.fname) f.fname;
  ignore (declare_method menv ~const cls s { f with fname = setter_prefix ^ f.fname; decorators = [] });
  let last l = List.nth l (List.length l - 1) in
  let m = last cls.methods in
  let g = List.find (fun (g : meth) -> g.mname = f.fname) cls.methods in
  match m.msig.params with
  | [ p ] when not (Implicit.is_placeholder p.pty || Implicit.is_placeholder g.msig.ret || equal_ty p.pty g.msig.ret) ->
    (* (one of them has the None that came to it: the other's hint too) *)
    if Wider_hints.any () then begin
      if equal_ty p.pty (or_none g.msig.ret) then Option.iter widen_hint (ret_hint_of !cur_mod g.mast.body)
      else if equal_ty g.msig.ret (or_none p.pty) then Option.iter widen_hint (Hashtbl.find_opt var_hints p.pvar.vid)
    end;
    error s.sloc "the setter of %s takes %s and its getter gives %s: not supported yet (the same type in both)" f.fname (ty_name p.pty) (ty_name g.msig.ret)
  | _ -> ()

(* The __init__ that makes the base of [b]'s subclasses: its own or an inherited one, or the
   one a dataclass generates (Hir.init_source). *)
let base_ctor (b : cls) =
  match init_source b with
  | `Own m -> Some m
  | `Gen d -> d.dinit
  | `None -> None

(* A subclass's __init__ calls its base's (a script class's) with super().__init__(...): once at
   its top level, so that every object has the base's fields, or only on some paths (under an
   `if`, a loop, a `with`, a `try` or a `match`), or not at all (item 6). The base is made
   in two phases as every class with an __init__ is (two_phase_classes): the call is a call of
   its init_ on self, where it is. Where the base's __init__ may not run, the base and the
   classes above it are init_skipped: their fields are default-initialised and a read of one
   not set yet is CPython's AttributeError. *)

(* The fields that an __init__ surely assigns before it lets `self` be seen: by the plain assignments it starts with, whose values
   read of `self` those fields alone. [has]: whether the class gives a name another meaning (a property, a method) *)
let assigned_first ~has (body : A.stmt list) =
  let done_ = Hashtbl.create 8 in
  let rec sees_self (e : A.expr) = match e.desc with
    | A.Attribute ({ desc = A.Name ("self", _); _ }, f) -> not (Hashtbl.mem done_ f)
    | A.Name (("self" | "super" | "__class__" | "locals" | "vars"), _) -> true
    | A.Yield _ | A.YieldFrom _ | A.Await _ -> true
    | _ -> List.exists sees_self (W.children e) in
  let rec go = function
    | { A.s = A.Assign ([ t ], v) | A.AnnAssign (t, _, Some v, _); _ } :: rest when not (sees_self v) ->
      (match t.desc with
       | A.Attribute ({ desc = A.Name ("self", _); _ }, f) when not (has f) -> Hashtbl.replace done_ f (); go rest
       | A.Name (n, _) when n <> "self" -> go rest
       | _ -> ())
    | _ -> () in
  go body;
  done_

let base_init_shape cls =
  match cls.base with
  | Some b when b.chost = None && not b.cbuiltin -> (
    match (List.find_opt (fun m -> m.mname = "__init__") cls.methods, base_ctor b) with
    | Some own, Some _ ->
      let body = List.filter (fun (st : A.stmt) -> match st.s with A.Expr { desc = A.Constant (A.Str _); _ } -> false | _ -> true) own.mast.body in
      (* a `return` before it (at any depth, not in a nested def) skips it on that path *)
      let rec has_return (st : A.stmt) = (match st.s with A.Return _ -> true | _ -> false) || List.exists (List.exists has_return) (W.blocks st) in
      let top = match List.filter W.is_super_init body with
        | [ st ] ->
          let rec before = function
            | [] -> []
            | (x : A.stmt) :: rest -> if x == st then [] else x :: before rest in
          not (List.exists has_return (before body))
        | [] -> false
        | _ :: st :: _ -> error st.sloc "super().__init__(...) is called twice" in
      if not top then begin
        cls.skips_base_init <- true;
        (* the flag is the generic class's, which Hir.checked_field reads (a base given as
           Base[int]); a dataclass's generated methods read its fields through their bits too
           *)
        let rec method_of (k : cls) f = List.exists (fun m -> m.mname = f) k.methods || (match k.base with Some b -> method_of b f | None -> false) in
        let first = if method_of cls "__setattr__" then Hashtbl.create 1 else assigned_first ~has:(method_of cls) body in
        (* (what its own __init__ assigns, as written: dynamic code's fields are found later; another field is a late one as it is) *)
        let covered (k : cls) = Hashtbl.mem Types.dynamic_mods k.cmod && not k.dataclass && k.ckind = CKPlain && k.tparams = []
                                && List.for_all (fun (f : field) -> Hashtbl.mem first f.fname) k.fields
                                && List.for_all (fun m -> m.mname <> "__init__" || List.for_all (Hashtbl.mem first) (W.assigned_fields m.mast.body)) k.methods in
        let rec skip (k : cls) =
          let k = generic_of k in
          if not (covered k) then k.init_skipped <- true;
          match k.base with Some kb when kb.chost = None && not kb.cbuiltin -> skip kb | _ -> () in
        skip b
      end
    | _ -> ())
  | _ -> ()

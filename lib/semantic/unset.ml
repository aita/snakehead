(* The fields that may be read before they are set (follow-up; COMPILER.md, Classes).

   Every class with an __init__ is made in two phases, so a method a subclass overrides, called
   while a base's __init__ runs, runs the override; and `self` may escape a base's __init__ (a
   method called on it, `self` passed on or stored, a dataclass's __post_init__) and be read
   after that __init__ raised. The checker makes __init__ assign every new field at its top level
   before `self` is used (Decl.init_shape), so within one class no field is read before it is
   set. What that rule does not cover is a field a subclass's __init__ assigns:

   - after super().__init__(), when the base's construction lets `self` be seen: the override,
     or the code that caught the base's exception, can read it first;
   - after a `return`: the object may be finished without it.

   Such a field is in its class's maybe_unset. In C++ it has a bit in the class's fields_set_: a
   write sets it (snakehead::set_field), a read checks it (snakehead::get_field: CPython's
   AttributeError, `'Child' object has no attribute 'x'`, as a fault at the read), and the
   effects count the read as a possible fault. Reflection treats the field as possibly unset
   (4.4). Every other field is read and written directly, as before.

   item 6 adds the classes whose __init__ a subclass's may not call (init_skipped,
   Decl.base_init_shape): every field of such a class may be read before it is set, so all of
   them are in its maybe_unset. *)

open Hir

let own_init (c : cls) = List.find_opt (fun m -> m.mname = "__init__") c.methods

(* The base's __init__ called from [c]'s: super().__init__(...), a call of init_ on self. *)
let is_base_init (s : stmt) =
  match s.s with
  | BaseInit _ -> true
  | ExprStmt { e = Call (Method { mname = "__init__"; _ }, { e = Self; _ } :: _, _); _ } -> true
  | _ -> false

(* Whether expression [x] lets `self` be seen: anything but reading or writing a field of it. *)
let rec sees_self (x : expr) =
  match x.e with
  | Self -> true
  | Field ({ e = Self; _ }, _, _) -> false
  | Closure f -> f.captures_self <> None
  | Comp (b, _) -> List.exists stmt_sees_self b
  | _ -> List.exists sees_self (children x)

and stmt_sees_self (s : stmt) =
  (match s.s with
   | SetField ({ e = Self; _ }, _, _, v) | AugField ({ e = Self; _ }, _, _, _, v) -> sees_self v
   | BaseInit (_, xs, _) -> List.exists sees_self xs
   | ExprStmt { e = Call (Method { mname = "__init__"; _ }, { e = Self; _ } :: xs, _); _ } -> List.exists sees_self xs
   | _ -> List.exists sees_self (stmt_exprs s))
  || List.exists (List.exists stmt_sees_self) (sub_blocks s)

(* Whether making an object of [c] lets `self` be seen before it returns. *)
let rec construction_sees_self (c : cls) =
  match own_init c with
  | Some m -> List.exists stmt_sees_self m.mbody || (match c.base with Some b when not b.cbuiltin && b.chost = None -> construction_sees_self b | _ -> false)
  | None when c.dataclass -> find_method c "__post_init__" <> None
  | None -> (match c.base with Some b when not b.cbuiltin && b.chost = None -> construction_sees_self b | Some b when b.chost <> None -> true | _ -> false)

let rec has_return (s : stmt) = (match s.s with Return _ -> true | _ -> false) || List.exists (List.exists has_return) (stmt_blocks s)

(* The fields of [c]'s own its own __init__ may leave unset where they can be read: assigned
   after super().__init__(), whose construction lets `self` be seen, or after a `return`. *)
let late_fields (c : cls) =
  match own_init c with
  | None -> []
  | Some m ->
    let base_sees = match c.base with Some b when not b.cbuiltin && b.chost = None -> construction_sees_self b | Some b -> b.chost <> None | None -> false in
    let after_super = ref false and returned = ref false and unset = ref [] and seen = ref [] in
    List.iter (fun (s : stmt) ->
        (match s.s with
         | SetField ({ e = Self; _ }, _, f, _) when not (List.mem f.fname !seen) ->
           seen := f.fname :: !seen;
           if (!after_super && base_sees) || !returned then unset := f.fname :: !unset
         | _ -> ());
        if is_base_init s then after_super := true;
        if has_return s then returned := true) m.mbody;
    List.filter_map (fun (f : field) -> if List.mem f.fname !unset then Some f.fname else None) c.fields

(* The fields of [c]'s own that may be read before they are set, in field order: its late
   fields, or every field when a subclass's __init__ may not call [c]'s (item 6). *)
let fields (c : cls) =
  if c.init_skipped then List.map (fun (f : field) -> f.fname) c.fields else late_fields c

(* Whether every object of [d] has each of its fields once it is made (reflection's `complete`,
   which vars() needs): no class of its chain has a late field, and the __init__ that making a
   [d] runs never skips a class's __init__ above it that has fields. A class above a sibling that
   skips its __init__ stays complete for its own objects. *)
let complete (d : cls) =
  let rec go (k : cls) skipped =
    (if skipped then k.fields = [] else late_fields k = [])
    && match k.base with
    | Some b when not b.cbuiltin && b.chost = None -> go (generic_of b) (skipped || k.skips_base_init)
    | _ -> true in
  go d false

(* Whether vars() of an object of [d] lists the fields whose bits are set (item 6, owner
   decision 4): [d] is not complete only because making it may skip a base's __init__, so no
   class of its chain has a late field. A late field keeps 4.4's fault: an override the base's
   __init__ calls may set it before the base's own fields, which no order fixed when compiling
   gives. *)
let vars_by_bits (d : cls) =
  (not (complete d))
  && let rec go (k : cls) =
       late_fields k = [] && match k.base with Some b when not b.cbuiltin && b.chost = None -> go (generic_of b) | _ -> true in
     go d

(* Each field's bit is one of a u64's. *)
let max_bits = 64

(* Every expression of the program's functions and methods (closures', comprehensions'), with
   the module entered. *)
let each_expr (p : program) (expr : expr -> unit) =
  let body b = List.iter (iter_expr expr) (block_exprs b) in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> body f.body
          | IClass c -> List.iter (fun me -> body me.mbody) c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((f : func), _) -> body f.body) m.closures;
      List.iter (fun ((f : func), _) -> body f.body) m.method_closures) p.modules

(* A class bound to a Protocol (stored as one, P_of[T], or passed to a function's Protocol
   parameter, a template of its class) whose field one of the Protocol's attributes names may not
   be set (item 6): that attribute of the Protocol is read through the
   field's set bit (Hir.proto_checked), so a read where it is not set is CPython's AttributeError.
   A Protocol value bound to another Protocol passes its bits on, so this runs to a fixed point.
   Only such Protocols pay for the check, and only such classes give their bit to one
   (Hir.bits_exposed). *)
let protocol_bindings (p : program) =
  proto_checked := [];
  bits_exposed := [];
  let bindings = ref [] in
  let expr (x : expr) =
    match x.e with
    | Call (Ctor (i, _), _, _) -> (
      match ((generic_of i).ckind, i.targs) with
      | CKErased proto, [ t ] -> bindings := (generic_of proto, t) :: !bindings
      | _ -> ())
    | Call (Generic (f, tys), _, _) ->
      List.iteri (fun n (tp : Syntax.Ast.type_param) ->
          match (Hashtbl.find_opt protocol_tvars tp.tname, List.nth_opt tys n) with
          | Some proto, Some t -> bindings := (generic_of proto, t) :: !bindings
          | _ -> ()) f.fast.type_params
    | _ -> () in
  each_expr p expr;
  let reads_unset t name =
    match (protocol_of t, t) with
    | Some q, _ -> proto_checked_attr (generic_of q) name
    | None, TClass k when not k.value -> checked_field k name <> None
    | _ -> false in
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun (proto, t) ->
        List.iter (fun (pf : field) ->
            if (not (proto_checked_attr proto pf.fname)) && reads_unset t pf.fname then begin
              proto_checked := (proto, pf.fname) :: !proto_checked;
              changed := true
            end) proto.fields) !bindings
  done;
  List.iter (fun (proto, t) ->
      match t with
      | TClass k when protocol_of t = None && not k.value ->
        List.iter (fun (pf : field) ->
            match checked_field k pf.fname with
            | Some (g, _) when not (List.exists (fun (h, n) -> h == g && n = pf.fname) !bits_exposed) ->
              bits_exposed := (g, pf.fname) :: !bits_exposed
            | _ -> ()) proto.fields
      | _ -> ()) !bindings

(* A class pattern on a field that may not be set tests its bit first, and does not match where
   it is not set, as CPython (item 6). The checker decides that where it
   checks the match (Check.pattern_field_may_be_unset), which a subclass in a module it checks
   later can still change: a pattern it took as always set, whose field may not be set after all,
   is rejected here (the cases after it may have been narrowed on its class test failing). *)
let pattern_reads (p : program) =
  each_expr p (fun (x : expr) ->
      match x.e with
      | Field (o, _, f) when Hashtbl.mem pattern_fields (!Syntax.Diag.file, x.loc) -> (
        match o.ty with
        | TClass k when not k.value && checked_field k f.fname <> None ->
          Syntax.Diag.error x.loc "a class pattern on the field %s of %s, which a subclass checked after this match may leave unset (CPython finds no match where it is not set), is not supported yet: test hasattr(x, %S) first"
            f.fname (generic_of k).cname f.fname
        | _ -> ())
      | _ -> ())

let classes (p : program) =
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IClass c when not c.cbuiltin && c.chost = None && c.origin = None ->
            c.maybe_unset <- fields c;
            let n = List.length c.maybe_unset in
            if n > max_bits && c.init_skipped then
              Syntax.Diag.error c.cloc "a subclass's __init__ may not call %s.__init__, whose %d fields are more than the %d that can be checked yet" c.cname n max_bits
            else if n > max_bits then
              Syntax.Diag.error c.cloc "%s has %d fields that may be read before they are set (assigned after super().__init__(), whose __init__ lets self be seen, or after a return), more than the %d that can be checked yet: assign them before super().__init__()"
                c.cname n max_bits
          | _ -> ()) m.items) p.modules
  ;
  protocol_bindings p;
  pattern_reads p

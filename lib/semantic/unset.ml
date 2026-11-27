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
   (4.4). Every other field is read and written directly, as before. *)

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

(* The fields of [c]'s own that may be read before they are set, in field order. *)
let fields (c : cls) =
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

(* Each field's bit is one of a u64's. *)
let max_bits = 64

let classes (p : program) =
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IClass c when not c.cbuiltin && c.chost = None && c.origin = None ->
            c.maybe_unset <- fields c;
            let n = List.length c.maybe_unset in
            if n > max_bits then
              Syntax.Diag.error c.cloc "%s has %d fields that may be read before they are set (assigned after super().__init__(), whose __init__ lets self be seen, or after a return), more than the %d that can be checked yet: assign them before super().__init__()"
                c.cname n max_bits
          | _ -> ()) m.items) p.modules

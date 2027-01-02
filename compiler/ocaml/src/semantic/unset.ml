(* SPDX-License-Identifier: MIT *)
(* The fields that may be read before they are set (follow-up; COMPILER.md, Classes).

   Every class with an __init__ is made in two phases, so a method a subclass overrides, called
   while a base's __init__ runs, runs the override; and `self` may escape a base's __init__ (a
   method called on it, `self` passed on or stored, a dataclass's __post_init__) and be read
   after that __init__ raised. The checker makes __init__ assign every new field on every path
   before `self` is used (Decl.init_shape, Defassign.check_meth), so within one class no field is read before it is
   set. What that rule does not cover is a field a subclass's __init__ assigns:

   - after super().__init__(), when the base's construction lets `self` be seen: the override,
     or the code that caught the base's exception, can read it first;
   - after a `return`: the object may be finished without it.

   Such a field is in its class's maybe_unset. In C++ it has a bit in the class's fields_set_: a
   write sets it (snakehead::set_field), a read checks it (snakehead::get_field: CPython's
   AttributeError, `'Child' object has no attribute 'x'`, as an error at the read), and the
   effects count the read as a possible error. Reflection treats the field as possibly unset
   (4.4). Every other field is read and written directly, as before.

   item 6 adds the classes whose __init__ a subclass's may not call (init_skipped,
   Decl.base_init_shape): every field of such a class may be read before it is set, so all of
   them are in its maybe_unset. *)

open Hir

(* B6: lowering records the facts it reads here (Facts; off unless recording). An unset
   fact is a class's, keyed by its qualified name, its value rendered as text. *)
let fact_class (c : cls) = let g = generic_of c in g.cmod ^ "." ^ g.cname
let rbool b = if b then "1" else "0"
let rint n = string_of_int n
let ropt f = function None -> "" | Some x -> f x
let rlist xs = String.concat "," xs

let own_init (c : cls) =
  let c = generic_of c in
  let r = List.find_opt (fun m -> m.mname = "__init__") c.methods in
  Facts.note "init" (fact_class c) (fun () -> match r with None -> "" | Some m -> Hir.meth_key m); r

(* The base's __init__ called from [c]'s: super().__init__(...), a call of init_ on self. *)
let is_base_init (s : stmt) =
  match s.s with
  | BaseInit _ -> true
  | ExprStmt { e = Call (Method { mname = "__init__"; _ }, { e = Self; _ } :: _, _); _ } -> true
  | _ -> false

(* Whether a statement may call the base's __init__, at any depth. *)
let rec runs_base_init (s : stmt) = is_base_init s || List.exists (List.exists runs_base_init) (stmt_blocks s)

(* Whether expression [x] lets `self` be seen: anything but reading or writing a field of it. *)
let rec sees_self (x : expr) =
  match x.e with
  | Self -> true
  | Field ({ e = Self; _ }, _, _) -> false
  (* a host property of self read or set: host code on the host's own state, which runs no
     script code and keeps nothing *)
  | Call (Method m, { e = Self; _ } :: xs, _) when is_host_accessor m -> List.exists sees_self xs
  (* a static or class method of self reads its class alone *)
  | Call (Method m, { e = Self; _ } :: xs, _) when is_class_level m -> List.exists sees_self xs
  | Closure f -> f.captures_self <> None
  | Comp (b, _) -> List.exists stmt_sees_self b
  | _ -> List.exists sees_self (children x)

and stmt_sees_self (s : stmt) =
  (match s.s with
   | SetField ({ e = Self; _ }, _, _, v) | AugField ({ e = Self; _ }, _, _, _, v) -> sees_self v
   | BaseInit (_, xs, _) -> List.exists sees_self xs
   | ExprStmt { e = Call (Method { mname = "__init__"; _ }, { e = Self; _ } :: xs, _); _ } -> List.exists sees_self xs
   | _ -> List.exists sees_self (stmt_exprs s))
  || List.exists (List.exists stmt_sees_self) (stmt_blocks s)

(* Whether making an object of [c] lets `self` be seen before it returns. *)
let rec construction_sees_self (c : cls) =
  let c = generic_of c in
  match own_init c with
  | Some m -> List.exists stmt_sees_self m.mbody || (match c.base with Some b when not b.cbuiltin && b.chost = None -> construction_sees_self b | _ -> false)
  | None when c.dataclass -> find_method c "__post_init__" <> None
  | None -> (match c.base with Some b when not b.cbuiltin && b.chost = None -> construction_sees_self b | Some b when b.chost <> None -> true | _ -> false)

let rec has_return (s : stmt) = (match s.s with Return _ -> true | _ -> false) || List.exists (List.exists has_return) (stmt_blocks s)

let distinct xs = List.rev (List.fold_left (fun acc x -> if List.mem x acc then acc else x :: acc) [] xs)

(* The fields of self that a statement assigns, in its blocks too, where they first come. *)
let rec set_fields (s : stmt) =
  match s.s with
  | SetField ({ e = Self; _ }, _, f, _) -> [ f.fname ]
  | _ -> distinct (List.concat_map (List.concat_map set_fields) (stmt_blocks s))

(* Whether the paths through a statement that end in it assign the fields for which [fresh] holds in one order:
   the branches of an if do, or raise. *)
let rec one_order fresh (s : stmt) =
  let all b = distinct (List.filter fresh (List.concat_map set_fields b)) in
  let raises = List.exists (fun (s : stmt) -> match s.s with Raise _ -> true | _ -> false) in
  match s.s with
  | If (_, a, b) ->
    List.for_all (one_order fresh) (a @ b) && (raises a || raises b || all a = all b)
  | With (_, _, _, _, b) -> List.for_all (one_order fresh) b
  | _ -> List.for_all (fun b -> all b = []) (stmt_blocks s)

(* A class's own __post_init__ *)
let own_post_init (c : cls) = List.find_opt (fun m -> m.mname = "__post_init__") (generic_of c).methods

(* super().__post_init__(...) as a statement: the method it calls *)
let base_post_init (s : stmt) =
  match s.s with
  | ExprStmt { e = Call (Super ({ mname = "__post_init__"; _ } as m), { e = Self; _ } :: xs, _); _ } -> Some (m, xs)
  | _ -> None

(* Whether a statement of a __post_init__ lets self be seen, the base's __post_init__ it calls looked into *)
let rec post_sees (s : stmt) =
  match base_post_init s with
  | Some (m, xs) -> List.exists sees_self xs || List.exists post_sees m.mbody
  | None -> stmt_sees_self s

(* Whether [f], a field of [c]'s that __post_init__ assigns (Hir.by_post_init), may be read before that: self may be
   seen first, in [c]'s __post_init__ or in one of a class below that runs in its place; or, in a program that
   reflects, the paths assign such fields in different orders *)
let rec post_late (c : cls) f =
  let rec late = function
    | [] -> false
    | (s : stmt) :: rest ->
      let sets = match base_post_init s with
        | Some (m, _) -> List.exists (fun (g : field) -> g.fname = f) (dc_fields m.mcls)
        | None -> List.mem f (set_fields s) in
      (* (a statement that sets it and shows self: which comes first is not looked at, but where it stores the value) *)
      let first = match s.s, base_post_init s with
        | _, Some (m, _) -> late m.mbody
        | SetField ({ e = Self; _ }, _, _, v), _ -> sees_self v
        | _ -> stmt_sees_self s in
      if sets then first || (!program_reflects && stmt_blocks s <> [] && not (one_order (fun _ -> true) s))
      else post_sees s || late rest in
  (match own_post_init c with Some m -> late m.mbody | None -> false)
  || List.exists (fun d -> post_late d f) (generic_of c).subclasses

(* The fields that a dataclass's __post_init__ assigns, in its order *)
let rec post_order (c : cls) =
  let mine = List.filter_map (fun (f : field) -> if by_post_init f then Some f.fname else None) (dc_fields c) in
  match find_method c "__post_init__" with
  | Some m ->
    let sets = List.concat_map (fun s -> match base_post_init s with
        | Some (b, _) -> post_order (generic_of b.mcls)
        | None -> set_fields s) m.mbody in
    distinct (List.filter (fun n -> List.mem n mine) sets)
  | None -> []

(* The fields of an object of dataclass [c] in the order that making it assigns them *)
let dc_order (c : cls) =
  List.filter_map (fun (f : field) -> if by_post_init f then None else Some f.fname) (dc_fields c) @ post_order c

(* The fields of [c]'s own that may be read before they are set:

   - late fields: assigned after super().__init__() (or a statement that may run it), whose construction lets `self` be seen, or
     after a `return` (in the statement that has one, too);
   - in a program that reflects, fields that the paths through __init__ assign in different orders: the object records
     which it was (vars() below);
   - fields whose own __init__ never assigns them at all. CPython's @dataclass(init=False) class
     writes its own __init__, and a field it leaves out is not in the object's __dict__ (CPython
     reads a class attribute where one exists, else raises AttributeError); the compiled object
     has a member for every field, so such a field is checked like a late one. A field the
     generated __init__ of a dataclass(init=True) assigns is not here (own_init is None), and
     neither is one a subclass may leave unset ([c].init_skipped, all fields). *)
let late_fields (c : cls) =
  let class_values = List.filter_map (fun (f : field) -> if is_instance_attribute c f.fname then Some f.fname else None) c.fields in
  match own_init c with
  (* (the fields an ordinary class without an __init__ declares, `x: T` in its body) *)
  | None when not c.dataclass && c.ckind = CKPlain -> List.map (fun (f : field) -> f.fname) c.fields
  | None ->
    let post = List.filter by_post_init (if c.dataclass then dc_fields c else []) in
    List.filter_map (fun (f : field) ->
        if List.mem f.fname class_values || (List.memq f post && post_late c f.fname) then Some f.fname else None) c.fields
  | Some m ->
    let base_sees = match c.base with Some b when not b.cbuiltin && b.chost = None -> construction_sees_self b | Some b -> b.chost <> None | None -> false in
    let after_super = ref false and returned = ref false and unset = ref [] and seen = ref [] in
    List.iter (fun (s : stmt) ->
        let block = stmt_blocks s <> [] in
        let fresh f = List.exists (fun (g : field) -> g.fname = f) c.fields && not (List.mem f !seen) in
        let late = ((!after_super || (block && runs_base_init s)) && base_sees) || !returned || (block && has_return s)
                   || (block && !program_reflects && not (one_order fresh s)) in
        let fs = List.filter fresh (set_fields s) in
        seen := fs @ !seen;
        if late then unset := fs @ !unset;
        (* under an if, a loop or a try too: it may have run *)
        if runs_base_init s then after_super := true;
        if has_return s then returned := true) m.mbody;
    (* a field the body assigns anywhere (an if's or a loop's block included) is not lost *)
    let assigned = Hashtbl.create 8 in
    List.iter (fun (s : stmt) ->
        iter_stmt (fun (t : stmt) ->
            match t.s with
            | SetField ({ e = Self; _ }, _, f, _) | AugField ({ e = Self; _ }, _, f, _, _) ->
              Hashtbl.replace assigned f.fname ()
            | _ -> ()) s) m.mbody;
    List.filter_map (fun (f : field) ->
        let never = not f.fopts.finitvar && not (Hashtbl.mem assigned f.fname) in
        if List.mem f.fname !unset || never || List.mem f.fname class_values then Some f.fname else None) c.fields

(* The fields of [c]'s own that may be read before they are set, in field order: its late
   fields, or every field when a subclass's __init__ may not call [c]'s (item 6). *)
let fields (c : cls) =
  (* (at the prompt a class typed later may skip this one's __init__, and an object's layout is what it
     was when its class was made: each field keeps a record from the start) *)
  let r = if c.init_skipped || (!Class_consts.open_ended && Hashtbl.mem Types.dynamic_mods c.cmod && not c.dataclass && c.ckind = CKPlain) then List.map (fun (f : field) -> f.fname) c.fields else late_fields c in
  Facts.note "unset-fields" (fact_class c) (fun () -> rlist r); r

(* A dataclass field outside __init__ (init=False) with a constant default, seen from [c]:
   CPython's generated __init__ does not assign it (the class attribute serves), so it is in an
   object's __dict__ only once something assigns it (review). *)
let class_attribute_only (c : cls) name =
  let rec go (k : cls) =
    let g = generic_of k in
    match List.find_opt (fun (f : field) -> f.fname = name && not f.fopts.finitvar) g.dfields with
    | Some f when g.dataclass -> (not f.fopts.finit) && f.fdefault <> None && f.fopts.ffactory = None
    | _ -> (match g.base with Some b when not b.cbuiltin && b.chost = None -> go b | _ -> false) in
  let r = go c in
  Facts.note "class-attribute-only" (fact_class c ^ "." ^ name) (fun () -> rbool r); r

(* Whether every object of [d] has each of its fields once it is made (reflection's `complete`,
   which vars() needs): no class of its chain has a late field, nor a field outside __init__
   with a set bit (assigned or not, object by object), and the __init__ that making a [d] runs
   never skips a class's __init__ above it that has fields. A class above a sibling that skips
   its __init__ stays complete for its own objects. *)
let complete (d : cls) =
  let rec go (k : cls) skipped =
    (if skipped then k.fields = [] else late_fields k = [] && not (List.exists (fun n -> class_attribute_only k n) k.maybe_unset))
    && match k.base with
    | Some b when not b.cbuiltin && b.chost = None -> go (generic_of b) (skipped || k.skips_base_init)
    | _ -> true in
  let r = go d false in
  Facts.note "unset-complete" (fact_class d) (fun () -> rbool r); r

(* -- the order of first assignment --------------------------

   vars() of an object that is not complete lists the fields set on it (their bits, or always
   set) in the order they were first assigned on that object, as CPython's __dict__ holds them.
   Making such an object may set its fields in an order no compile-time order gives (an override
   a base's __init__ calls sets a late field before the base's own, a setattr() after the object
   is made), so the object records it: the topmost class of its chain that has set bits (its
   order root, L) holds a snakehead::FieldOrder, a counter and a stamp for each field of the layout
   (fields_order_), and the first write of a field gives it the next stamp. Only classes that
   carry set bits, or derive from one, pay for it, and only in a program that reflects.

   A field's index there is its place in the layout counted from the topmost class
   (layout_index). Which writes stamp: every write of a field with a set bit (snakehead::set_field,
   a Protocol's snakehead::proto_set, a reflective setattr()); a write of self's field in a method of
   a class at or below L (its __init__ assigns its own at the top level, and a subclass may assign
   a base's field first, before super().__init__()), and a dataclass's generated __init__; and the
   fields of the classes above L, all at once in their construction's order, where L's __init__
   calls super().__init__(). Those classes have no set bits, so no field of theirs is assigned
   after anything can see the object (Decl.init_shape), nor can a field with a set bit be set
   while their __init__s run: their fields come first. A stamp is given once, so a later write
   leaves it. *)

(* [c] and the classes above it, each the generic class, bottom up (not a builtin or host one) *)
let rec chain (c : cls) =
  let g = generic_of c in
  let r = g :: (match g.base with Some b when not b.cbuiltin && b.chost = None -> chain b | _ -> []) in
  Facts.note "unset-chain" (fact_class c) (fun () -> rlist (List.map (fun (k : cls) -> k.cmod ^ "." ^ k.cname) r)); r

(* The topmost class of [c]'s chain that has set bits: the one whose objects hold the record.
   Only a program that reflects keeps records: vars() is reflection (R2). *)
let order_root (c : cls) =
  let r =
    if not !program_reflects then None
    else List.fold_left (fun acc (k : cls) -> if k.maybe_unset <> [] then Some k else acc) None (chain c) in
  Facts.note "unset-order-root" (fact_class c) (fun () -> match r with None -> "" | Some k -> k.cmod ^ "." ^ k.cname); r

(* The fields of an object of [c]: every class's of its chain. *)
let layout_size (c : cls) = List.fold_left (fun n (k : cls) -> n + List.length k.fields) 0 (chain c)

(* The index of field [name] of [c] in the record: the fields of the classes above the class that
   declares it, then its place among that class's own. *)
let layout_index (c : cls) name =
  let r =
    match field_owner c name with
    | None -> None
    | Some g -> (
      match List.find_index (fun (f : field) -> f.fname = name) g.fields with
      | Some i -> Some (layout_size g - List.length g.fields + i)
      | None -> None) in
  Facts.note "unset-layout-index" (fact_class c ^ "." ^ name) (fun () -> ropt rint r); r

(* The order roots and the size of their records: the largest layout among the root and the
   classes below it (Unset.classes). *)
let order_caps : (cls * int) list ref = ref []

let order_cap (c : cls) =
  let r = match List.find_opt (fun (k, _) -> k == generic_of c) !order_caps with Some (_, n) -> n | None -> 0 in
  Facts.note "unset-order-cap" (fact_class c) (fun () -> rint r); r

(* The index of field [name] in the record of an object whose class is [c] (statically): where
   [c] is at or below an order root. *)
let order_index (c : cls) name =
  let r = if order_root c = None then None else layout_index c name in
  Facts.note "unset-order-index" (fact_class c ^ "." ^ name) (fun () -> ropt rint r); r

(* The order in which making an object of [c], a class whose construction skips no __init__
   above it and has no late field, first assigns the fields of its chain: __init__'s top-level
   writes, the base's at its super().__init__(); a dataclass's in its fields' order. A field none
   of those writes comes last (in layout order), as a safety net. *)
let init_order (c : cls) =
  let add acc n = if List.mem n acc then acc else acc @ [ n ] in
  let rec go (c : cls) =
    let g = generic_of c in
    let base () = match g.base with Some b when not b.cbuiltin && b.chost = None -> go b | _ -> [] in
    match own_init g with
    | Some m ->
      List.fold_left (fun acc (s : stmt) ->
          match s.s with
          | SetField ({ e = Self; _ }, _, f, _) -> add acc f.fname
          | _ when is_base_init s -> List.fold_left add acc (base ())
          | _ -> List.fold_left add acc (List.filter (fun n -> List.exists (fun (f : field) -> f.fname = n) g.fields) (set_fields s))) [] m.mbody
    | None when g.dataclass ->
      (* not a field outside __init__ with a constant default: the generated __init__ leaves it *)
      List.fold_left add (if post_order g = [] then base () else []) (List.filter (fun n -> not (class_attribute_only g n)) (dc_order g))
    | None -> base () in
  let all = List.concat_map (fun (k : cls) -> List.map (fun (f : field) -> f.fname) k.fields) (List.rev (chain c)) in
  let all = List.filter (fun n -> not (class_attribute_only c n)) all in
  List.filter (fun n -> List.mem n all) (List.fold_left add (go c) all)

(* The record indexes of the fields of the classes above order root [l], in the order their
   construction assigns them: stamped at once where [l]'s __init__ calls super().__init__(). *)
let above_root_order (l : cls) =
  let r =
    match (generic_of l).base with
    | Some b when not b.cbuiltin && b.chost = None -> List.filter_map (fun n -> layout_index b n) (init_order b)
    | _ -> [] in
  Facts.note "unset-above-root-order" (fact_class l) (fun () -> rlist (List.map rint r)); r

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
      | CKErased proto, [ t ] -> bindings := (generic_of proto, t, x.loc) :: !bindings
      | _ -> ())
    | Call (Generic (f, tys), _, _) ->
      List.iteri (fun n (tp : Syntax.Ast.type_param) ->
          match (Hashtbl.find_opt protocol_tvars tp.tname, List.nth_opt tys n) with
          | Some proto, Some t -> bindings := (generic_of proto, t, x.loc) :: !bindings
          | _ -> ()) f.fast.type_params
    | _ -> () in
  each_expr p expr;
  let reads_unset t name =
    match (protocol_of t, t) with
    | Some q, _ -> proto_checked_attr (generic_of q) name
    | None, TClass k when not k.value -> bit_field k name <> None   (* a class default too: a write records it *)
    | _ -> false in
  let changed = ref true in
  List.iter (fun ((proto : cls), t, (loc : Syntax.Ast.loc)) ->
      List.iter (fun (pm : meth) ->
          match t with
          | TClass k when is_property pm && protocol_of t = None && not k.value && find_method k pm.mname = None && bit_field k pm.mname <> None ->
            Syntax.Diag.error loc "%s's attribute %s, which may not be set, as the property of the Protocol %s is not supported yet: set it on every path of __init__, or give the class a property of that name"
              k.cname pm.mname proto.cname
          | _ -> ()) proto.methods) !bindings;
  let bindings = ref (List.map (fun (p, t, _) -> (p, t)) !bindings) in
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
            match bit_field k pf.fname with
            | Some (g, _) when not (List.exists (fun (h, n) -> h == g && n = pf.fname) !bits_exposed) ->
              bits_exposed := (g, pf.fname) :: !bits_exposed
            | _ -> ()) proto.fields
      | _ -> ()) !bindings

(* A class pattern on a field that may not be set tests its bit first, and does not match where
   it is not set, as CPython (item 6). The checker decides that where it
   checks the match (Check_classes.pattern_field_may_be_unset), which a subclass in a module it checks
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
            (* a bit each in fields_set_, an array of u64s past 64 (Hir.set_words) *)
            c.maybe_unset <- fields c
          | _ -> ()) m.items) p.modules
  ;
  (* a dataclass's fields outside __init__ with a constant default, in a chain that keeps a record
     (a class with set bits above or below it), get set bits too: whether an object has assigned
     one, and when, is the object's (review). Their reads are not tested (the class default,
     Hir.checked_field). A chain with no set bits is left as it is. *)
  let has_bits = List.filter_map (function IClass (c : cls) when c.maybe_unset <> [] -> Some c | _ -> None)
      (List.concat_map (fun (m : module_) -> m.items) p.modules) in
  let rec below (k : cls) = List.exists (fun (d : cls) -> List.memq d has_bits || below d) (generic_of k).subclasses in
  if !program_reflects then
    List.iter (fun (m : module_) ->
        List.iter (function
            | IClass c when c.dataclass && not c.cbuiltin && c.chost = None && c.origin = None ->
              let extra = List.filter (fun (f : field) -> (not (List.mem f.fname c.maybe_unset)) && class_attribute_only c f.fname) c.fields in
              if extra <> [] && (List.exists (fun (k : cls) -> List.memq k has_bits) (chain c) || below c) then
                c.maybe_unset <- List.filter_map (fun (f : field) ->
                    if List.mem f.fname c.maybe_unset || List.memq f extra then Some f.fname else None) c.fields
            | _ -> ()) m.items) p.modules;
  (* the fields some class gives a class default (Hir.defaultable): an object of that class reads
     the default where it has not set the field *)
  defaultable := [];
  List.iter (fun (m : module_) ->
      List.iter (function
          | IClass k when not k.cbuiltin && k.chost = None && k.origin = None ->
            List.iter (fun (g : cls) ->
                List.iter (fun n ->
                    if class_default_of k n <> None && not (is_defaultable g n) then defaultable := (g, n) :: !defaultable)
                  g.maybe_unset) (chain k)
          | _ -> ()) m.items) p.modules;
  (* a Protocol's reference to such a field holds the distance to its default bit in 8 bits of
     words (snakehead::SetBit::defaults): at most 255 words of set bits, 16320 fields *)
  let reported = ref [] in
  List.iter (fun ((g : cls), _) ->
      if set_words g > 255 && not (List.memq g !reported) then begin
        reported := g :: !reported;
        Syntax.Diag.error g.cloc "%s has %d fields that may be read before they are set, some with a class default: more than the 16320 such a class can have"
          g.cname (List.length g.maybe_unset)
      end) !defaultable;
  (* each order root's record holds the largest layout among it and the classes below it *)
  order_caps := [];
  List.iter (fun (m : module_) ->
      List.iter (function
          | IClass c when not c.cbuiltin && c.chost = None && c.origin = None -> (
            match order_root c with
            | Some l ->
              let n = layout_size c in
              if n > 65534 then Syntax.Diag.error c.cloc "%s has %d fields, more than the 65534 vars() can record the order of" c.cname n;
              if n > order_cap l then order_caps := (l, n) :: List.filter (fun (k, _) -> k != l) !order_caps
            | None -> ())
          | _ -> ()) m.items) p.modules;
  protocol_bindings p;
  pattern_reads p

(* -- reflection's facts, shared by the C++ path's member tables (Lower.Reflect_tables) and the
   VM's class records -- *)

(* The classes whose objects carry their descriptor and get a table: not one with an attribute that
   objects have where they were given it and the class else (a table has no such member). *)
let has_table (c : cls) =
  (not (List.exists (fun (f : field) -> is_instance_attribute c f.fname) c.fields)) && (not c.cbuiltin) && c.chost = None && c.tparams = [] && c.origin = None
  && (match c.ckind with CKPlain | CKNamedTuple -> true | CKTypedDict _ | CKProtocol | CKErased _ -> false)

(* 3.4: the table lists every non-dunder attribute CPython would find. *)
let rec closed (c : cls) =
  has_table c && c.ckind = CKPlain && match c.base with None -> true | Some b -> closed b

(* The fields in the order CPython's __dict__ holds them: as __init__ first assigns them.
   Where that leaves some out, a construction that may skip a base's __init__ (item 6): its
   super().__init__() and its writes of a base's fields under an `if`, a loop or the like count
   too, where they first come, so a path that runs them has them in its order, a field no path
   sets comes last, and vars() leaves out the ones an object has not set. An object that is not
   complete lists its set fields in the order it records instead (Semantic.Unset.order_root). *)
let rec vars_order ?(nested = false) (c : cls) : string list =
  let add acc n = if List.mem n acc then acc else acc @ [ n ] in
  let base_order acc = match c.base with Some b -> List.fold_left add acc (vars_order ~nested b) | None -> acc in
  let own n = List.exists (fun (f : field) -> f.fname = n) c.fields in
  (* a statement below the top level: its base __init__ call and its writes of base fields *)
  let rec inner acc (s : stmt) =
    match s.s with
    | SetField ({ e = Self; _ }, _, f, _) when not (own f.fname) -> add acc f.fname
    | _ when is_base_init s -> base_order acc
    | _ -> List.fold_left (List.fold_left inner) acc (stmt_blocks s) in
  match own_init c with
  | Some m ->
    let order = List.fold_left (fun acc (s : stmt) ->
        match s.s with
        | SetField ({ e = Self; _ }, _, f, _) -> add acc f.fname
        | _ when is_base_init s -> base_order acc
        | _ when nested -> List.fold_left (List.fold_left inner) acc (stmt_blocks s)
        | _ -> List.fold_left add acc (List.filter own (set_fields s))) [] m.mbody in
    let rec all (k : cls) = (match k.base with Some b when has_table b -> all b | _ -> []) @ List.map (fun (f : field) -> f.fname) k.fields in
    (* a field no path of the construction sets comes last: only a write after it sets it, and
       CPython's __dict__ puts it after the others. A class with fields that may be read before
       they are set (a skipped base __init__, a late field, or a @dataclass(init=False)'s own
       __init__ leaving one out) needs the full order, so that vars() falls back to the object's
       record of the fields it set (the runtime reads it where the class is not complete) *)
    if (not nested) && (c.skips_base_init || c.maybe_unset <> []) && List.length order < List.length (all c) then
      List.fold_left add (vars_order ~nested:true c) (all c)
    else order
  | None when c.dataclass -> dc_order c
  | None -> (match c.base with Some b when has_table b -> vars_order ~nested b | _ -> [])


(* SPDX-License-Identifier: MIT *)
(* The classes of dynamic code on the C++ path (docs/design/microcontroller.md 9.8, stage 3):
   one snakehead::dyn::ClassTable for each class of a dynamic module, filed when the program
   starts (register_class), through which the runtime's getattr, setattr, method calls and the
   operators' dunder methods reach an object of it by name, as the VM reaches its image's classes
   (runtime/src/dynamic.cpp).

   - fields: its own fields, each read boxed and written from an Any converted to its type;
   - methods: its own methods (of a bridge, the method behind it: Hir.bridges), each called with its arguments bound to its parameters by the
     runtime (an omitted one missing(): its default here), converted to their types, and its
     result boxed;
   - class attributes (class C: x = 1): the module variables _dyncls_C$_x (Semantic.Dynamic);
   - what @dataclass generates (__repr__, __eq__, the order methods, __hash__): which it has, and the
     fields each takes, for the runtime to run (its own of the same name are among the methods);
   - extras: on the root of a chain of plain classes, the member dyn_attrs_ where an object keeps
     the attributes set after __init__ (`p.y = 5`), as the VM's "<attrs>" field.

   What dynamic code does not pass yet (a typed set or dict, a value struct, an Enum) is a function that raises the runtime's "does not run on the C++ path yet". *)

open Hir
open Cnames

(* The member holding the attributes set after __init__. *)
let extras_member = "dyn_attrs_"

(* Whether [c] is a class of a dynamic module. *)
let dynamic (c : cls) = Hashtbl.mem Semantic.Types.dynamic_mods c.cmod && not c.cbuiltin && c.chost = None && not c.value

let reached = Dyn_conv.reached

let carries_extras = Dyn_conv.carries_extras

(* The member of a NamedTuple of dynamic code that keeps its hash once it is asked for, as CPython's tuples do. *)
let hash_member = "hash_kept_"
let keeps_hash (c : cls) = is_namedtuple c && dynamic c && reached c && not (value_boxes c)

let box_text = Dyn_conv.box_text
let lent_text = Dyn_conv.lent_text

let not_yet what =
  Printf.sprintf "snakehead::dyn::not_supported(%s)" (c_string what)

let immutable = Semantic.Types.immutable

(* [marked]: what records the write in the object's order (vars()), of a field that every __init__ sets;
   [machine]: a field held as a std::int64_t, which no dynamic code stores into (Semantic.Field_ranges);
   [member]: an Enum's member, of its class's type, which nothing is stored over *)
let field_entry ?has ?written ?(marked = "") ~cn ~(self_of : string) ?(boxed = false) ?(machine = false) ?(member = false) (name : string) (t : ty) (read : string) =
  if t = TAny && self_of <> "" && has = None && written = None && marked = "" && not boxed then
    Printf.sprintf "    snakehead::dyn::any_field(%s, [](snakehead::Object* %s) -> snakehead::Any* { return &%s; })," (c_string name) self_of read
  else
  (* with threads, one atomic read and store, as the program's own (Lexpr.loaded); not of a value in
     its box, which no thread changes *)
  let atomic = Syntax.Threads.atomic_fields () && not boxed in
  let global = if self_of = "" then "_global" else "" in
  let loaded = if atomic then Printf.sprintf "snakehead::load%s(%s)" global read else read in
  let loaded = if machine then "snakehead::Int(" ^ loaded ^ ")" else loaded in
  let get = match box_text ~field:true t loaded with
    | Some b -> Printf.sprintf "[](snakehead::Object* %s) -> snakehead::Any { return %s; }" self_of b
    | None -> Printf.sprintf "[](snakehead::Object*) -> snakehead::Any { return %s, snakehead::Any(); }" (not_yet (Printf.sprintf "reading the attribute '%s' of a '%s'" name cn)) in
  let set = if member then Printf.sprintf "[](snakehead::Object*, const snakehead::Any&) { snakehead::dyn::over_member(%s); }" (c_string name) else
    match (if machine then None else lent_text LKeep t "v") with
    | Some given ->
      (* (converted, and tested, before the store: a conversion leaves its TypeError pending) *)
      let x = if t = TAny then given else "x" in
      let held = if t = TAny then "" else Printf.sprintf "const auto x = %s; if (snakehead::raised()) return; " given in
      (* (through the write barrier, as the program's own stores: Lexpr.store_into) *)
      let x = if is_member_field t || not (holds_references t) then x
        else if self_of = "" then Printf.sprintf "snakehead::stored_global<%s>(%s)" (cty t) x
        else Printf.sprintf "snakehead::stored<%s>(%s, %s)" (cty t) self_of x in
      let set fmt = Printf.sprintf "[](snakehead::Object* %s, const snakehead::Any& v) { %s%s%s; }" self_of held marked fmt in
      (match written with
       | Some at when atomic -> set (Printf.sprintf "snakehead::store_set_field(%s, %s)" x at)
       | Some at -> set (Printf.sprintf "snakehead::set_field(%s) = %s" at x)
       | None when atomic -> set (Printf.sprintf "snakehead::store%s(%s, %s)" global read x)
       | None -> set (Printf.sprintf "%s = %s" read x))
    | None -> "nullptr" in
  (* a typed list, which two fields may hold: copy.deepcopy *)
  let typed_list = match t with TList e -> self_of <> "" && e <> TAny && box_text ~field:true t read <> None | _ -> false in
  let filled = typed_list || (self_of <> "" && immutable t) in
  Printf.sprintf "    {%s, %s, %s%s%s}," (c_string name) get set
    (if typed_list then
       Printf.sprintf ", false, [](snakehead::Object* %s, snakehead::Object* set, bool fill) { return snakehead::dyn::field_list(%s, %s, set, fill); }" self_of self_of read
     else if self_of <> "" && immutable t then ", true" else "")
    (match has with
     | None -> ""
     | Some test -> Printf.sprintf "%s, [](snakehead::Object* %s) -> bool { return %s; }" (if typed_list then "" else if filled then ", nullptr" else ", false, nullptr") self_of test)

(* Whether a method is called on the object with its arguments (a @staticmethod or @classmethod
   too, whose class is the object's; not a @property): the
   others are listed, and calling them stops as not run yet *)
let plain_method (me : meth) = me.mast.decorators = [] || is_class_level me

(* Which table is written: dynamic code's own, or a host's record's (Register_cpp), inside a function: the
   class's public names, its generic methods too, each that cannot be reached by name with a null call,
   and nothing filed when the program starts *)
type purpose = Dynamic_code | Registered

(* What a registered class's table does not reach by name, with why: by the index of the method, the field and the
   property; and of its making *)
type refusals = { methods : string option list; fields : string option list; properties : string option list; making : string option }

let max_params = 16   (* snakehead::dyn::max_params: what a host calls by name *)

(* Why an Any does not carry the arguments of [ps] or the result [ret] yet *)
let why_not (ps : param list) (ret : ty) =
  match List.find_opt (fun (p : param) -> Dyn_conv.to_text p.pty "a" = None) ps with
  | Some p -> Some (Printf.sprintf "its parameter %s is of type %s" p.pname (ty_name p.pty))
  | None -> if ret <> TNone && box_text ret "x" = None then Some (Printf.sprintf "its result is of type %s" (ty_name ret)) else None

(* ... or a host cannot give, which calls by name *)
let why_not_by_name ps ret =
  if List.length ps > max_params then Some (Printf.sprintf "it has more than %d parameters" max_params) else why_not ps ret

(* Whether pickle finds the class by its name: the program's own, and the one of the library whose pickle it knows *)
let pickled (c : cls) =
  (* (a class with a __new__ is found the same way: Syntax.New_method) *)
  Hir.find_method c Syntax.New_method.make <> None
  (* (and so is an Enum with one, and a Flag, whose values make members: stdlib/_enum.py, stdlib/_flags.py) *)
  || Semantic.Dynamic.is_flag_class c || Semantic.Dynamic.is_enum_class c && Semantic.Dynamic.has_new c
  || Hashtbl.mem Semantic.Types.dynamic_mods "pickle" && Semantic.Stdmods.is_std_module "pickle"
  && (not (Semantic.Stdmods.is_std_module c.cmod) || (c.cmod = "datetime" && c.cname = "date"))

(* What of a field of type [t] typed code holds in a form of its own, for pickle (snakehead::dyn::PickledClass::held): l a list,
   d a dict, s a set, u a tuple[T, ...], each but s with what its items are; ( ) a tuple, < > a union's; . nothing *)
let rec held_text (t : ty) = match base_ty t with
  | TOptional t -> held_text t
  | TList e -> "l" ^ held_text e
  | TDict (_, v) -> "d" ^ held_text v
  | TSet _ -> "s"
  | TTupleOf e -> (match held_text e with "." -> "." | h -> "u" ^ h)
  | TTuple ts -> let h = List.map held_text ts in if List.for_all (( = ) ".") h then "." else "(" ^ String.concat "" h ^ ")"
  | TUnion ts -> (match List.filter (( <> ) ".") (List.map held_text ts) with [] -> "." | [ h ] -> h | h -> "<" ^ String.concat "" h ^ ">")
  | _ -> "."

let held_fields (c : cls) =
  String.concat ";" (List.filter_map (fun (f : field) -> match held_text f.fty with "." -> None | h -> Some (f.fname ^ ":" ^ h)) c.fields)

(* A class's table and the name of it; [default_of] a parameter's default as C++ (Decls.default_text's) *)
let class_table ~purpose ~(cpp_name : meth -> string) ~(default_of : expr option -> string option) (mod_vars : var list) (c : cls) =
  begin
    let shown n = purpose = Dynamic_code || not (Syntax.Ast_walk.is_private n) in
    (* what the class has of a generic base, a template with no table of its own, in the base's type arguments *)
    let c = if purpose <> Dynamic_code then c else
        let rec up (k : cls) (acc : cls) = match k.base with
          | Some b when b.origin <> None || b.targs <> [] || b.tparams <> [] ->
            let g = generic_of b in
            let ty = Semantic.Types.member_ty c in
            let missing_m = List.filter (fun (m : meth) -> m.mname <> "__init__" && not (List.exists (fun (o : meth) -> Hir.shown_own o.mname = Hir.shown_own m.mname) acc.methods)) g.methods in
            let missing_f = List.filter (fun (f : field) -> not (List.exists (fun (o : field) -> o.fname = f.fname) acc.fields)) g.fields in
            up b { acc with
                   methods = acc.methods @ List.map (fun (m : meth) ->
                       { m with msig = { params = List.map (fun (p : param) -> { p with pty = ty p.pty }) m.msig.params; ret = ty m.msig.ret } }) missing_m;
                   fields = acc.fields @ List.map (fun (f : field) -> { f with fty = ty f.fty }) missing_f }
          | _ -> acc in
        up c c in
    let c = if purpose = Dynamic_code then c else { c with fields = List.filter (fun (f : field) -> shown f.fname) c.fields } in
    (* (a standard module's private one that CPython's class has not is not found by name) *)
    let beside n = Hir.own_beside c n || Hir.has_ours c n in
    (* (a value as it was given stands there by the name of the one that typed code reads: Stdmods.name_in_dynamic_code) *)
    let by_name = Semantic.Stdmods.name_in_dynamic_code c in
    let c = { c with fields = List.filter (fun (f : field) -> by_name f.fname <> f.fname || not (beside f.fname)) c.fields; methods = List.filter (fun (m : meth) -> not (beside m.mname)) c.methods } in
    let cn = cls_cpp c in
    let id = Semantic.Names.cpp c.cname in
    (* (a class _X is X_ in C++: no two underscores in a row, which C++ reserves) *)
    (* (nor in front of a class _x's name) *)
    let pre = (if String.starts_with ~prefix:"_" id then "snk_dynp" else "snk_dyn_") ^ id ^ (if String.ends_with ~suffix:"_" id then "p" else "") in
    let cast = if c.value then Printf.sprintf "snakehead::boxed_value<%s>(o)" cn else Printf.sprintf "static_cast<%s*>(o)" cn in
    let fields = List.map (fun (f : field) ->
        let n = Semantic.Names.cpp f.fname in
        (* one that may not be set yet has a bit, read before it and set with it (Lexpr.field_cpp): [written] is where *)
        let has, written = match bit_field c f.fname with
          | Some (g, bit) ->
            let order = match Semantic.Unset.order_index g f.fname with
              | Some i -> Printf.sprintf ", &%s::fields_order_, %d" cn i
              | None -> "" in
            (* (one that has a class default is there where it is not set: its write is recorded, for vars()) *)
            ((if is_defaultable g f.fname then None else Some (Printf.sprintf "snakehead::field_is_set(%s, &%s::fields_set_, %d)" cast cn bit)),
             Some (Printf.sprintf "%s, &%s::%s, &%s::fields_set_, %d%s" cast cn n cn bit order))
          | _ -> (None, None) in
        (* (an object that pickle makes has run no __init__, which gives the field its place otherwise) *)
        let marked = match Semantic.Unset.order_index c f.fname with
          | Some i when written = None && pickled c && not c.value -> Printf.sprintf "%s->fields_order_.mark(%d); " cast i
          | _ -> "" in
        field_entry ?has ?written ~marked ~cn:(Syntax.Nested.own_name c.cname) ~self_of:"o" ~boxed:c.value ~machine:(Semantic.Field_ranges.is_machine c f) (by_name f.fname) f.fty (cast ^ "->" ^ n)) c.fields in
    let attrs = List.filter_map (fun (v : var) ->
        match Syntax.Made.parts v.vname with
        | Some (kind, [ cls; name ]) when kind = Syntax.Made.class_attr && cls = c.cname ->
          (* the object is not read: the lambdas name no parameter *)
          let member = match Semantic.Dynamic.enum_members c with Some ns -> List.mem_assoc name ns | None -> false in
          let e = field_entry ~cn:(Syntax.Nested.own_name c.cname) ~self_of:"" ~member name v.vty (Lexpr.var_id v) in
          (* (an Any: its place too, so that a read needs no call) *)
          let entry = "}," in
          if v.vty = TAny && not member && String.ends_with ~suffix:("; }" ^ entry) e then
            Some (Printf.sprintf "%s, false, nullptr, nullptr, nullptr, nullptr, &%s}," (String.sub e 0 (String.length e - 2)) (Lexpr.var_id v))
          else Some e
        | _ -> None) mod_vars in
    (* a read-only @property: a class attribute whose get runs its getter on the object *)
    let props = List.filter_map (fun (me : meth) ->
        if not (Hir.is_user_property me) || me.mmono <> [] || not (shown me.mname) then None
        else
          (* (the class's own, as a method's below: super().name of a class of a loaded module) *)
          let call = Printf.sprintf "%s->%s%s()" cast (if !Dyn_conv.callables && me.mvirtual && not c.value && not (Hir.is_class_level me) then cn ^ "::" else "") (cpp_name me) in
          let get = match (if me.msig.ret = TNone then Some (call ^ ", snakehead::Any()") else box_text me.msig.ret call) with
            | Some b -> Printf.sprintf "[](snakehead::Object* o) -> snakehead::Any { return %s; }" b
            | None -> Printf.sprintf "[](snakehead::Object*) -> snakehead::Any { return %s, snakehead::Any(); }"
                        (not_yet (Printf.sprintf "reading the property '%s' of a '%s'" me.mname (Syntax.Nested.own_name c.cname))) in
          (* its setter, where it has one: given the value converted to its parameter's type *)
          let put = match Hir.property_setter me with
            | None -> ""
            | Some s ->
              match s.msig.params with
              | [ p ] ->
                (match lent_text ~until:Dyn_conv.Lends (match Semantic.Given.meth_lents s with [ l ] when purpose = Dynamic_code -> l | _ -> LRead) p.pty "v" with
                 | Some x -> Printf.sprintf ", false, nullptr, nullptr, [](snakehead::Object* o, const snakehead::Any& v) { %sconst auto x_ = %s; if (!snakehead::raised()) %s->%s(x_); }" (if Dyn_conv.holds_to_end x then "snakehead::dyn::Lends lends_; " else "") x cast (cpp_name s)
                 | None -> "")
              | _ -> "" in
          Some (Printf.sprintf "    {%s, %s, &snakehead::dyn::property_set%s}," (c_string me.mname) get put)) c.methods in
    (* a ClassVar: a constant of the C++ class, which nothing sets *)
    let constants = List.filter_map (fun (k : const) ->
        if not (shown k.kname) then None else
        let read = cn ^ "::" ^ const_member c k.kname in
        let read = if k.kty = TInt then "snakehead::Int(" ^ read ^ ")" else read in
        Option.map (fun b -> Printf.sprintf "    {%s, [](snakehead::Object*) -> snakehead::Any { return %s; }, nullptr}," (c_string k.kname) b)
          (box_text k.kty read)) c.classvars in
    (* the values of its body that are no constants of C++ (`kind = "box"`, Class_consts.moved), for the modules that the
       program loads, and for pickle *)
    let entry n t read = match Option.bind read (fun x -> box_text t (Printf.sprintf (if String.ends_with ~suffix:"*" (cty t) then "static_cast<%s>(%s)" else "%s(%s)") (cty t) x)) with
      | Some b -> Printf.sprintf "    {%s, [](snakehead::Object*) -> snakehead::Any { return %s; }, nullptr}," (c_string n) b
      | None -> Printf.sprintf "    {%s, [](snakehead::Object*) -> snakehead::Any { return %s, snakehead::Any(); }, nullptr}," (c_string n)
                  (not_yet (Printf.sprintf "reading '%s' of the class '%s'" n (Syntax.Nested.own_name c.cname))) in
    (* (and those of a typed class below one of dynamic code, whose methods read them by name) *)
    let below_dynamic = not (dynamic c || Semantic.Stdmods.is_std_module c.cmod) && List.exists dynamic (strict_ancestors c) in
    let loaded = if purpose <> Dynamic_code || not (!Dyn_conv.callables || below_dynamic || (pickled c && not (Semantic.Stdmods.is_std_module c.cmod))) then [] else
        List.map (fun (n, _) ->
            let getter = List.find_opt (fun (m : meth) -> Semantic.Class_consts.is_getter m.mname && Semantic.Class_consts.getter_of m.mname = Some n) c.methods in
            match getter with
            | Some { mbody = [ { s = Return (Some { e = Local v; _ }); _ } ]; _ } when Hashtbl.mem Hir.rebound_vars (c.cmod, v.vname) ->   (* (one that the program sets too) *)
              field_entry ~cn:(Syntax.Nested.own_name c.cname) ~self_of:"" n v.vty (Lexpr.var_id v)
            | Some { msig; mbody = [ { s = Return (Some v); _ } ]; _ } ->
              (* (an object, made where the class statement ran: a variable of the module holds it) *)
              let rec held (e : expr) = match e.e with
                | Local v when v.vglobal <> None -> Some (Lexpr.var_id v)
                | NotNone (e, _) | Widen e -> held e
                | _ -> None in
              entry n msig.ret (match default_of (Some v) with Some x -> Some x | None -> held v)
            | _ -> entry n TNone None) c.moved
        (* (a class with __slots__ has that name, and a descriptor for each: refused, of the class; an object comes here where it has no
           value for the slot yet) *)
        @ List.map (fun n ->
            if n = "__slots__" then entry n TNone None else   (* (the class's own, which its objects have too) *)
            Printf.sprintf "    {%s, [](snakehead::Object* o) -> snakehead::Any { if (o != nullptr) return snakehead::dyn::attribute_error(snakehead::box(o), %s), snakehead::Any(); return %s, snakehead::Any(); }, nullptr}," (c_string n) (c_string n)
              (not_yet (Printf.sprintf "reading '%s' of the class '%s'" n (Syntax.Nested.own_name c.cname)))) (Semantic.Decl.slot_names c) in
    (* what the class itself has of a dataclass's defaults: an object finds its field first *)
    let defaults = if purpose <> Dynamic_code || Semantic.Stdmods.is_std_module c.cmod || not c.dataclass || is_namedtuple c then [] else
        List.filter_map (fun (f : field) -> match (f.fdefault, Hir.computed_default f) with
            | Some v, _ when not c.dslots -> Some (entry f.fname f.fty (default_of (Some v)))
            | None, Some v when not c.dslots -> Some (entry f.fname f.fty (Some (Lexpr.var_id v)))
            | _ -> None) c.dfields in
    let attrs = props @ constants @ loaded @ defaults @ attrs in
    let methods = List.filter (fun (me : meth) -> shown (Hir.shown_own me.mname) && me.mhost = None
                                               && (me.mmono = [] || purpose = Registered) && (me.mname <> "__init__" || (purpose = Dynamic_code && c.two_phase && (Semantic.Class_consts.is_adapter c.cmod || not (Hir.subclass c Semantic.Exceptions.base_exc))))   (* (o.__init__(...) again) *)
                                               && not (Hir.is_user_property me)
                                                && (Hir.shown_own me.mname <> me.mname || not (Semantic.Names.is_hidden me.mname)) && not (Semantic.Decl.is_bridge me)
                                                && not (me.mast.type_params <> [] && List.exists (fun (o : meth) -> o != me && Hir.shown_own o.mname = me.mname) c.methods)) c.methods in
    (* each method's parameters, by the method's index *)
    let params_name i = Printf.sprintf "%s_params%d_" pre i in
    let param_tables = List.concat (List.mapi (fun i (me : meth) ->
        match me.msig.params with
        | [] -> []
        | ps ->
          [ Printf.sprintf "inline const snakehead::dyn::Param %s[] = {%s};" (params_name i)
              (String.concat ", " (List.map (fun (p : param) ->
                   Printf.sprintf "{%s, %d, %b}" (c_string p.pname)
                     (match p.pkind with PosOnly -> 1 | KwOnly -> 2 | VarArgs -> 3 | KwArgs -> 4 | Positional -> 0) (p.pdefault <> None)) ps)) ]) methods) in
    let method_entry i (me : meth) =
      let ps = me.msig.params in
      (* an __exit__ whose C++ takes the exception's pointers (some parameter annotated) *)
      let pointers = me.mname = "__exit__" && not (Semantic.Cpp_shape.exit_takes_anys me) in
      let lents = Semantic.Given.meth_lents me in
      let args = List.mapi (fun i (p : param) ->
          let a = Printf.sprintf "a[%d]" i in
          match (if purpose = Dynamic_code then Dyn_conv.argument_text (List.nth lents i) else lent_text LRead) p.pty a with
            | None -> None
            | Some x ->
              match default_of_param p with
              | None -> Some x
              | Some _ -> Option.map (fun d -> Dyn_conv.or_default ~arg:a p.pty d x) (default_of (default_of_param p))) ps in
      let held, given = Dyn_conv.held_args (List.filter_map Fun.id args) in
      (* (the class's own, whose subclass may have another: C.m(o), and an object's is found in its class first) *)
      let own = if me.mvirtual && not c.value && (!Semantic.Front.loads || not (Hir.is_class_level me)) then cn ^ "::" else "" in
      let call = Printf.sprintf "%s->%s%s(%s)" cast own (cpp_name me) given in
      let body =
        if pointers then
          (* called with its class and traceback taken from the exception, as a with calls it *)
          let run = Printf.sprintf "snakehead::detail::run_exit(%s, snakehead::dyn::to_object<snakehead::BaseException>(a[1], true))" cast in
          if me.msig.ret = TNone then Some (run ^ "; return snakehead::Any();")
          else Option.map (fun b -> "return " ^ b ^ ";") (box_text me.msig.ret run)
        else if List.mem None args || (purpose = Dynamic_code && not (plain_method me)) || me.mmono <> [] || (purpose = Registered && (me.mast.type_params <> [] || List.length ps > max_params)) then None
        else if me.msig.ret = TNone then Some (held ^ call ^ "; return snakehead::Any();")
        else Option.map (fun b -> held ^ "return " ^ b ^ ";") (box_text me.msig.ret call) in
      (* a typed __eq__, whose `other: object` is the class (SPEC.md 8.1 item 28): not asked about another value *)
      let body = match body, Lexpr.meth_variants me with
        | Some b, (_ :: _ as vs) when purpose = Dynamic_code ->
          Some (Dyn_conv.variants_text ~default_of:(fun p -> default_of (default_of_param p)) ~kinds:(Lexpr.read_kinds me.mcls.cmod me.mloc) ps
                  (List.map (fun (v : meth) -> { Dyn_conv.vparams = v.msig.params; vlents = Semantic.Given.meth_lents v; vret = v.msig.ret;
                                                 vcall = Printf.sprintf "%s->%s%s" cast own (cpp_name v) }) vs) ^ b)
        | _ -> body in
      let body = match (me.mname, ps) with
        (* (or the one it has for any value: Semantic.Eq_object) *)
        | "__eq__", [ { pty = TClass k; _ } ] when find_method c Semantic.Eq_object.name <> None ->
          let any = Option.get (find_method c Semantic.Eq_object.name) in
          let asked = Printf.sprintf "%s->%s(a[0])" cast (cpp_name any) in
          Option.map (Printf.sprintf "if (!snakehead::any_is_object<%s>(a[0])) { const snakehead::Any r = %s; return !r.is_none() || snakehead::raised() ? r : snakehead::Any::of_type(&snakehead::dyn::not_implemented); } %s"
                        (cls_cpp k) (Option.get (box_text any.msig.ret asked))) body
        | "__eq__", [ { pty = TClass k; _ } ] ->
          Option.map (Printf.sprintf "if (!snakehead::any_is_object<%s>(a[0])) return snakehead::Any::of_type(&snakehead::dyn::not_implemented); %s" (cls_cpp k)) body
        | _ -> body in
      let fn = match body with
        | Some b -> Printf.sprintf "[](snakehead::Object* o, [[maybe_unused]] const snakehead::Any* a) -> snakehead::Any { %s }" b
        | None -> "nullptr" in
      Printf.sprintf "    {%s, %s, %d, %s%s}," (c_string (Hir.shown_own me.mname))
        (if ps = [] then "nullptr" else params_name i) (List.length ps) fn (if Hir.is_class_level me then ", true" else "") in
    let array name ty entries =
      if entries = [] then ([], "nullptr")
      else ([ Printf.sprintf "inline const snakehead::dyn::%s %s_%s_[] = {" ty pre name ] @ entries @ [ "};" ], Printf.sprintf "%s_%s_" pre name) in
    let fdecl, fref = array "fields" "Field" fields in
    let mdecl, mref = array "methods" "Method" (List.mapi method_entry methods) in
    let adecl, aref = array "attrs" "Field" attrs in
    (* its constructor (a call of the class as a value): __init__'s parameters, converted as a
       method's arguments are, and the object made (in two phases where the class is) *)
    let cparams = Semantic.Decl.ctor_params c in
    let init_name = pre ^ "_init_" in
    let init_decl = if cparams = [] then [] else
        [ Printf.sprintf "inline const snakehead::dyn::Param %s[] = {%s};" init_name
            (String.concat ", " (List.map (fun (p : param) ->
                 Printf.sprintf "{%s, %d, %b}" (c_string p.pname)
                   (match p.pkind with PosOnly -> 1 | KwOnly -> 2 | VarArgs -> 3 | KwArgs -> 4 | Positional -> 0) (p.pdefault <> None)) cparams)) ] in
    (* (a field's default_factory: the value it makes, a new one each call) *)
    let ctor_default (p : param) =
      if not (Semantic.Decl.is_factory_default (default_of_param p)) then default_of_param p
      else
        let rec made (k : cls) = if k.dataclass then Hir.dc_fields k else match k.base with Some b -> made b | None -> [] in   (* (its own, or a base's) *)
        Option.bind (List.find_opt (fun (f : field) -> Syntax.Own_member.unmarked f.fname = p.pname) (made c)) (fun f -> f.fopts.ffactory_x) in
    let lents = Semantic.Given.ctor_lents c cparams in
    let cargs = List.mapi (fun i (p : param) ->
        let a = Printf.sprintf "a[%d]" i in
        let whole = (if purpose = Dynamic_code then Dyn_conv.argument_text (List.nth lents i) else lent_text LRead) p.pty a in
        match if whole = None && Semantic.Stdmods.is_std_module c.cmod then Dyn_conv.to_some_text p.pty a else whole with
          | None -> None
          | Some x ->
            match default_of_param p with
            | None -> Some x
            | Some _ -> Option.map (fun d -> Dyn_conv.or_default ~arg:a p.pty d x) (default_of (ctor_default p))) cparams in
    let makes = (not c.value || value_boxes c) && not c.cbuiltin && c.chost = None && c.tparams = [] && not (List.mem None cargs)
                && not (purpose = Registered && (List.length cparams > max_params || Semantic.Stdmods.missing_abstract c <> None)) in
    let make =
      if not makes || is_typeddict c then "nullptr"
      else
        let held, xs = Dyn_conv.held_args (List.filter_map Fun.id cargs) in
        let made =
          if c.value then
            (* (its members by name: __init__ may take them in another order, or leave some out) *)
            let given = List.combine (List.map (fun (p : param) -> p.pname) cparams) (List.mapi (fun i (x : string) -> if String.starts_with ~prefix:"a[" x then x else Printf.sprintf "a%d_" i) (List.filter_map Fun.id cargs)) in
            Printf.sprintf "%s{%s}" cn (String.concat ", " (List.filter_map (fun (f : field) ->
                Option.map (fun x -> Printf.sprintf ".%s = %s" (Semantic.Names.cpp f.fname) x) (List.assoc_opt (Syntax.Own_member.unmarked f.fname) given)) c.fields))
          else if init_two_phase c then
            (* (nothing but the call holds the object while its __init__ runs: Lexpr.ctor_call) *)
            Printf.sprintf "%s(snakehead::make<%s>()%s)" (if Shadow.enabled () then "snakehead::init_rooted" else "snakehead::init") cn (if xs = "" then "" else ", " ^ xs)
          else Printf.sprintf "snakehead::make<%s>(%s)" cn xs in
        (* (what one default_factory made is in no root while the next one runs) *)
        let calls = List.exists (fun (p : param) -> Semantic.Decl.is_factory_default p.pdefault && (match ctor_default p with
            | Some { e = Call ((Func _ | Method _), _, _); _ } | Some { e = CallValue _; _ } -> true
            | Some { ty = TAny; _ } -> true
            | _ -> false)) cparams in
        let held = if calls then "const snakehead::Unrooted unrooted_; " ^ held else held in
        Printf.sprintf "[]([[maybe_unused]] const snakehead::Any* a) -> snakehead::Any { %sreturn snakehead::box(%s); }" held (if c.value then made else "static_cast<const snakehead::Object*>(" ^ made ^ ")") in
    let clone =
      if (c.ckind = CKPlain || is_namedtuple c) && (not c.value || value_boxes c) && not c.cbuiltin && c.chost = None && c.tparams = [] && c.origin = None
      then Printf.sprintf "&snakehead::dyn::clone_object<%s>" cn else "nullptr" in
    let data = if c.dataclass then dc_fields c else [] in
    let bits xs = List.fold_left (fun n (b, on) -> if on then n lor b else n) 0 xs in
    let generated = bits [ (64, not (Semantic.Decl.has_dict c)) ] lor if not c.dataclass then 0 else bits [ (1, c.drepr); (2, c.deq); (4, c.dhash); (8, c.dorder); (16, is_namedtuple c); (32, c.frozen); (128, not (is_namedtuple c)) ] in
    let data_decl, data_ref = array "data" "DataField" (List.map (fun (f : field) ->
        Printf.sprintf "    {%s, %d}," (c_string f.fname) (bits [ (1, f.fopts.frepr); (2, f.fopts.fcompare); (4, hash_field f); (8, f.fopts.finit); (16, f.fopts.fkw_only); (32, !Semantic.Front.loads && (f.fdefault <> None || f.fopts.ffactory <> None)) ])) data) in
    let extras = if carries_extras c then Printf.sprintf "[](snakehead::Object* o) -> snakehead::Any* { return &%s->%s; }" cast extras_member else "nullptr" in
    (* (its static and class methods called on the class, by the modules that the program loads) *)
    let rec class_level (k : cls) = List.exists Hir.is_class_level k.methods || (match k.base with Some b when not b.cbuiltin -> class_level (generic_of b) | _ -> false) in
    let itself = if purpose = Dynamic_code && clone <> "nullptr" && class_level c then Printf.sprintf ", false, &snakehead::dyn::class_itself<%s>" cn else "" in
    let itself = if purpose <> Dynamic_code || not (keeps_hash c) then itself
      else (if itself = "" then ", false, nullptr" else itself) ^ Printf.sprintf ", &snakehead::dyn::hash_kept<%s>" cn in
    let lines =
      [ Printf.sprintf "// the names of class %s for %s (snakehead::dyn::ClassTable)" c.cname (if purpose = Dynamic_code then "dynamic code" else "a host") ]
      @ fdecl @ param_tables @ mdecl @ adecl @ init_decl @ data_decl
      @ [ Printf.sprintf "inline const snakehead::dyn::ClassTable %s_{&%s::descriptor, %s, %d, %s, %d, %s, %d, %s, %s, %d, %s, %s, %d, %s, %d, %s%s};"
            pre cn fref (List.length fields) mref (List.length methods) aref (List.length attrs) extras
            (if cparams = [] then "nullptr" else init_name) (List.length cparams) make (c_string (Syntax.Redefined.written_name (Semantic.Decl.ctor_shown c))) generated data_ref (List.length data) clone itself;
        ] in
    let refusals =
      { methods = List.map (fun (me : meth) ->
            if me.mmono <> [] || me.mast.type_params <> [] then Some "it is generic"
            else match (if purpose = Registered then why_not_by_name else why_not) me.msig.params me.msig.ret with
              | Some w -> Some w
              | None ->
                if List.exists (fun (p : param) -> default_of_param p <> None && default_of (default_of_param p) = None) me.msig.params then Some "a default of its parameters is not a value that can be written there"
                else None) methods;
        fields = List.map (fun (f : field) -> if box_text ~field:true f.fty "x" = None then Some ("it is of type " ^ ty_name f.fty) else None) c.fields;
        properties = List.filter_map (fun (me : meth) ->
            if not (Hir.is_user_property me) || me.mmono <> [] || not (shown me.mname) then None
            else Some (if me.msig.ret <> TNone && box_text me.msig.ret "x" = None then Some ("it is of type " ^ ty_name me.msig.ret) else None)) c.methods;
        making =
          if make <> "nullptr" then None
          else if Semantic.Stdmods.missing_abstract c <> None then Semantic.Stdmods.missing_abstract c
          else match (if purpose = Registered then why_not_by_name else why_not) cparams TNone with
            | Some w -> Some w
            | None -> Some "a default of its parameters is not a value that can be written there" } in
    let text = String.concat "\n" lines in
    let static_ l = if String.starts_with ~prefix:"inline const " l then "static" ^ String.sub l 6 (String.length l - 6) else l in
    let text = match purpose with
      | Dynamic_code -> text ^ Printf.sprintf "\ninline const bool %s_registered_ = snakehead::dyn::register_class(&%s_);" pre pre
      | Registered -> String.concat "\n" (List.map static_ (String.split_on_char '\n' text)) in
    (text, pre ^ "_", refusals)
  end

let class_decls ~cpp_name ~default_of mod_vars (c : cls) =
  if c.tparams <> [] || is_protocol c || not (dynamic c || reached c) then []   (* (a generic class is a template: no table of T; a Protocol no class of objects) *)
  else
    let text, table, _ = class_table ~purpose:Dynamic_code ~cpp_name ~default_of mod_vars c in
    let text = if not (Semantic.Class_consts.is_adapter c.cmod) then text else
        text ^ Printf.sprintf "\ninline const bool %sblank_ = snakehead::dyn::register_blank(&%s::descriptor, &snakehead::dyn::blank_object<%s>);" table (cls_cpp c) (cls_cpp c) in
    (* (pickle finds the program's own classes and makes objects of them: stdlib/_snakehead_pickle.py) *)
    if not (pickled c) then [ text ]
    else [ text ^ Printf.sprintf "\ninline snakehead::dyn::PickledClass %spickled_{&%s, &snakehead::dyn::blank_object<%s>, %s};\ninline const bool %sfiled_ = snakehead::dyn::register_pickled(&%spickled_);"
                   table table (cls_cpp c) (c_string (held_fields c)) table table ]

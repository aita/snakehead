(* SPDX-License-Identifier: MIT *)
(* Expressions (Lexpr): the C++ of calls: of a host's functions and methods, of a class, and of the built-in
   functions. *)

open Hir
open Cnames
open Lctx
open Temps
open Lexpr_values
module C = Cppgen.Cpp
module An = Analysis

(* -- calls ------------------------------------------------------------------------ *)

(* `X | None` of a value type X (int, float, bool, a fixed-width type, str): std::optional of X's
   host form in the host's signature, std::variant<X, std::monostate> in generated code; an
   object's `T | None` is a pointer that may be null on both sides (COMPILER.md "Unions"). *)
let host_optional_value = function
  | TUnion [ (TInt | TFloat | TBool | TStr | TFixed _); TNone ] -> true
  | _ -> false

(* The C++ type a host's function takes a value of type [t] as *)
let host_cty (t : ty) =
  match t with
  | TStr -> "std::string_view"
  | TInt -> "std::int64_t"
  | t -> cty t

let host_args ?(ffi = false) (params : param list) (args : expr list) (kargs : (C.expr * ik) list) =
  List.map2 (fun ((p : param), (h : expr)) (a, k) ->
      match (p.pty, h.e) with
      (* a span (Host_spans): made where the arguments were lowered (lcall_args); the VM's glue has the
         list the VM gives ([h] stands for a word it read) *)
      | _, None_ when Semantic.Host_spans.item p <> None ->
        C.Call (C.Dot (C.Call (C.Id ("snakehead::host_items<" ^ host_cty (Option.get (Semantic.Host_spans.item p)) ^ ">"), [ a ]), "span"), [])
      | _ when Semantic.Host_spans.item p <> None -> a
      (* an ffi wrapper takes the snakehead::Int, which it checks against the C type as cffi
         does: made here, before the host call, which may not allocate (a big int) *)
      | TInt, _ when ffi -> if k = KInt then a else C.Call (C.Id "snakehead::Int", [ a ])
      | t, _ when host_optional_value t -> C.Call (C.Id "snakehead::host_optional", [ a ])
      | TStr, Str s when String.contains s '\000' -> text_with_nul s
      (* a function made into a snakehead::fn here, before the host call: making it allocates *)
      | TFunc _, Local _ -> a
      | TFunc _, _ -> C.Call (C.Id (cty p.pty), [ a ])
      | TStr, Str s -> C.Id (c_string s)              (* a literal is already UTF-8 text *)
      | TStr, _ -> C.Call (C.Dot (a, "view"), [])
      (* snakehead::Int -> std::int64_t, before the host function is entered: one past 64 bits
         is an OverflowError and the function is not called (snakehead::host_int) *)
      | TInt, _ when k = KInt -> C.Call (C.Id "snakehead::host_int", [ a ])
      | _ -> a) (List.combine params args) kargs

(* A span argument from its items, lowered and in order (which are spread), or from a value whose
   items are known when it runs *)
let host_span t (items : ((expr * bool) * (C.expr * ik)) list) =
  let x = host_cty t in
  let one (h : expr) k =
    List.hd (host_args [ { pname = ""; pty = t; pdefault = None; pvar = Semantic.Context.new_var "" t; pkind = Positional } ] [ h ] [ k ]) in
  let made f cs = C.Call (C.Dot (f cs, "span"), []) in
  if items = [] then C.Call (C.Id ("snakehead::host_none<" ^ x ^ ">"), [])
  else if List.exists (fun ((_, spread), _) -> spread) items then
    match items with
    | [ (({ ty = TList _ | TTupleOf _; _ }, _), (c, _)) ] -> made (fun cs -> C.Call (C.Id ("snakehead::host_items<" ^ x ^ ">"), cs)) [ c ]
    | _ ->
      made (fun cs -> C.Call (C.Id ("snakehead::host_items<" ^ x ^ ">"), C.Id "snakehead::HostParts()" :: cs))
        (List.map (fun ((h, spread), (c, k)) -> if spread then C.Call (C.Id "snakehead::spread", [ c ]) else one h (c, k)) items)
  else
    made (fun cs -> C.Braced (Some (Printf.sprintf "snakehead::host_array<%s, %d>" x (List.length cs)), [ C.Braced (None, cs) ]))
      (List.map (fun ((h, _), k) -> one h k) items)

(* host_call or host_call_allocating, traced (snakehead-formal build): snakehead::trace's, the name first *)
let traced_via via = if via = "snakehead::host_call_allocating" then "snakehead::host_trace::host_call<true>" else "snakehead::host_trace::host_call<false>"

(* An ffi wrapper's int result, with big integers: made into a snakehead::Int after the call
   (an unsigned 64-bit result above 2**63 - 1 is that integer) *)
let ffi_int_result (f : func) (x : extern) = !Syntax.Int_mode.bigint && f.fsig.ret = TInt && Semantic.Ffi.is_wrapper_cpp x.cpp

(* A call of a host function: a str crosses as UTF-8 text (std::string_view), valid for the
   call; a returned one is copied into a snakehead::str (SPEC.md 5.2 B8). A list or a function value
   crosses as itself: the host keeps it only through a Handle, a root tracer or a traced field. *)
let host_call (f : func) (x : extern) (args : expr list) (kargs : (C.expr * ik) list) =
  let cargs = host_args ~ffi:(Semantic.Ffi.is_wrapper_cpp x.cpp) f.fsig.params args kargs in
  (* through snakehead::host_call: an error in script code the host function calls must not
     jump over the host's frames, which unwind() checks (specification 4.3) *)
  let via = if x.reenters || x.allocates then "snakehead::host_call_allocating" else "snakehead::host_call" in
  let call = if !Lctx.host_trace then C.Call (C.Id (traced_via via), C.Id (c_string x.cpp) :: C.Id x.cpp :: cargs)
    else C.Call (C.Id via, C.Id x.cpp :: cargs) in
  if ffi_int_result f x then C.Call (C.Id "snakehead::ffi::int_result", [ call ])
  (* 64 bits into an int of 32: OverflowError where it does not hold the value *)
  else if f.fsig.ret = TInt && Syntax.Int_mode.narrow () then C.Call (C.Id "snakehead::host_int_result", [ call ])
  else if f.fsig.ret = TStr && not x.reenters then C.Call (C.Id "snakehead::str", [ call ])
  else if host_optional_value f.fsig.ret && not x.reenters then
    C.Call (C.Id ("snakehead::host_unoptional<" ^ cty f.fsig.ret ^ ">"), [ call ])
  else call

(* a host method's int, 64 bits, into an int of 32: OverflowError where it does not hold the value (one
   claimed @noraise, after which nothing tests: a fatal error) *)
let fit_result (m : meth) call =
  if m.msig.ret = TInt && Syntax.Int_mode.narrow () then
    C.Call (C.Id (if m.mraises = [] then "snakehead::Int::fit" else "snakehead::host_int_result"), [ call ])
  else call

(* A call of a host class's method (SPEC.md 5.2 B17, B18): a function that calls the method
   on its first argument, then the receiver and the arguments, which are evaluated before the
   call is counted, as a host function's are. A non-virtual one goes through host_call, as a
   host function does (counted, checked for allocations, str as std::string_view both ways).
   A virtual one may land in a script override, whose C++ signature is the host's: its
   arguments pass as they are, through snakehead::host_method_virtual, which only raises an error
   the host reported. (Not a pointer to the member: clang 18 crashes on one of a class of
   another module.) A method the stub claims @noraise (B5) is wrapped in snakehead::host_noraise:
   the caller does not test for the host's own exception, so one is the fatal error. *)
let host_method_call ?(super = false) (m : meth) (x : extern) recv (args : expr list) (kargs : (C.expr * ik) list) =
  (* super().m(...) of a host method: the host's own, named with its class (no override takes
     it), a host call as a non-virtual method's is *)
  (* a special method (`@cpp("ns::Pads::len") def __len__`) has a C++ name of its own; it is called on
     the object as its host class's, since a script class deriving from that may have a member of the name *)
  let unchecked = Hashtbl.find_opt host_unchecked x.cpp in
  let on_class = is_host_special m || (match unchecked with Some u -> u == m | None -> false) in
  let owner () = String.sub x.cpp 0 (String.length x.cpp - String.length (last_part x.cpp) - 2) in
  let claimed (m : meth) text = if m.mnoraise <> None then C.Call (C.Id "snakehead::host_noraise", [ text ]) else text in
  let is_item = is_host_special m && m.mname = "__getitem__" in
  let target =
    if is_item then begin
      (* o[i]: the length, the index put in range, the item: one host call. An index out of range is this
         function's own error, not the host's: a claim @noraise is of the host's at() alone *)
      let len = match find_method m.mcls "__len__" with
        | Some { mhost = Some l; _ } -> last_part l.cpp
        | _ -> internal "%s: a __getitem__ without a __len__" x.cpp in
      let at = last_part x.cpp in
      let item = match unchecked with
        | Some ({ mnoraise = Some _; _ } as u) ->
          Cppgen.Emit.expr (C.Call (claimed u (C.Id (Printf.sprintf "[](%s* p, std::int64_t k) { return p->%s(k); }" (owner ()) at)), [ C.Id "o"; C.Id "i" ]))
        | _ -> Printf.sprintf "o->%s(i)" at in
      C.Id (Printf.sprintf "[](%s* o, std::int64_t i) { return snakehead::host_in_range(i, o->%s()) ? %s : decltype(o->%s(i))(); }"
              (owner ()) len item at)
    end
    else if on_class then
      claimed m (C.Id (Printf.sprintf "[](%s* o, auto... a) { return o->%s(a...); }" (owner ()) (last_part x.cpp)))
    else
      let name = match (super, m.mcls.chost) with true, Some q -> q ^ "::" ^ m.mname | _ -> m.mname in
      claimed m (C.Id (Printf.sprintf "[](const auto& o, auto... a) { return o->%s(a...); }" name)) in
  if m.mvirtual && not super then
    if !Lctx.host_trace then fit_result m (C.Call (C.Id "snakehead::host_trace::host_method_virtual", C.Id (c_string x.cpp) :: target :: recv :: List.map fst kargs))
    else fit_result m (C.Call (C.Id "snakehead::host_method_virtual", target :: recv :: List.map fst kargs))
  else begin
    let cargs = match kargs with
      | [ (i, KInt) ] when is_item -> [ C.Call (C.Id "snakehead::host_index", [ i ]) ]
      | _ -> host_args m.msig.params args kargs in
    let via = if x.allocates then "snakehead::host_call_allocating" else "snakehead::host_call" in
    let call = if !Lctx.host_trace then C.Call (C.Id (traced_via via), C.Id (c_string x.cpp) :: target :: recv :: cargs)
      else C.Call (C.Id via, target :: recv :: cargs) in
    if m.msig.ret = TStr then C.Call (C.Id "snakehead::str", [ call ])
    else if host_optional_value m.msig.ret then
      C.Call (C.Id ("snakehead::host_unoptional<" ^ cty m.msig.ret ^ ">"), [ call ])
    else fit_result m call
  end

(* An object of the C++ class [name] made with a host class's constructor ([c]: the host class or a
   script class without an __init__ below it), through snakehead::host_call_allocating as a host
   function that makes one: what the constructor reports is raised where the object is made. *)
let host_make (c : cls) name (cargs : C.expr list) =
  let make = "snakehead::make<" ^ name ^ ">" in
  match ctor_meth c with
  | None -> C.Call (C.Id make, cargs)   (* no __init__ in the stub (a host's exception class): it reports nothing *)
  | Some m ->
    let target = C.Id (Printf.sprintf "[](auto... a) { return %s(a...); }" make) in
    let target = if m.mnoraise <> None then C.Call (C.Id "snakehead::host_noraise", [ target ]) else target in
    C.Call (C.Id "snakehead::host_call_allocating", target :: cargs)

(* The first operand of an operator that may allocate any amount, marked so for the shadow stack's
   pass (Cpp.mark_bulk) *)
let bulk_operand (c : C.expr) = if Shadow.enabled () then C.Lined (C.mark_bulk, c) else c
(* The same of one that copies a sequence *)
let copied_operand (c : C.expr) = if Shadow.enabled () then C.Lined (C.mark_bulk, C.Lined (C.mark_copies, c)) else c
(* The same of an int operator, which may make a big int (Cpp.mark_int) *)
let int_operand (c : C.expr) = if Shadow.enabled () && !Syntax.Int_mode.bigint then C.Lined (C.mark_int, c) else c

(* The target of a look at a container for a key or an item (`in`, get()): marked as what runs no code of the program's and
   allocates nothing where hashing and comparing one is the runtime's alone. (In a program with threads the container's lock
   may be waited for, while another thread collects.) *)
let of_plain_keys (container : expr) (target : C.expr) =
  let rec plain = function
    | TInt | TBool | TFloat | TStr | TBytes | TNone | TFixed _ | TEnum _ -> true
    | TLiteral (t, _) -> plain t
    | TTuple ts -> List.for_all plain ts
    | _ -> false in
  let known = match container.ty with
    | TDict (k, _) -> plain k
    | TSet t | TFrozenSet t | TList t | TTupleOf t -> plain t
    | _ -> false in
  if known && Shadow.enabled () && not !Syntax.Threads.on then C.Lined (C.mark_pure, target) else target

(* The mark on the target of a call of a function or method of the program's, for the shadow
   stack's pass: what its body, or for a method any override's, may do (Cpp.mark_pure ...). *)
let call_mark (callee : callee) (target : C.expr) =
  let module E = Semantic.Effects in
  let mark steps allocates = C.Lined ((if steps then C.mark_steps else if allocates then C.mark_quiet else C.mark_pure), target) in
  if not (Shadow.enabled ()) then target
  else match callee with
    | Func ({ extern = None; generator = None; _ } as f) | Generic (({ extern = None; generator = None; _ } as f), _) -> mark (E.func_steps f) (E.func_allocates f)
    | Method ({ mhost = None; _ } as m) | GenericMethod ({ mhost = None; _ } as m, _) | Super ({ mhost = None; _ } as m) ->
      mark (E.virtual_steps m) (E.virtual_allocates m)
    | _ -> target

(* The dataclass whose generated __init__ makes an object of [c] by only storing its arguments, one for each
   field: its init_fresh_ (Decls_classes.dc_fresh_method) then does, in the header, so that it is part of what makes the
   object. No collection runs between the allocation and the last of the stores, so they need no barrier. *)
let fresh_init (c : cls) =
  match init_source c with
  | `Gen d
    when d.two_phase && (not d.dnoinit) && (not (is_typeddict d)) && find_method d "__post_init__" = None
         && Semantic.Unset.order_cap d = 0
         && List.for_all (fun (f : field) ->
                f.fopts.finit && f.fopts.ffactory = None && (not f.fopts.finitvar) && bit_field d f.fname = None
                && not (Semantic.Unset.class_attribute_only d f.fname)) d.dfields -> Some d
  | _ -> None

(* Making an object: a value struct braced; one in the frame built in its storage,
   declared first in the body; others on the heap. *)
let ctor_call ?(boxed = []) fx (c : cls) (site : int) (cargs : C.expr list) =
  (* a host class by its C++ name (host::Resource) *)
  let n = match c.chost with Some q -> q | None -> cls_cpp c in
  (* made in two phases: allocated, then its init_ (the caller checks raised() after) *)
  let two_phase = init_two_phase c in
  (* an __init__ that reaches safe points (Effects.meth_steps; SPEC.md 10, 0.2) does so while only init's
     frame holds the new object, which it returns: snakehead::init_rooted keeps it in a slot *)
  let init_fn =
    let steps = match init_source c with `Own m -> Semantic.Effects.meth_steps m | `Gen _ -> Semantic.Effects.callee_steps (Ctor (c, site)) | `None -> false in
    if Shadow.enabled () && steps then "snakehead::init_rooted"
    else if boxed = [] && fresh_init c <> None then "snakehead::init_fresh" else "snakehead::init" in
  let cargs, wrap = if two_phase then ([], fun made -> C.Call (C.Id init_fn, made :: cargs)) else (cargs, fun made -> made) in
  (* a program's exception class keeps its positional arguments as args, set before its __init__ *)
  let wrap = if boxed = [] then wrap else fun made -> wrap (C.Call (C.Id "snakehead::exception_new", made :: boxed)) in
  if c.value then begin
    (* in the order of its members: by name where __init__ takes them in another order
       (keyword-only fields last) or leaves some out (init=False: their own initialisers) *)
    let members = List.map (fun (f : field) -> f.fname) (dc_fields c) in
    let params = List.map (fun (f : field) -> f.fname) (Semantic.Decl.dc_init_fields c) in
    if members = params then C.Braced (Some n, cargs)
    else
      let by_name = List.combine params cargs in
      C.Braced (Some n, List.filter_map (fun m ->
          Option.map (fun x -> C.Bin ("=", C.Id ("." ^ Semantic.Names.cpp m), x)) (List.assoc_opt m by_name)) members)
  end
  else wrap @@ if Semantic.Escape.is_frame site then begin
    let k = site in
    let store = match Hashtbl.find_opt fx.frames k with
      | Some s -> s
      | None ->
        let s = fresh_plain fx (String.lowercase_ascii (Syntax.Nested.in_function c.cname) ^ "_obj") in
        Hashtbl.replace fx.frames k s;
        fx.frame_decls := !(fx.frame_decls) @ [ C.s (C.Decl ("snakehead::stack<" ^ n ^ ">", s, C.NoInit)) ];
        s in
    C.Call (C.Dot (C.Id store, "make"), cargs)
  end
  else C.Call (C.Id ("snakehead::make<" ^ n ^ ">"), cargs)

(* The runtime's test or read of an Any as a [t] ([prefix]: snakehead::any_is or snakehead::unbox):
   snakehead::any_is_int, snakehead::unbox_str, snakehead::unbox_object<C> ... *)
let any_form prefix (t : ty) =
  match t with
  | TInt -> prefix ^ "_int"
  | TFloat -> prefix ^ "_float"
  | TBool -> prefix ^ "_bool"
  | TStr -> prefix ^ "_str"
  | TBytes -> prefix ^ "_bytes"
  | TByteArray -> prefix ^ "_bytearray"
  | TList _ -> prefix ^ "_list"
  | TDict _ -> prefix ^ "_dict"
  | TTupleOf _ -> prefix ^ "_tuple"
  | TClass _ ->
    let p = cty t in
    let is_pointer = String.ends_with ~suffix:"*" p in
    prefix ^ "_object<" ^ (if is_pointer then String.sub p 0 (String.length p - 1) else p) ^ ">"   (* the class, not its pointer *)
  | _ -> internal "an Any narrowed to a %s (Types.unboxable rejects it)" (ty_name t)

(* The texts of SPEC.md 4.3 rows 10 to 12 (a narrowed value holding another type where it is
   read; an overload's implementation returning another type): a type's name as CPython's
   __name__ writes it, a union's members joined by " | " (the narrowed members); the members
   of a union as the runtime picks the one it holds ("int|str|NoneType"); and where a field is
   read, "field 'n' of 'C'" (nullptr for anything else). *)
let rec py_type_name (t : ty) =
  match t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TNone -> "NoneType"
  | TBytes -> "bytes" | TByteArray -> "bytearray" | TArray _ -> "array"
  | TList _ -> "list" | TDict _ -> "dict" | TSet _ -> "set" | TFrozenSet _ -> "frozenset"
  | TTuple _ | TTupleOf _ -> "tuple"
  | TFixed k -> if fixed_is_float k then "float" else "int"   (* what CPython holds *)
  | TLiteral (b, _) -> py_type_name b
  | TMaybe t -> py_type_name (or_none t)
  | TFunc _ -> "function"
  | TClass c -> c.cname
  | TOptional t -> py_type_name t ^ " | NoneType"
  | TEnum en -> en.ename
  | TUnion ts -> String.concat " | " (List.map py_type_name ts)
  | t -> ty_name t

let narrow_expected t = C.Id (c_string (py_type_name t))

let union_names (t : ty) =
  match t with
  | TUnion ts -> C.Id (c_string (String.concat "|" (List.map py_type_name ts)))
  | _ -> C.Id "nullptr"

let field_where (x : expr) =
  match x.e with
  | Field (_, c, f) -> C.Id (c_string (Printf.sprintf "field '%s' of '%s'" f.fname c.cname))
  | _ -> C.Id "nullptr"

(* The closures of the module being lowered with the name CPython's errors give them
   (outer.<locals>.<lambda>), which Decls.lower_module sets *)
let closure_names : (func * string) list ref = ref []

(* A parameter's default as C++ in a constant context (Decls sets it: Decls_setup.default_text's) *)
let lower_default : (expr -> string option) ref = ref (fun _ -> None)

(* The nested def a local holds: a variable assigned once, by its def (Decls_setup.make_fctx fills it
   from each body), whose value boxed as an Any keeps the def's name and parameters *)
let def_closures : (int, func) Hashtbl.t = Hashtbl.create 16
let def_generics : (int, expr) Hashtbl.t = Hashtbl.create 4   (* ... an instance of a generic function *)

let note_def_closures (body : stmt list) =
  let counts = Hashtbl.create 8 and defs = ref [] and generics = ref [] in
  let bump (v : var) = Hashtbl.replace counts v.vid (1 + Option.value (Hashtbl.find_opt counts v.vid) ~default:0) in
  List.iter (iter_stmt (fun (s : stmt) ->
      match s.s with
      | Assign (v, { e = Closure g; _ }) when g.name = v.vname -> bump v; defs := (v, g) :: !defs
      | Assign (v, ({ e = GenericRef _; _ } as e)) -> bump v; generics := (v, e) :: !generics
      | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> bump v
      | Unpack (vs, _) -> List.iter bump vs
      | _ -> ())) body;
  List.iter (fun ((v : var), g) -> if Hashtbl.find_opt counts v.vid = Some 1 then Hashtbl.replace def_closures v.vid g) !defs;
  List.iter (fun ((v : var), e) -> if Hashtbl.find_opt counts v.vid = Some 1 then Hashtbl.replace def_generics v.vid e) !generics

(* The other defs of a function or a method with a parameter of Iterable or Sequence, those whose bodies check, and the parameters' kinds *)
let read_kinds md loc = match Hashtbl.find_opt Syntax.Read_params.of_def (md, loc) with Some d -> d.params | None -> []
let func_variants (f : func) =
  if read_kinds f.fmod f.floc_ = [] || f.name = "" || f.name.[0] = '$' then []
  else match Hashtbl.find_opt Semantic.Context.pctx.module_globals f.fmod with
    | None -> []
    | Some globals -> List.filter_map (fun k -> match Hashtbl.find_opt globals (Syntax.Overloads.variant k f.name) with
        | Some (Semantic.Context.GFunc g) when g.fmod = f.fmod && not (Hashtbl.mem Semantic.Check_base.read_failed (g.fmod, g.floc_)) -> Some g
        | _ -> None) (List.init 9 succ)
let meth_variants (m : meth) =
  if read_kinds m.mcls.cmod m.mloc = [] || m.mname = "" || m.mname.[0] = '$' then []
  else List.filter_map (fun k -> List.find_opt (fun (o : meth) -> o.mname = Syntax.Overloads.variant k m.mname
                                                                    && not (Hashtbl.mem Semantic.Check_base.read_failed (o.mcls.cmod, o.mloc))) m.mcls.methods) (List.init 9 succ)

(* A value boxed as an Any (snakehead::box): its C++ [c] of int kind [k] *)
let box_value (x : expr) ((c : C.expr), k) =
  match x.ty with
  | TNone -> C.Call (C.Id "snakehead::Any", [])
  | TInt -> C.Call (C.Id "snakehead::box", [ (if k = KInt then c else C.Call (C.Id "snakehead::Int", [ c ])) ])
  | TStr -> C.Call (C.Id "snakehead::box", [ as_str_object x c ])
  | TFunc _ ->
    (* a function value of dynamic code: its name and parameters, for a call by keyword, its
       defaults, and CPython's errors (Dyn_conv.function_text) *)
    let x = match x.e with
      | Local v when Hashtbl.mem def_closures v.vid -> { x with e = Closure (Hashtbl.find def_closures v.vid) }
      | Local v when Hashtbl.mem def_generics v.vid -> { x with e = (Hashtbl.find def_generics v.vid).e }
      | _ -> x in
    let c = match x.e with
      | GenericRef (f, tys) -> C.Id (func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">")
      | _ -> c in
    let lents = match x.e with
      | FuncRef f | Closure f -> Some (Semantic.Given.func_lents f)
      | BoundMethod (_, m) -> Some (Semantic.Given.meth_lents m)
      | _ -> None in
    (* (a decorated function by its own name: Syntax.Decorate) *)
    let written modname name line shown = Option.value (Syntax.Ctxmgr.source_name ?file:(Hashtbl.find_opt mod_files modname) name line) ~default:shown in
    let name, params = match x.e with
      | FuncRef f -> (written f.fmod f.name f.floc_.line @@ (if f.fmod = built_ins_module then "<built-in>" else "") ^ Semantic.Names.shown (func_shown f), Some f.fsig.params)
      | Closure f ->
        let own = if f.name = "lambda" then "<lambda>" else f.name in
        ((match List.assq_opt f !closure_names with Some n -> n | None -> own), Some f.fsig.params)
      | GenericRef (f, _) -> (written f.fmod f.name f.floc_.line @@ Semantic.Names.shown (func_shown f), Some f.fsig.params)
      | BoundMethod (_, m) -> (written m.mcls.cmod m.mname m.mloc.line @@ Syntax.Redefined.written_name m.mcls.cname ^ "." ^ m.mname, Some m.msig.params)
      | _ -> ("function", None) in
    let default_of (p : param) = match p.pdefault with
      | None | Some { e = Local { vglobal = None; _ }; _ } -> None
      | Some d -> !lower_default d in
    (* a module's function: one object, whoever reads it (a generator function's C++ is a class) *)
    let tag = match x.e with
      | FuncRef { generator = Some _; _ } -> (match x.e with FuncRef f -> Some (func_cpp f) | _ -> None)
      | FuncRef { extern = None; captures = []; _ } | GenericRef ({ generator = None; _ }, _) ->
        Some (Printf.sprintf "snakehead::dyn::FunctionTag<&%s>" (Cppgen.Emit.expr c))
      | _ -> None in
    (* (one with a parameter of Iterable or Sequence: the def that takes what the call gives) *)
    let variants = match x.e with
      | FuncRef f -> (fun _ -> match func_variants f with
          | [] -> ""
          | vs -> Dyn_conv.variants_text ~default_of ~kinds:(read_kinds f.fmod f.floc_) f.fsig.params
                    (List.map (fun (g : func) -> { Dyn_conv.vparams = g.fsig.params; vlents = Semantic.Given.func_lents g; vret = g.fsig.ret; vcall = func_cpp g }) vs))
      | BoundMethod (_, m) when meth_variants m <> [] -> failwith (Printf.sprintf "line %d: a bound method with a parameter of Iterable or Sequence as a value of dynamic code does not compile to C++ yet" x.loc.line)
      | _ -> fun _ -> "" in
    C.Id (Dyn_conv.function_text ?tag ?lents ~variants ~fty:x.ty ~name ~params ~default_of (Cppgen.Emit.expr c))
  | TIter t when Dyn_conv.box_text x.ty "" = None ->
    failwith (Printf.sprintf "line %d: a generator of %s in dynamic code does not compile to C++ yet (snakehead run runs it, on the VM)" x.loc.line (ty_name t))
  | TGen (t, _, _) when Dyn_conv.box_text x.ty "" = None ->
    failwith (Printf.sprintf "line %d: a generator of %s in dynamic code does not compile to C++ yet (snakehead run runs it, on the VM)" x.loc.line (ty_name t))
  | TGen (_, TAny, _) -> C.Call (C.Id "snakehead::dyn::from_generator", [ c ])
  | TGen (_, s, _) when s <> TNone && Dyn_conv.to_text s "v" <> None -> C.Id (Option.get (Dyn_conv.box_text x.ty (Cppgen.Emit.expr c)))
  | TIter _ | TGen _ -> C.Call (C.Id "snakehead::dyn::from_iterator", [ c ])
  | TUnion _ when is_union x.ty ->
    (* the member it holds, boxed (std::monostate is None) *)
    (need "variant"; C.Call (C.Id "std::visit", [ C.Id (Printf.sprintf "[](const auto& v) { return snakehead::%s(v); }" (if Dyn_conv.has_typed_list x.ty then "dyn::boxed" else "box")); c ]))
  (* a list of tuples of dynamic code: a copy, each tuple one of Anys, as the VM's *)
  | TList (TTuple _ | TEnum _) -> C.Call (C.Id "snakehead::dyn::box_copy", [ c ])
  | TTuple _ when Dyn_conv.has_typed_list x.ty -> C.Call (C.Id "snakehead::dyn::boxed", [ c ])
  | _ -> C.Call (C.Id "snakehead::box", [ c ])

(* The s[i] that are only compared with a character ([compared_codes], set where their comparison is
   lowered, before they are), and the temporaries that hold the code point of one (tested_read) *)
let compared_codes : unit An.Phys.t = An.Phys.create 16
let code_temps : (string, unit) Hashtbl.t = Hashtbl.create 16
let is_to_union = function ToUnion _ -> true | _ -> false
let only_compared (x : expr) (with_ : expr) =
  match (x.e, with_.e) with
  | Index ({ ty = TStr; _ }, _), Str s when code_point_literal s <> None && Semantic.Effects.op_tested x -> An.Phys.replace compared_codes x ()
  | _ -> ()
(* ... or looked for in a literal (builtin_call's Contains), or given to ord() *)
let only_looked_for (callee : callee) (args : expr list) =
  match (callee, args) with
  | Builtin { bk = Contains _; _ }, [ { e = Str s; _ }; ({ e = Index ({ ty = TStr; _ }, _); _ } as x) ]
    when (not (String.contains s '\000')) && Semantic.Effects.op_tested x -> An.Phys.replace compared_codes x ()
  | Builtin { bk = Ord; _ }, [ ({ e = Index ({ ty = TStr; _ }, _); _ } as x) ] when Semantic.Effects.op_tested x -> An.Phys.replace compared_codes x ()
  | _ -> ()

(* s[i] of a str, lowered to [c], as the code point it is (snakehead::str::code_at): where it is
   only compared with a character, no str is made for it. None for another expression, and for
   one held in a temporary. *)
let rec code_of_index (x : expr) (c : C.expr) =
  match (x.e, c) with
  | Index _, C.Id t when Hashtbl.mem code_temps t -> Some c   (* (tested: tested_read) *)
  | _, C.Lined (_, c) -> code_of_index x c
  | _, C.Index (C.Lined (k, s), i) when k = C.mark_text -> code_of_index x (C.Index (s, i))
  | _, C.Call (C.Dot (C.Lined (k, s), "unchecked"), [ i ]) when k = C.mark_text -> code_of_index x (C.Call (C.Dot (s, "unchecked"), [ i ]))
  | Index ({ ty = TStr; _ }, _), C.Index (s, i) -> Some (C.Call (C.Dot (s, "code_at"), [ i ]))
  | Index ({ ty = TStr; _ }, _), C.Call (C.Dot (s, "unchecked"), [ i ]) -> Some (C.Call (C.Dot (s, "code_unchecked"), [ i ]))
  | _ -> None

(* A place of the function being lowered that names an attribute (snakehead::dyn::Site): a constant
   of it, declared first in its body (a generator's: of its struct); none in a constant expression,
   which has no function. *)
let site_ty = "static constinit const snakehead::dyn::Site"
let dyn_site fx name =
  if fx.m.mod_name = "" then None
  else begin
    let n = fresh fx ("site_" ^ name) in
    fx.frame_decls := !(fx.frame_decls) @ [ C.s (C.Decl (site_ty, n, C.Brace [ C.Id (c_string name) ])) ];
    Some n
  end

(* A call of a built-in, its arguments lowered already (by parameter, with their int kinds in
   [kargs]): a function or a method of the first argument as its facts name it
   (Hir.builtin_info), or a form written here. *)
let builtin_call ?(site = fun _ -> None) (e : expr) (b : builtin) (args : expr list) (cargs : C.expr list) (kargs : (C.expr * ik) list) =
  let cargs = match b.bk with
    | IterOp ("map" | "filter" | "filter_true" | "zip" | "enumerate") ->
      (* a source that may be held elsewhere (Let_go) is not closed with the iterator *)
      List.map2 (fun (a : expr) c -> match a.ty, a.e with
          | (TIter _ | TGen _), Call (Builtin { bk = IterOp _; _ }, _, _) -> c
          | (TIter _ | TGen _), _ when not (Semantic.Let_go.made a) -> C.Call (C.Id "snakehead::borrow", [ c ])
          | _ -> c) args cargs
    | _ -> cargs in
  let first_ty = match args with a :: _ -> a.ty | [] -> TNone in
  match (b.info.bcall, b.bk) with
  | CFunc ("snakehead::ord" as f), Ord ->
    (* ord(s[i]): the code point, no str made of s[i] *)
    (match (args, cargs) with
     | [ x ], [ c ] -> (match code_of_index x c with Some c -> C.Call (C.Id "snakehead::ord_code", [ c ]) | None -> C.Call (C.Id f, [ c ]))
     | _ -> C.Call (C.Id f, cargs))
  | CFunc n, _ when String.starts_with ~prefix:"snakehead::overload_" n ->
    (* an overloaded function's result as its chosen overload gives it (SPEC.md 4.3 row 12): the
       function's name and the types, for the TypeError's text *)
    let fname = match args with { e = Call (Func fn, _, _); _ } :: _ -> fn.name
      | { e = (Call ((Method m | Super m), _, _) | Operator (_, _, m, _, _)); _ } :: _ -> m.mcls.cname ^ "." ^ m.mname
      | _ -> internal "%s of no call" n in
    let names = if n = "snakehead::overload_not_none" then [] else [ union_names first_ty ] in
    C.Call (C.Id n, cargs @ [ C.Id (c_string fname); narrow_expected e.ty ] @ names)
  (* a dynamic loop's iterator is its own (made for the loop): nothing to borrow *)
  | _, IterOp "borrow" when (match args with [ { e = Call (Builtin { bk = Dyn _; _ }, _, _); _ } ] -> true | _ -> false) -> List.hd cargs
  | CFunc n, _ when Semantic.Effects.exception_texts e <> [] || !Semantic.Hold.unseen_classes && Semantic.Effects.is_exception_text b.info.bcall ->
    (* snakehead::exception_str -> snakehead::exception_own_str *)
    let p = String.length "snakehead::exception_" in
    C.Call (C.Id ("snakehead::exception_own_" ^ String.sub n p (String.length n - p)), cargs)
  | CFunc ("snakehead::set_constant" as f), SetLit ->
    let elt = match e.ty with TSet t -> cty t | _ -> assert false in
    C.Call (C.Id (f ^ "<" ^ elt ^ ">"), [ C.Braced (None, cargs) ])
  (* a log call's test of its level: of the logger's name and the level as template arguments, whose byte it reads *)
  | CFunc ("snakehead::log::on" as f), _ ->
    (match args with
     | [ { e = Str name; _ }; { e = Int level; _ } ] -> C.Call (C.Id (Printf.sprintf "%s<%s, %Ld>" f (c_string name) level), [])
     | _ -> assert false)
  | CFunc n, _ when String.starts_with ~prefix:"std::get<" n -> 
    need_parts first_ty;
    let part = match first_ty, int_of_string_opt (String.sub n 9 (String.length n - 10)) with
      | TTuple ts, Some k when k < List.length ts -> List.nth ts k
      | _ -> TNone in
    (match cargs with
     | [ whole ] -> loaded_part part whole (fun x -> C.Call (C.Id n, [ x ]))
     | _ -> C.Call (C.Id n, cargs))
  | CFunc n, _ -> C.Call (C.Id (Semantic.Ffi.destructor_runs n), cargs)
  | CMethod "pop", _ when asserted () && (match args with [ l ] -> Semantic.Relations.nonempty l | _ -> false) ->
    C.Call (C.Dot (proven_call "proven_filled" cargs e.loc, "pop"), [])
  | CMethod ("get_or_none" as n), _ -> C.Call (of_plain_keys (List.hd args) (C.Dot (List.hd cargs, n)), List.tl cargs)
  | CMethod n, _ -> C.Call (C.Dot (List.hd cargs, n), List.tl cargs)
  (* a union printed: its text is chosen by the member it holds *)
  | CForm, Print (stderr, sep_end) ->
    let cargs = List.map2 (fun (a : expr) c -> if is_union a.ty then union_text "union_text_" c else c) args cargs in
    let name = match (stderr, sep_end) with
      | false, false -> "snakehead::print" | true, false -> "snakehead::print_stderr"
      | false, true -> "snakehead::print_with" | true, true -> "snakehead::print_stderr_with" in
    C.Call (C.Id name, cargs)
  | CForm, Contains neg when (match args with [ { e = Str s; _ }; { ty = TStr; _ } ] -> not (String.contains s '\000') | _ -> false) ->
    (* c in "abc": looked for in the literal, no str made of it, nor of s[i] *)
    let text = match args with { e = Str s; _ } :: _ -> C.Id (c_string s) | _ -> assert false in
    let part = List.nth cargs 1 in
    let x = List.nth args 1 in
    let c = C.Call (C.Id "snakehead::text_has", [ text; Option.value (code_of_index x part) ~default:(as_str_object x part) ]) in
    if neg then C.Un ("!", c) else c
  | CForm, Contains neg ->
    let c = C.Call (of_plain_keys (List.nth args 0) (C.Dot (List.nth cargs 0, "contains")), [ List.nth cargs 1 ]) in
    if neg then C.Un ("!", c) else c
  | CForm, DictLit ->
    let rec pairs = function k :: v :: rest -> C.Braced (None, [ k; v ]) :: pairs rest | _ -> [] in
    if cargs = [] then C.Call (C.Id (cty e.ty), []) else C.Braced (Some (cty e.ty), pairs cargs)
  | CForm, SetLit -> if cargs = [] then C.Call (C.Id (cty e.ty), []) else C.Braced (Some (cty e.ty), cargs)
  | CForm, StrOf when is_union first_ty ->
    C.Call (C.Id "snakehead::str", [ union_text "union_text_" (List.hd cargs) ])
  | CForm, ReprOf when is_union first_ty ->
    C.Call (C.Id "snakehead::str", [ union_text "union_repr_" (List.hd cargs) ])
  | CForm, StrOf when open_optional first_ty <> None -> C.Call (C.Id "snakehead::str", [ C.Call (C.Id "snakehead::str_text", cargs) ])
  | CForm, StrOf when (match first_ty with TEnum _ -> true | _ -> false) ->
    C.Call (C.Id "snakehead::str", [ C.Call (C.Id "to_text", cargs) ])
  | CForm, StrOf ->
    (* to_str has Int, double and bool overloads: an int literal or std::int64_t is passed as a snakehead::Int *)
    let a, k = List.hd kargs in
    C.Call (C.Id "snakehead::to_str", [ (if first_ty = TInt && k <> KInt then C.Call (C.Id "snakehead::Int", [ a ]) else a) ])
  | CForm, ReprOf when (match first_ty with TVar _ -> true | t -> open_optional t <> None) -> C.Call (C.Id "snakehead::repr_of", cargs)
  | CForm, ReprOf when (match first_ty with TTuple _ -> true | _ -> false) ->
    (* a tuple: the runtime's (argument-dependent lookup would look in std only) *)
    C.Call (C.Id "snakehead::str", [ C.Call (C.Id "snakehead::repr_text", cargs) ])
  | CForm, ReprOf when (match first_ty with TClass c -> c.value | _ -> false) ->
    (* a frozen value dataclass: not an Object, so the runtime's is not found by argument-dependent lookup *)
    C.Call (C.Id "snakehead::str", [ C.Call (C.Id "snakehead::repr_text", cargs) ])
  | CForm, ReprOf when first_ty <> TStr ->
    (* an Enum member: its repr_text, found next to it; an object: its repr_ *)
    C.Call (C.Id "snakehead::str", [ C.Call (C.Id "repr_text", cargs) ])
  | CForm, ReprOf -> C.Call (C.Id "snakehead::repr", cargs)
  (* an Enum's helpers take the enum type: Color{} picks the overload *)
  | CForm, EnumName -> C.Call (C.Id "snakehead::str", [ C.Call (C.Id "enum_name_", cargs) ])
  | CForm, AssertFail -> (
    match cargs with
    | [ m ] ->
      (* the message as the str holds it (a NUL is legal); raised, the statement's test after it *)
      C.Call (C.Id "snakehead::raise_assertion", [ C.Call (C.Id "snakehead::str", [ m ]) ])
    | _ -> C.Call (C.Id "snakehead::raise_kind", [ C.Id "snakehead::FaultKind::AssertionError"; C.Id "\"\"" ]))
  (* the object a class's static and class methods run on when called on the class itself *)
  | CForm, ClassObject c when c.value -> C.Id (cls_cpp c ^ "{}")
  | CForm, ClassObject c -> C.Call (C.Id ("snakehead::class_object<" ^ cls_cpp c ^ ">"), [])
  | CForm, EnumAll en -> C.Call (C.Id "enum_members_", [ C.Id (enum_cpp en ^ "{}") ])
  | CForm, (EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _) -> assert false   (* lowered by lexpr_k *)
  (* Any (snakehead::Any, runtime/include/snakehead/any.hpp): a value boxed, tested and read back *)
  | CForm, AnyBox -> box_value (List.hd args) (List.hd kargs)
  | CForm, AnyIs (TLiteral (TInt, [])) -> C.Call (C.Id "snakehead::dyn::is_just_int", cargs)
  (* (in a program with Enums of dynamic code: an IntEnum's member is an int, a StrEnum's a str) *)
  | CForm, AnyIs ((TInt | TStr) as t) when Semantic.Types.objects_as_prims () ->
    C.Call (C.Id (if t = TInt then "snakehead::dyn::is_int" else "snakehead::dyn::is_str"), cargs)
  | CForm, AnyGet ((TInt | TStr) as t) when Semantic.Types.objects_as_prims () ->
    C.Call (C.Id (if t = TInt then "snakehead::dyn::to_int" else "snakehead::dyn::to_str"), cargs)
  | CForm, AnyIs (TEnum _ as t) -> C.Call (C.Id ("snakehead::dyn::is_enum<" ^ cty t ^ ">"), cargs)
  | CForm, AnyGet (TEnum en as t) -> C.Call (C.Id ("snakehead::dyn::to_enum<" ^ cty t ^ ">"), cargs @ [ C.Id (c_string en.ename) ])
  | CForm, AnyIs t -> C.Call (C.Id (any_form "snakehead::any_is" t), cargs)
  | CForm, AnyGet t -> C.Call (C.Id (any_form "snakehead::unbox" t), cargs @ (match args with [ x ] -> [ field_where x ] | _ -> []))
  (* snakehead.narrow(T, x) (runtime/include/snakehead/any.hpp): by what x is *)
  | CForm, Narrow t -> (
    match first_ty with
    | TAny -> C.Call (C.Id (any_form "snakehead::narrow_any" t), cargs)
    | TClass b | TOptional (TClass b) ->
      let k = match t with TClass k -> k | _ -> internal "narrow to a %s" (ty_name t) in
      C.Call (C.Id (Printf.sprintf "snakehead::narrow_object<%s, %s>" (desc_owner k) (desc_owner b)), cargs)
    | TUnion ts -> (
      (* the member that is T, or the one class related to T's (Check_calls.snakehead_narrow) *)
      let rec index i f = function [] -> None | m :: rest -> if f m then Some i else index (i + 1) f rest in
      match index 0 (equal_ty t) ts with
      | Some k -> C.Call (C.Id (Printf.sprintf "snakehead::narrow_member<%d>" k), cargs)
      | None -> (
        let d = match t with TClass d -> d | _ -> internal "narrow to a %s, no member" (ty_name t) in
        let related = function
          | TClass c -> subclass c d || subclass d c
          | _ -> false in
        match index 0 related ts with
        | Some k -> C.Call (C.Id (Printf.sprintf "snakehead::narrow_member_object<%d, %s>" k (desc_owner d)), cargs)
        | None -> internal "narrow to %s, no member" d.cname))
    | ft -> internal "narrow of a %s" (ty_name ft))
  (* reflection (step 1, runtime/include/snakehead/reflect.hpp): a typed one takes its result's
     C++ type and the type asked for as template arguments, and that type's descriptor last *)
  | CForm, Reflect (op, None) -> C.Call (C.Id ("snakehead::reflect::" ^ op), cargs)
  (* reflect.get_list/get_dict (step 2): the container's C++ type, and its Python text for the error *)
  | CForm, Reflect ((("get_list" | "get_dict") as op), Some t) ->
    C.Call (C.Id (Printf.sprintf "snakehead::reflect::%s<%s>" op (cty t)), cargs @ [ C.Id (c_string (ty_name t)) ])
  | CForm, Reflect (op, Some t) ->
    C.Call (C.Id (Printf.sprintf "snakehead::reflect::%s<%s, %s>" op (cty e.ty) (cty t)), cargs @ [ C.Id (type_desc t) ])
  (* jobs (runtime/include/snakehead/jobs.hpp): the executor, the function through a lambda of its
     parameters' C++ types (None's result as snakehead::NoneType), the arguments after it *)
  | CForm, JobSubmit -> (
    match args with
    | _ :: { e = FuncRef f; _ } :: _ ->
      let ps = List.mapi (fun i (p : param) -> (cty p.pty, Printf.sprintf "a%d" i)) f.fsig.params in
      let call = Printf.sprintf "%s(%s)" (func_cpp f) (String.concat ", " (List.map snd ps)) in
      let lambda = Printf.sprintf "+[](%s) -> %s { %s }"
          (String.concat ", " (List.map (fun (t, n) -> t ^ " " ^ n) ps))
          (cty f.fsig.ret)
          (if f.fsig.ret = TNone then call ^ "; return {};" else "return " ^ call ^ ";") in
      C.Call (C.Id "snakehead::submit_job", List.hd cargs :: C.Id lambda :: List.tl (List.tl cargs))
    | _ -> internal "line %d: submit() of no module function (Check rejects it)" e.loc.line)
  | CForm, JobOp op -> C.Call (C.Arrow (List.hd cargs, op), List.tl cargs)
  | CForm, ExecutorNew -> C.Call (C.Id "snakehead::make_executor", cargs)
  (* dynamic code (docs/design/microcontroller.md 9.8): snakehead::dyn::eval of the operation's
     number, its name part and the operands boxed; a typed result read back *)
  | CForm, Dyn (("builtin:bound" | "builtin:free" | "builtin:defined") as spec) ->
    (match (args, cargs) with
     | [ _; { e = Str n; _ } ], [ c; _ ] ->
       C.Call (C.Id ("snakehead::dyn::" ^ String.sub spec 8 (String.length spec - 8)), [ c; C.Id (c_string n) ])
     | _ -> internal "line %d: %s of no name" e.loc.line spec)
  (* (a default that the def computed, in the caller, and the function's test for it: Dynamic.defaults) *)
  | CForm, Dyn "builtin:omitted" -> C.Call (C.Id "snakehead::dyn::omitted_value", [])
  | CForm, Dyn "is" when (match args with [ { ty = TAny; _ }; { e = Call (Builtin { bk = Dyn "builtin:omitted"; _ }, _, _); _ } ] -> true | _ -> false) ->
    C.Call (C.Id "snakehead::dyn::is_omitted", [ List.hd cargs ])
  | CForm, Dyn spec ->
    let op = List.hd (String.split_on_char ':' spec) in
    let operands = List.map2 (fun (x : expr) ((c, _) as ck) ->
        match x.ty with
        | TAny -> c
        (* (a boxlist's was made here, whatever name it has by now) *)
        | TList t when t <> TAny && op = "boxlist" -> C.Call (C.Id "snakehead::dyn::box_copy", [ c ])
        | TList t when t <> TAny -> C.Id (Dyn_conv.list_text t (Cppgen.Emit.expr c))
        | t when op = "reflist" -> C.Id (Option.get (Dyn_conv.box_text t (Cppgen.Emit.expr c)))
        | _ -> box_value x ck) args kargs in
    let call, given = match (op, args, operands) with
      | "reflist", _, [ c ] | "boxlist", [ { ty = TList _; _ } ], [ c ] -> (c, TAny)
      (* o.m of a call, looked up before the arguments: at its place, by the name, which is boxed as each operand is *)
      | "builtin", [ _; { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Str name; _ } ], _); _ } ], [ o; _ ]
        when spec = "builtin:method_held" || spec = "builtin:method_there" -> (
        match site name with
        | None -> dyn_operation ~line:e.loc.line spec operands
        | Some at when spec = "builtin:method_held" -> (Known_classes.read o name (C.Call (C.Id "snakehead::dyn::method_held", [ C.Id at; o ])), TAny)
        | Some at -> (C.Call (C.Id "snakehead::dyn::method_there", [ C.Id at; o ]), TAny))
      | _ ->
        let typed = List.map2 (fun (x : expr) c -> match x.e, c with
            | Call (Builtin { bk = AnyBox; _ }, [ y ], _), C.Call (C.Id "snakehead::box", [ raw ]) -> Some (y.ty, raw)
            | _, C.Call (C.Id "snakehead::box", [ raw ]) when x.ty <> TAny -> Some (x.ty, raw)
            | _ -> None) args operands in
        dyn_operation ~site ~typed ~line:e.loc.line spec operands in
    let call = if equal_ty e.ty given || given = TNone || given = TAny then call else C.Call (C.Id "snakehead::box", [ call ]) in
    (match e.ty with
     | t when equal_ty t given -> call
     | TAny | TNone -> call
     | TIter TAny when op = "iter" ->
       (* for x in v: iter(v), walked a step at a time as the VM's (a list read live, a generator
          lazily) *)
       C.Call (C.Id "snakehead::dyn::iterate", [ call ])
     | TBool -> C.Call (C.Id "snakehead::dyn::as_bool", [ call ])
     | TInt -> C.Call (C.Id "snakehead::dyn::as_int", [ call ])
     | TFloat -> C.Call (C.Id "snakehead::dyn::as_float", [ call ])
     | TStr -> C.Call (C.Id "snakehead::dyn::as_str", [ call ])
     (* a, b = v: the tuple of the targets' values, as the C++ holds it (a std::pair, a std::tuple) *)
     | TTuple [ TAny; TAny ] -> C.Call (C.Id "snakehead::dyn::as_pair", [ call ])
     | TTuple ts when List.for_all (fun t -> t = TAny) ts ->
       let items = List.mapi (fun i _ -> Printf.sprintf "snakehead::dyn::item(t, %d)" i) ts in
       C.Call (C.Id (Printf.sprintf "[](const snakehead::Any& t) { return %s{%s}; }" (cty e.ty) (String.concat ", " items)), [ call ])
     | t -> failwith (Printf.sprintf "line %d: dynamic code's %s() giving a %s does not compile to C++ yet (snakehead run runs it, on the VM)" e.loc.line op (ty_name t)))
  | CForm, DynTo (TInt, _) when (match args with [ { e = Call (Builtin { bk = Dyn "builtin:index_of"; _ }, _, _); _ } ] -> true | _ -> false) ->
    (match cargs with [ C.Call (C.Id "snakehead::box", [ c ]) ] -> c | _ -> C.Call (C.Id "snakehead::dyn::to_int", cargs))
  | CForm, DynTo (TFloat, _) when (match args with [ { e = Call (Builtin { bk = Dyn "builtin:real"; _ }, _, _); _ } ] -> true | _ -> false) ->
    (match cargs with [ C.Call (C.Id "snakehead::box", [ c ]) ] -> c | _ -> C.Call (C.Id "snakehead::dyn::to_float", cargs))
  | CForm, DynTo (t, l) when l <> LRead && l <> LLoop && Dyn_conv.has_typed_list t && Dyn_conv.to_text t "" <> None ->
    (* (its argument a tree, as below) *)
    let text = Option.get (Dyn_conv.lent_text l t "\001") in
    let at = String.index text '\001' in
    C.Call (C.Id (String.sub text 0 (at - 1)), cargs @ [ C.Id (String.sub text (at + 3) (String.length text - at - 4)) ])
  | CForm, DynTo ((TDict _ | TSet _ | TFrozenSet _ | TOptional (TDict _ | TSet _ | TFrozenSet _)) as t, l) when t <> TDict (TStr, TAny) && Dyn_conv.lent_text l t "" <> None ->
    C.Call (C.Id (Printf.sprintf "[](const snakehead::Any& v) -> %s { return %s; }" (cty t) (Option.get (Dyn_conv.lent_text l t "v"))), cargs)
  | CForm, DynTo ((TUnion _ | TClass _ | TOptional (TClass _) | TEnum _ | TList (TClass _ | TTuple _ | TEnum _) | TTuple _ | TTraceback | TOptional TTraceback) as t, _) when Dyn_conv.to_text t "" <> None ->
    (* (a call, its argument a tree: in a text it would keep the name a temporary has before the last ones are given) *)
    let mark = "\001" in
    let text = Option.get (Dyn_conv.to_text t mark) in
    let at = String.index text '\001' in
    if at > 1 && text.[at - 1] = '(' && not (String.contains_from text (at + 1) '\001') && not (String.starts_with ~prefix:"[" text) then
      let rest = String.sub text (at + 1) (String.length text - at - 2) in   (* ", more" of f(x, more) *)
      C.Call (C.Id (String.sub text 0 (at - 1)), cargs @ (if rest = "" then [] else [ C.Id (String.sub rest 2 (String.length rest - 2)) ]))
    else C.Call (C.Id (Printf.sprintf "[](const snakehead::Any& v) -> %s { return %s; }" (cty t) (Option.get (Dyn_conv.to_text t "v"))), cargs)
  (* a function of dynamic code's: one that calls it by what it holds *)
  | CForm, DynTo ((TFunc _ | TOptional (TFunc _)) as t, _) when Dyn_conv.callable_text t "" <> None ->
    C.Call (C.Id (Printf.sprintf "[](const snakehead::Any& v) -> %s { return %s; }" (cty t) (Option.get (Dyn_conv.callable_text t "v"))), cargs)
  | CForm, DynTo (t, l) ->
    let f = match t with
      | TDict (TStr, TAny) when l = LRead -> "to_dict_read"
      | TInt -> "to_int" | TFloat -> "to_float" | TBool -> "to_bool" | TStr -> "to_str" | TBytes -> "to_bytes" | TByteArray -> "to_bytearray"
      | TArray t -> Printf.sprintf "to_array<%s>" (cty t)
      | TGen (TAny, TAny, TAny) -> "to_generator"
      | TList TAny -> "to_list"
      | TTupleOf TAny -> "to_tuple"
      | TList TInt -> "to_list_int" | TList TFloat -> "to_list_float" | TList TBool -> "to_list_bool" | TList TStr -> "to_list_str"
      | TDict (TStr, TAny) -> "to_dict"
      | t -> failwith (Printf.sprintf "line %d: dynamic code's Any used as a %s does not compile to C++ yet (snakehead run runs it, on the VM)" e.loc.line (ty_name t)) in
    (match t with TAny -> List.hd cargs | _ -> C.Call (C.Id ("snakehead::dyn::" ^ f), cargs))
  | CForm, _ -> failwith "builtin_call: a built-in without a form of its own"

(* A call's C++ [ce] where it is used, after the statements [pre]: a host call that can
   re-enter script code only as a statement of its own; one that can raise, inside an
   expression, into a temporary checked before going on (at the top of a statement, the
   statement checks); so one that changes something, for Python's order (Cpp_shape.acts). *)
let checked_call fx sx ~top (e : expr) callee pre ce =
  (match callee with
   | Func { extern = Some { reenters = true; _ }; name; _ } when not top ->
     internal "line %d: the re-entering host call %s inside an expression (Restrictions rejects it)" e.loc.line name
   | _ -> ());
  (* a host function returns a plain std::int64_t; the compiled ones a snakehead::Int *)
  let k = match callee with
    | Func ({ extern = Some x; _ } as f) when e.ty = TInt -> if ffi_int_result f x || Syntax.Int_mode.narrow () then KInt else KRaw
    | callee when e.ty = TInt && Semantic.Field_ranges.result callee <> None -> KRaw
    | Method m when is_host_special m && m.mname = "__len__" && not (Syntax.Int_mode.narrow ()) -> KRaw   (* a std::int64_t len() *)
    | _ -> int_k e in
  let raises = match e.e with Call _ -> Semantic.Effects.call_raises e <> [] | _ -> An.callee_raises callee <> [] in
  if (not top) && raises && e.ty <> TNone then begin
    let t = fresh_temp fx (callee_name callee) in
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq ce)); check_stmt fx sx ], C.Id t, k)
  end else if (not top) && Semantic.Cpp_shape.acts callee && e.ty <> TNone then begin
    let t = fresh_temp fx (callee_name callee) in
    (pre @ [ C.s (C.Decl (temp_ty e k, t, C.Eq ce)) ], C.Id t, k)
  end else if (not top) && raises then
    internal "line %d: a call that can raise and returns nothing inside an expression (Restrictions rejects it)" e.loc.line
  else (pre, ce, k)

(* A variable's C++ name where it is read or assigned: a module variable (Hir.var.vglobal)
   always fully qualified (::m::x), in its own module too, since a member of the class whose
   method reads it (a field or a method of the same name) would win C++'s lookup. *)
let var_id (v : var) = match v.vglobal with Some md -> module_var_cpp md v.cname_ | None -> v.cname_

(* What a suspension gives into the variable [v], wherever it lives: the cell that the function's closures share, the module's
   namespace, or the generator itself *)
let store_var (v : var) cv =
  let own = C.Id (var_id v) in
  if v.boxed then stores ~refs:(holds_references v.vty) (C.Arrow (own, "value")) (store_into v.vty own cv)
  else if v.vglobal <> None then stores_global own (store_global_into v cv)
  else C.ExprS (C.Bin ("=", own, cv))

(* The test that a module variable the top may leave unassigned is set (Check.flag_var); none for another, nor in the
   top itself *)
let assigned_test fx (v : var) =
  match v with
  | { vmaybe = true; vglobal = Some md; _ } when !init_of <> Some md ->
    let flag = module_var_cpp md (Semantic.Names.cpp (Semantic.Check.flag_name v)) in
    let kind, message =
      if md = fx.m.mod_name then ("NameError", Printf.sprintf "name '%s' is not defined" v.vname)
      else ("AttributeError", Printf.sprintf "module '%s' has no attribute '%s'"
                                (Option.value (Hashtbl.find_opt mod_pynames md) ~default:md) v.vname) in
    Some (C.Call (C.Id "snakehead::var_is_set", [ loaded_global (C.Id flag); C.Id ("snakehead::FaultKind::" ^ kind); C.Id (c_string message) ]))
  | _ -> None

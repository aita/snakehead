(* SPDX-License-Identifier: MIT *)
(* Declarations in C++ (Decls): classes, with what a dataclass is given. *)

open Hir
open Cnames
open Comments
open Lctx
open Lexpr_values
open Lexpr_calls
open Lexpr
open Lstmt
open Decls_setup
open Decls_functions
module C = Cppgen.Cpp

(* -- classes ---------------------------------------------------------------------- *)

let no_pre (x : expr) what pre =
  if pre <> [] then internal "line %d: statements before %s (Restrictions rejects them)" x.loc.line what

(* A method overriding a virtual function of a base (a host class's or the program's), or the
   default ne_, str_ or format_ of a class above (Hir.ne_defaults, cls.dstr, cls.dfmt), which C++ wants marked so once any member of
   the class is (-Winconsistent-missing-override). *)
let overrides_host (c : cls) (me : meth) =
  match Option.bind c.base (fun b -> plain_method b me.mname) with
  | Some bm -> bm.mvirtual
  | None ->
    let rec default_above (k : cls option) =
      match k with
      | None -> false
      | Some k ->
        let virt used (d : meth option) = used && (match d with Some d -> d.mvirtual | None -> false) in
        (match me.mname with
         | "__str__" -> virt k.dstr_used k.dstr
         | "__format__" -> virt k.dfmt_used k.dfmt
         | _ -> false) || default_above k.base in
    if me.mname = "__ne__" then (match c.base with Some b -> find_ne_default b <> None | None -> false)
    else default_above c.base

(* A static method no subclass overrides: a static member function. *)
let static_member = Hir.static_member

let method_qual (c : cls) (me : meth) =
  if static_member me then "" else if c.value then " const" else if overrides_host c me then " override" else ""

let method_prefix (c : cls) (me : meth) =
  if static_member me then "static " else if me.mvirtual && c.chost = None && not (overrides_host c me) then "virtual " else ""

let lower_method_one ?(out_of_line = false) (m : module_) src (c : cls) (me : meth) : C.member * C.decl list =
  in_fact_scope ~body:(meth_key me) (fact_owner_meth me) @@ fun () ->
  let is_exit = me.mname = "__exit__" in
  (* one whose C++ takes the pointers the with has (another takes Anys, as any method of its
     signature does) *)
  let pointers = is_exit && not (Semantic.Cpp_shape.exit_takes_anys me) in
  (* what it returns, as any method does: the with tests its truth (errors.hpp's call_exit) *)
  let exit_value = if me.msig.ret = TNone then "bool" else meth_ret me in
  let fx = make_fctx m src ~ret:me.msig.ret ~self_cls:(Some c) ~params:me.msig.params ~body:me.mbody ~gen:None ~is_exit:(is_exit && (base_ty me.msig.ret = TBool || (pointers && me.msig.ret = TNone))) in
  let own = if owns_self c me then Some (fresh_plain fx "self") else None in
  let fx = returning (Semantic.Field_ranges.meth_result me) { fx with self_via = own } in
  in_init := me.mname = "__init__";
  let quick = if is_exit || meth_head me <> "" then []
    else Twin.before fx m ~global:(quick_name fx) ~self:(Some c) ~static:(static_member me) ~counts:(Semantic.Effects.counts_meth me) ~recursive:(Semantic.Effects.is_recursive_meth me) me.msig me.mbody in
  let body = Fun.protect ~finally:(fun () -> in_init := false) (fun () -> finish_body fx (with_quick m ~quick ~once:(own <> None || is_exit) (fun () -> lblock fx top_sx me.mbody))) in
  let body = match own with Some n -> C.s (C.Decl ("const " ^ cls_cpp c, n, C.Eq (C.Un ("*", C.Id "this")))) :: body | None -> body in
  let used = collect_vars [] me.mbody in
  let is_used (p : param) = List.exists (fun (v : var) -> v.vid = p.pvar.vid) used in
  (* a parameter of __exit__ hinted `object`: an Any made at the start of what the with gives, the
     exception's class, the exception or its traceback *)
  let boxed = if pointers then List.filter (fun (p : param) -> is_used p && p.pty = TAny) me.msig.params else [] in
  let given (p : param) = Semantic.Cpp_shape.exit_given p.pvar in
  let params, ret =
    if pointers then begin
      match me.msig.params with
      | [ et; exc; tb ] ->
        let named ty (p : param) = ty ^ if is_used p then " " ^ (if List.memq p boxed then given p else arg_name p.pvar) else "" in
        if Semantic.Cpp_shape.exit_takes_three me then
          ([ named "const snakehead::Descriptor*" et; named "snakehead::BaseException*" exc; named "snakehead::Traceback*" tb ], exit_value)
        else ([ named "snakehead::BaseException*" exc ], exit_value)
      | _ -> internal "line %d: __exit__ without (exc_type, exc, tb) (Restrictions rejects it)" me.mloc.line
    end else (param_decls ~by_value:(assigned_params me.msig.params me.mbody) me.msig.params, meth_ret me)
  in
  let params_def =
    if pointers then params
    else param_decls ~by_value:(assigned_params me.msig.params me.mbody) ~defaults:false me.msig.params in
  let body =
    if pointers && me.msig.ret = TNone then body @ [ C.s (C.Return (Some (C.Id "false"))) ] else body in
  let body = shadow_frame ?this:(if c.value || static_member me then None else Some c) ~recursive:(Semantic.Effects.is_recursive_meth me) ~allocates:(Semantic.Effects.meth_steps me) ~enter:(Semantic.Effects.counts_meth me) ~hir:me.mbody (if pointers then boxed else me.msig.params) body in
  let body = List.map (fun (p : param) ->
      let of_object = match me.msig.params with et :: _ when et == p -> C.Id (given p)
                                              | _ -> C.Call (C.Id "static_cast<const snakehead::Object*>", [ C.Id (given p) ]) in
      C.s (C.Decl ("snakehead::Any", arg_name p.pvar, C.Eq (C.Call (C.Id "snakehead::box", [ of_object ]))))) boxed @ body in
  (* a method the runtime calls (dict keys, printing, a with statement) runs as an unrooted
     frame: the runtime's frame under it may hold references in no root (SPEC.md 10, 0.2). Not an
     __enter__ in a program with threads: it may wait (a Lock's), and an unrooted thread that waits
     puts off every collection of the others. The with statement keeps what is live across it
     (Cpp.mark_enter), and with_ holds nothing but the manager then. *)
  let body =
    if Shadow.enabled () && Semantic.Effects.meth_steps me && (runtime_called me || is_exit || (me.mname = "__enter__" && not !Syntax.Threads.on))
    then C.s (C.Decl ("snakehead::Unrooted", "unrooted_", C.NoInit)) :: body else body in
  let body = with_frame ~room:(Semantic.Effects.frame_bytes me.msig.params me.mbody) ~enter:(Semantic.Effects.counts_meth me) ~poll:(Semantic.Effects.polls_at_entry_meth me) ~hidden:(Semantic.Decl.hidden_frame me) m ~name:(shown_method me) ~line:me.mloc.line ~ret body in
  let body = quick @ Twin.put body in
  let body = trace_entry (m.mod_name ^ ":" ^ c.cname ^ "." ^ me.mname) (Some (if c.value then "nullptr" else "this")) (if is_exit then [] else me.msig.params) @ body in
  (* (a name that a local has too is written this->x, Lexpr_values.self_member; the constants of the class are no fields) *)
  let fields =
    let rec all c = let c = generic_of c in
      List.map (fun (f : field) -> Semantic.Names.cpp f.fname) c.fields @ (match c.base with Some b -> all b | None -> []) in
    if static_member me then [] else List.filter (fun n -> not (Hashtbl.mem fx.shadow n)) (all c) in
  let f = { C.comment = header_comment src ~decorators:(claim_locs me.mnoalloc me.mnoraise) me.mloc @ doc_comment me.mdoc; ret; name = method_cpp_name me;
             params; qual = method_qual c me; inits = []; body;
             fields; fsrc = Some (def_id m me.mloc);
             prefix = meth_head me ^ small_prefix (Semantic.Small.meth_size me) ^ method_prefix c me } in
  if not out_of_line then (C.MFunc f, [])
  else
    (* declared in the struct, defined after every class (it uses one defined later) *)
    (C.MText (Printf.sprintf "%s%s %s(%s)%s;" f.prefix ret f.name (String.concat ", " params) f.qual),
     [ C.DBlank;
       C.DFunc { f with name = cls_cpp c ^ "::" ^ f.name; params = params_def;
                        prefix = template_head c.tparams ^ meth_head me;
                        qual = (if c.value && not (static_member me) then " const" else "") } ])

(* A constrained generic method checked once per combination of its constraints
   (Hir.meth.mmono): the member template declared in the struct, then an explicit
   specialisation of it for each combination with its own body, so that calls (which name
   their type arguments) are as for any generic method. The specialisations are defined after
   the class, as an out-of-line method is. For a generic class's method the combination
   names the class's type arguments (the first ones, all of its parameters: Box<Int>), which
   specialises a non-template member (template <> Int Box<Int>::twice()); a method's own type
   arguments, if any, come after them (template <> template <> Int Box<Int>::twice<Int>()).
   Where the combinations do not name all of the class's type arguments (a generic class none of
   whose parameters is constrained), or the method keeps some of its own: C++ has no
   partial specialisation of a member template, so each combination is an overload of a hidden
   member, the constrained types concrete and the rest still template parameters, and the method
   (a member template defined in the struct) forwards to it, so that calls stay as they are.
   A method's own unconstrained type parameters on a class whose parameters are all
   constrained (Box.bump[U]) work the same way ([tagged]), the class's type arguments told apart by
   a first argument, snakehead::type_args<Int>, that the method passes as
   snakehead::type_args<T>{}: MSVC (19.43) instantiates no member template of an explicit
   specialisation (template <> template <class U> Int Box<Int>::bump(U u)) defined in a module
   interface, for an importer or the module's own implementation unit, so the link failed;
   the overloads are templates of the class, which it instantiates. *)
let mono_protos : (meth * C.decl list) list ref = ref []   (* the prototypes of a method's specialisations, for those used before *)

let lower_method ?(out_of_line = false) (m : module_) src (c : cls) (me : meth) : C.member * C.decl list =
  let ncls = List.length c.tparams in
  let class_in = match me.mmono with
    | (tys, g) :: _ -> List.length tys = ncls + List.length me.mast.type_params - List.length g.mast.type_params
    | [] -> true in
  let overloads = match me.mmono with
    | (_, g) :: _ -> (not class_in && ncls > 0) || (g.mast.type_params <> [] && List.length me.mast.type_params > List.length g.mast.type_params)
    | [] -> false in
  (* the class's combinations with the method's own parameters left (Box.bump[U]) *)
  let tagged = (not overloads) && ncls > 0 && (match me.mmono with (_, g) :: _ -> g.mast.type_params <> [] | [] -> false) in
  if me.mmono = [] then lower_method_one ~out_of_line m src c me
  else if overloads || tagged then begin
    let helper = Semantic.Names.cpp (Semantic.Names.hidden (me.mname ^ "_mono")) in
    let rec take k l = if k <= 0 then [] else match l with [] -> [] | x :: tl -> x :: take (k - 1) tl in
    let tag tys = "snakehead::type_args<" ^ tys ^ ">" in
    let parts = List.map (fun (tys, (g : meth)) ->
        let _, ds = lower_method_one ~out_of_line:true m src c g in
        let tag_param = if tagged then [ tag (String.concat ", " (List.map cty (take ncls tys))) ] else [] in
        let params = tag_param @ param_decls ~by_value:(assigned_params g.msig.params g.mbody) ~defaults:false g.msig.params in
        let decl = Printf.sprintf "%s%s %s(%s)%s;" (template_head g.mast.type_params) (meth_ret g) helper
            (String.concat ", " params) (if c.value then " const" else "") in
        let ds = List.filter_map (function
            | C.DFunc d -> Some (C.DFunc { d with name = cls_cpp c ^ "::" ^ helper; comment = []; params = tag_param @ d.params;
                                                  prefix = template_head c.tparams ^ template_head g.mast.type_params ^ "inline " })
            | _ -> None) ds in
        (decl, ds)) me.mmono in
    let params = param_decls ~by_value:(assigned_params me.msig.params []) me.msig.params in
    let args = List.map (fun (p : param) -> p.pvar.cname_) me.msig.params in
    let args = String.concat ", "
        ((if tagged then [ tag (Cppgen.Split.template_arguments (template_head c.tparams)) ^ "{}" ] else []) @ args) in
    let call = helper ^ "(" ^ args ^ ")" in
    let body = if me.msig.ret = TNone then call ^ ";" else "return " ^ call ^ ";" in
    let qual = if c.value then " const" else "" in
    let fwd = Printf.sprintf "%s%s %s(%s)%s { %s }" (template_head me.mast.type_params) (meth_ret me)
        (method_cpp_name me) (String.concat ", " params) qual body in
    (C.MText (String.concat "
" (List.map fst parts @ [ fwd ])),
     List.concat_map snd parts)
  end
  else begin
    let prefix = template_head me.mast.type_params
                 ^ (if me.mvirtual && c.chost = None && not (overrides_host c me) then "virtual " else "") in
    let params = param_decls ~by_value:(assigned_params me.msig.params me.mbody) me.msig.params in
    let qual = (if c.value then " const" else if overrides_host c me then " override" else "") in
    let decl = C.MText (Printf.sprintf "%s%s %s(%s)%s;" prefix (meth_ret me) (method_cpp_name me)
                          (String.concat ", " params) qual) in
    let defs = List.concat_map (fun (tys, (g : meth)) ->
        let rec take k l = if k <= 0 then [] else match l with [] -> [] | x :: tl -> x :: take (k - 1) tl in
        let rec drop k l = if k <= 0 then l else match l with [] -> [] | _ :: tl -> drop (k - 1) tl in
        let ctys = take ncls tys in                       (* the class's type arguments: all of them *)
        let mtys = drop ncls tys in                       (* the method's own *)
        let inst = if ctys = [] then cls_cpp c
          else cls_name c ^ "<" ^ String.concat ", " (List.map cty ctys) ^ ">" in
        let _, ds = lower_method_one ~out_of_line:true m src c g in
        let name = inst ^ "::" ^ method_cpp_name me ^ (if mtys = [] then "" else "<" ^ String.concat ", " (List.map cty mtys) ^ ">") in
        let head = if ncls = 0 || mtys = [] then "template <> inline " else "template <> template <> inline " in
        (* (a generic class's is defined in the implementation unit of a module, without inline: Split) *)
        let proto = C.DText (Printf.sprintf "%s%s %s(%s)%s;" (if ncls > 0 && mtys = [] then "template <> " else head) (meth_ret g) name
                               (String.concat ", " (param_decls ~by_value:(assigned_params g.msig.params g.mbody) ~defaults:false g.msig.params))
                               (if c.value then " const" else "")) in
        mono_protos := (match List.assq_opt me !mono_protos with
            | Some known when List.mem proto known -> !mono_protos   (* (lowered twice) *)
            | Some known -> (me, known @ [ proto ]) :: List.filter (fun (o, _) -> o != me) !mono_protos
            | None -> (me, [ proto ]) :: !mono_protos);
        List.filter_map (function
            | C.DFunc d -> Some (C.DFunc { d with
                name = inst ^ "::" ^ method_cpp_name me
                       ^ (if mtys = [] then "" else "<" ^ String.concat ", " (List.map cty mtys) ^ ">");
                (* a combination that keeps type parameters of the method's own is [tagged] or
                   [overloads] above *)
                prefix = (if ncls = 0 || mtys = [] then "template <> inline " else "template <> template <> inline ") })
            | _ -> None) ds) me.mmono in
    (decl, defs)
  end

(* -- dataclasses ------------------------------------------------------------------ *)

(* The C++ members of [c] and of the classes above it, the topmost first. *)
let rec chain_members (c : cls) =
  (match c.base with Some b when (not b.cbuiltin) && b.chost = None -> chain_members b | _ -> []) @ (generic_of c).fields

(* The C++ of a field's default where the constructor sets it: its constant, or the value its
   default_factory makes (a field outside __init__). *)
let dc_default (f : field) =
  let d = match (f.fopts.ffactory_x, f.fdefault) with
    | Some x, _ -> x
    | None, Some d -> d
    | None, None -> internal "the field %s outside __init__ without a default (Decl rejects it)" f.fname in
  let pre, e = lexpr (const_fctx ()) top_sx d in
  no_pre d "a field's default" pre;
  e

(* What the constructor of dataclass [c] stores in the member [name]: the parameter, or the
   default of a field outside __init__. *)
let dc_value (c : cls) name =
  match List.find_opt (fun (f : field) -> f.fname = name) (generic_of c).dfields with
  | Some f when f.fopts.finit -> C.Id (Semantic.Names.cpp name)
  | Some f -> dc_default f
  | None -> internal "the member %s of dataclass %s is not among its fields" name c.cname

(* The parameters of the __init__ dataclass [c] generates; C++ default arguments only for the
   last ones with constant defaults (C++ wants them last; a call passes every argument anyway). *)
let dc_params (c : cls) =
  let fields = Semantic.Decl.dc_init_fields c in
  let rec trailing = function
    | (f : field) :: rest when f.fdefault <> None && f.fopts.ffactory = None -> f.fname :: trailing rest
    | _ -> [] in
  let with_default = trailing (List.rev fields) in
  List.map (fun (f : field) ->
      param_ty f.fty ^ " " ^ Semantic.Names.cpp f.fname
      ^ (if List.mem f.fname with_default then
           default_text { pname = f.fname; pty = f.fty; pdefault = f.fdefault; pvar = Semantic.Context.new_var f.fname f.fty; pkind = Positional }
         else "")) fields

(* __post_init__(InitVars...), which the generated __init__ calls last *)
let post_init_call (c : cls) =
  match find_method c "__post_init__" with
  | Some _ ->
    let initvars = List.filter (fun (f : field) -> f.fopts.finitvar) (generic_of c).dfields in
    [ C.s (C.ExprS (C.Call (C.Id "post_init_", List.map (fun (f : field) -> C.Id (Semantic.Names.cpp f.fname)) initvars))) ]
  | None -> []

(* A dataclass's generated method reading field [f] of [obj] ("this", "other", "o"), which a
   subclass's __init__ may leave unset: the test that it is set
   (snakehead::require_set, CPython's AttributeError where it is not), or none for a field always
   set. *)
let require_set (c : cls) obj (f : field) =
  match checked_field c f.fname with
  | Some (g, bit) ->
    let cn = if generic_of c == g then cls_cpp c else cls_cpp g in
    let bits = C.Id ("&" ^ cn ^ "::fields_set_") and attr = C.Id (c_string f.fname) in
    (* a field some class gives a class default: either bit (Hir.defaultable) *)
    if is_defaultable g f.fname then
      Some (C.Call (C.Id "snakehead::require_readable", [ C.Id obj; bits; C.Id (string_of_int bit); C.Id (string_of_int (default_words g)); attr ]))
    else Some (C.Call (C.Id "snakehead::require_set", [ C.Id obj; bits; C.Id (string_of_int bit); attr ]))
  | None -> None

(* The tests of the fields [fs] of [obj] that may be unset, in order, as statements: before a
   generated method reads them all at once, so the first unset one CPython reads is the one the
   error names. *)
let require_all (c : cls) obj failed fs =
  List.filter_map (fun f -> Option.map (fun t -> Lctx.when_ (C.Un ("!", t)) [ C.s (C.Return (Some failed)) ]) (require_set c obj f)) fs

(* The __init__ a dataclass generates, as init_ (made in two phases, as every class with an
   __init__ is): every member set (its bases' too), then __post_init__. *)
let dc_init_method (c : cls) =
  let set (f : field) =
    let n = Semantic.Names.cpp f.fname in
    let v = dc_value c f.fname in
    let v = if is_member_field f.fty then v else store_into f.fty (C.Id "this") v in
    (* a field that may be read before it is set (a subclass's __init__ may skip this one):
       its bit set, as every write of it does (Lexpr_values.field_cpp) *)
    let target = match bit_field c f.fname with
      | Some (g, bit) ->
        let cn = if generic_of c == g then cls_cpp c else cls_cpp g in
        C.Call (C.Id "snakehead::set_field",
                [ C.Id "this"; C.Id ("&" ^ cn ^ "::" ^ n); C.Id ("&" ^ cn ^ "::fields_set_"); C.Id (string_of_int bit) ])
      | None -> C.Arrow (C.Id "this", n) in
    C.s (C.ExprS (C.Bin ("=", target, v))) in
  (* a field outside __init__ with a constant default: CPython's __init__ does not assign it
     (the class attribute serves), so where it has a set bit it is left unset, its member already
     holding the default (lower_class_), and vars() leaves it out until something assigns it *)
  let assigned (f : field) = not (Semantic.Unset.class_attribute_only c f.fname) && not (by_post_init f) in
  (* (nor a field that only an ordinary class above declares, `x: T` in its body) *)
  let own (f : field) = List.exists (fun (g : field) -> g.fname = f.fname) (generic_of c).dfields in
  let set (f : field) = if own f && not (by_post_init f) && (assigned f || bit_field c f.fname = None) then [ set f ] else [] in
  (* an object that records the order its fields are first set in: the dataclass's fields' order,
     as CPython's generated __init__ assigns them (Semantic.Unset) *)
  let order = match List.filter_map (fun (f : field) -> if assigned f then Semantic.Unset.order_index c f.fname else None) (dc_fields c) with
    | [] -> []
    | is -> [ C.s (C.ExprS (C.Call (C.Arrow (C.Id "this", "fields_order_.mark_each"), [ C.Braced (None, List.map (fun i -> C.Id (string_of_int i)) is) ]))) ] in
  { C.comment = [ "(the __init__ @dataclass generates)" ]; ret = "void"; name = "init_";
    params = dc_params c; qual = ""; inits = []; body = order @ List.concat_map set (chain_members c) @ post_init_call c; fields = []; fsrc = None; prefix = "" }

(* The same for an object that was just made and that nothing else has yet (Lexpr_calls.fresh_init): the stores alone. *)
let dc_fresh_method (c : cls) =
  let set (f : field) =
    let n = Semantic.Names.cpp f.fname in
    let field = C.Arrow (C.Id "this", n) and v = dc_value c f.fname in
    C.s (C.ExprS (
      if is_member_field f.fty then C.Call (C.Dot (field, "fresh"), [ v ])
      else C.Bin ("=", field, if barrier_needed f.fty v then C.Call (C.Id ("snakehead::stored_fresh<" ^ cty f.fty ^ ">"), [ C.Id "this"; v ]) else v))) in
  let own (f : field) = List.exists (fun (g : field) -> g.fname = f.fname) (generic_of c).dfields in
  { (dc_init_method c) with C.comment = []; name = "init_fresh_"; prefix = "inline "; body = List.map set (List.filter own (chain_members c)) }

(* A method a dataclass generates, on a cycle of the recursion test (a dataclass nested through
   its fields, item 1): it counts its depth, as the program's functions do with SNK_ENTER, and
   returns [failed] with the RecursionError pending past the limit. *)
let generated_guard (c : cls) name failed body =
  if Semantic.Effects.is_recursive_generated c name
  then C.s (C.Decl ("snakehead::recursion_guard", "recursion_depth_", C.NoInit))
       :: Lctx.when_ (C.Un ("!", C.Id "recursion_depth_")) [ C.s (C.Return (Some failed)) ] :: body
  else body

(* Whether [c] generates its repr_, and whether a class above it does (its repr_ overrides it).
   A TypedDict's is a dict's (Structural.td_repr). *)
let gen_repr (c : cls) = c.dataclass && c.drepr && c.printed && find_method c "__repr__" = None && not (is_typeddict c)

let rec repr_above (c : cls) = match c.base with Some b -> gen_repr b || repr_above b | None -> false

(* A generated __repr__ on a cycle reaches its own object again only through itself: "..." there,
   as reprlib.recursive_repr gives CPython's (snakehead::repr_guard; the depth guard still counts
   a long chain of distinct objects). *)
let repr_running (c : cls) =
  if Semantic.Effects.is_recursive_generated c "__repr__" then
    [ C.s (C.Decl ("snakehead::repr_guard", "repr_running_", C.Brace [ C.Id "this" ]));
      C.s (C.If (C.Call (C.Dot (C.Id "repr_running_", "running"), []),
                 [ C.s (C.Return (Some (C.Call (C.Id "snakehead::str", [ C.Id "\"...\"" ])))) ], [])) ]
  else []

(* The fields a generated method reads, each read once, atomically, into a local of its name, in a
   program with threads (Lexpr_values.loaded); after their set bits were tested. *)
let load_fields (c : cls) (fields : field list) =
  if c.value || not (Syntax.Threads.atomic_fields ()) then []
  else List.filter_map (fun (f : field) ->
      let n = Semantic.Names.cpp f.fname in
      if Semantic.Thread_types.own_field (TClass c) f then None
      else Some (C.s (C.Decl ("const auto", n, C.Eq (Lexpr_values.loaded (C.Arrow (C.Id "this", n))))))) fields

let repr_method (c : cls) : C.member =
  let fields = List.filter (fun (f : field) -> f.fopts.frepr) (dc_fields c) in
  (* the object's own class's name, as CPython's __qualname__, where a subclass may inherit it *)
  let named = (generic_of c).subclasses <> [] in
  let own = if is_namedtuple c then Syntax.Nested.own_name c.cname else c.cname in   (* (a NamedTuple's: its __name__) *)
  (* a field's text that may run the program's code: made before, and nothing more after one that raised *)
  let before = ref [] in
  let first (f : field) c =
    let t = hidden_cpp ("text_" ^ f.fname) in
    before := Lctx.when_ Lctx.raised [ C.s (C.Return (Some (C.Id "snakehead::str()"))) ] :: C.s (C.Decl ("const auto", t, C.Eq c)) :: !before;
    C.Id t in
  let parts = List.concat (List.mapi (fun i (f : field) ->
      let v = C.Id (Semantic.Names.cpp f.fname) in
      let label = (if i = 0 then "(" else ", ") ^ f.fname ^ "=" in
      [ (if i = 0 && named then C.Id (c_string label) else C.Id (c_string ((if i = 0 then own else "") ^ label)));
        (match base_ty f.fty with
         | TStr -> C.Call (C.Id "snakehead::repr", [ v ])
         | TEnum { erepr = Some _; _ } -> first f (C.Call (C.Id "repr_text", [ v ]))   (* its own *)
         | TEnum _ -> C.Call (C.Id "repr_text", [ v ])   (* <Color.RED: 1>, next to the enum *)
         (* an object field: its repr_ called here (inside a member, the runtime's to_text
            for objects is not chosen with modules) *)
         | TClass k when k.value -> first f (C.Call (C.Dot (v, "repr_"), []))
         | TClass _ -> first f (C.Call (C.Arrow (v, "repr_"), []))
         | TOptional (TClass _) -> first f (C.Cond (v, C.Call (C.Arrow (v, "repr_"), []), C.Call (C.Id "snakehead::str", [ C.Id "\"None\"" ])))
         (* a union's (a value struct or None): the repr of the member it holds *)
         | t when is_union t -> first f (union_text "union_repr_" v)
         (* a type parameter's: whatever the instance's type is (an Enum's next to it) *)
         | TVar _ | TUnion _ -> first f (C.Call (C.Id "repr_text", [ v ]))
         | TFixed U64 -> v   (* to_text(std::uint64_t): the whole range *)
         | TFixed U32 -> C.Call (C.Id "static_cast<std::int64_t>", [ v ])
         | _ -> v) ]) fields) in
  let using = if List.exists (fun (f : field) -> match f.fty with TVar _ -> true | t -> open_optional t <> None) fields
    then [ C.s (C.ExprS (C.Id "using snakehead::repr_text")) ] else [] in
  let parts = match fields with
    | [] -> [ C.Id (c_string (if named then "()" else own ^ "()")) ]
    | _ -> parts @ [ C.Id (c_string ")") ] in
  (* __qualname__: the descriptor's name without the module that names a class of an imported
     module (snakehead::type_qual_name) *)
  let parts = if named then C.Call (C.Id (if is_namedtuple c then "snakehead::type_short_name" else "snakehead::type_qual_name"), [ C.Id "type" ]) :: parts else parts in
  let prefix = if repr_above c then "" else if named then "virtual " else "" in
  C.MFunc { comment = [ "(the __repr__ @dataclass generates)" ]; ret = "snakehead::str"; name = "repr_"; params = [];
            qual = (if repr_above c then " const override" else " const"); inits = [];
            body = generated_guard c "__repr__" (C.Id "snakehead::str()") (repr_running c @ using @ require_all c "this" (C.Id "snakehead::str()") fields @ load_fields c fields @ List.rev !before @ [ C.s (C.Return (Some (C.Call (C.Id "snakehead::format", parts)))) ]);
            fields = []; fsrc = None; prefix }

(* A __repr__ written below a dataclass that generates its own: the generated repr_ is const and
   a written one is not, so the written one overrides it through a const member of the topmost class
   with one, which calls the one the object's class has. *)
let written_repr_override (c : cls) : C.member list =
  if repr_above c && List.exists (fun (m : meth) -> m.mname = "__repr__") c.methods
     && (match c.base with Some b -> find_method b "__repr__" = None | None -> false) then
    [ C.MBlank;
      C.MFunc { comment = [ "(overrides the __repr__ @dataclass generates above)" ]; ret = "snakehead::str"; name = "repr_"; params = [];
                qual = " const override"; inits = [];
                body = [ C.s (C.Return (Some (C.Call (C.Arrow (C.Call (C.Id ("const_cast<" ^ cls_cpp c ^ "*>"), [ C.Id "this" ]), "repr_"), [])))) ];
                fields = []; fsrc = None; prefix = "" } ]
  else []

(* The default __ne__ of [c] (Hir.ne_defaults): object's, not eq_ (snakehead::default_ne),
   virtual, with the parameter of the __ne__ below that overrides it. *)
let default_ne_method (c : cls) : C.member list =
  match List.assq_opt (generic_of c) !ne_defaults with
  | Some ({ msig = { params = [ p ]; _ }; _ } as d) ->
    let params = param_decls ~by_value:(assigned_params d.msig.params d.mbody) ~defaults:false d.msig.params in
    [ C.MBlank;
      C.MFunc { comment = [ "(object.__ne__: not __eq__, which a __ne__ below overrides)" ]; ret = "bool"; name = "ne_"; params;
                qual = ""; inits = [];
                body = [ C.s (C.Return (Some (C.Call (C.Id "snakehead::default_ne", [ C.Id "this"; C.Id p.pvar.cname_ ])))) ];
                fields = []; fsrc = None; prefix = "virtual " } ]
  | _ -> []

(* The mark snakehead::py_eq reads (a container's ==, in, a dict's lookup) to compare [c]'s
   objects with CPython's reflected operand (Cnames.reflects_eq): on the topmost class it
   holds for, the classes below inheriting it. *)
let reflects_marker (c : cls) : C.member list =
  (if eq_declines c && not (match c.base with Some b -> eq_declines b | None -> false) then
     [ C.MText "static constexpr bool snk_eq_declines_ = true;   // (snakehead::py_eq: a __eq__ may return NotImplemented)" ]
   else [])
  @
  if reflects_eq c && not (match c.base with Some b -> reflects_eq b | None -> false) then
    [ C.MText "static constexpr bool snk_reflects_eq_ = true;   // (snakehead::py_eq: CPython's reflected operand)" ]
  else []

(* The default __str__ and __format__ of [c] (Hir.cls.dstr, dfmt), once something calls them:
   object.__str__ calls __repr__, and object.__format__ is str(self) for the empty spec it is
   given (a spec is rejected where the class has no __format__ of its own). Virtual where a
   subclass overrides them. *)
let default_text_methods (c : cls) : C.member list =
  let virt (d : meth) = if d.mvirtual then "virtual " else "" in
  let meth comment name params body (d : meth) =
    [ C.MBlank; C.MFunc { comment = [ comment ]; ret = "snakehead::str"; name; params; qual = ""; inits = [];
                          body = [ C.s (C.Return (Some (C.Call (C.Id body, [])))) ]; fields = []; fsrc = None; prefix = virt d } ] in
  (match c.dstr with Some d when c.dstr_used -> meth "(object.__str__: its __repr__)" "str_" [] "repr_" d | _ -> [])
  @ (match c.dfmt with
      | Some d when c.dfmt_used -> meth "(object.__format__: str(self), for an empty spec)" "format_" [ "snakehead::str" ] "str_" d
      | _ -> [])

(* The other object of a generated comparison: hidden, as a field may be named `other`. *)
let other = hidden_cpp "other"

(* A field of [c] as `other` holds it. *)
let other_field (c : cls) (f : field) = let n = Semantic.Names.cpp f.fname in if c.value then C.Dot (C.Id other, n)
  else let at = C.Arrow (C.Id other, n) in if Semantic.Thread_types.own_field (TClass c) f then at else Lexpr_values.loaded at

(* == between two values of a field, as CPython's tuple of fields compares them *)
let field_eq (c : cls) (f : field) =
  let n = Semantic.Names.cpp f.fname in
  match base_ty f.fty with
  | TClass k when k.value -> C.Call (C.Dot (C.Id n, "eq_"), [ other_field c f ])
  (* (a NamedTuple is a tuple, which asks whether each two are the same object first, as py_eq does) *)
  | TClass _ when is_namedtuple c -> C.Call (C.Id "snakehead::py_eq", [ C.Id n; other_field c f ])
  (* (one nan is itself in it, as in any tuple; and in a dataclass held by value, which is the same object, for
     what a program can see, where its fields have the same bits) *)
  | TFloat | TOptional TFloat | TMaybe TFloat | TUnion _ when is_namedtuple c || c.value -> C.Call (C.Id "snakehead::item_eq", [ C.Id n; other_field c f ])
  (* (py_eq: the other operand's method first where its class is a proper subclass:) *)
  | TClass k when reflects_eq k || eq_declines k -> C.Call (C.Id "snakehead::objects_eq", [ C.Id n; other_field c f ])
  | TClass k when Semantic.Types.has_gen_eq k || find_method k "__eq__" <> None -> C.Call (C.Arrow (C.Id n, "eq_"), [ eq_other k (other_field c f) ])
  | TOptional (TClass _) when not (is_namedtuple c) -> C.Call (C.Id "snakehead::objects_eq", [ C.Id n; other_field c f ])
  (* containers, other objects (identity), optional ones, unions, a type parameter's value:
     as Python compares them *)
  | TList _ | TTupleOf _ | TDict _ | TSet _ | TTuple _ | TOptional _ | TUnion _ | TClass _ | TVar _ -> C.Call (C.Id "snakehead::py_eq", [ C.Id n; other_field c f ])
  | _ -> C.Bin ("==", C.Id n, other_field c f)

let other_param (c : cls) =
  let cn = cls_cpp c in
  if c.value then "const " ^ cn ^ "& " ^ other else "const " ^ cn ^ "* " ^ other

(* The __eq__ @dataclass makes, for ==: the same object, or field by field (an object first,
   so that a nan field equals itself, as CPython's identity check gives); an object of a class
   with subclasses only equals one of its own class, as CPython compares classes first. *)
let eq_method (c : cls) : C.member =
  (* a field that may be unset: tested on both objects before it is compared, as CPython's
     `self.x == other.x and ...` reads them (3.13 on; 3.12 builds two tuples first) *)
  (* (a program with threads: this one's field read once, as other_field's is) *)
  let field_eq c (f : field) =
    if c.value || not (Syntax.Threads.atomic_fields ()) || Semantic.Thread_types.own_field (TClass c) f then field_eq c f
    else
      let n = Semantic.Names.cpp f.fname in
      C.Call (C.Id (Printf.sprintf "[&](const auto& %s) { return %s; }" n (Cppgen.Emit.expr (field_eq c f))),
              [ Lexpr_values.loaded (C.Arrow (C.Id "this", n)) ]) in
  let field_eq c (f : field) =
    match (require_set c "this" f, require_set c other f) with
    | Some a, Some b -> C.Bin ("&&", C.Bin ("&&", a, b), field_eq c f)
    | _ -> field_eq c f in
  let compared = List.filter (fun (f : field) -> f.fopts.fcompare) (dc_fields c) in
  let fields = match List.map (field_eq c) compared with
    | [] -> C.Id "true"
    | e :: rest -> List.fold_left (fun acc x -> C.Bin ("&&", acc, x)) e rest in
  let root = Semantic.Types.eq_root c in
  let fields =
    if (generic_of c).subclasses <> [] || root != c then C.Bin ("&&", C.Bin ("==", C.Id "type", C.Arrow (C.Id other, "type")), fields)
    else fields in
  let body = if c.value then fields else C.Bin ("||", C.Bin ("==", C.Id "this", C.Id other), fields) in
  if root != c then
    (* overriding the eq_ of a dataclass above: it takes that class's objects, of this class
       once their classes are found equal *)
    let other_ = hidden_cpp "other_" in
    let cast = Printf.sprintf "const %s* %s = static_cast<const %s*>(%s)" (cls_cpp c) other (cls_cpp c) other_ in
    C.MFunc { comment = [ "(the __eq__ @dataclass generates)" ]; ret = "bool"; name = "eq_";
              params = [ "const " ^ cls_cpp root ^ "* " ^ other_ ]; qual = " const override"; inits = [];
              body = generated_guard c "__eq__" (C.Id "false") [ C.s (C.ExprS (C.Id cast)); C.s (C.Return (Some body)) ]; fields = []; fsrc = None; prefix = "" }
  else
    let overridden = List.exists (fun (d : cls) -> d != c && (Semantic.Types.gen_eq d || Semantic.Types.replaces_gen_eq d)) (Semantic.Types.subtree c) in
    C.MFunc { comment = [ "(the __eq__ @dataclass generates)" ]; ret = "bool"; name = "eq_";
              params = [ other_param c ]; qual = " const"; inits = []; body = generated_guard c "__eq__" (C.Id "false") [ C.s (C.Return (Some body)) ]; fields = []; fsrc = None;
              prefix = (if overridden then "virtual " else "") }

(* < <= > >= of @dataclass(order=True): the fields compared as tuples, the first that differs
   (by ==) deciding; all equal, <= and >= hold. *)
let order_methods (c : cls) : C.member list =
  let fields = List.filter (fun (f : field) -> f.fopts.fcompare) (dc_fields c) in
  List.concat_map (fun (name, op, py, on_equal) ->
      let step (f : field) =
        let n = Semantic.Names.cpp f.fname in
        let o = other_field c f in
        let differs, decides = match f.fty with
          | TClass k when k.value -> (C.Un ("!", C.Call (C.Dot (C.Id n, "eq_"), [ o ])), C.Call (C.Dot (C.Id n, name), [ o ]))
          | TClass k -> (C.Un ("!", C.Call (C.Arrow (C.Id n, "eq_"), [ eq_other k o ])), C.Call (C.Arrow (C.Id n, name), [ o ]))
          | TFloat -> (C.Un ("!", C.Call (C.Id "snakehead::item_eq", [ C.Id n; o ])), C.Bin (op, C.Id n, o))   (* (the same nan first) *)
          | _ -> (C.Bin ("!=", C.Id n, o), C.Bin (op, C.Id n, o)) in
        C.s (C.If (differs, [ C.s (C.Return (Some decides)) ], [])) in
      let same = if c.value then [] else [ C.s (C.If (C.Bin ("==", C.Id "this", C.Id other), [ C.s (C.Return (Some (C.Id on_equal))) ], [])) ] in
      [ C.MBlank;
        C.MFunc { comment = [ Printf.sprintf "(the %s @dataclass(order=True) generates)" py ]; ret = "bool"; name;
                  params = [ other_param c ]; qual = " const"; inits = [];
                  body = same @ load_fields c fields @ List.map step fields @ [ C.s (C.Return (Some (C.Id on_equal))) ]; fields = []; fsrc = None; prefix = "" } ])
    [ ("lt_", "<", "__lt__", "false"); ("le_", "<=", "__le__", "true"); ("gt_", ">", "__gt__", "false"); ("ge_", ">=", "__ge__", "true") ]

(* A ClassVar: a static constant of the struct. *)
let classvar_member (k : const) : C.member =
  let name = match k.kcls with Some c -> const_member c k.kname | None -> Semantic.Names.cpp k.kname in
  match k.kvalue.e with
  | BigInt _ ->
    let _, e, _ = lexpr_k (const_fctx ()) top_sx k.kvalue in
    C.MText (Printf.sprintf "static inline const snakehead::Int %s = %s;" name (Cppgen.Emit.expr e))
  | _ ->
  let pre, e = lexpr_const (const_fctx ()) top_sx k.kvalue in
  no_pre k.kvalue "a ClassVar's value" pre;
  let t = match k.kty with
    | TInt -> raw_int ()
    | TFloat -> "double"
    | TBool -> "bool"
    | TEnum en -> enum_cpp en
    | TFixed f -> fixed_cty f
    | _ -> internal "the ClassVar %s of type %s (Decl rejects it)" k.kname (ty_name k.kty) in
  C.MText (Printf.sprintf "static constexpr %s %s = %s;" t name (Cppgen.Emit.expr e))

(* The methods CPython generates or inherits from object (a dataclass's __repr__, __eq__ and
   ordering, object's __str__ and __format__): no line of the program is theirs, so CPython's
   traceback through them ends at their caller. Their C++ is marked in the source map (a `g`
   record, source_map), and an error reported at the caller (snakehead::detail::unset_fault_in_caller)
   passes their frames. *)
let generated_srcs : (int, unit) Hashtbl.t = Hashtbl.create 16

let generated_method (m : C.member) =
  match m with
  | C.MFunc f ->
    let id = fresh_id () in
    Hashtbl.replace generated_srcs id ();
    C.MFunc { f with fsrc = Some id }
  | x -> x

let lower_class_ ?(out_of_line = false) (m : module_) src (c : cls) : C.decl list * C.decl list =
  let comment = header_comment src ~decorators:c.decorators c.cloc @ doc_comment c.doc in
  (* a class with an __init__ has no C++ constructor: it is made in two phases (Decl.two_phase_classes),
     its __init__ the method init_; a TypedDict's is a dict's *)
  let ctor =
    if c.value then None   (* an aggregate: built with braces *)
    else if is_typeddict c then Some (Structural.td_ctor c)
    else if c.dataclass && c.two_phase && not c.dnoinit then Some (dc_init_method c)   (* a method: init_ *)
    else None
  in
  (* a script class's field zeroes itself ({}): its cell's zeroing before the constructor is
     not its value in C++ (GCC dropped a frame object's), and trace_fields reads every
     field, a pointer an __init__ that raised left unset included *)
  let fields = List.map (fun (f : field) ->
      let init = match f.fdefault with
        | Some d when c.value -> C.Eq (snd (lexpr (const_fctx ()) top_sx d))
        | _ when c.value -> C.NoInit
        (* a list, dict or set that the class's own __init__ assigns before anything can read it (Semantic.Unset): none until
           then, as {} makes an empty one, an allocation for each object. (Not where pickle makes objects without __init__.) *)
        | None when Semantic.Unset.own_init c <> None && not (Dyn_tables.pickled c) && not (List.mem f.fname (generic_of c).maybe_unset)
                    && (match f.fty with TList _ | TDict _ | TSet _ -> true | _ -> false) -> unfilled_value (field_ty f.fty)
        | _ -> C.Brace [] in
      let ty = if Semantic.Field_ranges.is_machine c f then (need "cstdint"; raw_int ()) else field_ty f.fty in
      (* (two words side by side, which some processors read and write whole: snakehead::field_align) *)
      let ty = match base_ty f.fty with
        | (TTuple _ | TUnion _ | TOptional _ | TMaybe _ | TAny | TClass { value = true; _ })
          when Syntax.Threads.atomic () && Syntax.Threads.atomic_fields () && not c.value
               && not (Semantic.Thread_types.own_field (TClass c) f) && not (String.ends_with ~suffix:"*" ty) && not (String.starts_with ~prefix:"snakehead::member<" ty) ->
          uses_tests := true;
          Printf.sprintf "SNK_FIELD(%s)" ty
        | _ -> ty in
      C.MField (ty, Semantic.Names.cpp f.fname, init)) c.fields in
  (* dynamic code's attributes set after __init__ (Dyn_tables), on the root of the chain *)
  let fields = fields @ (if Dyn_tables.carries_extras c then [ C.MField ("snakehead::Any", Dyn_tables.extras_member, C.Brace []) ] else []) in
  (* the fields that may be read before they are set (Semantic.Unset): a bit each, set where the
     field is written and tested where it is read (Lexpr_values.field_cpp) *)
  (* (a text and no field: it holds nothing to trace) *)
  let kept_hash = if Dyn_tables.keeps_hash c then [ C.MText (Printf.sprintf "snakehead::dyn::KeptHash %s{};   // its hash, once it is asked for" Dyn_tables.hash_member) ] else [] in
  (* (a field of two words makes the class 16-aligned, and a class below that has the first virtual function would put the class, and the
     header at its start, 16 bytes after its vtable pointer, where the collector knows a header at 0 or 8: so the class has a virtual
     function itself. snakehead::detail::object_offset) *)
  let vtable =
    if (generic_of c).subclasses <> [] && List.exists (function C.MField (ty, _, _) -> String.starts_with ~prefix:"SNK_FIELD(" ty | _ -> false) fields
    then [ C.MText "virtual void snk_h_vtable_() const {}   // (the header after the vtable pointer, in the classes below as here)" ] else [] in
  let set_bits =
    if c.maybe_unset = [] then []
    else begin
      need "cstdint";
      (* one u64, or an array of them past 64 fields (bit i is word i / 64's bit i % 64); zeroed
         by its own initializer ({}), not by the zeroed cell the object is built in: storage
         before a constructor runs is not the object's value in C++, and GCC (-flifetime-dse)
         drops the memset of a frame object (snakehead::stack) whose class has a constructor *)
      let words = Hir.set_words c + Hir.default_words c in
      [ C.MText (if words = 1 then "std::uint64_t fields_set_{};   // a bit for each field that may be read before it is set"
                 else if Hir.default_words c > 0 then
                   Printf.sprintf "std::uint64_t fields_set_[%d]{};   // a bit for each field that may be read before it is set, then its default bits" words
                 else Printf.sprintf "std::uint64_t fields_set_[%d]{};   // a bit for each field that may be read before it is set" words) ]
      (* a field a Protocol reads (Hir.bits_exposed): its bit, which the Protocol tests *)
      @ List.concat (List.mapi (fun i n ->
          if List.exists (fun (g, m) -> g == c && m = n) !bits_exposed then
            (* the word, the object, where its order record is and the field's place there (or
               -1), the bit, and whether a read tests it (not for a class default) *)
            let order, index = match Semantic.Unset.order_index c n with
              | Some k -> ("static_cast<std::int32_t>(reinterpret_cast<const char*>(this->fields_order_.words) - reinterpret_cast<const char*>(static_cast<const snakehead::Object*>(this)))", k)
              | None -> ("-1", 0) in
            [ C.MText (Printf.sprintf "snakehead::SetBit %s() { return {&fields_set_%s, this, %s, %d, %d, %d}; }   // read through a Protocol (item 6)"
                         (Semantic.Names.join (Semantic.Names.cpp n) "set_bit_") (if words = 1 then "" else Printf.sprintf "[%d]" (i / 64)) order index (i mod 64)
                         (if is_defaultable c n then Hir.default_words c else 0)) ]
          else []) c.maybe_unset)
    end in
  (* the class defaults its objects read where they have not set a field (Hir.defaultable): its
     C++ constructor, which runs after its bases', stores its own default and sets the default
     bit, or clears the bit where it hides its base's (a slots=True dataclass), wherever its answer
     differs from its base's (review, round 2) *)
  let defaults_ctor =
    if c.value || c.ckind <> CKPlain || is_typeddict c then []
    else begin
      let rec chain_inst (k : cls) = k :: (match k.base with Some b when not b.cbuiltin && b.chost = None -> chain_inst b | _ -> []) in
      let parent = match c.base with Some b when not b.cbuiltin && b.chost = None -> Some b | _ -> None in
      let body = List.concat_map (fun (gi : cls) ->
          let g = generic_of gi in
          List.concat_map (fun n ->
              if not (is_defaultable g n) then []
              else
                let mine = class_default_of c n in
                let above = if generic_of c == g then None else Option.bind parent (fun b -> class_default_of b n) in
                let same = match (mine, above) with Some a, Some b -> a == b | None, None -> true | _ -> false in
                if same then []
                else
                  let gn = cls_cpp gi and bit = snd (Option.get (bit_field g n)) in
                  let bits = Printf.sprintf "this->%s::fields_set_" gn in
                  match mine with
                  | Some d ->
                    [ C.s (C.ExprS (C.Bin ("=", C.Id (Printf.sprintf "this->%s::%s" gn (Semantic.Names.cpp n)), dc_default d)));
                      C.s (C.ExprS (C.Call (C.Id "snakehead::give_default", [ C.Id bits; C.Id (string_of_int bit); C.Id (string_of_int (default_words g)) ]))) ]
                  | None -> [ C.s (C.ExprS (C.Call (C.Id "snakehead::drop_default", [ C.Id bits; C.Id (string_of_int bit); C.Id (string_of_int (default_words g)) ]))) ])
            g.maybe_unset) (chain_inst c) in
      if body = [] then []
      else [ C.MBlank; C.MFunc { C.comment = [ "(the class defaults an object of this class reads where it has not set the field)" ];
                                 ret = ""; name = Semantic.Names.type_cpp ~md:c.cmod c.cname; params = []; qual = ""; inits = []; body; fields = []; fsrc = None; prefix = "" } ]
    end in
  (* the order root of its chain: the record of the order its objects' fields were first set in,
     which vars() lists them in (Semantic.Unset.order_root) *)
  let order =
    match Semantic.Unset.order_cap c with
    | 0 -> []
    | n -> [ C.MText (Printf.sprintf "snakehead::FieldOrder<%d> fields_order_;   // the order of first assignments, for vars()" n) ] in
  let classvars = List.map classvar_member c.classvars in
  (* a two-phase class's __init__ is its method init_ *)
  let methods = List.filter (fun me -> me.mname <> "__init__" || c.two_phase) c.methods in
  let members =
    (if c.value then
       C.MText "static const snakehead::Descriptor descriptor;"
       :: (if value_boxes c then [ C.MText "using value_box_ = void;   // (dynamic code holds it in a snakehead::ValueBox)" ] else [])
     else [ C.MText "static const snakehead::GcType gc_type;"; C.MText "static const snakehead::Descriptor descriptor;" ]
       @ (if Semantic.Thread_types.is_unshared c then [ C.MText "using never_shared_ = void;   // (no other thread reaches an object of it: snakehead::never_shared)" ] else []))
    @ classvars
    @ fields
    @ vtable @ kept_hash @ set_bits
    @ order
    @ Structural.extra_fields c
    @ defaults_ctor
    (* a class deriving from a host class whose __init__ it inherits: made with the host class's
       constructor (make<T>(args...)), which it takes over *)
    (* (a class between them without an __init__ of its own takes them over too, and passes them on) *)
    @ (match c.base with
        | Some b
          when (not b.cbuiltin) && (not (List.exists (fun me -> me.mname = "__init__") c.methods)) && defaults_ctor = []
               && (match find_method b "__init__" with Some { mhost = Some _; _ } -> true | _ -> false) ->
          let q = match b.chost with Some q -> q | None -> cls_cpp b in
          let last = match String.rindex_opt q ':' with Some k -> String.sub q (k + 1) (String.length q - k - 1) | None -> q in
          [ C.MText (Printf.sprintf "using %s::%s;   // the host class's constructors (its __init__)" q last) ]
        | _ -> [])
    (* the host class it derives from: the runtime asks that one, by its own names, for eq() and
       hash() (snakehead::detail::host_of), not a method of the script's that has such a name *)
    @ (match c.base with
        | Some { chost = Some q; cbuiltin = false; _ } -> [ C.MText (Printf.sprintf "using snk_host_ = %s;" q) ]
        | _ -> [])
    @ (match ctor with Some k -> [ C.MBlank; C.MFunc k ] | None -> [])
    @ (match ctor, fresh_init c with Some _, Some d when d == generic_of c -> [ C.MFunc (dc_fresh_method c) ] | _ -> [])
    @ reflects_marker c
    @ List.map generated_method
        ((if gen_repr c then [ C.MBlank; repr_method c ] else [])
         @ written_repr_override c
         @ (if Semantic.Types.replaces_gen_eq c && (Semantic.Types.eq_root (Option.get c.base)).compared then
              let root = cls_cpp (Semantic.Types.eq_root (Option.get c.base)) in
              [ C.MText (Printf.sprintf "bool eq_(const %s* %s) const override { return const_cast<%s*>(this)->eq_(const_cast<%s*>(%s)); }" root other (cls_cpp c) root other) ]
            else [])
         @ default_text_methods c
         @ default_ne_method c
         @ (if c.compared && Semantic.Types.gen_eq c && not (is_typeddict c) then [ C.MBlank; eq_method c ] else [])
         @ (if c.ordered then order_methods c else []))
    @ Structural.class_members c
    @ List.concat_map (fun me ->
        (* a method written as overloads and its forwarder: one member a line *)
        C.MBlank :: (match fst (lower_method ~out_of_line m src c me) with
            | C.MText t -> List.map (fun l -> C.MText l) (String.split_on_char '
' t)
            | mem -> [ mem ])) methods
    @ [ C.MBlank;
        trace_method ?base:(match c.base with
            | Some b when (not b.cbuiltin) && b.chost = None -> Some (cls_cpp b)
            | _ -> None)
          ?host_base:(match c.base with Some { chost = Some q; _ } -> Some q | _ -> None) fields ]
  in
  let base = match c.base with
    | Some { chost = Some q; _ } -> Some q
    (* (an ExceptionGroup is an Exception, which has no fields that a BaseException has not: Hir.is_group) *)
    | Some _ when is_base_group c -> Some "snakehead::Exception"
    | Some b when b.cbuiltin -> Some ("snakehead::" ^ b.cname)
    | Some b -> Some (cls_cpp b)
    | None -> if c.value then None else Some "snakehead::Object" in
  let base_desc = match c.base with
    | Some { chost = Some q; _ } -> "&" ^ q ^ "::descriptor"
    | Some b when b.cbuiltin -> "&snakehead::" ^ b.cname ^ "::descriptor"
    | Some b -> "&" ^ cls_cpp b ^ "::descriptor"
    | None -> "nullptr" in
  let cn = cls_cpp c in
  let head = template_head c.tparams in
  (* its own __hash__: a dict key and a set element, by it and by __eq__ (argument-dependent
     lookup finds these next to the class) *)
  let t = if c.value then "const " ^ cn ^ "&" else cn ^ "*" in
  let call o f = if c.value then o ^ "." ^ f else o ^ "->" ^ f in
  let hashing = match find_method c "__hash__" with
    | Some m when m.mcls == c ->
      need "cstdint";
      [ C.DText (Printf.sprintf "%sinline std::uint64_t hash_key(%s o) { return snakehead::hash_key(%s()); }" head t (call "o" "hash_"));
        C.DText (Printf.sprintf "%sinline bool key_equal(%s a, %s b) { return snakehead::py_eq(a, b); }" head t t) ]
    | None when c.hashed && not c.dhash ->
      (* no class of its family has a __hash__ or an __eq__: by its identity (Types.identity_root) *)
      need "cstdint";
      [ C.DText (Printf.sprintf "%sinline std::uint64_t hash_key(%s o) { return snakehead::hash_key(snakehead::Int(o == nullptr ? 0 : snakehead::identity_hash(o))); }" head t);
        C.DText (Printf.sprintf "%sinline bool key_equal(%s a, %s b) { return a == b; }" head t t);
        C.DText (Printf.sprintf "%sinline void hashes_by_identity(%s) {}" head t) ]
    | None when c.hashed && c.dhash ->
      (* the __hash__ @dataclass generates (frozen, or unsafe_hash): of the fields __eq__
         compares, which hash as CPython's tuple of them would agree *)
      need "cstdint";
      if not c.value then need "variant";   (* std::monostate *)
      let fs = List.filter hash_field (dc_fields c) in
      let args = List.map (fun (f : field) -> call "o" (Semantic.Names.cpp f.fname)) fs in
      [ C.DText "// (the __hash__ @dataclass generates)";
        C.DText (Printf.sprintf "%sinline std::uint64_t hash_key(%s o) { %s%sreturn snakehead::hash_fields(%s); }" head t
                   (if not c.value then "if (o == nullptr) return snakehead::hash_key(std::monostate{}); " else "")
                   (if Semantic.Effects.is_recursive_generated c "__hash__" then "snakehead::recursion_guard recursion_depth_; if (!recursion_depth_) return 0; " else "")
                   (String.concat ", " args));
        (* CPython's value: the table of the sets and dicts such an object is kept in probes by it *)
        C.DText (Printf.sprintf "%sinline std::int64_t tuple_hash(%s o) { %s%sreturn snakehead::detail::hash_of_fields(%s); }" head t
                   (if not c.value then "if (o == nullptr) return snakehead::detail::hash_of_none; " else "")
                   (if Semantic.Effects.is_recursive_generated c "__hash__" then "snakehead::recursion_guard recursion_depth_; if (!recursion_depth_) return 0; " else "")
                   (String.concat ", " args));
        C.DText (Printf.sprintf "%sinline bool key_equal(%s a, %s b) { return snakehead::py_eq(a, b); }" head t t) ]
    | _ -> [] in
  (* an exception class's own __str__, which the report of an uncaught exception and the
     traceback module call (SPEC.md 4.2, E3), and its __repr__, both for str(e) and repr(e) where
     only the object tells the class (Effects.exception_texts): registered with the runtime beside the
     descriptor, by a variable of internal linkage of the unit that defines the descriptor (Split
     moves it there; the call is virtual for overrides below) *)
  let exc_text what = match List.find_opt (fun (me : meth) -> me.mname = "__" ^ what ^ "__") c.methods with
    | Some me when head = "" && (not c.value) && Hir.subclass c Semantic.Exceptions.base_exc ->
      let var = String.map (fun ch -> match ch with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> ch | _ -> '_') cn |> fun v -> if String.ends_with ~suffix:"_" v then v ^ "Zu" else v in   (* (no two underscores in a row) *)
      [ C.DText (Printf.sprintf "static const bool %s_%s_registered_ = snakehead::register_exception_%s(&%s::descriptor, [](snakehead::BaseException* e) -> snakehead::str { return static_cast<%s*>(e)->%s(); });"
                   var what what cn cn (method_cpp_name me)) ]
    | _ -> [] in
  (* the same of a class whose objects the args of an exception may hold, which its text shows
     (Effects.held_classes); a dataclass's generated __repr__ too *)
  let held_text what =
    let own = match List.find_opt (fun (me : meth) -> me.mname = "__" ^ what ^ "__") c.methods with
      | Some me when List.memq (generic_of c) !Semantic.Effects.held_classes -> Some (method_cpp_name me)
      | None when what = "repr" && gen_repr c && Semantic.Effects.held_by_generated c -> Some "repr_"
      | _ -> None in
    match own with
    | Some name when head = "" && (not c.value) && not (Hir.subclass c Semantic.Exceptions.base_exc) ->
      let var = String.map (fun ch -> match ch with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> ch | _ -> '_') cn |> fun v -> if String.ends_with ~suffix:"_" v then v ^ "Zu" else v in   (* (no two underscores in a row) *)
      [ C.DText (Printf.sprintf "static const bool %s_%s_registered_ = snakehead::register_object_%s(&%s::descriptor, [](snakehead::Object* o) -> snakehead::str { return static_cast<%s*>(o)->%s(); });"
                   var what what cn cn name) ]
    | _ -> [] in
  let exc_str = exc_text "str" @ exc_text "repr" @ held_text "str" @ held_text "repr" in
  let defs = List.concat_map (fun me ->
      if out_of_line || me.mmono <> [] then snd (lower_method ~out_of_line m src c me) else []) methods in
  (* reflection's member table (step 1b), once the program reflects: before the
     descriptor, which points to it *)
  let table = Reflect_tables.class_decls c in
  let members_arg = Reflect_tables.members_arg c in
  (* a table that names a class defined after this one (a field's type), or a property's getter that gives an object of one,
     needs it whole: this class's table and descriptor come after all the classes then *)
  let after_all =
    let rec later = function
      | IClass k :: rest when k == c -> List.filter_map (function IClass k -> Some k | _ -> None) rest
      | _ :: rest -> later rest
      | [] -> [] in
    table <> [] && head = ""
    && (let after = later m.items in
        let names = List.map (fun k -> "&" ^ cls_name k ^ "::descriptor") after in
        List.exists (function C.DText t -> List.exists (fun n -> Cppgen.Split.contains t n) names | _ -> false) table
        || List.exists (fun (me : meth) -> is_user_property me && List.exists (fun (k : cls) -> List.memq k after) (classes_in_ty [] me.msig.ret)) c.methods) in
  let struct_ = C.DStruct (comment, head ^ cls_name c, base, members, Some (def_id m c.cloc)) in
  let described =
   table
   @ (if c.value then
         (* a value struct's descriptor: a constant, for type() and reflection; its values carry
            no header (N10) *)
         let md = Hir.py_module_of c in
         let rest = match members_arg with
           | Some t -> Printf.sprintf ", %s, 0, 0, nullptr, %s" (String.concat " | " ("0" :: Reflect_tables.desc_flags c)) t
           | None -> "" in
         [ C.DText (Printf.sprintf "%sconst snakehead::Descriptor %s::descriptor{\"%s\", nullptr, %s, \"%s\", snakehead::type_id(\"%s\", \"%s\"), snakehead::Kind::Value%s};"
                      head cn (exc_type_name c) (if value_boxes c then "&snakehead::ValueBox<" ^ cn ^ ">::gc_type" else "nullptr") md md c.cname rest) ]
       else
         (* a base class's finalizer (a host class's) is inherited: its resources are freed too *)
         let finalize = match c.base with
           | Some { chost = Some q; _ } -> q ^ "::gc_type.finalize"
           | Some b when not b.cbuiltin -> cls_cpp b ^ "::gc_type.finalize"
           | _ -> "nullptr" in
         (* its runtime type information: module, type id, and its ancestors (root first) as
            its display (COMPILER.md, "Runtime type information") *)
         let ancestors = List.rev (List.map desc_owner (strict_ancestors c)) in
         (* (the display of an exception group's classes, whose first is at depth 2, so that Exception, of depth 1, is one of an
            ExceptionGroup's: runtime/vm/vm.cpp makes the same) *)
         let ancestors = match ancestors with
           | root :: rest when List.exists is_base_group (c :: strict_ancestors c) ->
             root :: (if List.exists is_group (c :: strict_ancestors c) then "snakehead::Exception" else root) :: rest
           | xs -> xs in
         let display = match (ancestors, members_arg) with
           | [], None -> ""
           | [], Some t -> ", 0, nullptr, " ^ t
           | xs, t -> Printf.sprintf ", %d, snakehead::ancestors<%s>%s" (List.length xs) (String.concat ", " xs) (match t with Some t -> ", " ^ t | None -> "") in
         (* (of a NamedTuple: its fields as a tuple of Anys, for isinstance(x, tuple) of an object) *)
         let display = if not (is_namedtuple c) then display else
             (if display = "" then ", 0, nullptr, nullptr" else if members_arg = None then display ^ ", nullptr" else display)
             ^ Printf.sprintf ", &snakehead::detail::namedtuple_items<%s>" cn in
         (* its kind and flags, and where its Object part sits: `host` when it derives
            from a host class; `closed` and `complete` are not computed yet (unset: reflection
            fails rather than answer wrongly) *)
         (* `identity_eq`: == of two of its objects is `is`, as neither the class nor one above it has an __eq__ or an
            __ne__: none written (one given in the class by assignment is a method too), none that @dataclass
            generates. None comes later: a store into a class does not run in the compiled program (dyn::setattr of
            a type says so), and one into an object changes nothing of ==. Read from the classes alone, so that the
            program read back from its HIR gets the same *)
         let identity_eq =
           List.for_all (fun (k : cls) ->
               (match k.ckind with CKPlain -> true | _ -> false) && k.chost = None && not k.dataclass && not k.value
               && not (List.exists (fun (m : meth) -> m.mname = "__eq__" || m.mname = "__ne__") k.methods)) (c :: strict_ancestors c) in
         let flags =
           match (if List.exists (fun (a : cls) -> a.chost <> None) (strict_ancestors c) then [ "snakehead::DescFlags::host" ] else [])
                 @ (if identity_eq then [ "snakehead::DescFlags::identity_eq" ] else [])
                 @ Reflect_tables.desc_flags c with
           | [] -> "0"
           | fs -> String.concat " | " fs in
         let md = Hir.py_module_of c in
         let unshared = Semantic.Thread_types.is_unshared c in
         let made_by = if unshared then Some "never_shared" else if !Syntax.Threads.on && not (refers_to_nothing c) && by_words c then Some "by_words" else None in
         (* the collector's type, whose extension pointer is the descriptor (what makes the
            class visible to script code), and the descriptor, which points back to it *)
         [ C.DText (Printf.sprintf "%sconst snakehead::GcType %s::gc_type%s{sizeof(%s), %s, %s, false, 0, &%s::descriptor}%s;"
                      head cn (match made_by with Some f -> " = snakehead::" ^ f ^ "(snakehead::GcType" | None -> "") cn
                      (if refers_to_nothing c then "nullptr" else "&snakehead::trace_object<" ^ cn ^ ">") finalize cn (if made_by <> None then ")" else ""));
           C.DText (Printf.sprintf "%sconst snakehead::Descriptor %s::descriptor{\"%s\", %s, &%s::gc_type, \"%s\", snakehead::type_id(\"%s\", \"%s\"), snakehead::Kind::Class, %s, snakehead::object_offset_of<%s>%s};"
                      head cn (exc_type_name c) base_desc cn md md c.cname flags cn display) ])
   @ exc_str in
  let rest = hashing @ Structural.class_decls c in
  if after_all then (struct_ :: rest, described @ defs) else (struct_ :: described @ rest, defs)

let lower_class ?(out_of_line = false) (m : module_) src (c : cls) : C.decl list * C.decl list =
  in_fact_scope (fact_owner_class c) @@ fun () ->
  if is_protocol c then (Protocol_cpp.lower_protocol src c, []) else lower_class_ ~out_of_line m src c

(* The value of a constant's float expression, as CPython computes it on doubles; None where an int
   in it is past 2**53, which a double may not hold (a division of such ints rounds once), or the
   operation is another. *)
let rec float_value (x : expr) : float option =
  let int (y : expr) = match Semantic.Types.const_value y with
    | Some n when Int64.compare (Int64.abs n) 0x20000000000000L <= 0 && Int64.compare n Int64.min_int <> 0 -> Some (Int64.to_float n)
    | _ -> None in
  let two f a b = match a, b with
    | Some a, Some b -> let r = f a b in if Float.is_finite r then Some r else None
    | _ -> None in
  match x.e with
  | Float (v, _) -> Some v
  | ToFloat y -> int y
  | Const { kruntime = None; kvalue; kty = TFloat; _ } -> float_value kvalue
  | Neg y -> Option.map Float.neg (float_value y)
  | Arith (op, a, b) when x.ty = TFloat -> (
    let operand (y : expr) = if y.ty = TFloat then float_value y else int y in
    let a = operand a and b = operand b in
    match op with
    | Syntax.Ast.Add -> two ( +. ) a b
    | Sub -> two ( -. ) a b
    | Mult -> two ( *. ) a b
    | Div when b <> Some 0.0 -> two ( /. ) a b
    | _ -> None)
  | _ -> None

(* A constant's value with each division of ints in it computed: snakehead::truediv is no
   constexpr function. *)
let rec divided (x : expr) : expr =
  match x.e with
  | Arith (Syntax.Ast.Div, { ty = TInt | TBool; _ }, _) when float_value x <> None ->
    let v = Option.get (float_value x) in
    { x with e = Float (v, Syntax.Float_text.literal v) }
  | _ -> Semantic.Guards.map_children divided (fun b -> b) x

let lower_const (k : const) : C.decl =
  let k = { k with kvalue = divided k.kvalue } in
  match k.kvalue.e with
  | BigInt _ ->
    (* past 64 bits: each read writes the literal (Lexpr), whose data is the constant; the
       name is kept for what other modules import. A private one is not declared: MSVC does not
       define a module's inline variable that is neither exported nor used, and then misses it *)
    if Semantic.Cpp_shape.(private_in !cur_mod (Semantic.Names.cpp k.kname)) then
      C.DText (Printf.sprintf "// %s: each read writes its value" k.kname)
    else
    let _, e, _ = lexpr_k (const_fctx ()) top_sx k.kvalue in
    C.DText (Printf.sprintf "inline const snakehead::Int %s = %s;" (Semantic.Names.cpp k.kname) (Cppgen.Emit.expr e))
  | _ ->
  let pre, e = lexpr_const (const_fctx ()) top_sx k.kvalue in
  no_pre k.kvalue "a constant's value" pre;
  let t = match k.kty with
    | TInt -> raw_int ()
    | TFloat -> "double"
    | TBool -> "bool"
    | TEnum en -> enum_cpp en
    | TFixed f -> fixed_cty f
    | _ -> internal "the constant %s of type %s (Restrictions rejects it)" k.kname (ty_name k.kty)
  in
  (* what the runtime computes: no constexpr *)
  let rec computed (x : expr) = match x.e with
    | Arith ((Syntax.Ast.Div | FloorDiv | Mod | Pow), a, _) when x.ty = TFloat -> a.ty <> TFloat || (match x.e with Arith (Div, _, _) -> false | _ -> true)
    | Const { kvalue; kruntime = None; _ } -> computed (divided kvalue)
    | _ -> List.exists computed (children x) in
  C.DText (Printf.sprintf "%s %s %s = %s;" (if computed k.kvalue then "inline const" else "constexpr") t (Semantic.Names.cpp k.kname) (Cppgen.Emit.expr e))

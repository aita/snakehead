(* Functions, classes, generators and the module: one C++ module per Python
   module (specification 7.5), plus the entry point's translation unit. *)

open Hir
open Cnames
open Comments
open Lctx
open Temps
open Lexpr
open Genregions
open Lstmt
open Enum_cpp
module C = Cppgen.Cpp
module An = Analysis

(* -- per-function setup ----------------------------------------------------------- *)

(* The variables a body mentions, its handlers' included (Semantic.Cpp_shape). *)
let collect_vars = Semantic.Cpp_shape.collect_vars

(* The C++ name of a parameter a closure shares, whose cell takes the name itself. *)
let boxed_param_name (v : var) = v.cname_ ^ "_arg"

let module_names (m : module_) =
  List.concat_map (function
      | IClass c -> [ cls_name c ]
      | IFunc f -> [ func_cpp f ]
      | IConst k -> [ Semantic.Names.cpp k.kname ]
      | IEnum en -> [ enum_cpp en ]) m.items

let member_names (c : cls option) =
  match c with
  | None -> []
  | Some c ->
    let rec all c = List.map (fun f -> Semantic.Names.cpp f.fname) c.fields
                    @ List.map method_cpp_name c.methods
                    @ (match c.base with Some b -> all b | None -> []) in
    all c

let def_id (m : module_) (loc : Syntax.Ast.loc) =
  let id = fresh_id () in
  Hashtbl.replace m.stmt_locs id loc;
  id

let make_fctx ?(captured = []) (m : module_) src ~ret ~self_cls ~(params : param list) ~(body : stmt list) ~gen ~is_exit =
  let names = Hashtbl.create 32 and shadow = Hashtbl.create 8 in
  let pvars = List.map (fun p -> p.pvar) params in
  let vars = collect_vars pvars body in
  List.iter (fun v -> Hashtbl.replace var_table v.vid v) vars;
  let members = member_names self_cls in
  List.iter (fun n -> Hashtbl.replace names n ()) (module_names m @ members);
  List.iter (fun (v : var) ->
      Hashtbl.replace names v.cname_ ();
      if List.mem v.cname_ members then Hashtbl.replace shadow v.cname_ ()) vars;
  let place = An.place body ~params:(Semantic.Cpp_shape.place_params ~params body) in
  let tail_guard =
    match List.rev body with
    | ({ s = Try _ | With _; _ } as last) :: _ when An.always_returns [ last ] -> Some last.id
    | _ -> None
  in
  let fx = { m; src; ret; self_cls; names; shadow; temps = Hashtbl.create 8; place; gen; is_exit;
             need_result = false; need_returning = false; result_name = "result"; returning_name = "returning";
             tail_guard; self_via = None; frames = Hashtbl.create 4; frame_decls = ref [] } in
  let fx = { fx with result_name = fresh_plain fx "result" } in
  let fx = { fx with returning_name = fresh_plain fx "returning" } in
  (* the cells of its locals a closure shares, made first: one per call, as CPython's *)
  List.iter (fun (v : var) ->
      let is_param = List.exists (fun (p : var) -> p.vid = v.vid) pvars in
      let captured = List.exists (fun (p : var) -> p.vid = v.vid) captured in
      if v.boxed && not captured then begin
        fx.frame_decls := !(fx.frame_decls)
                          @ [ C.s (C.Decl (var_ty v, v.cname_, C.Eq (C.Call (C.Id ("snakehead::make<snakehead::Cell<" ^ cty v.vty ^ ">>"), [])))) ];
        (* a parameter a closure shares: its value, passed as <name>_arg, into the cell *)
        if is_param then begin
          let arg = C.Id (boxed_param_name v) in
          let arg = if holds_references v.vty then C.Call (C.Id "snakehead::shaded", [ arg ]) else arg in
          fx.frame_decls := !(fx.frame_decls) @ [ C.s (C.ExprS (C.Bin ("=", C.Arrow (C.Id v.cname_, "value"), arg))) ]
        end
      end)
    (List.sort (fun (a : var) b -> compare a.vid b.vid) vars);
  fx

let dummy_module = { mod_name = ""; file = ""; source = ""; doc = None; items = []; main = None;
                     host_imports = []; private_names = [];
                     stmt_locs = Hashtbl.create 1; closures = []; method_closures = []; imports = [] }

let top_sx = { in_lambda = false; loop = None; crossed = false; guard_depth = 0; in_tail = false }

(* The body with the flow variables it needs. *)
let finish_body fx (body : C.stmt list) =
  let flow =
    (if fx.need_result && fx.ret <> TNone then
       [ C.s (C.Decl (cty fx.ret, fx.result_name, (match error_value fx.ret with Some e -> C.Eq e | None -> C.NoInit))) ]
     else [])
    @ (if fx.need_returning then [ C.s (C.Decl ("bool", fx.returning_name, C.Eq (C.Id "false"))) ] else [])
  in
  let body = !(fx.frame_decls) @ flow @ renumber_temps fx body in
  if fx.ret = TNone && not fx.is_exit then drop_trailing_return body else body

(* A context for constant expressions (defaults, module constants). *)
let const_fctx () =
  { m = dummy_module; src = { lines = [||] }; ret = TNone; self_cls = None; names = Hashtbl.create 1;
    shadow = Hashtbl.create 1; temps = Hashtbl.create 1;
    place = { An.decisions = Hashtbl.create 1; raw_loops = Hashtbl.create 1 }; gen = None; is_exit = false;
    need_result = false; need_returning = false; result_name = ""; returning_name = ""; tail_guard = None;
    self_via = None; frames = Hashtbl.create 1; frame_decls = ref [] }

let default_text (p : param) =
  match p.pdefault with
  | None -> ""
  | Some { e = Local _; _ } -> ""   (* a nested function's, computed when its def ran: each call passes it *)
  | Some d ->
    let _, e = lexpr (const_fctx ()) top_sx d in
    " = " ^ Cppgen.Emit.expr e

(* A parameter; [by_value]: one the body assigns (a value struct is then copied, not const&);
   [defaults]: false on a prototype, whose definition has them. *)
let param_decl ?(q = "") ?(by_value = []) ?(defaults = true) (p : param) =
  (if List.mem p.pvar.vid by_value || p.pvar.boxed then cty ~q p.pty else param_ty ~q p.pty)
  ^ " " ^ (if p.pvar.boxed then boxed_param_name p.pvar else p.pvar.cname_) ^ (if defaults then default_text p else "")

(* A function's parameters: C++ default arguments only where every parameter after has one
   too (a keyword-only one with a default may follow *args, which has none). *)
let param_decls ?(q = "") ?(by_value = []) ?(defaults = true) (ps : param list) =
  let arr = Array.of_list ps in
  let trailing i = let r = ref true in Array.iteri (fun j (p : param) -> if j >= i && p.pdefault = None then r := false) arr; !r in
  List.mapi (fun i p -> param_decl ~q ~by_value ~defaults:(defaults && trailing i) p) ps

let assigned_params (ps : param list) (body : stmt list) =
  List.filter_map (fun p -> if An.assigns_var body p.pvar then Some p.pvar.vid else None) ps

(* -- functions -------------------------------------------------------------------- *)

(* The first statement of a function on a recursive cycle: it counts the depth and
   faults with RecursionError past the limit (specification 4.3). *)
let depth_guard fx = C.s (C.Decl ("snakehead::recursion_guard", fresh_plain fx "depth", C.NoInit))

(* `template <class T, class U> ` before a generic function *)
let template_head (tps : Syntax.Ast.type_param list) =
  match tps with
  | [] -> ""
  | tps ->
    (* a Protocol parameter's type parameter: constrained by the Protocol's concept *)
    let kind (t : Syntax.Ast.type_param) = match Hashtbl.find_opt protocol_tvars t.tname with
      | Some p -> qualify p.cmod (Protocol_cpp.concept_name p)
      | None -> "class" in
    "template <" ^ String.concat ", " (List.map (fun (t : Syntax.Ast.type_param) -> kind t ^ " " ^ Semantic.Names.cpp t.tname) tps) ^ "> "

let template_prefix (f : func) = template_head f.fast.type_params

let lower_func (m : module_) src (f : func) : C.decl =
  let fx = make_fctx m src ~ret:f.fsig.ret ~self_cls:None ~params:f.fsig.params ~body:f.body ~gen:None ~is_exit:false in
  let body = finish_body fx (lblock fx top_sx f.body) in
  let body = if Semantic.Effects.is_recursive_func f then depth_guard fx :: body else body in
  C.DFunc { comment = header_comment src ~decorators:(Option.to_list f.realtime) f.floc_ @ doc_comment f.fdoc; ret = cty f.fsig.ret;
            name = func_cpp f; params = param_decls ~by_value:(assigned_params f.fsig.params f.body) f.fsig.params;
            qual = ""; inits = [];
            body; fsrc = Some (def_id m f.floc_); prefix = template_prefix f }

(* A constrained generic function checked once per combination of its constraints (Hir.func.mono):
   the function template declared, then an explicit specialisation for each combination with its
   own body, so that calls (which name their type arguments) are as for any generic function. *)
let lower_mono (m : module_) src (f : func) : C.decl list =
  (* the recursion analysis saw the function itself, whose instances call it *)
  let depth_guard_of body = C.s (C.Decl ("snakehead::recursion_guard", "recursion_depth_", C.NoInit)) :: body in
  let decl = match lower_func m src { f with body = [] } with
    | C.DFunc d -> C.DText (d.prefix ^ Cppgen.Emit.signature { d with body = [] } ^ ";")
    | d -> d in
  let specs = List.map (fun (tys, (g : func)) ->
      g.raises <- f.raises; g.faults <- f.faults; g.unsafe <- f.unsafe;
      match lower_func m src g with
      | C.DFunc d ->
        let body = if Semantic.Effects.is_recursive_func f && not (Semantic.Effects.is_recursive_func g) then depth_guard_of d.body else d.body in
        C.DFunc { d with comment = []; body; name = func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">"; prefix = "template <> inline " }
      | d -> d) f.mono in
  decl :: List.concat_map (fun d -> [ C.DBlank; d ]) specs

(* The collector's view of a struct: each field through snakehead::trace (this->, as a field may be
   named t), the base class's fields first. *)
let trace_method ?base ?host_base (members : C.member list) =
  let fields = List.filter_map (function C.MField (_, n, _) -> Some n | _ -> None) members in
  let calls = (match base with Some b -> [ C.s (C.ExprS (C.Call (C.Id (b ^ "::trace_fields"), [ C.Id "t" ]))) ] | None -> [])
              (* a host base class's references (SPEC.md 5.2 B3): its trace_fields, generated by
                 snakehead stubgen, when it has one *)
              @ (match host_base with
                  | Some q -> [ C.s (C.ExprS (C.Call (C.Id ("snakehead::trace_base<" ^ q ^ ">"), [ C.Id "this"; C.Id "t" ]))) ]
                  | None -> [])
              @ List.map (fun n -> C.s (C.ExprS (C.Call (C.Id "snakehead::trace", [ C.Id "t"; C.Id ("this->" ^ n) ])))) fields in
  C.MFunc { C.comment = []; ret = "void"; name = "trace_fields"; params = [ (if calls = [] then "snakehead::Tracer&" else "snakehead::Tracer& t") ];
            qual = " const"; inits = []; body = calls; fsrc = None; prefix = "" }

(* A closure: a struct of the captured values, whose operator() is the body. The captures
   are read only, so copying them when the closure is made reads what CPython reads when it
   runs. Made into a snakehead::fn (a heap object holding the struct) where it is stored. *)
let lower_closure ?(out_of_line = false) (m : module_) src (f : func) : C.decl * C.decl list =
  let as_params = List.map (fun (v : var) -> { pname = v.vname; pty = v.vty; pdefault = None; pvar = v; pkind = Positional }) f.captures in
  let fx = make_fctx ~captured:f.captures m src ~ret:f.fsig.ret ~self_cls:f.captures_self ~params:(f.fsig.params @ as_params) ~body:f.body ~gen:None ~is_exit:false in
  (* in a method: self is the field self_ *)
  let fx = if f.captures_self <> None then { fx with self_via = Some "self_" } else fx in
  let body = finish_body fx (lblock fx top_sx f.body) in
  let name = closure_struct f in
  (* in a generic function: a template of its type parameters *)
  let struct_name = template_prefix f ^ name in
  let params = param_decls ~by_value:(assigned_params f.fsig.params f.body) f.fsig.params in
  let call = { C.comment = []; ret = cty f.fsig.ret; name = "operator()"; params;
               qual = ""; inits = []; body; fsrc = Some (def_id m f.floc_); prefix = "" } in
  let self_field = match f.captures_self with
    | Some c -> [ C.MField ((if c.value then cls_cpp c else cls_cpp c ^ "*"), "self_", C.NoInit) ]
    | None -> [] in
  let fields = self_field @ List.map (fun (v : var) -> C.MField (var_ty v, v.cname_, C.NoInit)) f.captures in
  (* in a method, the class and the closure need each other: operator() is defined after
     the class *)
  if out_of_line then
    (* in a generic method: a struct template, its operator() defined after the class *)
    (C.DStruct (header_comment src ~decorators:[] f.floc_, struct_name, None,
                fields @ [ C.MText (Printf.sprintf "%s operator()(%s);" (cty f.fsig.ret) (String.concat ", " params)); trace_method fields ],
                Some (def_id m f.floc_)),
     [ C.DFunc { call with name = name ^ template_args f.fast.type_params ^ "::operator()"; prefix = template_prefix f;
                           comment = header_comment src ~decorators:[] f.floc_ } ])
  else (C.DStruct (header_comment src ~decorators:[] f.floc_, struct_name, None, fields @ [ C.MFunc call; C.MBlank; trace_method fields ],
                   Some (def_id m f.floc_)), [])

(* A generator: a heap object whose next() is a switch-based state machine. *)
let lower_generator ?(deferred = false) (m : module_) src (f : func) : C.decl list * C.decl list =
  let elt = Option.get f.generator in
  let closes = gen_closes f in
  let base_y, base_s, base_r = match f.fsig.ret with
    | TGen (y, s, r) -> (y, s, r)
    | TCoro t -> (elt, TNone, t)
    | _ -> (elt, TNone, TNone) in
  let base = Printf.sprintf "snakehead::Generator<%s, %s, %s>" (targ base_y) (targ base_s) (targ base_r) in
  let shared = { regions = 0; members = []; closes; sends = base_s <> TNone; elt_ty = targ elt; send_ty = base_s } in
  let g = { next_state = 0; state_var = "state"; exit_value = "-1"; top = true; shared } in
  let fx = make_fctx m src ~ret:TNone ~self_cls:None ~params:f.fsig.params ~body:f.body ~gen:(Some g) ~is_exit:false in
  let fx = { fx with tail_guard = None } in
  let body = lblock fx top_sx f.body in
  (* the cells of the locals a closure shares: made when the generator starts *)
  let cells = List.map (fun (x : C.stmt) -> match x.st with
      | C.Decl (_, n, C.Eq e) -> { x with st = C.ExprS (C.Bin ("=", C.Id n, e)) }
      | _ -> internal "%s: a frame declaration in a generator" f.name) !(fx.frame_decls) in
  let body = cells @ body in
  (* temporaries become fields too: next() resumes by jumping into the middle of
     its body, past where they would be declared *)
  let temps = ref [] in
  let rec hoist (xs : C.stmt list) : C.stmt list =
    List.concat_map (fun (x : C.stmt) ->
        let sub = hoist in
        match x.st with
        | C.Decl (t, n, init) ->
          temps := !temps @ [ C.MField (t, n, C.NoInit) ];
          (match init with
           | C.NoInit -> []
           | C.Eq e -> [ { x with st = C.ExprS (C.Bin ("=", C.Id n, e)) } ]
           | C.Brace es -> [ { x with st = C.ExprS (C.Bin ("=", C.Id n, C.Braced (Some t, es))) } ])
        | C.If (c, a, b) -> [ { x with st = C.If (c, sub a, sub b) } ]
        | C.While (c, a) -> [ { x with st = C.While (c, sub a) } ]
        | C.For (h, a) -> [ { x with st = C.For (h, sub a) } ]
        | C.ForEach (t, n, r, a) -> [ { x with st = C.ForEach (t, n, r, sub a) } ]
        | C.Block a -> sub a
        | C.Switch (c, a) -> [ { x with st = C.Switch (c, sub a) } ]
        | _ -> [ x ]) xs
  in
  let body = hoist body in
  (* the regions' members, by region: their bodies are machines too, which need the same
     treatment *)
  let extra = List.stable_sort (fun (a, _, _) (b, _, _) -> compare a b) shared.members
              |> List.map (fun (_, mem, machine) ->
                  match mem with
                  | C.MFunc fn when machine -> C.MFunc { fn with body = hoist fn.body }
                  | mem -> mem) in
  let extra_fields = List.filter (function C.MField _ -> true | _ -> false) extra in
  let extra_funcs = List.concat_map (function C.MField _ -> [] | mem -> [ C.MBlank; mem ]) extra in
  let pvars = List.map (fun p -> p.pvar) f.fsig.params in
  let locals = List.filter (fun v -> not (List.exists (fun (p : var) -> p.vid = v.vid) pvars)) (collect_vars [] f.body) in
  let locals = List.sort (fun (a : var) b -> compare a.vid b.vid) locals in
  let gname = func_cpp f in
  (* a generic generator: a class template of its type parameters *)
  let head = template_prefix f in
  let gtype = match f.fast.type_params with
    | [] -> gname
    | tps -> gname ^ "<" ^ String.concat ", " (List.map (fun (t : Syntax.Ast.type_param) -> Semantic.Names.cpp t.tname) tps) ^ ">" in
  (match Semantic.Cpp_shape.generator_member_clash f with
   | Some v -> internal "the local %s of generator %s is named as a member of its struct (Restrictions rejects it)" v.vname f.name
   | None -> ());
  let fields =
    List.map (fun (p : param) -> C.MField (cty p.pty, p.pvar.cname_, C.NoInit)) f.fsig.params
    @ List.map (fun (v : var) ->
        if v.raw then C.MField ("std::int64_t", v.cname_, C.Eq (C.Id "0"))
        else C.MField (var_ty v, v.cname_, C.NoInit)) locals
    @ !temps
    @ (if fx.need_returning then [ C.MField ("bool", fx.returning_name, C.Eq (C.Id "false")) ] else [])
  in
  (* the collector traces a generator from when it is made, and its cell is not cleared:
     a pointer field holds null until the body assigns it *)
  let null_init = List.map (function
      | C.MField (t, n, C.NoInit) when String.ends_with ~suffix:"*" t -> C.MField (t, n, C.Eq (C.Id "nullptr"))
      | mem -> mem) in
  let fields = null_init fields and extra_fields = null_init extra_fields in
  let ctor = { C.comment = []; ret = ""; name = gname; params = param_decls f.fsig.params;
               qual = ""; inits = List.map (fun (p : param) -> (p.pvar.cname_, C.Id p.pvar.cname_)) f.fsig.params;
               body = []; fsrc = None; prefix = (if List.length f.fsig.params = 1 then "explicit " else "") } in
  (* a generator is finished while it runs: a fault leaves it so, and close() then does
     nothing; a generator on a cycle of calls counts its depth (its next() calls the inner
     one's) *)
  let start =
    (if Semantic.Effects.is_recursive_func f then [ depth_guard fx ] else [])
    @ [ C.s (C.Decl ("const int", "resume", C.Eq (C.Id "state")));
        C.s (C.ExprS (C.Bin ("=", C.Id "state", C.Id "-1"))) ] in
  let next = { C.comment = [ "The next value into `out`, or false when the generator is finished.";
                             "It is marked finished while it runs: a fault leaves it so." ];
               ret = "bool"; name = "next"; params = [ targ elt ^ "& out" ]; qual = " override"; inits = [];
               body = start @ [ C.s (C.Switch (C.Id "resume", C.s (C.Case "case 0:") :: body));
                                C.s (C.ExprS (C.Bin ("=", C.Id "state", C.Id "-1")));
                                C.s (C.Return (Some (C.Id "false"))) ];
               fsrc = None; prefix = "" } in
  let comment = header_comment src ~decorators:(Option.to_list f.realtime) f.floc_ @ doc_comment f.fdoc
                @ [ (match f.fsig.ret with
                    | TCoro _ -> "A coroutine: a state machine on the heap, which yields what it waits on; `state` says where next() resumes."
                    | _ -> "A generator: a state machine on the heap; `state` says where next() resumes.") ] in
  let funcs = extra_funcs @ [ C.MBlank; C.MFunc next ] @ [ C.MBlank; trace_method ~base (fields @ extra_fields) ] in
  (* a generator that makes one defined after it (generators that make each other): its member
     functions are declared here and defined after the last generator *)
  let funcs, defs =
    if not deferred then (funcs, [])
    else
      List.fold_right (fun mem (ms, ds) ->
          match mem with
          | C.MFunc fn ->
            let qual = if fn.qual = " override" then "" else fn.qual in
            (C.MText (Printf.sprintf "%s %s(%s)%s;" fn.ret fn.name (String.concat ", " fn.params) fn.qual) :: ms,
             C.DBlank :: C.DFunc { fn with name = gtype ^ "::" ^ fn.name; qual; prefix = head ^ fn.prefix } :: ds)
          | C.MBlank -> (ms, ds)
          | mem -> (mem :: ms, ds)) funcs ([], []) in
  ([ C.DStruct (comment, head ^ gname ^ " final", Some base,
               (C.MText "static const snakehead::GcType gc_type;"
                :: C.MText "static const snakehead::Descriptor descriptor;"
                :: (if head = "" then [] else
                      (* the members of a dependent base are named through it *)
                      List.map (fun n -> C.MText (Printf.sprintf "using %s::%s;" base n)) [ "state"; "sent"; "returned" ])
                @ fields @ extra_fields)
               @ [ C.MBlank; C.MFunc ctor ]
               @ (if deferred then C.MBlank :: funcs else funcs),
               Some (def_id m f.floc_));
    (* rescan: a generator's fields change without the write barrier, so a mark traces it again
       at its end *)
    C.DText (Printf.sprintf "%sconst snakehead::GcType %s::gc_type{sizeof(%s), &snakehead::trace_object<%s>, nullptr, true, 0, &%s::descriptor};"
               head gtype gtype gtype gtype);
    C.DText (Printf.sprintf "%sconst snakehead::Descriptor %s::descriptor{\"%s\", nullptr, &%s::gc_type, nullptr, 0, snakehead::Kind::Class, 0, snakehead::object_offset_of<%s>};"
               head gtype f.name gtype gtype) ], defs)

(* -- classes ---------------------------------------------------------------------- *)

(* A constructor with member initialisers: Semantic.Cpp_shape, which the restrictions read too
   (a member initialiser, or a base initialiser's argument, cannot have statements before it). *)
let constant_init = Semantic.Cpp_shape.constant_init
let reads_self = Semantic.Cpp_shape.reads_self
let checked_in_place = Semantic.Cpp_shape.checked_in_place

let no_pre (x : expr) what pre =
  if pre <> [] then internal "line %d: statements before %s (Restrictions rejects them)" x.loc.line what

let init_of fx (x : expr) : C.init =
  let pre, init = lvalue_init fx top_sx x ~decl:true in
  no_pre x "a member initialiser" pre;
  init

(* A method overriding a host class's virtual function. *)
let overrides_host (c : cls) (me : meth) =
  match Option.bind c.base (fun b -> find_method b me.mname) with
  | Some bm -> bm.mvirtual
  | None -> false

let lower_method ?(out_of_line = false) (m : module_) src (c : cls) (me : meth) : C.member * C.decl list =
  let is_exit = me.mname = "__exit__" in
  let fx = make_fctx m src ~ret:me.msig.ret ~self_cls:(Some c) ~params:me.msig.params ~body:me.mbody ~gen:None ~is_exit in
  let body = finish_body fx (lblock fx top_sx me.mbody) in
  let body = if Semantic.Effects.is_recursive_meth me then depth_guard fx :: body else body in
  let used = collect_vars [] me.mbody in
  let is_used (p : param) = List.exists (fun (v : var) -> v.vid = p.pvar.vid) used in
  let params, ret =
    if is_exit then begin
      match me.msig.params with
      | [ et; exc; tb ] ->
        if is_used et || is_used tb then internal "line %d: __exit__ uses exc_type or tb (Restrictions rejects it)" me.mloc.line;
        ([ "snakehead::BaseException*" ^ if is_used exc then " " ^ exc.pvar.cname_ else "" ], "bool")
      | _ -> internal "line %d: __exit__ without (exc_type, exc, tb) (Restrictions rejects it)" me.mloc.line
    end else (param_decls ~by_value:(assigned_params me.msig.params me.mbody) me.msig.params, cty me.msig.ret)
  in
  let params_def =
    if is_exit then params
    else param_decls ~by_value:(assigned_params me.msig.params me.mbody) ~defaults:false me.msig.params in
  let body =
    if is_exit && me.msig.ret = TNone then body @ [ C.s (C.Return (Some (C.Id "false"))) ] else body in
  let f = { C.comment = header_comment src ~decorators:(Option.to_list me.mrealtime) me.mloc @ doc_comment me.mdoc; ret; name = method_cpp_name me;
             params; qual = (if c.value then " const" else if overrides_host c me then " override" else ""); inits = []; body;
             fsrc = Some (def_id m me.mloc);
             prefix = template_head me.mast.type_params
                      ^ (if me.mvirtual && c.chost = None && not (overrides_host c me) then "virtual " else "") } in
  if not out_of_line then (C.MFunc f, [])
  else
    (* declared in the struct, defined after every class (it uses one defined later) *)
    (C.MText (Printf.sprintf "%s%s %s(%s)%s;" f.prefix ret f.name (String.concat ", " params) f.qual),
     [ C.DBlank;
       C.DFunc { f with name = cls_cpp c ^ "::" ^ f.name; params = params_def;
                        prefix = template_head c.tparams ^ template_head me.mast.type_params;
                        qual = (if c.value then " const" else "") } ])

(* -- dataclasses ------------------------------------------------------------------ *)

(* The nearest dataclass above [c] (through ordinary classes, which have no __init__ then):
   its fields come first in [c]'s. *)
let dc_base (c : cls) =
  let rec up = function
    | Some b when b.cbuiltin || b.chost <> None -> None
    | Some b when b.dataclass -> Some b
    | Some b -> up b.base
    | None -> None in
  up c.base

(* The C++ members of [c] and of the classes above it, the topmost first. *)
let rec chain_members (c : cls) =
  (match c.base with Some b when (not b.cbuiltin) && b.chost = None -> chain_members b | _ -> []) @ c.fields

(* Whether a dataclass derives from [c] (through ordinary classes) and takes [c]'s fields. *)
let has_dc_child (c : cls) =
  let rec below (k : cls) =
    (k.dataclass && (match dc_base k with Some b -> b == c | None -> false)) || ((not k.dataclass) && List.exists below k.subclasses) in
  List.exists below c.subclasses

(* Whether the constructor of dataclass [c] takes every member, in order, and does nothing else:
   a dataclass deriving from it calls it for its base. *)
let fields_only_ctor (c : cls) =
  find_method c "__post_init__" = None
  && List.map (fun (f : field) -> f.fname) (Semantic.Decl.dc_init_fields c) = List.map (fun (f : field) -> f.fname) (chain_members c)

(* A dataclass a dataclass derives from, whose constructor does more than set the fields: it
   gets a second one that only sets them (tagged snakehead::fields_init). *)
let needs_fields_ctor (c : cls) =
  c.dataclass && (not c.value) && (not c.two_phase) && has_dc_child c && not (fields_only_ctor c)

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

(* The base initialiser of a dataclass deriving from dataclass [b] through its direct base
   [direct]: every member of [b] and above, from [value]. *)
let dc_base_init (direct : cls) (b : cls) value =
  let vals = List.map (fun (f : field) -> value f.fname) (chain_members b) in
  let tag = if needs_fields_ctor b then [ C.Id "snakehead::fields_init" ] else [] in
  (cls_cpp direct, C.Id (String.concat ", " (List.map Cppgen.Emit.expr (tag @ vals))))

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
           default_text { pname = f.fname; pty = f.fty; pdefault = f.fdefault; pvar = Semantic.Check.new_var f.fname f.fty; pkind = Positional }
         else "")) fields

(* __post_init__(InitVars...), which the generated __init__ calls last *)
let post_init_call (c : cls) =
  match find_method c "__post_init__" with
  | Some _ ->
    let initvars = List.filter (fun (f : field) -> f.fopts.finitvar) (generic_of c).dfields in
    [ C.s (C.ExprS (C.Call (C.Id "post_init_", List.map (fun (f : field) -> C.Id (Semantic.Names.cpp f.fname)) initvars))) ]
  | None -> []

(* The constructor a dataclass generates: its __init__ (fields set, then __post_init__). *)
let dc_ctor (c : cls) =
  let base = match (dc_base c, c.base) with
    | Some b, Some direct -> [ dc_base_init direct b (dc_value c) ]
    | _ -> [] in
  let nparams = List.length (Semantic.Decl.dc_init_fields c) in
  { C.comment = []; ret = ""; name = cls_name c; params = dc_params c; qual = "";
    inits = base @ List.map (fun (f : field) -> (Semantic.Names.cpp f.fname, dc_value c f.fname)) c.fields;
    body = post_init_call c; fsrc = None; prefix = (if nparams = 1 then "explicit " else "") }

(* The constructor that only sets the members, for a dataclass deriving from it. *)
let dc_fields_ctor (c : cls) =
  let base = match (dc_base c, c.base) with
    | Some b, Some direct -> [ dc_base_init direct b (fun n -> C.Id (Semantic.Names.cpp n)) ]
    | _ -> [] in
  { C.comment = [ "(the fields alone: what a dataclass deriving from it sets)" ]; ret = ""; name = cls_name c;
    params = "snakehead::fields_init_t" :: List.map (fun (f : field) -> param_ty f.fty ^ " " ^ Semantic.Names.cpp f.fname) (chain_members c);
    qual = ""; inits = base @ List.map (fun (f : field) -> let n = Semantic.Names.cpp f.fname in (n, C.Id n)) c.fields;
    body = []; fsrc = None; prefix = "" }

(* The __init__ of a dataclass whose __post_init__ may raise, as init_ (made in two phases):
   every member set (its bases' too, which are made in two phases as well), then
   __post_init__. *)
let dc_init_method (c : cls) =
  let set (f : field) =
    let n = Semantic.Names.cpp f.fname in
    let v = dc_value c f.fname in
    let v = if (not (is_member_field f.fty)) && holds_references f.fty then C.Call (C.Id "snakehead::shaded", [ v ]) else v in
    C.s (C.ExprS (C.Bin ("=", C.Arrow (C.Id "this", n), v))) in
  { C.comment = [ "(the __init__ @dataclass generates; __post_init__ may raise: made in two phases)" ]; ret = "void"; name = "init_";
    params = dc_params c; qual = ""; inits = []; body = List.map set (chain_members c) @ post_init_call c; fsrc = None; prefix = "" }

(* Whether [c] generates its repr_, and whether a class above it does (its repr_ overrides it).
   A TypedDict's is a dict's (Structural.td_repr). *)
let gen_repr (c : cls) = c.dataclass && c.drepr && c.printed && find_method c "__repr__" = None && not (is_typeddict c)

let rec repr_above (c : cls) = match c.base with Some b -> gen_repr b || repr_above b | None -> false

let repr_method (c : cls) : C.member =
  let fields = List.filter (fun (f : field) -> f.fopts.frepr) (dc_fields c) in
  (* the object's own class's name, as CPython's __qualname__, where a subclass may inherit it *)
  let named = (generic_of c).subclasses <> [] in
  let parts = List.concat (List.mapi (fun i (f : field) ->
      let v = C.Id (Semantic.Names.cpp f.fname) in
      let label = (if i = 0 then "(" else ", ") ^ f.fname ^ "=" in
      [ (if i = 0 && named then C.Id (c_string label) else C.Id (c_string ((if i = 0 then c.cname else "") ^ label)));
        (match base_ty f.fty with
         | TStr -> C.Call (C.Id "snakehead::repr", [ v ])
         | TEnum _ -> C.Call (C.Id "repr_text", [ v ])   (* <Color.RED: 1>, next to the enum *)
         (* an object field: its repr_ called here (inside a member, the runtime's to_text
            for objects is not chosen with modules) *)
         | TClass k when k.value -> C.Call (C.Dot (v, "repr_"), [])
         | TClass _ -> C.Call (C.Arrow (v, "repr_"), [])
         | TOptional (TClass _) -> C.Cond (v, C.Call (C.Arrow (v, "repr_"), []), C.Call (C.Id "snakehead::str", [ C.Id "\"None\"" ]))
         (* a type parameter's: whatever the instance's type is (an Enum's next to it) *)
         | TVar _ -> C.Call (C.Id "repr_text", [ v ])
         | TFixed U64 -> C.Call (C.Id "snakehead::widen_u64", [ v ])
         | TFixed U32 -> C.Call (C.Id "static_cast<std::int64_t>", [ v ])
         | _ -> v) ]) fields) in
  let using = if List.exists (fun (f : field) -> match f.fty with TVar _ -> true | _ -> false) fields
    then [ C.s (C.ExprS (C.Id "using snakehead::repr_text")) ] else [] in
  let parts = match fields with
    | [] -> [ C.Id (c_string (if named then "()" else c.cname ^ "()")) ]
    | _ -> parts @ [ C.Id (c_string ")") ] in
  (* __qualname__: the descriptor's name without the module that names a class of an imported
     module (snakehead::type_short_name) *)
  let parts = if named then C.Call (C.Id "snakehead::type_short_name", [ C.Id "type" ]) :: parts else parts in
  let prefix = if repr_above c then "" else if named then "virtual " else "" in
  C.MFunc { comment = [ "(the __repr__ @dataclass generates)" ]; ret = "snakehead::str"; name = "repr_"; params = [];
            qual = (if repr_above c then " const override" else " const"); inits = [];
            body = using @ [ C.s (C.Return (Some (C.Call (C.Id "snakehead::format", parts)))) ];
            fsrc = None; prefix }

(* A field of [c] as `other` holds it. *)
let other_field (c : cls) n = if c.value then C.Dot (C.Id "other", n) else C.Arrow (C.Id "other", n)

(* == between two values of a field, as CPython's tuple of fields compares them *)
let field_eq (c : cls) (f : field) =
  let n = Semantic.Names.cpp f.fname in
  match f.fty with
  | TClass k when k.value -> C.Call (C.Dot (C.Id n, "eq_"), [ other_field c n ])
  | TClass k when (k.dataclass && k.deq) || find_method k "__eq__" <> None -> C.Call (C.Arrow (C.Id n, "eq_"), [ other_field c n ])
  (* containers, other objects (identity), optional ones, unions, a type parameter's value:
     as Python compares them *)
  | TList _ | TTupleOf _ | TDict _ | TSet _ | TTuple _ | TOptional _ | TUnion _ | TClass _ | TVar _ -> C.Call (C.Id "snakehead::py_eq", [ C.Id n; other_field c n ])
  | _ -> C.Bin ("==", C.Id n, other_field c n)

let other_param (c : cls) =
  let cn = cls_cpp c in
  if c.value then "const " ^ cn ^ "& other" else "const " ^ cn ^ "* other"

(* The __eq__ @dataclass makes, for ==: the same object, or field by field (an object first,
   so that a nan field equals itself, as CPython's identity check gives); an object of a class
   with subclasses only equals one of its own class, as CPython compares classes first. *)
let eq_method (c : cls) : C.member =
  let fields = match List.map (field_eq c) (List.filter (fun (f : field) -> f.fopts.fcompare) (dc_fields c)) with
    | [] -> C.Id "true"
    | e :: rest -> List.fold_left (fun acc x -> C.Bin ("&&", acc, x)) e rest in
  let root = Semantic.Types.eq_root c in
  let fields =
    if (generic_of c).subclasses <> [] || root != c then C.Bin ("&&", C.Bin ("==", C.Id "type", C.Arrow (C.Id "other", "type")), fields)
    else fields in
  let body = if c.value then fields else C.Bin ("||", C.Bin ("==", C.Id "this", C.Id "other"), fields) in
  if root != c then
    (* overriding the eq_ of a dataclass above: it takes that class's objects, of this class
       once their classes are found equal *)
    let cast = Printf.sprintf "const %s* other = static_cast<const %s*>(other_)" (cls_cpp c) (cls_cpp c) in
    C.MFunc { comment = [ "(the __eq__ @dataclass generates)" ]; ret = "bool"; name = "eq_";
              params = [ "const " ^ cls_cpp root ^ "* other_" ]; qual = " const override"; inits = [];
              body = [ C.s (C.ExprS (C.Id cast)); C.s (C.Return (Some body)) ]; fsrc = None; prefix = "" }
  else
    let overridden = List.exists (fun (d : cls) -> d != c && Semantic.Types.gen_eq d) (Semantic.Types.subtree c) in
    C.MFunc { comment = [ "(the __eq__ @dataclass generates)" ]; ret = "bool"; name = "eq_";
              params = [ other_param c ]; qual = " const"; inits = []; body = [ C.s (C.Return (Some body)) ]; fsrc = None;
              prefix = (if overridden then "virtual " else "") }

(* < <= > >= of @dataclass(order=True): the fields compared as tuples, the first that differs
   (by ==) deciding; all equal, <= and >= hold. *)
let order_methods (c : cls) : C.member list =
  let fields = List.filter (fun (f : field) -> f.fopts.fcompare) (dc_fields c) in
  List.concat_map (fun (name, op, py, on_equal) ->
      let step (f : field) =
        let n = Semantic.Names.cpp f.fname in
        let o = other_field c n in
        let differs, decides = match f.fty with
          | TClass k when k.value -> (C.Un ("!", C.Call (C.Dot (C.Id n, "eq_"), [ o ])), C.Call (C.Dot (C.Id n, name), [ o ]))
          | TClass _ -> (C.Un ("!", C.Call (C.Arrow (C.Id n, "eq_"), [ o ])), C.Call (C.Arrow (C.Id n, name), [ o ]))
          | _ -> (C.Bin ("!=", C.Id n, o), C.Bin (op, C.Id n, o)) in
        C.s (C.If (differs, [ C.s (C.Return (Some decides)) ], [])) in
      let same = if c.value then [] else [ C.s (C.If (C.Bin ("==", C.Id "this", C.Id "other"), [ C.s (C.Return (Some (C.Id on_equal))) ], [])) ] in
      [ C.MBlank;
        C.MFunc { comment = [ Printf.sprintf "(the %s @dataclass(order=True) generates)" py ]; ret = "bool"; name;
                  params = [ other_param c ]; qual = " const"; inits = [];
                  body = same @ List.map step fields @ [ C.s (C.Return (Some (C.Id on_equal))) ]; fsrc = None; prefix = "" } ])
    [ ("lt_", "<", "__lt__", "false"); ("le_", "<=", "__le__", "true"); ("gt_", ">", "__gt__", "false"); ("ge_", ">=", "__ge__", "true") ]

(* A ClassVar: a static constant of the struct. *)
let classvar_member (k : const) : C.member =
  let pre, e = lexpr (const_fctx ()) top_sx k.kvalue in
  no_pre k.kvalue "a ClassVar's value" pre;
  let t = match k.kty with
    | TInt -> need "cstdint"; "std::int64_t"
    | TFloat -> "double"
    | TBool -> "bool"
    | TEnum en -> enum_cpp en
    | TFixed f -> fixed_cty f
    | _ -> internal "the ClassVar %s of type %s (Decl rejects it)" k.kname (ty_name k.kty) in
  C.MText (Printf.sprintf "static constexpr %s %s = %s;" t (Semantic.Names.cpp k.kname) (Cppgen.Emit.expr e))

let rec lower_class ?(out_of_line = false) ?(ctor_out_of_line = false) (m : module_) src (c : cls) : C.decl list * C.decl list =
  if is_protocol c then (Protocol_cpp.lower_protocol src c, []) else lower_class_ ~out_of_line ~ctor_out_of_line m src c

and lower_class_ ?(out_of_line = false) ?(ctor_out_of_line = false) (m : module_) src (c : cls) : C.decl list * C.decl list =
  let comment = header_comment src ~decorators:c.decorators c.cloc @ doc_comment c.doc in
  let field_inits = Hashtbl.create 8 in
  (* an __init__'s parameters without their defaults, for a constructor defined out of line *)
  let ctor_params_def = ref [] in
  let ctor =
    if c.value then None   (* an aggregate: built with braces *)
    else if is_typeddict c then Some (Structural.td_ctor c)
    else if c.dataclass && c.two_phase then None   (* init_, below *)
    else if c.dataclass then Some (dc_ctor c)
    else
      (* an __init__ of its own, unless the class is made in two phases (init_, a method) *)
      match Semantic.Cpp_shape.ctor_init c with
      | Some init ->
        let fx = make_fctx m src ~ret:TNone ~self_cls:(Some c) ~params:init.msig.params ~body:init.mbody ~gen:None ~is_exit:false in
        (* an __init__ that can raise made the class two-phase (Effects.run): not here *)
        let simple = Semantic.Cpp_shape.simple_init c init in
        (* super().__init__(args): the base initialiser, before the fields; its arguments are
           the parameters' values, as nothing else of the object exists yet *)
        let base_init = Option.map (fun ((bm : meth), xs) ->
            let args = List.map (fun (x : expr) ->
                if reads_self x || An.has_raising_call x || checked_in_place x then
                  internal "line %d: a base initialiser's argument that uses self or can raise (Restrictions rejects it)" x.loc.line;
                let pre, ce = lexpr fx top_sx x in
                no_pre x "a base initialiser's argument" pre;
                Cppgen.Emit.expr ce) xs in
            (cls_cpp bm.mcls, C.Id (String.concat ", " args))) (Semantic.Cpp_shape.base_init init) in
        ctor_params_def := List.map (param_decl ~defaults:false) init.msig.params;
        let inits = ref (Option.to_list base_init) and body = ref [] in
        if simple then
          List.iter (fun (s : stmt) ->
              match s.s with
              | SetField ({ e = Self; _ }, _, f, x) ->
                if constant_init x then Hashtbl.replace field_inits f.fname (init_of fx x)
                else begin
                  let pre, ce = lexpr fx top_sx x in
                  no_pre x "a member initialiser" pre;
                  inits := !inits @ [ (Semantic.Names.cpp f.fname, ce) ]
                end
              | _ -> ()) init.mbody
        else body := finish_body fx (lblock fx top_sx init.mbody);
        (* no parameters and every field in a default member initialiser: the implicit constructor does *)
        if init.msig.params = [] && !inits = [] && !body = [] then None
        else
          Some { C.comment = (if simple then [] else header_comment src ~decorators:[] init.mloc); ret = ""; name = cls_name c;
                 params = param_decls init.msig.params; qual = ""; inits = !inits; body = !body;
                 fsrc = Some (def_id m init.mloc); prefix = (if List.length init.msig.params = 1 then "explicit " else "") }
      | _ -> None
  in
  let fields = List.map (fun (f : field) ->
      let init = match Hashtbl.find_opt field_inits f.fname with
        | Some i -> i
        | None -> (match f.fdefault with
            | Some d when c.value -> C.Eq (snd (lexpr (const_fctx ()) top_sx d))
            | _ -> C.NoInit) in
      C.MField (field_ty f.fty, Semantic.Names.cpp f.fname, init)) c.fields in
  let classvars = List.map classvar_member c.classvars in
  (* a two-phase class's __init__ is its method init_ *)
  let methods = List.filter (fun me -> me.mname <> "__init__" || c.two_phase) c.methods in
  let ctor = match ctor with
    | None when c.two_phase && c.dataclass ->
      (* a dataclass whose __post_init__ may raise: init_ sets the fields, then calls it *)
      Some (dc_init_method c)
    | k -> k in
  (* a constructor that names a class or a generator defined later: declared in the struct,
     defined with the out-of-line methods, after them *)
  let ctor, ctor_def = match ctor with
    | Some k when ctor_out_of_line && k.ret = "" ->
      (Some k,
       [ C.DBlank;
         C.DFunc { k with name = cls_cpp c ^ "::" ^ k.name; params = !ctor_params_def; prefix = template_head c.tparams } ])
    | k -> (k, []) in
  let members =
    (if c.value then [ C.MText "static const snakehead::Descriptor descriptor;" ]
     else [ C.MText "static const snakehead::GcType gc_type;"; C.MText "static const snakehead::Descriptor descriptor;" ])
    @ classvars
    @ fields
    @ (if needs_fields_ctor c then [ C.MBlank; C.MFunc (dc_fields_ctor c) ] else [])
    @ Structural.extra_fields c
    @ (match ctor with
        | Some k when ctor_def <> [] ->
          [ C.MBlank; C.MText (Printf.sprintf "%s%s(%s);" k.prefix k.name (String.concat ", " k.params)) ]
        | Some k -> [ C.MBlank; C.MFunc k ]
        | None -> (
          (* no __init__ of its own: the base class's constructor, as Python inherits it *)
          match c.base with
          | Some b when (not b.cbuiltin) && b.chost = None && Semantic.Check.ctor_params c <> []
                        && not (List.exists (fun me -> me.mname = "__init__") c.methods) ->
            (* the constructor's name is the class's own, unqualified *)
            [ C.MBlank; C.MText (let n = cls_cpp b in Printf.sprintf "using %s::%s;" n (Semantic.Names.cpp b.cname)) ]
          | _ -> []))
    @ (if gen_repr c then [ C.MBlank; repr_method c ] else [])
    @ (if c.compared && Semantic.Types.gen_eq c && not (is_typeddict c) then [ C.MBlank; eq_method c ] else [])
    @ (if c.ordered then order_methods c else [])
    @ Structural.class_members c
    @ List.concat_map (fun me -> [ C.MBlank; fst (lower_method ~out_of_line m src c me) ]) methods
    @ [ C.MBlank;
        trace_method ?base:(match c.base with
            | Some b when (not b.cbuiltin) && b.chost = None -> Some (cls_cpp b)
            | _ -> None)
          ?host_base:(match c.base with Some { chost = Some q; _ } -> Some q | _ -> None) fields ]
  in
  let base = match c.base with
    | Some { chost = Some q; _ } -> Some q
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
    | None when c.hashed && c.dhash ->
      (* the __hash__ @dataclass generates (frozen, or unsafe_hash): of the fields __eq__
         compares, which hash as CPython's tuple of them would agree *)
      need "cstdint";
      let fs = List.filter hash_field (dc_fields c) in
      let args = List.map (fun (f : field) -> call "o" (Semantic.Names.cpp f.fname)) fs in
      [ C.DText "// (the __hash__ @dataclass generates)";
        C.DText (Printf.sprintf "%sinline std::uint64_t hash_key(%s o) { return snakehead::hash_fields(%s); }" head t (String.concat ", " args));
        C.DText (Printf.sprintf "%sinline bool key_equal(%s a, %s b) { return snakehead::py_eq(a, b); }" head t t) ]
    | _ -> [] in
  let defs = ctor_def @ (if out_of_line then List.concat_map (fun me -> snd (lower_method ~out_of_line m src c me)) methods else []) in
  (* reflection's member table (step 1b), once the program reflects: before the
     descriptor, which points to it *)
  let table = Reflect_tables.class_decls c in
  let members_arg = Reflect_tables.members_arg c in
  (C.DStruct (comment, head ^ cls_name c, base, members, Some (def_id m c.cloc))
   :: table
   @ (if c.value then
         (* a value struct's descriptor: a constant, for type() and reflection; its values carry
            no header (N10) *)
         let md = Hir.py_module_of c in
         let rest = match members_arg with
           | Some t -> Printf.sprintf ", %s, 0, 0, nullptr, %s" (String.concat " | " ("0" :: Reflect_tables.desc_flags c)) t
           | None -> "" in
         [ C.DText (Printf.sprintf "%sconst snakehead::Descriptor %s::descriptor{\"%s\", nullptr, nullptr, \"%s\", snakehead::type_id(\"%s\", \"%s\"), snakehead::Kind::Value%s};"
                      head cn (exc_type_name c) md md c.cname rest) ]
       else
         (* a base class's finalizer (a host class's) is inherited: its resources are freed too *)
         let finalize = match c.base with
           | Some { chost = Some q; _ } -> q ^ "::gc_type.finalize"
           | Some b when not b.cbuiltin -> cls_cpp b ^ "::gc_type.finalize"
           | _ -> "nullptr" in
         (* its runtime type information: module, type id, and its ancestors (root first) as
            its display (COMPILER.md, "Runtime type information") *)
         let ancestors = List.rev (List.map desc_owner (strict_ancestors c)) in
         let display = match (ancestors, members_arg) with
           | [], None -> ""
           | [], Some t -> ", 0, nullptr, " ^ t
           | xs, t -> Printf.sprintf ", %d, snakehead::ancestors<%s>%s" (List.length xs) (String.concat ", " xs) (match t with Some t -> ", " ^ t | None -> "") in
         (* its kind and flags, and where its Object part sits: `host` when it derives
            from a host class; `closed` and `complete` are not computed yet (unset: reflection
            faults rather than answer wrongly) *)
         let flags =
           match (if List.exists (fun (a : cls) -> a.chost <> None) (strict_ancestors c) then [ "snakehead::DescFlags::host" ] else [])
                 @ Reflect_tables.desc_flags c with
           | [] -> "0"
           | fs -> String.concat " | " fs in
         let md = Hir.py_module_of c in
         (* the collector's type, whose extension pointer is the descriptor (what makes the
            class visible to script code), and the descriptor, which points back to it *)
         [ C.DText (Printf.sprintf "%sconst snakehead::GcType %s::gc_type{sizeof(%s), &snakehead::trace_object<%s>, %s, false, 0, &%s::descriptor};"
                      head cn cn cn finalize cn);
           C.DText (Printf.sprintf "%sconst snakehead::Descriptor %s::descriptor{\"%s\", %s, &%s::gc_type, \"%s\", snakehead::type_id(\"%s\", \"%s\"), snakehead::Kind::Class, %s, snakehead::object_offset_of<%s>%s};"
                      head cn (exc_type_name c) base_desc cn md md c.cname flags cn display) ])
   @ hashing @ Structural.class_decls c,
   defs)

let lower_const (k : const) : C.decl =
  let pre, e = lexpr (const_fctx ()) top_sx k.kvalue in
  no_pre k.kvalue "a constant's value" pre;
  let t = match k.kty with
    | TInt -> need "cstdint"; "std::int64_t"
    | TFloat -> "double"
    | TBool -> "bool"
    | TEnum en -> enum_cpp en
    | TFixed f -> fixed_cty f
    | _ -> internal "the constant %s of type %s (Restrictions rejects it)" k.kname (ty_name k.kty)
  in
  C.DText (Printf.sprintf "constexpr %s %s = %s;" t (Semantic.Names.cpp k.kname) (Cppgen.Emit.expr e))

(* -- the module ------------------------------------------------------------------- *)

type output = { cppm : C.file; main_cpp : C.file option }

let split_cpp_name s =
  match String.rindex_opt s ':' with
  | Some k when k > 0 && s.[k - 1] = ':' -> (Some (String.sub s 0 (k - 1)), String.sub s (k + 1) (String.length s - k - 1))
  | _ -> (None, s)

(* [entry]: the C++ function the generated main calls (snakehead.build's build(entry=...));
   without it, the module's `main`; with build(main=...) no main is generated. *)
let lower_module ?entry ?(hand_written_main = false) (m : module_) : output =
  Hashtbl.reset includes;
  Hashtbl.reset used_modules;
  enter_mod m.mod_name;
  fixed_helper := false;
  Reflect_tables.reset ();
  union_helper := false;
  let src = source_of m in
  let ns = namespace_of m.mod_name in
  let order = Module_order.plan m in
  let m = { m with items = order.ordered } in
  let out_of_line = order.out_of_line and ctor_out_of_line = order.ctor_out_of_line and gens_in_body = order.gens_in_body in
  let used_early = order.used_early and forward = order.forward in
  (* each item, and whether it is exported: private names (_x, or not in __all__) are not *)
  let prev_const = ref false in
  let pending = ref [] in   (* out-of-line methods, emitted after the last class *)
  let last_class = List.fold_left (fun acc x -> match x with IClass c -> Some c | _ -> acc) None m.items in
  (* out-of-line methods that make a generator (generator methods) come after the generators *)
  let methods_make_gens = List.exists (function
      | IClass c -> List.exists (fun me -> gens_in_body me.mbody <> []) c.methods
      | _ -> false) m.items in
  let last_gen = List.fold_left (fun acc x -> match x with IFunc f when f.generator <> None -> Some f | _ -> acc) None m.items in
  (* generators that make each other: those made before their definition are declared before
     the generators, and the member functions of the ones making them come after the last *)
  let gens = List.filter_map (function IFunc f when f.generator <> None -> Some f | _ -> None) m.items in
  let first_gen = match gens with g :: _ -> Some g | [] -> None in
  let deferred = Semantic.Cpp_shape.deferred_generators gens in
  let index (g : func) = let rec go i = function [] -> -1 | x :: r -> if x == g then i else go (i + 1) r in go 0 gens in
  let made_later = List.filter (fun (g : func) ->
      List.exists (fun (f : func) -> index g > index f && List.memq g (Semantic.Cpp_shape.gens_made_in f.body)) deferred) gens in
  let gen_defs = ref [] in
  (* Enums first, before the prototypes: an Enum's methods take it *)
  let enum_pieces = List.concat_map (function
      | IEnum en -> [ (not (List.mem en.ename m.private_names), C.DBlank :: lower_enum src en) ]
      | _ -> []) m.items in
  let pieces = List.concat_map (fun item ->
      if (match item with IEnum _ -> true | _ -> false) then [] else
      let name = match item with IConst k -> k.kname | IClass c -> c.cname | IFunc f -> f.name | IEnum en -> en.ename in
      let exported = not (List.mem name m.private_names) in
      let ds = match item with
        | IConst k -> [ lower_const k ]
        | IEnum en -> lower_enum src en
        | IClass c ->
          (* closures in its methods: their structs first, their bodies after the classes *)
          let mine = List.filter_map (fun ((f : func), (o : cls)) -> if o == c then Some f else None) m.method_closures in
          if c.value && mine <> [] then begin
            (* a frozen value dataclass's closures hold a copy of it: their structs come after
               the class, and its methods, which make them, after those *)
            let closures = List.map (fun f -> fst (lower_closure m src f)) mine in
            let ds, defs = lower_class ~out_of_line:true m src c in
            pending := !pending @ List.map (fun d -> (exported, d)) defs;
            ds @ List.concat_map (fun d -> [ C.DBlank; d ]) closures
          end else
          let closures = List.map (fun f -> lower_closure ~out_of_line:true m src f) mine in
          let ds, defs = lower_class ~out_of_line:(out_of_line c) ~ctor_out_of_line:(ctor_out_of_line c) m src c in
          pending := !pending @ List.map (fun d -> (exported, d)) (defs @ List.concat_map snd closures);
          let fwd = if closures = [] then [] else [ C.DText (Printf.sprintf "%sstruct %s;" (template_head c.tparams) (cls_name c)); C.DBlank ] in
          fwd @ List.concat_map (fun (d, _) -> [ d; C.DBlank ]) closures @ ds
        | IFunc f ->
          (* its closures first, inner ones before the ones they are in *)
          let closures = List.filter_map (fun ((c : func), (o : func)) ->
              if o == f then Some [ fst (lower_closure m src c); C.DBlank ] else None) m.closures in
          let fwd = if (match first_gen with Some g -> g == f | None -> false) && made_later <> [] then
              List.map (fun (g : func) -> C.DText (Printf.sprintf "struct %s;" (func_cpp g))) made_later @ [ C.DBlank ] else [] in
          List.concat closures @ fwd
          @ (if f.generator <> None then begin
              let ds, defs = lower_generator ~deferred:(List.memq f deferred) m src f in
              gen_defs := !gen_defs @ defs;
              ds @ (if (match last_gen with Some g -> g == f | None -> false) then !gen_defs else [])
            end else if f.mono <> [] then lower_mono m src f else [ lower_func m src f ])
      in
      let is_const = match item with IConst _ -> true | _ -> false in
      let sep = if is_const && !prev_const then [] else [ C.DBlank ] in
      prev_const := is_const;
      let flush () = let p = !pending in pending := []; List.map (fun (e, d) -> (e, [ d ])) p in
      let after = match (item, last_class, last_gen) with
        | IFunc f, _, Some g when methods_make_gens && f == g -> flush ()
        | IClass c, Some l, _ when c == l && not (methods_make_gens && last_gen <> None) -> flush ()
        | _ -> [] in
      (exported, sep @ ds) :: after) m.items in
  let protos = Hashtbl.fold (fun _ (g : func) acc -> g :: acc) used_early []
               |> List.filter (fun (g : func) -> g.generator = None)
               |> List.sort (fun (a : func) b -> compare a.floc_.line b.floc_.line)
               |> List.map (fun (g : func) ->
                   (not (List.mem g.name m.private_names),
                    C.DText (Printf.sprintf "%s%s %s(%s);" (template_prefix g) (cty g.fsig.ret) (func_cpp g)
                               (String.concat ", " (param_decls ~by_value:(assigned_params g.fsig.params g.body) ~defaults:false g.fsig.params))))) in
  let fwd = List.map (fun (c : cls) -> (not (List.mem c.cname m.private_names),
                                        C.DText (Printf.sprintf "%sstruct %s;" (template_head c.tparams) (cls_name c)))) forward in
  let pre = fwd @ protos in
  (* the message of an OverflowError fault of i32(x) and the like; not inlined, so that the
     fault is reported at the caller's line (whose number, unused, keeps two calls from being
     merged) *)
  let pre =
    if not !fixed_helper then pre
    else begin
      need "cstdint";
      need "string";
      List.map (fun l -> (false, if l = "" then C.DBlank else C.DText l)) [
           "[[gnu::noinline]] inline const char* fixed_overflow_(std::int64_t value, const char* type, int)";
           "{";
           "    static std::string message;";
           "    message = std::to_string(value) + \" does not fit in \" + type;";
           "    return message.c_str();";
           "}";
           "";
           "[[gnu::noinline]] inline const char* fixed_overflow_(double value, const char* type, int)";
           "{";
           "    static std::string message;";
           "    message = snakehead::to_text(value) + \" does not fit in \" + type;";
           "    return message.c_str();";
           "}" ] @ pre
    end in
  (* the text of a union, by the member it holds: to_text and repr_text of the runtime, or of
     an Enum next to it (found by argument-dependent lookup) *)
  let pre =
    if not !union_helper then pre
    else begin
      need "string";
      need "type_traits";
      need "variant";
      let helper name f none =
        [ "template <class... Ts>";
          Printf.sprintf "std::string %s(const std::variant<Ts...>& v)" name;
          "{";
          "    return std::visit([](const auto& x) -> std::string {";
          Printf.sprintf "        using snakehead::%s;" f;
          "        if constexpr (std::is_same_v<std::decay_t<decltype(x)>, std::monostate>)";
          Printf.sprintf "            return \"%s\";" none;
          "        else";
          Printf.sprintf "            return %s(x);" f;
          "    }, v);";
          "}" ] in
      List.map (fun l -> (false, if l = "" then C.DBlank else C.DText l))
        (helper "union_text_" "to_text" "None" @ [ "" ] @ helper "union_repr_" "repr_text" "None" @ [ "" ])
      @ pre
    end in
  (* reflection's string pool, which the member tables point into (N6) *)
  let pre = List.map (fun d -> (false, d)) (Reflect_tables.pool_decls ()) @ pre in
  let pieces = enum_pieces @ (if pre <> [] then List.map (fun (e, d) -> (e, [ d ])) pre @ [ (fst (List.hd pre), [ C.DBlank ]) ] else []) @ pieces in
  (* consecutive pieces of the same visibility share one namespace block *)
  let rec group = function
    | [] -> []
    | (e, ds) :: rest -> (
      match group rest with
      | (e', ds') :: more when e' = e -> (e, ds @ ds') :: more
      | g -> (e, ds) :: g)
  in
  let trim ds =
    let rec drop = function C.DBlank :: r -> drop r | r -> r in
    List.rev (drop (List.rev (drop ds)))
  in
  let decls = List.map (fun (exported, ds) -> C.DNamespace (ns, exported, trim ds)) (group pieces) in
  let header = [ "Snakehead source: " ^ m.file; "";
                 "Generated by snakehead from " ^ m.file ^ ". Class and function definitions carry their Python";
                 "line and signature; a statement carries its Python line only where the C++";
                 "does not read like the Python." ]
               @ (match m.doc with Some d -> "" :: doc_comment (Some d) | None -> []) in
  let incs = List.sort compare (Hashtbl.fold (fun k () acc -> k :: acc) includes []) in
  let host_headers = List.filter_map (function HostHeader h -> Some (Filename.basename h) | HostModule _ -> None) m.host_imports in
  let host_modules = List.filter_map (function HostModule n -> Some n | HostHeader _ -> None) m.host_imports in
  (* the program's modules it imports, and those whose names it uses through them *)
  let user_modules = List.sort_uniq compare (m.imports @ Hashtbl.fold (fun k () acc -> k :: acc) used_modules []) in
  let cppm = { C.header; pragma_once = false; includes = incs; local_includes = host_headers; module_name = Some m.mod_name;
               imports = ("snakehead" :: host_modules) @ user_modules; decls } in
  let entry = match (entry, m.main) with
    | Some e, _ -> Some e
    | None, Some f -> Some (ns ^ "::" ^ f.name)
    | None, None -> None
  in
  let main_cpp =
    if hand_written_main then None
    else match entry with
      | None -> internal "no entry point (Restrictions.entry_point rejects it)"
      | Some entry ->
        Some { C.header = [ Printf.sprintf "The entry point of the %s program (generated by snakehead). It is an ordinary" ns;
                            "translation unit, not part of the module, because `main` may not belong to a named module." ];
               pragma_once = false;
               includes = []; local_includes = []; module_name = None; imports = [ "snakehead"; m.mod_name ];
               decls = [ C.DFunc { comment = []; ret = "int"; name = "main"; params = [ "int argc"; "char** argv" ];
                                   qual = ""; inits = []; prefix = ""; fsrc = None;
                                   body = [ C.s (C.Return (Some (C.Call (C.Id "snakehead::run_main", [ C.Id entry; C.Id "argc"; C.Id "argv" ])))) ] } ] }
  in
  { cppm; main_cpp }

(* The source map (specification 7.5): `file <C++ file> <Python file>`, then
   `<C++ line> <Python line> <Python source>` records. *)
let source_map (m : module_) ~cpp_name (records : (int * int) list) =
  let src = source_of m in
  let b = Buffer.create 4096 in
  Buffer.add_string b "snakehead-sourcemap 1\n";
  Buffer.add_string b (Printf.sprintf "file %s %s\n" cpp_name m.file);
  let last = ref (-1) in
  List.iter (fun (cpp_line, id) ->
      match Hashtbl.find_opt m.stmt_locs id with
      | Some (loc : Syntax.Ast.loc) when loc.line <> !last ->
        last := loc.line;
        Buffer.add_string b (Printf.sprintf "%d %d %s\n" cpp_line loc.line (String.trim (src_line src loc.line)))
      | _ -> ()) records;
  Buffer.contents b

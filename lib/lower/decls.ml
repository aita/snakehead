(* Functions, classes, generators and the module: one C++ module per Python
   module (specification 7.5), plus the entry point's translation unit. *)

open Hir
open Lower
module C = Cppgen.Cpp
module An = Analysis

(* -- per-function setup ----------------------------------------------------------- *)

let rec collect_vars acc (body : stmt list) =
  List.fold_left (fun acc (s : stmt) ->
      let acc = List.fold_left (fun acc v -> if List.exists (fun (x : var) -> x.vid = v.vid) acc then acc else v :: acc) acc (An.own_vars s) in
      let acc = match s.s with
        | Try (_, hs, _, _) -> List.fold_left (fun acc h -> match h.hvar with Some v -> v :: acc | None -> acc) acc hs
        | _ -> acc in
      List.fold_left collect_vars acc (An.blocks_of s)) acc body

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

let make_fctx (m : module_) src ~ret ~self_cls ~(params : param list) ~(body : stmt list) ~gen ~is_exit =
  let names = Hashtbl.create 32 and shadow = Hashtbl.create 8 in
  let pvars = List.map (fun p -> p.pvar) params in
  let vars = collect_vars pvars body in
  List.iter (fun v -> Hashtbl.replace var_table v.vid v) vars;
  let members = member_names self_cls in
  List.iter (fun n -> Hashtbl.replace names n ()) (module_names m @ members);
  List.iter (fun (v : var) ->
      Hashtbl.replace names v.cname_ ();
      if List.mem v.cname_ members then Hashtbl.replace shadow v.cname_ ()) vars;
  let rec handler_vars acc (b : stmt list) =
    List.fold_left (fun acc (s : stmt) ->
        let acc = match s.s with
          | Try (_, hs, _, _) -> List.fold_left (fun acc h -> match h.hvar with Some v -> v :: acc | None -> acc) acc hs
          | _ -> acc in
        List.fold_left handler_vars acc (An.blocks_of s)) acc b in
  let place = An.place body ~params:(pvars @ handler_vars [] body) in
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
      if v.boxed && not (List.exists (fun (p : var) -> p.vid = v.vid) pvars) then
        fx.frame_decls := !(fx.frame_decls)
                          @ [ C.s (C.Decl (var_ty v, v.cname_, C.Eq (C.Call (C.Id ("snakehead::make<snakehead::Cell<" ^ cty v.vty ^ ">>"), [])))) ])
    (List.sort (fun (a : var) b -> compare a.vid b.vid) vars);
  fx

let dummy_module = { mod_name = ""; file = ""; source = ""; doc = None; items = []; main = None; externs = [];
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
  | Some d ->
    let _, e = lexpr (const_fctx ()) top_sx d in
    " = " ^ Cppgen.Emit.expr e

(* A parameter; [by_value]: one the body assigns (a value struct is then copied, not const&);
   [defaults]: false on a prototype, whose definition has them. *)
let param_decl ?(q = "") ?(by_value = []) ?(defaults = true) (p : param) =
  (if List.mem p.pvar.vid by_value then cty ~q p.pty else param_ty ~q p.pty)
  ^ " " ^ p.pvar.cname_ ^ (if defaults then default_text p else "")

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
  | tps -> "template <" ^ String.concat ", " (List.map (fun (t : Syntax.Ast.type_param) -> "class " ^ Semantic.Names.cpp t.tname) tps) ^ "> "

let template_prefix (f : func) = template_head f.fast.type_params

let lower_func (m : module_) src (f : func) : C.decl =
  let fx = make_fctx m src ~ret:f.fsig.ret ~self_cls:None ~params:f.fsig.params ~body:f.body ~gen:None ~is_exit:false in
  let body = finish_body fx (lblock fx top_sx f.body) in
  let body = if Semantic.Effects.is_recursive_func f then depth_guard fx :: body else body in
  C.DFunc { comment = header_comment src ~decorators:(Option.to_list f.realtime) f.floc_ @ doc_comment f.fdoc; ret = cty f.fsig.ret;
            name = func_cpp f; params = List.map (param_decl ~by_value:(assigned_params f.fsig.params f.body)) f.fsig.params;
            qual = ""; inits = [];
            body; fsrc = Some (def_id m f.floc_); prefix = template_prefix f }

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
  let as_params = List.map (fun (v : var) -> { pname = v.vname; pty = v.vty; pdefault = None; pvar = v }) f.captures in
  let fx = make_fctx m src ~ret:f.fsig.ret ~self_cls:f.captures_self ~params:(f.fsig.params @ as_params) ~body:f.body ~gen:None ~is_exit:false in
  (* in a method: self is the field self_ *)
  let fx = if f.captures_self <> None then { fx with self_via = Some "self_" } else fx in
  let body = finish_body fx (lblock fx top_sx f.body) in
  let name = closure_struct f in
  (* in a generic function: a template of its type parameters *)
  let struct_name = template_prefix f ^ name in
  if out_of_line && f.fast.type_params <> [] then
    Syntax.Diag.error f.floc_ "a closure in a generic method is not supported yet";
  let params = List.map (param_decl ~by_value:(assigned_params f.fsig.params f.body)) f.fsig.params in
  let call = { C.comment = []; ret = cty f.fsig.ret; name = "operator()"; params;
               qual = ""; inits = []; body; fsrc = Some (def_id m f.floc_); prefix = "" } in
  let self_field = match f.captures_self with
    | Some c -> [ C.MField ((if c.value then cls_cpp c else cls_cpp c ^ "*"), "self_", C.NoInit) ]
    | None -> [] in
  let fields = self_field @ List.map (fun (v : var) -> C.MField (var_ty v, v.cname_, C.NoInit)) f.captures in
  (* in a method, the class and the closure need each other: operator() is defined after
     the class *)
  if out_of_line then
    (C.DStruct (header_comment src ~decorators:[] f.floc_, name, None,
                fields @ [ C.MText (Printf.sprintf "%s operator()(%s);" (cty f.fsig.ret) (String.concat ", " params)); trace_method fields ],
                Some (def_id m f.floc_)),
     [ C.DFunc { call with name = name ^ "::operator()"; comment = header_comment src ~decorators:[] f.floc_ } ])
  else (C.DStruct (header_comment src ~decorators:[] f.floc_, struct_name, None, fields @ [ C.MFunc call; C.MBlank; trace_method fields ],
                   Some (def_id m f.floc_)), [])

(* A generator: a heap object whose next() is a switch-based state machine. *)
let lower_generator (m : module_) src (f : func) : C.decl list =
  let elt = Option.get f.generator in
  let closes = gen_closes f in
  let base_y, base_s, base_r = match f.fsig.ret with
    | TGen (y, s, r) -> (y, s, r)
    | TCoro t -> (elt, TNone, t)
    | _ -> (elt, TNone, TNone) in
  let base = Printf.sprintf "snakehead::Generator<%s, %s, %s>" (targ base_y) (targ base_s) (targ base_r) in
  let shared = { regions = 0; members = []; closes; sends = base_s <> TNone; elt_ty = targ elt } in
  let g = { next_state = 0; state_var = "state"; exit_value = "-1"; top = true; shared } in
  let fx = make_fctx m src ~ret:TNone ~self_cls:None ~params:f.fsig.params ~body:f.body ~gen:(Some g) ~is_exit:false in
  let fx = { fx with tail_guard = None } in
  let body = lblock fx top_sx f.body in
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
  List.iter (fun (v : var) -> if v.cname_ = gname || List.mem v.cname_ [ "next"; "state"; "sent"; "returned"; "type" ] then
                Syntax.Diag.error f.floc_ "a local of generator %s named %s is not supported yet" f.name v.vname) (locals @ pvars);
  let fields =
    List.map (fun (p : param) -> C.MField (cty p.pty, p.pvar.cname_, C.NoInit)) f.fsig.params
    @ List.map (fun (v : var) ->
        if v.raw then C.MField ("std::int64_t", v.cname_, C.Eq (C.Id "0"))
        else C.MField (cty v.vty, v.cname_, C.NoInit)) locals
    @ !temps
    @ (if fx.need_returning then [ C.MField ("bool", fx.returning_name, C.Eq (C.Id "false")) ] else [])
  in
  (* the collector traces a generator from when it is made, and its cell is not cleared:
     a pointer field holds null until the body assigns it *)
  let null_init = List.map (function
      | C.MField (t, n, C.NoInit) when String.ends_with ~suffix:"*" t -> C.MField (t, n, C.Eq (C.Id "nullptr"))
      | mem -> mem) in
  let fields = null_init fields and extra_fields = null_init extra_fields in
  let ctor = { C.comment = []; ret = ""; name = gname; params = List.map (fun p -> param_decl p) f.fsig.params;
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
  [ C.DStruct (comment, gname ^ " final", Some base,
               (C.MText "static const snakehead::Descriptor descriptor;" :: fields @ extra_fields)
               @ [ C.MBlank; C.MFunc ctor ]
               @ extra_funcs
               @ [ C.MBlank; C.MFunc next ]
               @ [ C.MBlank; trace_method ~base (fields @ extra_fields) ],
               Some (def_id m f.floc_));
    (* rescan: a generator's fields change without the write barrier, so a mark traces it again
       at its end *)
    C.DText (Printf.sprintf "const snakehead::Descriptor %s::descriptor{\"%s\", nullptr, sizeof(%s), &snakehead::trace_object<%s>, nullptr, true};"
               gname f.name gname gname) ]

(* -- classes ---------------------------------------------------------------------- *)

let rec constant_init (x : expr) =
  match x.e with
  | Int _ | Float _ | Bool _ | Str _ | None_ | Const _ -> true
  | Neg a -> constant_init a
  | ListLit xs -> List.for_all constant_init xs
  | Call (Ctor c, xs, _) -> c.value && List.for_all constant_init xs
  | _ -> false

let rec reads_self (x : expr) =
  match x.e with
  | Self -> true
  | Field (y, _, _) | Neg y | Not y | ToFloat y | Widen y | ToUnion (_, y) | UnionGet (y, _) | IsInstance (y, _) | Truth y | IsNone (y, _) -> reads_self y
  | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> List.exists reads_self xs
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> reads_self a || reads_self b
  | IfExp (a, b, c) -> reads_self a || reads_self b || reads_self c
  | Format ps -> List.exists (function FLit _ -> false | FValue y | FFixed (y, _) -> reads_self y) ps
  | _ -> false

(* A check lowered as statements before the value (i32(x), Color(v)): not in a member
   initialiser. *)
let rec checked_in_place (x : expr) =
  match x.e with
  | Call (Builtin (EnumOf _ | EnumNamed _ | StoreFixed _), _, _) | Comp _ -> true
  | Field (y, _, _) | Neg y | Not y | ToFloat y | Widen y | ToUnion (_, y) | UnionGet (y, _) | IsInstance (y, _) | Truth y | IsNone (y, _) -> checked_in_place y
  | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> List.exists checked_in_place xs
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> checked_in_place a || checked_in_place b
  | IfExp (a, b, c) -> checked_in_place a || checked_in_place b || checked_in_place c
  | Format ps -> List.exists (function FLit _ -> false | FValue y | FFixed (y, _) -> checked_in_place y) ps
  | _ -> false

let init_of fx (x : expr) : C.init =
  let pre, init = lvalue_init fx top_sx x ~decl:true in
  if pre <> [] then Syntax.Diag.error x.loc "this initial value is not supported yet";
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
        if is_used et || is_used tb then Syntax.Diag.error me.mloc "__exit__ may use only its exception argument yet";
        ([ "snakehead::BaseException*" ^ if is_used exc then " " ^ exc.pvar.cname_ else "" ], "bool")
      | _ -> Syntax.Diag.error me.mloc "__exit__ must take (exc_type, exc, tb)"
    end else (List.map (param_decl ~by_value:(assigned_params me.msig.params me.mbody)) me.msig.params, cty me.msig.ret)
  in
  let params_def =
    if is_exit then params
    else List.map (param_decl ~by_value:(assigned_params me.msig.params me.mbody) ~defaults:false) me.msig.params in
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

let repr_method (c : cls) : C.member =
  let parts = List.concat (List.mapi (fun i f ->
      let v = C.Id (Semantic.Names.cpp f.fname) in
      [ C.Id (c_string ((if i = 0 then c.cname ^ "(" else ", ") ^ f.fname ^ "="));
        (match f.fty with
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
         | _ -> v) ]) c.fields) in
  let using = if List.exists (fun f -> match f.fty with TVar _ -> true | _ -> false) c.fields
    then [ C.s (C.ExprS (C.Id "using snakehead::repr_text")) ] else [] in
  let parts = parts @ [ C.Id (c_string ")") ] in
  C.MFunc { comment = [ "(the __repr__ @dataclass generates)" ]; ret = "snakehead::str"; name = "repr_"; params = [];
            qual = " const"; inits = []; body = using @ [ C.s (C.Return (Some (C.Call (C.Id "snakehead::format", parts)))) ];
            fsrc = None; prefix = "" }

(* The __eq__ @dataclass makes, for ==: the same object, or field by field (an object first,
   so that a nan field equals itself, as CPython's identity check gives). *)
let eq_method (c : cls) : C.member =
  let other f = if c.value then C.Dot (C.Id "other", f) else C.Arrow (C.Id "other", f) in
  let field_eq f =
    let n = Semantic.Names.cpp f.fname in
    match f.fty with
    | TClass k when k.value -> C.Call (C.Dot (C.Id n, "eq_"), [ other n ])
    | TClass k when k.dataclass || find_method k "__eq__" <> None -> C.Call (C.Arrow (C.Id n, "eq_"), [ other n ])
    (* containers, other objects (identity), optional ones: as Python compares them *)
    | TList _ | TDict _ | TTuple _ | TOptional _ | TClass _ -> C.Call (C.Id "snakehead::py_eq", [ C.Id n; other n ])
    | _ -> C.Bin ("==", C.Id n, other n) in
  let fields = match List.map field_eq c.fields with
    | [] -> C.Id "true"
    | e :: rest -> List.fold_left (fun acc x -> C.Bin ("&&", acc, x)) e rest in
  let body = if c.value then fields else C.Bin ("||", C.Bin ("==", C.Id "this", C.Id "other"), fields) in
  let cn = cls_cpp c in
  C.MFunc { comment = [ "(the __eq__ @dataclass generates)" ]; ret = "bool"; name = "eq_";
            params = [ (if c.value then "const " ^ cn ^ "& other" else "const " ^ cn ^ "* other") ];
            qual = " const"; inits = []; body = [ C.s (C.Return (Some body)) ]; fsrc = None; prefix = "" }

let lower_class ?(out_of_line = false) (m : module_) src (c : cls) : C.decl list * C.decl list =
  let comment = header_comment src ~decorators:c.decorators c.cloc @ doc_comment c.doc in
  let field_inits = Hashtbl.create 8 in
  let ctor =
    if c.value then None   (* an aggregate: built with braces *)
    else if c.dataclass && c.two_phase then None   (* init_, below *)
    else if c.dataclass then begin
      let params = List.map (fun f -> param_ty f.fty ^ " " ^ Semantic.Names.cpp f.fname
                                                                 ^ (match f.fdefault with Some d -> default_text { pname = f.fname; pty = f.fty; pdefault = Some d; pvar = Semantic.Check.new_var f.fname f.fty } | None -> "")) c.fields in
      Some { C.comment = []; ret = ""; name = cls_name c; params;
             qual = ""; inits = List.map (fun f -> let n = Semantic.Names.cpp f.fname in (n, C.Id n)) c.fields;
             (* the __init__ @dataclass generates calls __post_init__ last *)
             body = (if find_method c "__post_init__" <> None then [ C.s (C.ExprS (C.Call (C.Id "post_init_", []))) ] else []);
             fsrc = None; prefix = (if List.length c.fields = 1 then "explicit " else "") }
    end else
      match find_method c "__init__" with
      | Some init when init.mcls == c && c.two_phase -> None   (* init_, a method *)
      | Some init when init.mcls == c ->
        let fx = make_fctx m src ~ret:TNone ~self_cls:(Some c) ~params:init.msig.params ~body:init.mbody ~gen:None ~is_exit:false in
        if init.mraises <> [] then Syntax.Diag.error init.mloc "an __init__ that can raise is not supported yet (two-phase construction)";
        let assigned = Hashtbl.create 8 in
        let simple = List.for_all (fun (s : stmt) ->
            match s.s with
            | SetField ({ e = Self; _ }, _, f, x) ->
              (* a field of a base class is set in the body, after the base initialiser: it has
                 no member initialiser here *)
              let own = List.exists (fun g -> g.fname = f.fname) c.fields in
              let ok = own && not (Hashtbl.mem assigned f.fname) && not (An.has_raising_call x) && not (checked_in_place x) in
              Hashtbl.replace assigned f.fname ();
              ok && (constant_init x || not (reads_self x))
            | SuperInit | Pass -> true
            | BaseInit (bm, _, _) -> not bm.mcls.two_phase   (* else a statement: the base's init_ *)
            | _ -> false) init.mbody in
        (* super().__init__(args): the base initialiser, before the fields; its arguments are
           the parameters' values, as nothing else of the object exists yet *)
        let base_init = List.find_map (fun (s : stmt) ->
            match s.s with
            | BaseInit (bm, xs, _) when not bm.mcls.two_phase ->
              let args = List.map (fun (x : expr) ->
                  if reads_self x || An.has_raising_call x || checked_in_place x then
                    Syntax.Diag.error x.loc "super().__init__ arguments that use self or can raise are not supported yet";
                  let pre, ce = lexpr fx top_sx x in
                  if pre <> [] then Syntax.Diag.error x.loc "this super().__init__ argument is not supported yet";
                  Cppgen.Emit.expr ce) xs in
              Some (cls_cpp bm.mcls, C.Id (String.concat ", " args))
            | _ -> None) init.mbody in
        let inits = ref (Option.to_list base_init) and body = ref [] in
        if simple then
          List.iter (fun (s : stmt) ->
              match s.s with
              | SetField ({ e = Self; _ }, _, f, x) ->
                if constant_init x then Hashtbl.replace field_inits f.fname (init_of fx x)
                else begin
                  let pre, ce = lexpr fx top_sx x in
                  if pre <> [] then Syntax.Diag.error x.loc "this initial value is not supported yet";
                  inits := !inits @ [ (Semantic.Names.cpp f.fname, ce) ]
                end
              | _ -> ()) init.mbody
        else body := finish_body fx (lblock fx top_sx init.mbody);
        (* no parameters and every field in a default member initialiser: the implicit constructor does *)
        if init.msig.params = [] && !inits = [] && !body = [] then None
        else
          Some { C.comment = (if simple then [] else header_comment src ~decorators:[] init.mloc); ret = ""; name = cls_name c;
                 params = List.map param_decl init.msig.params; qual = ""; inits = !inits; body = !body;
                 fsrc = Some (def_id m init.mloc); prefix = (if List.length init.msig.params = 1 then "explicit " else "") }
      | _ -> None
  in
  let fields = List.map (fun f ->
      let init = match Hashtbl.find_opt field_inits f.fname with
        | Some i -> i
        | None -> (match f.fdefault with
            | Some d when c.value -> C.Eq (snd (lexpr (const_fctx ()) top_sx d))
            | _ -> C.NoInit) in
      C.MField (field_ty f.fty, Semantic.Names.cpp f.fname, init)) c.fields in
  (* a two-phase class's __init__ is its method init_ *)
  let methods = List.filter (fun me -> me.mname <> "__init__" || c.two_phase) c.methods in
  let ctor = match ctor with
    | None when c.two_phase && c.dataclass ->
      (* a dataclass whose __post_init__ may raise: init_ sets the fields, then calls it *)
      let params = List.map (fun f -> param_ty f.fty ^ " " ^ Semantic.Names.cpp f.fname
                                      ^ (match f.fdefault with Some d -> default_text { pname = f.fname; pty = f.fty; pdefault = Some d; pvar = Semantic.Check.new_var f.fname f.fty } | None -> "")) c.fields in
      let set f =
        let n = Semantic.Names.cpp f.fname in
        let member_field = match f.fty with TClass k | TOptional (TClass k) -> not k.value && not k.cbuiltin | _ -> false in
        let v = if (not member_field) && holds_references f.fty then C.Call (C.Id "snakehead::shaded", [ C.Id n ]) else C.Id n in
        C.s (C.ExprS (C.Bin ("=", C.Arrow (C.Id "this", n), v))) in
      Some { C.comment = [ "(the __init__ @dataclass generates; __post_init__ may raise: made in two phases)" ]; ret = "void"; name = "init_"; params;
             qual = ""; inits = []; body = List.map set c.fields @ [ C.s (C.ExprS (C.Call (C.Id "post_init_", []))) ];
             fsrc = None; prefix = "" }
    | k -> k in
  let members =
    (if c.value then [] else [ C.MText "static const snakehead::Descriptor descriptor;" ])
    @ fields
    @ (match ctor with
        | Some k -> [ C.MBlank; C.MFunc k ]
        | None -> (
          (* no __init__ of its own: the base class's constructor, as Python inherits it *)
          match c.base with
          | Some b when (not b.cbuiltin) && b.chost = None && Semantic.Check.ctor_params c <> []
                        && not (List.exists (fun me -> me.mname = "__init__") c.methods) ->
            (* the constructor's name is the class's own, unqualified *)
            [ C.MBlank; C.MText (let n = cls_cpp b in Printf.sprintf "using %s::%s;" n (Semantic.Names.cpp b.cname)) ]
          | _ -> []))
    @ (if c.printed && find_method c "__repr__" = None then [ C.MBlank; repr_method c ] else [])
    @ (if c.compared && find_method c "__eq__" = None then [ C.MBlank; eq_method c ] else [])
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
  let hashing = match find_method c "__hash__" with
    | Some m when m.mcls == c ->
      need "cstdint";
      let t = if c.value then "const " ^ cn ^ "&" else cn ^ "*" in
      let call o f = if c.value then o ^ "." ^ f else o ^ "->" ^ f in
      [ C.DText (Printf.sprintf "%sinline std::uint64_t hash_key(%s o) { return snakehead::hash_key(%s()); }" head t (call "o" "hash_"));
        C.DText (Printf.sprintf "%sinline bool key_equal(%s a, %s b) { return snakehead::py_eq(a, b); }" head t t) ]
    | _ -> [] in
  let defs = if out_of_line then List.concat_map (fun me -> snd (lower_method ~out_of_line m src c me)) methods else [] in
  (C.DStruct (comment, head ^ cls_name c, base, members, Some (def_id m c.cloc))
   :: (if c.value then []
       else
         (* a base class's finalizer (a host class's) is inherited: its resources are freed too *)
         let finalize = match c.base with
           | Some { chost = Some q; _ } -> ", " ^ q ^ "::descriptor.finalize"
           | Some b when not b.cbuiltin -> ", " ^ cls_cpp b ^ "::descriptor.finalize"
           | _ -> "" in
         [ C.DText (Printf.sprintf "%sconst snakehead::Descriptor %s::descriptor{\"%s\", %s, sizeof(%s), &snakehead::trace_object<%s>%s};"
                      head cn (exc_type_name c) base_desc cn cn finalize) ])
   @ hashing,
   defs)

let lower_const (k : const) : C.decl =
  let pre, e = lexpr (const_fctx ()) top_sx k.kvalue in
  if pre <> [] then Syntax.Diag.error k.kvalue.loc "this constant is not supported yet: it needs a check when it is made";
  let t = match k.kty with
    | TInt -> need "cstdint"; "std::int64_t"
    | TFloat -> "double"
    | TBool -> "bool"
    | TEnum en -> enum_cpp en
    | TFixed f -> fixed_cty f
    | _ -> Syntax.Diag.error k.kvalue.loc "only int, float, bool, Enum and fixed-width constants are supported yet"
  in
  C.DText (Printf.sprintf "constexpr %s %s = %s;" t (Semantic.Names.cpp k.kname) (Cppgen.Emit.expr e))

(* An Enum: a C++ enum class of its members in order, and next to it the helpers
   generated code calls (they take the enum type, so Color{} picks the overload)
   and the ones the runtime finds by argument-dependent lookup: to_text (print,
   f-strings), repr_text (in containers, repr()), hash_key and key_equal (dict
   keys, sets). *)
let rec lower_enum src (en : enum_) : C.decl list =
  if is_flag en then lower_flag src en else begin
  need "array";
  need "cstdint";
  need "string";
  let n = enum_cpp en in
  let members = List.map (fun (m, _) -> n ^ "::" ^ Semantic.Names.cpp m) en.members in
  let is_str = match en.members with (_, EStr _) :: _ -> true | _ -> false in
  let values = List.map (function
      | _, EInt k -> int_literal k
      | _, EStr s -> c_string s) en.members in
  let value_text v = if is_str then "snakehead::repr(" ^ v ^ ").text()" else "snakehead::to_text(" ^ v ^ ")" in
  let lines = [
    Printf.sprintf "enum class %s { %s };" n (String.concat ", " (List.map (fun (m, _) -> Semantic.Names.cpp m) en.members));
    "";
    Printf.sprintf "inline constexpr std::array<%s, %d> enum_members_(%s)" n (List.length members) n;
    "{";
    Printf.sprintf "    return {%s};" (String.concat ", " members);
    "}";
    "";
    Printf.sprintf "inline const char* enum_name_(%s c)" n;
    "{";
    Printf.sprintf "    constexpr const char* names[] = {%s};"
      (String.concat ", " (List.map (fun (m, _) -> c_string m) en.members));
    "    return names[static_cast<int>(c)];";
    "}";
    "";
    Printf.sprintf "inline %s enum_value_(%s c)" (if is_str then "snakehead::str" else "snakehead::Int") n;
    "{";
    Printf.sprintf "    constexpr %s values[] = {%s};" (if is_str then "const char*" else "std::int64_t") (String.concat ", " values);
    "    return values[static_cast<int>(c)];";
    "}";
    "";
    Printf.sprintf "// %s(value): the member's position, -1 for none (then the caller faults: ValueError)" en.ename;
    Printf.sprintf "inline int enum_index_(%s, %s value)" n (if is_str then "const snakehead::str&" else "snakehead::Int");
    "{";
    Printf.sprintf "    for (%s c : enum_members_(%s{}))" n n;
    "        if (enum_value_(c) == value)";
    "            return static_cast<int>(c);";
    "    return -1;";
    "}";
    "";
    "// the fault's message (not inlined: the fault is then reported at the caller's line; the";
    "// caller's line number, unused, keeps two calls from being merged)";
    Printf.sprintf "[[gnu::noinline]] inline const char* enum_missing_(%s, %s value, int)" n (if is_str then "const snakehead::str&" else "snakehead::Int");
    "{";
    "    static std::string message;";
    Printf.sprintf "    message = %s + \" is not a valid %s\";" (value_text "value") en.ename;
    "    return message.c_str();";
    "}";
    "";
    Printf.sprintf "// %s[name]: the member's position, -1 for none (then the caller faults: KeyError)" en.ename;
    Printf.sprintf "inline int enum_name_index_(%s, const snakehead::str& name)" n;
    "{";
    Printf.sprintf "    for (%s c : enum_members_(%s{}))" n n;
    "        if (name == enum_name_(c))";
    "            return static_cast<int>(c);" ]
    @ List.concat_map (fun (a, k) ->
        [ Printf.sprintf "    if (name == %s)   // an alias of %s" (c_string a) (fst (List.nth en.members k));
          Printf.sprintf "        return %d;" k ]) en.ealiases
    @ [
    "    return -1;";
    "}";
    "";
    Printf.sprintf "[[gnu::noinline]] inline const char* enum_missing_name_(%s, const snakehead::str& name, int)" n;
    "{";
    "    static std::string message;";
    "    message = snakehead::repr(name).text();";
    "    return message.c_str();";
    "}";
    "" ]
    @ dunder_protos en
    @ [
    (match (en.estr, en.ekind) with
     | Some f, _ -> Printf.sprintf "inline std::string to_text(%s c) { return %s(c).text(); }  // its __str__" n (func_cpp f)
     | None, EPlain -> Printf.sprintf "inline std::string to_text(%s c) { return std::string(%s) + enum_name_(c); }" n (c_string (en.ename ^ "."))
     | None, _ ->
       Printf.sprintf "inline std::string to_text(%s c) { return snakehead::to_text(enum_value_(c)); }  // str() of an %s member: its value" n
         (if en.ekind = EIntEnum then "IntEnum" else "StrEnum"));
    "" ]
    @ (match en.erepr with
        | Some f -> [ Printf.sprintf "inline std::string repr_text(%s c) { return %s(c).text(); }  // its __repr__" n (func_cpp f) ]
        | None ->
          [ Printf.sprintf "inline std::string repr_text(%s c)" n;
            "{";
            Printf.sprintf "    return std::string(%s) + enum_name_(c) + \": \" + %s + \">\";"
              (c_string ("<" ^ en.ename ^ ".")) (value_text "enum_value_(c)");
            "}" ])
    @ [
    "";
    Printf.sprintf "inline std::uint64_t hash_key(%s c) { return snakehead::hash_key(snakehead::Int(static_cast<int>(c))); }" n;
    Printf.sprintf "inline bool key_equal(%s a, %s b) { return a == b; }" n n;
  ] in
  C.DComment (header_comment src ~decorators:[] en.eloc @ doc_comment en.edoc)
  :: List.map (fun l -> if l = "" then C.DBlank else C.DText l) lines
  end

(* Prototypes of an Enum's __str__ and __repr__, which to_text and repr_text call: they are
   defined after the module's other definitions. *)
and dunder_protos (en : enum_) =
  List.map (fun (f : func) -> Printf.sprintf "snakehead::str %s(%s self);" (func_cpp f) (enum_cpp en))
    (Option.to_list en.estr @ Option.to_list en.erepr)

(* A Flag or IntFlag: a C++ enum class whose values are the flags themselves, so that any
   combination is a value of it, with the operators and helpers combinations need. *)
and lower_flag src (en : enum_) : C.decl list =
  need "array";
  need "cstdint";
  need "string";
  need "variant";
  let n = enum_cpp en in
  let value k = match snd (List.nth en.members k) with EInt v -> v | EStr _ -> 0L in
  let canonical = canonical_members en in
  let mask = List.fold_left (fun acc (_, v) -> match v with EInt k -> Int64.logor acc k | EStr _ -> acc) 0L en.members in
  let int_flag = en.ekind = EIntFlag in
  let v64 x = "static_cast<std::int64_t>(" ^ x ^ ")" in
  let all_names = List.map fst en.members in
  let lines = [
    Printf.sprintf "enum class %s : std::int64_t { %s };" n
      (String.concat ", " (List.mapi (fun k (m, _) -> Semantic.Names.cpp m ^ " = " ^ Int64.to_string (value k)) en.members));
    "";
    "// the members of one bit, which iteration and len() count";
    Printf.sprintf "inline constexpr std::array<%s, %d> enum_members_(%s)" n (List.length canonical) n;
    "{";
    Printf.sprintf "    return {%s};" (String.concat ", " (List.map (fun (m, _) -> n ^ "::" ^ Semantic.Names.cpp m) canonical));
    "}";
    "";
    Printf.sprintf "inline snakehead::Int enum_value_(%s c) { return %s; }" n (v64 "c");
    "";
    "// a member's name, or its members' joined by | (bits no member has as a number); empty for none";
    Printf.sprintf "inline std::string enum_flag_name_(%s c)" n;
    "{";
    Printf.sprintf "    constexpr std::int64_t values[] = {%s};" (String.concat ", " (List.mapi (fun k _ -> Int64.to_string (value k)) en.members));
    Printf.sprintf "    constexpr const char* names[] = {%s};" (String.concat ", " (List.map c_string all_names));
    Printf.sprintf "    return snakehead::flag_name(%s, values, names, %d);" (v64 "c") (List.length en.members);
    "}";
    "";
    Printf.sprintf "inline std::variant<snakehead::str, std::monostate> enum_name_or_none_(%s c)" n;
    "{";
    "    std::string name = enum_flag_name_(c);";
    "    if (name.empty())";
    "        return std::monostate{};";
    "    return snakehead::str(name);";
    "}";
    "";
    (if int_flag then Printf.sprintf "// %s(value): any value of no negative bits, -1 for a negative one (then the caller faults: ValueError)" en.ename
     else Printf.sprintf "// %s(value): the value when its bits are members', -1 otherwise (then the caller faults: ValueError)" en.ename);
    Printf.sprintf "inline std::int64_t enum_index_(%s, snakehead::Int value)" n;
    "{";
    (if int_flag then "    return value.value() >= 0 ? value.value() : -1;"
     else Printf.sprintf "    return (value.value() & ~std::int64_t{%Ld}) == 0 ? value.value() : -1;" mask);
    "}";
    "";
    "// the fault's message (not inlined: the fault is then reported at the caller's line; the";
    "// caller's line number, unused, keeps two calls from being merged)";
    Printf.sprintf "[[gnu::noinline]] inline const char* enum_missing_(%s, snakehead::Int value, int)" n;
    "{";
    "    static std::string message;";
    Printf.sprintf "    message = \"<flag %s> invalid value \" + snakehead::to_text(value);" (String.escaped ("'" ^ en.ename ^ "'"));
    "    return message.c_str();";
    "}";
    "";
    Printf.sprintf "// %s[name]: the member's value, -1 for none (then the caller faults: KeyError)" en.ename;
    Printf.sprintf "inline std::int64_t enum_name_index_(%s, const snakehead::str& name)" n;
    "{" ]
    @ List.concat_map (fun (m, k) ->
        [ Printf.sprintf "    if (name == %s)" (c_string m); Printf.sprintf "        return %Ld;" k ])
      (List.mapi (fun k (m, _) -> (m, value k)) en.members @ List.map (fun (a, k) -> (a, value k)) en.ealiases)
    @ [
    "    return -1;";
    "}";
    "";
    Printf.sprintf "[[gnu::noinline]] inline const char* enum_missing_name_(%s, const snakehead::str& name, int)" n;
    "{";
    "    static std::string message;";
    "    message = snakehead::repr(name).text();";
    "    return message.c_str();";
    "}";
    "";
    "// combinations" ]
    @ List.map (fun op ->
        Printf.sprintf "inline %s operator%s(%s a, %s b) { return static_cast<%s>(%s %s %s); }" n op n n n (v64 "a") op (v64 "b"))
      [ "|"; "&"; "^" ]
    @ [
    (if int_flag then
       (* an IntFlag's ~ keeps the bits up to its highest member's or value's *)
       Printf.sprintf "inline %s enum_invert_(%s a) { return static_cast<%s>(snakehead::flag_invert(%s, %Ld)); }" n n n (v64 "a") mask
     else Printf.sprintf "inline %s enum_invert_(%s a) { return static_cast<%s>(%s ^ %Ld); }" n n n (v64 "a") mask);
    Printf.sprintf "inline bool enum_contains_(%s whole, %s part) { return (%s & %s) == %s; }" n n (v64 "whole") (v64 "part") (v64 "part");
    "" ]
    @ dunder_protos en
    @ [
    (match en.estr with
     | Some f -> Printf.sprintf "inline std::string to_text(%s c) { return %s(c).text(); }  // its __str__" n (func_cpp f)
     | None when int_flag -> Printf.sprintf "inline std::string to_text(%s c) { return snakehead::to_text(enum_value_(c)); }  // str() of an IntFlag value: its value" n
     | None ->
       Printf.sprintf "inline std::string to_text(%s c) { std::string name = enum_flag_name_(c); return name.empty() ? std::string(%s) + snakehead::to_text(enum_value_(c)) + \")\" : std::string(%s) + name; }"
         n (c_string (en.ename ^ "(")) (c_string (en.ename ^ ".")));
    "" ]
    @ (match en.erepr with
        | Some f -> [ Printf.sprintf "inline std::string repr_text(%s c) { return %s(c).text(); }  // its __repr__" n (func_cpp f) ]
        | None ->
          [ Printf.sprintf "inline std::string repr_text(%s c)" n;
            "{";
            "    std::string name = enum_flag_name_(c);";
            Printf.sprintf "    return std::string(%s) + (name.empty() ? \"\" : \".\" + name) + \": \" + snakehead::to_text(enum_value_(c)) + \">\";"
              (c_string ("<" ^ en.ename));
            "}" ])
    @ [
    "";
    Printf.sprintf "inline std::uint64_t hash_key(%s c) { return snakehead::hash_key(snakehead::Int(%s)); }" n (v64 "c");
    Printf.sprintf "inline bool key_equal(%s a, %s b) { return a == b; }" n n;
  ] in
  C.DComment (header_comment src ~decorators:[] en.eloc @ doc_comment en.edoc)
  :: List.map (fun l -> if l = "" then C.DBlank else C.DText l) lines

(* -- the module ------------------------------------------------------------------- *)

let rec classes_in_ty acc = function
  | TClass c when not c.cbuiltin -> generic_of c :: List.fold_left classes_in_ty acc c.targs
  | TList t | TOptional t | TIter t -> classes_in_ty acc t
  | TTuple ts -> List.fold_left classes_in_ty acc ts
  | _ -> acc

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
  union_helper := false;
  An.compute_levels m;
  let src = source_of m in
  let ns = namespace_of m.mod_name in
  (* C++ needs a class complete before its fields, bases and value uses: Enums and
     constants first, then classes (a base or a value field before its user), then
     generators, then functions; methods using a later class move out of line *)
  let enums = List.filter (function IEnum _ -> true | _ -> false) m.items in
  let consts = List.filter (function IConst _ -> true | _ -> false) m.items in
  let classes = List.filter_map (function IClass c -> Some c | _ -> None) m.items in
  let gens = List.filter_map (function IFunc f when f.generator <> None -> Some f | _ -> None) m.items in
  let funcs = List.filter (function IFunc f -> f.generator = None | _ -> false) m.items in
  (* a generator whose next() makes another generator comes after it (its struct must be
     complete there); one making itself (recursion) needs nothing *)
  let rec made_in_expr (x : expr) =
    (match direct_gen x with Some (g, _) -> [ g ] | None -> [])
    @ List.concat_map made_in_expr (Hir.sub_exprs x) in
  let rec made_in (body : stmt list) =
    List.concat_map (fun (s : stmt) -> List.concat_map made_in_expr (Hir.exprs_of_stmt s) @ List.concat_map made_in (An.blocks_of s)) body in
  let gen_order = ref [] and gen_visiting = ref [] in
  let rec place_gen (f : func) =
    if not (List.memq f !gen_order) then begin
      if List.memq f !gen_visiting then
        Syntax.Diag.error f.floc_ "generators that make each other (%s and another) are not supported yet" f.name;
      gen_visiting := f :: !gen_visiting;
      List.iter (fun (g : func) -> if g != f && List.memq g gens then place_gen g) (made_in f.body);
      gen_visiting := List.filter (fun g -> g != f) !gen_visiting;
      gen_order := !gen_order @ [ f ]
    end in
  List.iter place_gen gens;
  let gens = List.map (fun f -> IFunc f) !gen_order in
  let in_module (d : cls) = List.memq d classes in
  let needs (c : cls) =
    (match c.base with Some b when in_module b -> [ b ] | _ -> [])
    @ List.concat_map (fun f -> List.filter (fun (d : cls) -> d.value && in_module d) (classes_in_ty [] f.fty)) c.fields
  in
  let sorted = ref [] and visiting = ref [] in
  let rec place (c : cls) =
    if not (List.memq c !sorted) then begin
      if List.memq c !visiting then Syntax.Diag.error c.cloc "value classes that contain each other are not supported";
      visiting := c :: !visiting;
      List.iter place (needs c);
      sorted := !sorted @ [ c ]
    end
  in
  List.iter place classes;
  let ordered = enums @ consts @ List.map (fun c -> IClass c) !sorted @ gens @ funcs in
  let index name = let rec go i = function
      | [] -> max_int
      | x :: rest -> (match x with IClass c when c.cname = name -> i | IFunc f when f.name = name -> i | _ -> go (i + 1) rest) in
    go 0 ordered in
  (* classes and generators a method body names *)
  let rec named_in_expr acc (x : expr) =
    let acc = classes_in_ty acc x.ty in
    let acc = match x.e with
      | Call (Ctor c, _, _) -> c :: acc
      | Call ((Method mm | GenericMethod (mm, _)), _, _) -> mm.mcls :: acc
      | Field (_, c, _) -> c :: acc
      | _ -> acc in
    List.fold_left named_in_expr acc (match x.e with
        | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> xs
        | Field (y, _, _) | Neg y | Not y | ToFloat y | Widen y | ToUnion (_, y) | UnionGet (y, _) | IsInstance (y, _) | Truth y | IsNone (y, _) -> [ y ]
        | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> [ a; b ]
        | IfExp (a, b, c) -> [ a; b; c ]
        | Format ps -> List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps
        | _ -> [])
  in
  let rec named_in_body (body : stmt list) =
    List.concat_map (fun (s : stmt) ->
        List.concat_map (named_in_expr []) (Hir.exprs_of_stmt s)
        @ List.concat_map named_in_body (An.blocks_of s)) body
  in
  (* the generators a body makes (a generator method's body makes its generator) *)
  let rec gens_in_expr (x : expr) =
    (match x.e with Call (Func g, _, _) when g.generator <> None -> [ g.name ] | _ -> [])
    @ List.concat_map gens_in_expr (Hir.sub_exprs x) in
  let rec gens_in_body (body : stmt list) =
    List.concat_map (fun (s : stmt) ->
        List.concat_map gens_in_expr (Hir.exprs_of_stmt s)
        @ List.concat_map gens_in_body (An.blocks_of s)) body
  in
  let out_of_line (c : cls) =
    let i = index c.cname in
    List.exists (fun me ->
        List.exists (fun (d : cls) -> d != c && in_module d && index d.cname > i) (named_in_body me.mbody)
        || List.exists (fun g -> index g > i) (gens_in_body me.mbody)) c.methods
  in
  let m = { m with items = ordered } in
  (* function prototypes for calls before the definition *)
  let defined = Hashtbl.create 16 in
  let used_early = Hashtbl.create 16 in
  let rec calls_in (body : stmt list) =
    List.concat_map (fun (s : stmt) ->
        let rec e (x : expr) =
          (match x.e with
           | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) when f.extern = None && f.fmod = m.mod_name -> [ f ]
           | Closure c -> calls_in c.body   (* its struct comes before the function it is in *)
           | _ -> [])
          @ List.concat_map e (match x.e with
              | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> xs
              | CallValue (c, xs) -> c :: xs
              | Field (y, _, _) | Neg y | Not y | ToFloat y | Widen y | ToUnion (_, y) | UnionGet (y, _) | IsInstance (y, _) | Truth y | IsNone (y, _) -> [ y ]
              | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> [ a; b ]
              | IfExp (a, b, c) -> [ a; b; c ]
              | Format ps -> List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps
              | _ -> [])
        in
        List.concat_map e (Hir.exprs_of_stmt s) @ List.concat_map calls_in (An.blocks_of s)) body
  in
  List.iter (function
      | IFunc f ->
        List.iter (fun (g : func) -> if not (Hashtbl.mem defined g.name) && g.name <> f.name then Hashtbl.replace used_early g.name g) (calls_in f.body);
        Hashtbl.replace defined f.name ()
      | IClass c ->
        List.iter (fun me -> List.iter (fun (g : func) -> if not (Hashtbl.mem defined g.name) then Hashtbl.replace used_early g.name g) (calls_in me.mbody)) c.methods
      | IConst _ | IEnum _ -> ()) m.items;
  (* forward declarations of classes named before their definition (by pointer
     fields, prototypes and out-of-line methods) *)
  let seen = Hashtbl.create 16 and forward = ref [] in
  let note_ty t = List.iter (fun (c : cls) -> if not (Hashtbl.mem seen c.cname) && not (List.memq c !forward) then forward := !forward @ [ c ]) (classes_in_ty [] t) in
  Hashtbl.iter (fun _ (g : func) -> List.iter (fun p -> note_ty p.pty) g.fsig.params; note_ty g.fsig.ret) used_early;
  List.iter (function
      | IClass c ->
        Hashtbl.replace seen c.cname ();   (* named in its own body: declared by `struct C {` *)
        List.iter (fun f -> note_ty f.fty) c.fields;
        List.iter (fun me -> List.iter (fun p -> note_ty p.pty) me.msig.params; note_ty me.msig.ret) c.methods
      | IFunc f -> List.iter (fun p -> note_ty p.pty) f.fsig.params; note_ty f.fsig.ret
      | IConst _ | IEnum _ -> ()) m.items;
  let forward = List.filter (fun c -> List.exists (function IClass c' -> c' == c | _ -> false) m.items) !forward in
  (* C++ names must be distinct (_Foo and Foo_ both become Foo_) *)
  let cpp_names = List.map (function
      | IConst k -> Semantic.Names.cpp k.kname
      | IClass c -> cls_name c
      | IFunc f -> func_cpp f
      | IEnum en -> enum_cpp en) m.items in
  List.iter (fun n ->
      if List.length (List.filter (( = ) n) cpp_names) > 1 then
        Syntax.Diag.error Syntax.Ast.no_loc "two definitions have the C++ name %s: rename one" n) cpp_names;
  (* each item, and whether it is exported: private names (_x, or not in __all__) are not *)
  let prev_const = ref false in
  let pending = ref [] in   (* out-of-line methods, emitted after the last class *)
  let last_class = List.fold_left (fun acc x -> match x with IClass c -> Some c | _ -> acc) None m.items in
  (* out-of-line methods that make a generator (generator methods) come after the generators *)
  let methods_make_gens = List.exists (function
      | IClass c -> List.exists (fun me -> gens_in_body me.mbody <> []) c.methods
      | _ -> false) m.items in
  let last_gen = List.fold_left (fun acc x -> match x with IFunc f when f.generator <> None -> Some f | _ -> acc) None m.items in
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
          let ds, defs = lower_class ~out_of_line:(out_of_line c) m src c in
          pending := !pending @ List.map (fun d -> (exported, d)) (defs @ List.concat_map snd closures);
          let fwd = if closures = [] then [] else [ C.DText (Printf.sprintf "%sstruct %s;" (template_head c.tparams) (cls_name c)); C.DBlank ] in
          fwd @ List.concat_map (fun (d, _) -> [ d; C.DBlank ]) closures @ ds
        | IFunc f ->
          (* its closures first, inner ones before the ones they are in *)
          let closures = List.filter_map (fun ((c : func), (o : func)) ->
              if o == f then Some [ fst (lower_closure m src c); C.DBlank ] else None) m.closures in
          List.concat closures @ (if f.generator <> None then lower_generator m src f else [ lower_func m src f ])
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
                               (String.concat ", " (List.map (param_decl ~by_value:(assigned_params g.fsig.params g.body) ~defaults:false) g.fsig.params))))) in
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
  let cppm = { C.header; includes = incs; local_includes = host_headers; module_name = Some m.mod_name;
               imports = ("snakehead" :: host_modules) @ user_modules; decls } in
  let entry = match (entry, m.main) with
    | Some e, _ -> Some e
    | None, Some f -> Some (ns ^ "::" ^ f.name)
    | None, None -> None
  in
  let main_cpp =
    if hand_written_main then None
    else match entry with
      | None -> Syntax.Diag.error Syntax.Ast.no_loc
                  "no entry point: add `if __name__ == \"__main__\": main()`, or build(entry=...) or build(main=...) in snakehead.build"
      | Some entry ->
        Some { C.header = [ Printf.sprintf "The entry point of the %s program (generated by snakehead). It is an ordinary" ns;
                            "translation unit, not part of the module, because `main` may not belong to a named module." ];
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

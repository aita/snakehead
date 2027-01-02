(* SPDX-License-Identifier: MIT *)
(* Declarations in C++ (Decls): functions, methods and generators. *)

open Hir
open Cnames
open Comments
open Lctx
open Genregions
open Lstmt
open Decls_setup
module C = Cppgen.Cpp

(* -- functions -------------------------------------------------------------------- *)

(* The lines of a function's claims (@noalloc, @noraise), which its header comment quotes, in
   source order. *)
let claim_locs a b = List.sort (fun (x : Syntax.Ast.loc) y -> compare x.line y.line) (Option.to_list a @ Option.to_list b)

(* `template <class T, class U> ` before a generic function *)
let template_head ?(by_type = []) (tps : Syntax.Ast.type_param list) =
  match tps with
  | [] when by_type = [] -> ""
  | tps ->
    (* a Protocol parameter's type parameter: constrained by the Protocol's concept *)
    let kind (t : Syntax.Ast.type_param) = match Hashtbl.find_opt protocol_tvars t.tname with
      | Some p -> qualify p.cmod (Protocol_cpp.concept_name p)
      | None -> "class" in
    "template <" ^ String.concat ", " (List.map (fun (t : Syntax.Ast.type_param) -> kind t ^ " " ^ Semantic.Names.cpp t.tname) tps @ List.map (fun n -> "class " ^ n) by_type) ^ "> "

(* (with the types of the function values it is given by their type: By_type) *)
let template_prefix (f : func) = template_head ~by_type:(By_type.heads f.fsig.params) f.fast.type_params
let meth_head (me : meth) = template_head ~by_type:(Semantic.Direct_fns.types me.msig.params @ By_type.heads me.msig.params) me.mast.type_params

(* The shadow stack's frame, when the measurement asks for one (Shadow): the parameters that
   are references (not a boxed one, whose cell is a local), and `this` in a method of a class
   that is not a value. *)
let shadow_frame ?this ?(by_name = false) ~recursive ~allocates ~enter ~(hir : stmt list) (params : param list) body =
  if not (Shadow.enabled ()) then body
  else
    (* SNK_ROOTS is a macro of snakehead/check.hpp too, which a module then includes *)
    let () = uses_tests := true in
    let ps = List.filter_map (fun (p : param) ->
        if holds_references p.pty && not (p.pvar.boxed || p.pvar.raw) then Some (p.pvar.cname_, "decltype(" ^ p.pvar.cname_ ^ ")") else None) params in
    let vars = collect_vars (List.map (fun (p : param) -> p.pvar) params) hir in
    let owned = Shadow.kept_vars vars in
    let frame params =
      Hashtbl.reset Shadow.objects;
      List.iter (fun (v : var) -> match v.vty with
          | (TClass c | TOptional (TClass c)) when not v.boxed && List.for_all Twin.plain_class (c :: Twin.above c) -> Hashtbl.replace Shadow.objects v.cname_ ()
          | _ -> ()) vars;
      Fun.protect ~finally:(fun () -> Hashtbl.reset Shadow.objects) (fun () -> Shadow.frame ~owned ~by_name ~recursive ~allocates ~enter ~params body) in
    Shadow.Moves.place := Printf.sprintf "%s:%d" !Syntax.Diag.file (match hir with s :: _ -> s.sloc.line | [] -> 0);
    let body = match this with
      | None -> frame ps
      | Some (c : cls) ->
        (* (its members by name alone: uses of the object, Shadow.members) *)
        List.iter (fun n -> Hashtbl.replace Shadow.members n ()) (member_names (Some c));
        Fun.protect ~finally:(fun () -> Hashtbl.reset Shadow.members) (fun () -> frame (("this", "decltype(this)") :: ps)) in
    Fuse.statements (if Syntax.Threads.marked_stores () then Keep.statements body else body)

(* SNK_SMALL before a function the C++ compiler is told to inline (Small) *)
let small_prefix size = if size = None then "" else (uses_tests := true; "SNK_SMALL ")

(* The module's functions that have a prototype before their definition (Module_order.used_early).
   A template's default arguments may not be added after its first declaration, so the definition of
   one writes none: a call passes every argument, so they only tell the reader. *)
let prototyped : (string, func) Hashtbl.t ref = ref (Hashtbl.create 1)

(* Whether f's body stands in the module's header, for what calls it from outside ([called_from_outside]: not in a
   program's first module). Not in a dev build: its compiler takes little of it in, and a body has its Python lines, so that one line more in
   the module would have every module that imports it compiled again (docs/design/build-speed.md). *)
let called_from_outside = ref false
let bodies_in_headers = ref true
let inline_prefix (m : module_) (f : func) =
  if !bodies_in_headers && !called_from_outside && !Lctx.init_of = None && not (List.mem f.name m.private_names) && Semantic.Small.in_header f
  then "inline " else ""

(* A literal or a variable of the module's, as the quick way through a function reads it *)
let quick_name fx (x : expr) = match Lexpr.lexpr_k fx top_sx x with [], c, _ -> Some c | _ -> None

(* The body lowered, its expressions with quick ways of their own where the function has none *)
let with_quick (m : module_) ~quick ~once f =
  Hashtbl.reset Twin.codes;
  Twin.expressions := quick = [] && (not once) && Hashtbl.mem Semantic.Types.dynamic_mods m.mod_name;
  Fun.protect ~finally:(fun () -> Twin.expressions := false) f

let lower_func (m : module_) src (f : func) : C.decl =
  in_fact_scope ~body:(func_key f) (fact_owner_func f) @@ fun () ->
  let fx = make_fctx m src ~ret:f.fsig.ret ~self_cls:None ~params:f.fsig.params ~body:f.body ~gen:None ~is_exit:false |> returning (Semantic.Field_ranges.func_result f) in
  let quick = if !Lctx.init_of <> None || f.captures <> [] || f.generator <> None || template_prefix f <> "" then []
    else Twin.before fx m ~global:(quick_name fx) ~self:None ~static:true ~counts:(Semantic.Effects.counts_func f) ~recursive:(Semantic.Effects.is_recursive_func f) f.fsig f.body in
  let body = finish_body fx (with_quick m ~quick ~once:(!Lctx.init_of <> None) (fun () -> lblock fx top_sx f.body)) in
  let body = shadow_frame ~by_name:(Semantic.Effects.called_by_name f) ~recursive:(Semantic.Effects.is_recursive_func f) ~allocates:(Semantic.Effects.func_steps f) ~enter:(Semantic.Effects.counts_func f) ~hir:f.body f.fsig.params body in
  let name, line = if !Lctx.init_of <> None then ("<module>", 1) else (f.name, f.floc_.line) in
  let hidden = !Lctx.init_of = None && Semantic.Names.is_made f.name in
  let room = if !Lctx.init_of <> None then 0 else Semantic.Effects.frame_bytes f.fsig.params f.body in
  let body = with_frame ~hidden ~room ~enter:(Semantic.Effects.counts_func f) ~poll:(Semantic.Effects.polls_at_entry_func f) m ~name ~line ~ret:(func_ret f) body in
  let body = trace_entry (m.mod_name ^ ":" ^ f.name) None f.fsig.params @ quick @ Twin.put body in
  C.DFunc { comment = header_comment src ~decorators:(claim_locs f.noalloc f.noraise) f.floc_ @ doc_comment f.fdoc; ret = func_ret f;
            name = func_decl_cpp f;
            params = param_decls ~by_value:(assigned_params f.fsig.params f.body)
                ~defaults:(template_prefix f = "" || not (Hashtbl.mem !prototyped f.name)) f.fsig.params;
            qual = ""; inits = [];
            body; fields = []; fsrc = Some (def_id m f.floc_); prefix = template_prefix f ^ inline_prefix m f ^ small_prefix (Semantic.Small.func_size f) }

(* A constrained generic function checked once per combination of its constraints (Hir.func.mono):
   the function template declared, then an explicit specialisation for each combination with its
   own body, so that calls (which name their type arguments) are as for any generic function.
   With a type parameter that is not constrained, C++ has no partial specialisation of a
   function template: each combination is an overload with the constrained parameters concrete
   and the others still template parameters (a hidden name), and the function template forwards
   to it, so calls stay as they are. *)
let lower_mono (m : module_) src (f : func) : C.decl list =
  let decl = match lower_func m src { f with body = [] } with
    | C.DFunc d -> C.DText (d.prefix ^ Cppgen.Emit.signature { d with body = [] } ^ ";")
    | d -> d in
  let partial = match f.mono with (_, g) :: _ -> g.fast.type_params <> [] | [] -> false in
  if not partial then
    let specs = List.map (fun (tys, (g : func)) ->
        g.raises <- f.raises; g.fails <- f.fails; g.unsafe <- f.unsafe;
        match lower_func m src g with
        | C.DFunc d ->
          (* an explicit specialisation repeats no default argument: the template's declaration
             has them (C++ rejects a redefinition) *)
          let params = param_decls ~by_value:(assigned_params g.fsig.params g.body) ~defaults:false g.fsig.params in
          C.DFunc { d with comment = []; params; name = func_decl_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">"; prefix = "template <> inline " }
        | d -> d) f.mono in
    decl :: List.concat_map (fun d -> [ C.DBlank; d ]) specs
  else begin
    let helper = Semantic.Names.cpp (Semantic.Names.hidden (f.name ^ "_mono")) in
    let overloads = List.map (fun (_tys, (g : func)) ->
        g.raises <- f.raises; g.fails <- f.fails; g.unsafe <- f.unsafe;
        match lower_func m src g with
        | C.DFunc d -> C.DFunc { d with comment = []; name = helper; prefix = template_prefix g ^ "inline " }
        | d -> d) f.mono in
    (* the function template forwards to the overload the constrained types pick *)
    let params = param_decls ~by_value:(assigned_params f.fsig.params []) ~defaults:false f.fsig.params in
    let args = String.concat ", " (List.map (fun (p : param) -> p.pvar.cname_) f.fsig.params) in
    let call = helper ^ "(" ^ args ^ ")" in
    let body = if f.fsig.ret = TNone then call ^ ";" else "return " ^ call ^ ";" in
    let fwd = C.DText (Printf.sprintf "%sinline %s %s(%s) { %s }"
                         (template_prefix f) (func_ret f) (func_decl_cpp f) (String.concat ", " params) body) in
    decl :: [ C.DBlank ] @ List.concat_map (fun d -> [ d; C.DBlank ]) overloads @ [ fwd ]
  end

(* Whether each reference that an object of the class holds is one word of it, which a store writes whole: a thread that marks the
   shared heap may then trace the object while others store into it, with no lock (docs/design/threads-gc.md section 20). Not a value of
   several words with a reference in it, and of the classes above it only the program's own. *)
let rec by_words (c : cls) =
  let word (t : ty) = match t with
    | TInt | TStr | TList _ | TDict _ -> true
    | (TClass k | TOptional (TClass k)) when not k.value -> not k.cbuiltin && k.chost = None && not (is_protocol k)
    | t -> not (holds_references t) in
  not c.value && c.ckind = CKPlain && c.chost = None && not c.cbuiltin && List.for_all (fun (f : field) -> word f.fty) c.fields
  && (match c.base with None -> true | Some b -> by_words b)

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
            qual = " const"; inits = []; body = calls; fields = []; fsrc = None; prefix = "" }

(* A closure: a struct of the captured values, whose operator() is the body. The captures
   are read only, so copying them when the closure is made reads what CPython reads when it
   runs. Made into a snakehead::fn (a heap object holding the struct) where it is stored. *)
let lower_closure ?(out_of_line = false) (m : module_) src (f : func) : C.decl * C.decl list =
  in_fact_scope ~body:(func_key f) (fact_owner_func f) @@ fun () ->
  let as_params = List.map (fun (v : var) -> { pname = v.vname; pty = v.vty; pdefault = None; pvar = v; pkind = Positional }) f.captures in
  let fx = make_fctx ~captured:f.captures m src ~ret:f.fsig.ret ~self_cls:f.captures_self ~params:(f.fsig.params @ as_params) ~body:f.body ~gen:None ~is_exit:false in
  (* in a method: self is the field self_ *)
  let fx = if f.captures_self <> None then { fx with self_via = Some "self_" } else fx in
  let body = finish_body fx (lblock fx top_sx f.body) in
  let body = shadow_frame ~recursive:(Semantic.Effects.is_recursive_func f) ~allocates:(Semantic.Effects.func_steps f) ~enter:(Semantic.Effects.counts_func f) ~hir:f.body f.fsig.params body in
  let body = with_frame ~room:(Semantic.Effects.frame_bytes f.fsig.params f.body) ~enter:(Semantic.Effects.counts_func f) ~poll:(Semantic.Effects.polls_at_entry_func f) m ~name:(if f.name = "lambda" then "<lambda>" else f.name) ~line:f.floc_.line ~ret:(func_ret f) body in
  let name = closure_struct f in
  (* in a generic function: a template of its type parameters *)
  let struct_name = template_prefix f ^ name in
  let by_value = assigned_params f.fsig.params f.body in
  let params = param_decls ~by_value f.fsig.params in
  let call = { C.comment = []; ret = func_ret f; name = "operator()"; params;
               qual = ""; inits = []; body; fields = []; fsrc = Some (def_id m f.floc_); prefix = "" } in
  let self_field = match f.captures_self with
    | Some c -> [ C.MField ((if c.value then cls_cpp c else cls_cpp c ^ "*"), "self_", C.NoInit) ]
    | None -> [] in
  let fields = self_field @ List.map (fun (v : var) -> C.MField (var_ty v, v.cname_, C.NoInit)) f.captures in
  (* (one that captures nothing is one object each time, which no typed code can tell; dynamic code compares functions) *)
  let fields = if fields = [] && Hashtbl.length Semantic.Types.dynamic_mods > 0 then [ C.MText "static constexpr bool made_anew = true;" ] else fields in
  (* in a method, the class and the closure need each other: operator() is defined after
     the class *)
  if out_of_line then
    (* in a generic method: a struct template, its operator() defined after the class *)
    (C.DStruct (header_comment src ~decorators:[] f.floc_, struct_name, None,
                fields @ [ C.MText (Printf.sprintf "%s operator()(%s);" (func_ret f) (String.concat ", " params)); trace_method fields ],
                Some (def_id m f.floc_)),
     (* (the defaults are the declaration's) *)
     [ C.DFunc { call with name = name ^ template_args f.fast.type_params ^ "::operator()";
                           params = param_decls ~by_value ~defaults:false f.fsig.params; prefix = template_prefix f;
                           comment = header_comment src ~decorators:[] f.floc_ } ])
  else (C.DStruct (header_comment src ~decorators:[] f.floc_, struct_name, None, fields @ [ C.MFunc call; C.MBlank; trace_method fields ],
                   Some (def_id m f.floc_)), [])

(* The C++ type arguments of combination [tys] of [f] (Hir.func.mono) whose instance is [g]: each
   constrained type parameter's type, the ones the combination keeps by name. *)
let mono_args (f : func) (tys : ty list) (g : func) =
  let keep = List.map (fun (t : Syntax.Ast.type_param) -> t.tname) g.fast.type_params in
  let rest = ref tys in
  List.map (fun (t : Syntax.Ast.type_param) ->
      if List.mem t.tname keep then Semantic.Names.cpp t.tname
      else match !rest with
        | ty :: tl -> rest := tl; cty ty
        | [] -> internal "%s: fewer types than constrained type parameters" f.name) f.fast.type_params

(* A generator: a heap object whose next() is a switch-based state machine. With [specialise]
   (the type arguments of a combination of a constrained generic generator, as C++), the
   state machine is an explicit specialisation of the generator's class template; a partial one
   where the combination keeps type parameters (those of [f]). *)
let lower_generator ?(deferred = false) ?(specialise : string list option = None) (m : module_) src (f : func) : C.decl list * C.decl list =
  in_fact_scope ~body:(func_key f) (fact_owner_func f) @@ fun () ->
  let elt = Option.get f.generator in
  let closes = gen_closes f in
  let base_y, base_s, base_r = match f.fsig.ret with
    | TGen (y, s, r) -> (y, s, r)
    | TCoro t -> (elt, TNone, t)
    | _ -> (elt, TNone, TNone) in
  let base = Printf.sprintf "snakehead::Generator<%s, %s, %s>" (cty base_y) (cty base_s) (cty base_r) in
  let delegates_sent =
    let found = ref false in
    List.iter (iter_stmt (fun (s : stmt) -> match s.s with
        | YieldFrom ({ ty = TGen (_, s', _); _ }, _) when s' <> TNone -> found := true
        | _ -> ())) f.body;
    !found in
  let shared = { regions = 0; members = []; closes; sends = base_s <> TNone; elt_ty = cty elt; send_ty = base_s; handles = false } in
  let g = { next_state = 0; state_var = "state"; exit_value = "-1"; top = true; shared } in
  let fx = make_fctx ~frameless:(frameless m f.name) m src ~ret:TNone ~self_cls:None ~params:f.fsig.params ~body:f.body ~gen:(Some g) ~is_exit:false in
  let fx = { fx with tail_guard = None } in
  let body = lblock fx top_sx f.body in
  (* the cells of the locals a closure shares: made when the generator starts *)
  let sites, frame_decls = List.partition (fun (x : C.stmt) -> match x.st with C.Decl (t, _, _) -> t = Lexpr_calls.site_ty | _ -> false) !(fx.frame_decls) in
  let sites = List.filter_map (fun (x : C.stmt) -> match x.st with
      | C.Decl (_, n, init) -> Some (C.MField ("static inline constinit const snakehead::dyn::Site", n, init))
      | _ -> None) sites in
  let cells = List.map (fun (x : C.stmt) -> match x.st with
      | C.Decl (_, n, C.Eq e) -> { x with st = C.ExprS (C.Bin ("=", C.Id n, e)) }
      | _ -> internal "%s: a frame declaration in a generator" f.name) frame_decls in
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
  (* the generator's frame (E3): each of its machine functions declares its fn_, which
     the tests' traceback entries name (Lctx.tb_entry) and which marks the function in the source
     map as part of the generator's frame ([[maybe_unused]]: Cppgen.Emit.fn_constant); none in a
     module of stdlib/, whose frames a traceback does not show (4.8) *)
  let gfn = if frameless m f.name then []
    else [ C.s (C.Decl ("[[maybe_unused]] static constexpr snakehead::Function", "fn_",
                        C.Brace [ C.Id (c_string (Syntax.Redefined.written_name (Option.value (Syntax.Ctxmgr.source_name f.name f.floc_.line) ~default:f.name)));
                                  file_name (); C.Line f.floc_.line ])) ] in
  (* the regions' members, by region: their bodies are machines too, which need the same
     treatment *)
  let extra = List.stable_sort (fun (a, _, _) (b, _, _) -> compare a b) shared.members
              |> List.map (fun (_, mem, machine) ->
                  match mem with
                  | C.MFunc fn when machine -> C.MFunc { fn with body = gfn @ blank_lines m (hoist fn.body) }
                  | C.MFunc fn -> C.MFunc { fn with body = gfn @ blank_lines m fn.body }
                  | mem -> mem) in
  let extra_fields = List.filter (function C.MField _ -> true | _ -> false) extra in
  let extra_funcs = List.concat_map (function C.MField _ -> [] | mem -> [ C.MBlank; mem ]) extra in
  (* what a finished generator lets go of (snakehead::suspending calls it), as CPython clears
     a finished frame: the exception it handled, and those its regions and clauses kept *)
  let held_excs = List.filter_map (function
      | C.MField ("snakehead::BaseException*", n, _) -> Some n | _ -> None) extra_fields in
  let holds_exc = shared.handles || held_excs <> [] in
  let release = hidden_cpp "release" in
  let release_fn =
    if not holds_exc then []
    else [ C.MBlank;
           C.MFunc { C.comment = [ "Lets go of the exceptions it kept, when it has finished." ];
                     ret = "void"; name = release; params = []; qual = ""; inits = [];
                     body = List.map (fun n -> C.s (C.ExprS (C.Bin ("=", C.Id n, C.Id "nullptr"))))
                         ("this->exc_" :: held_excs);
                     fields = []; fsrc = None; prefix = "" } ] in
  let pvars = List.map (fun p -> p.pvar) f.fsig.params in
  let locals = List.filter (fun v -> not (List.exists (fun (p : var) -> p.vid = v.vid) pvars)) (collect_vars [] f.body) in
  let locals = List.sort (fun (a : var) b -> compare a.vid b.vid) locals in
  (* the variables of several except clauses spelled alike (`except KeyError as e` twice): one
     field, as no two of them are bound at once *)
  let locals = List.fold_left (fun acc (v : var) ->
      if List.exists (fun (w : var) -> w.cname_ = v.cname_ && var_ty w = var_ty v) acc then acc else acc @ [ v ]) [] locals in
  let gname = func_decl_cpp f in
  (* a generic generator: a class template of its type parameters; a combination of a
     constrained one: an explicit specialisation, `template <> struct G<Int>` *)
  let head, struct_name, gtype =
    match specialise with
    | Some args ->
      let name = gname ^ "<" ^ String.concat ", " args ^ ">" in
      let head = if f.fast.type_params = [] then "template <> " else template_prefix f in
      (head, head ^ name, name)
    | None ->
      let head = template_prefix f in
      let gtype = match f.fast.type_params with
        | [] -> gname
        | tps -> gname ^ "<" ^ String.concat ", " (List.map (fun (t : Syntax.Ast.type_param) -> Semantic.Names.cpp t.tname) tps) ^ ">" in
      (head, head ^ gname, gtype) in
  (* an explicit (full) specialisation: its members defined outside it have no template head *)
  let full = specialise <> None && f.fast.type_params = [] in
  (match Semantic.Cpp_shape.generator_member_clash f with
   | Some v -> internal "the local %s of generator %s is named as a member of its struct (Restrictions rejects it)" v.vname f.name
   | None -> ());
  let fields =
    List.map (fun (p : param) -> C.MField (cty p.pty, p.pvar.cname_, C.NoInit)) f.fsig.params
    @ List.map (fun (v : var) ->
        if v.raw then C.MField (raw_int (), v.cname_, C.Eq (C.Id "0"))
        else C.MField (var_ty v, v.cname_, C.NoInit)) locals
    @ !temps
    @ (if fx.need_returning then [ C.MField ("bool", fx.returning_name, C.Eq (C.Id "false")) ] else [])
  in
  (* the collector traces a generator from when it is made, and its cell is not cleared:
     a pointer field holds null until the body assigns it, and one of a type parameter's type,
     which may be a pointer, a value *)
  let null_init = List.map (function
      | C.MField (t, n, C.NoInit) when String.ends_with ~suffix:"*" t -> C.MField (t, n, C.Eq (C.Id "nullptr"))
      | C.MField (t, n, C.NoInit) when Shadow.maybe_pointer t -> C.MField (t, n, unset_value t)
      | mem -> mem) in
  let fields = null_init fields and extra_fields = null_init extra_fields in
  let ctor = { C.comment = []; ret = ""; name = gname; params = param_decls f.fsig.params;
               qual = ""; inits = List.map (fun (p : param) -> (p.pvar.cname_, C.Id p.pvar.cname_)) f.fsig.params;
               body = []; fields = []; fsrc = None; prefix = (if List.length f.fsig.params = 1 then "explicit " else "") } in
  (* each resumption counts its depth (SPEC.md 4.3), by snakehead::resume(), not SNK_ENTER:
     close() and throw() resume it with an exception pending. Past the limit it is finished, as
     CPython's (a later next() is StopIteration), RecursionError pending. Then
     snakehead::resuming: the exception it handles is the one being handled, until
     snakehead::suspending. That is next_, which a loop over a generator call calls; next()
     (virtual) also links the generator as the running one (running_, in its frame), for an
     error the runtime raises by a jump to finish it. A StopIteration leaving the body becomes
     RuntimeError where the machine leaves (raised_out, exit_stmt in lctx.ml: PEP 479). The
     machine itself is step_: while it runs the state is
     snakehead::running_state, and a resumption then raises ValueError (its first case); it
     leaves it at a yield's state, or -1 when it ends (an error the runtime raises by a jump
     finishes it too: finish_running in errors.cpp). *)
  (* where step_ resumes: hidden, as a local of the generator (a member) may be named resume *)
  let resume = hidden_cpp "resume" and step = hidden_cpp "step" and next_ = hidden_cpp "next" in
  let start =
    (if Semantic.Effects.counts_func f then
       (* (past the limit while it runs: left running, so that the re-entry is still ValueError) *)
       let room = Semantic.Effects.frame_bytes f.fsig.params f.body in
       let room = if room > Semantic.Effects.large_frame then [ C.Call (C.Id "snakehead::frame_room", [ C.Id (string_of_int room) ]) ] else [] in
       [ C.s (C.If (C.Un ("!", C.Call (C.Id "snakehead::resume", room)),
                    [ C.s (C.Check (C.Bin ("!=", C.Id "state", C.Id "snakehead::running_state"),
                                    C.s (C.ExprS (C.Bin ("=", C.Id "state", C.Id "-1")))));
                      C.s (C.Return (Some (C.Id "false"))) ], []));
         C.s (C.Decl ("snakehead::activation", "depth_", C.NoInit)) ]
     else [])
    @ [ C.s (C.ExprS (C.Call (C.Id "snakehead::resuming", [ C.Id "this" ])));
        C.s (C.Return (Some (C.Call (C.Id "snakehead::suspending", [ C.Id "this"; C.Call (C.Id step, [ C.Id "out" ]) ])))) ] in
  let next_fn = { C.comment = [ "next() without the running link: for a loop over the generator call, which nothing else holds." ];
                  ret = "bool"; name = next_; params = [ cty elt ^ "& out" ]; qual = ""; inits = [];
                  body = start; fields = []; fsrc = None; prefix = "SNK_ALWAYS_INLINE " } in
  let next = { C.comment = [ "The next value into `out`, or false when the generator is finished." ];
               ret = "bool"; name = "next"; params = [ cty elt ^ "& out" ]; qual = " override"; inits = [];
               (* next_ is called by compiled code alone, from a loop that holds the generator in
                  its frame, and the body's frame roots the rest (step_ below). next() is the
                  runtime's way in too (list(g), a key function's generator), whose frame may hold
                  what it made in no root: an unrooted frame while the body runs, so that what
                  the body calls collects nothing. *)
               body = (if Shadow.enabled () then [ C.s (C.Decl ("snakehead::Unrooted", "unrooted_", C.NoInit)) ] else [])
                      (* (SPEC.md 5.3: only the thread that made it resumes it) *)
                      @ (if !Syntax.Threads.on then
                           [ C.s (C.If (C.Call (C.Id "snakehead::elsewhere", [ C.Id "this" ]),
                                        [ C.s (C.Return (Some (C.Call (C.Id "snakehead::resumed_elsewhere", [ C.Id "this" ])))) ], [])) ]
                         else [])
                      @ [ C.s (C.Decl ("snakehead::RunningLink", "running_", C.NoInit));
                        C.s (C.ExprS (C.Call (C.Id "snakehead::link_running", [ C.Id "this"; C.Id "running_" ])));
                        C.s (C.Decl ("const bool", "yielded_", C.Eq (C.Call (C.Id next_, [ C.Id "out" ]))));
                        C.s (C.ExprS (C.Call (C.Id "snakehead::unlink_running", [ C.Id "running_" ])));
                        C.s (C.Return (Some (C.Id "yielded_"))) ];
               fields = []; fsrc = None; prefix = "" } in
  (* the machine's frame on the shadow stack: `this` (the body names its fields, its locals,
     without it), `out` (a yield's value, which the caller's slot keeps only once next_ has
     returned: a safe point comes after the yield's assignment) and the locals of the C++ body,
     pushed before the switch (a case label may not jump past it); its safe points where the
     generator counts its depth *)
  let step_frame body =
    if not (Shadow.enabled ()) then body
    else
      let () = uses_tests := true in
      (* by what it allocates, not by what steps: a call of it is no quiet one, and its locals, the fields of the
         generator, are traced with the object *)
      Shadow.frame ~context:"snakehead::ctx()" ~always:[ "this"; "out" ] ~recursive:(Semantic.Effects.is_recursive_func f) ~allocates:true
        ~enter:(Semantic.Effects.counts_func f) ~params:[ ("this", "decltype(this)"); ("out", "decltype(out)") ] body in
  let step_fn = { C.comment = [ "The machine: runs to the next yield (true) or to the end (false)." ];
                  ret = "bool"; name = step; params = [ cty elt ^ "& out" ]; qual = ""; inits = [];
                  body = gfn @ blank_lines m @@ step_frame [
                           C.s (C.Decl ("const int", resume, C.Eq (C.Id "state")));
                           C.s (C.ExprS (C.Bin ("=", C.Id "state", C.Id "snakehead::running_state")));
                           C.s (C.Switch (C.Id resume,
                                          C.s (C.Case "case snakehead::running_state:")
                                          :: C.s (C.Return (Some (C.Call (C.Id "snakehead::detail::already_running", []))))
                                          :: C.s (C.Case "case 0:") :: body));
                           C.s (C.ExprS (C.Bin ("=", C.Id "state", C.Id "-1")));
                           C.s (C.Return (Some (C.Id "false"))) ];
                  fields = []; fsrc = None; prefix = "" } in
  let comment = header_comment src ~decorators:(claim_locs f.noalloc f.noraise) f.floc_ @ doc_comment f.fdoc
                @ [ (match f.fsig.ret with
                    | TCoro _ -> "A coroutine: a state machine on the heap, which yields what it waits on; `state` says where next() resumes."
                    | _ -> "A generator: a state machine on the heap; `state` says where next() resumes.") ] in
  let funcs = extra_funcs @ [ C.MBlank; C.MFunc step_fn; C.MBlank; C.MFunc next_fn; C.MBlank; C.MFunc next ] @ release_fn @ [ C.MBlank; trace_method ~base (fields @ extra_fields) ] in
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
             C.DBlank :: C.DFunc { fn with name = gtype ^ "::" ^ fn.name; qual;
                                    (* a full specialisation's out-of-line member has no
                                       `template <>` of its own *)
                                    prefix = (if full then fn.prefix else head ^ fn.prefix) } :: ds)
          | C.MBlank -> (ms, ds)
          | mem -> (mem :: ms, ds)) funcs ([], []) in
  ([ C.DStruct (comment, struct_name ^ " final", Some base,
               (C.MText "static const snakehead::GcType gc_type;"
                :: C.MText "static const snakehead::Descriptor descriptor;"
                :: C.MText (Printf.sprintf "static constexpr bool handles_exc = %b;" shared.handles)
                :: C.MText (Printf.sprintf "static constexpr bool holds_exc = %b;" holds_exc)
                (* a generator that closes is closed when dropped (SPEC.md 5.2 A8): the collector
                   hands it over (its gc_type's keep), or the program's end closes it *)
                :: (if closes then [ C.MText "void close_dropped() override { snakehead::close_generator(this); }" ] else [])
                (* (annotated Iterator[Y], though a generator it yields from takes what it is sent: dynamic code is told, where it sends) *)
                @ (if base_s = TNone && delegates_sent then [ C.MText "bool takes_sent() const override { return true; }" ] else [])
                @ (if head = "" then [] else
                      (* the members of a dependent base are named through it *)
                      List.map (fun n -> C.MText (Printf.sprintf "using %s::%s;" base n)) [ "state"; "sent"; "returned" ])
                @ sites @ fields @ extra_fields)
               @ [ C.MBlank; C.MFunc ctor ]
               @ (if deferred then C.MBlank :: funcs else funcs),
               Some (def_id m f.floc_));
    (* rescan: a generator's fields change without the write barrier, so a mark traces it again
       at its end *)
    C.DText (Printf.sprintf "%sconst snakehead::GcType %s::gc_type{sizeof(%s), &snakehead::trace_object<%s>, nullptr, true, 0, &%s::descriptor%s};"
               (if full then "" else head) gtype gtype gtype gtype
               (if closes then Printf.sprintf ", nullptr, false, nullptr, &snakehead::keep_suspended<%s>" gtype else ""));
    C.DText (Printf.sprintf "%sconst snakehead::Descriptor %s::descriptor{\"%s\", nullptr, &%s::gc_type, nullptr, 0, snakehead::Kind::Class, 0, snakehead::object_offset_of<%s>};"
               (if full then "" else head) gtype f.name gtype gtype) ], defs)

(* A constrained generic generator (or async function) checked once per combination of its
   constraints (Hir.func.mono): the generator's class template declared, then an explicit
   specialisation of the state machine per combination, so that calls (snakehead::make<Name<Int>>)
   are as for any generic generator. *)
let lower_mono_generator ?(deferred = false) (m : module_) src (f : func) : C.decl list * C.decl list =
  let primary = C.DText (Printf.sprintf "%sstruct %s;" (template_head f.fast.type_params) (func_decl_cpp f)) in
  let parts = List.map (fun (tys, (g : func)) ->
      g.raises <- f.raises; g.fails <- f.fails; g.unsafe <- f.unsafe;
      lower_generator ~deferred ~specialise:(Some (mono_args f tys g)) m src g) f.mono in
  (primary :: List.concat_map (fun (ds, _) -> C.DBlank :: ds) parts,
   List.concat_map snd parts)

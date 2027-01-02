(* SPDX-License-Identifier: MIT *)
(* Functions, classes, generators and the module: one C++ module per Python
   module (specification 7.5), plus the entry point's translation unit.

   Its parts are the files that it opens below, each of which uses only those before it. *)

open Hir
open Cnames
open Comments
open Lctx
open Lexpr_values
open Lexpr
open Enum_cpp
open Decls_setup
open Decls_functions
open Decls_classes
module C = Cppgen.Cpp
module An = Analysis

(* -- the module's variables and initialisation (Check.module_init) ------------------ *)

let init_name = Semantic.Names.hidden "init"

let start_name = Semantic.Names.hidden "start"

(* The module's variables, in the order its initialisation first assigns them, and the
   initialisation (None without one). *)
let module_vars (m : module_) =
  match List.find_map (function IFunc f when f.name = init_name -> Some f | _ -> None) m.items with
  | None -> ([], None)
  | Some f ->
    let vs = ref [] in
    let add (v : var) = if v.vglobal = Some m.mod_name && not (List.memq v !vs) then vs := !vs @ [ v ] in
    List.iter (iter_stmt (fun (s : stmt) ->
        match s.s with
        | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> add v
        | Unpack (vs', _) -> List.iter add vs'
        | With (_, Some v, _, _, _) -> add v
        | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter add h.hvar) hs
        | _ -> ())) f.body;
    (!vs, Some f)

(* A module variable at namespace scope, set by the initialisation. Its value before that
   allocates nothing: a list, dict, set or frozenset is null until the initialisation assigns
   it (a container made during static initialisation would be on the heap, unrooted, until the
   initialisation registers the variables' tracer), a union holding None is None, another
   union its first member's value. *)
let var_decl (v : var) =
  let rec unset (t : ty) =
    match t with
    | TList _ | TDict _ | TSet _ | TByteArray | TArray _ -> Some (cty t ^ "::of_object(nullptr)")
    | TFrozenSet _ -> Some (cty t ^ "(nullptr)")
    | TTupleOf t' -> Some (Printf.sprintf "%s(snakehead::list<%s>::of_object(nullptr))" (cty t) (cty t'))
    | TOptional t' -> unset t'
    | TMaybe t' -> unset (or_none t')
    | TTuple ts when List.exists (fun t -> unset t <> None) ts ->
      Some (cty t ^ "{" ^ String.concat ", " (List.map (fun t -> Option.value (unset t) ~default:(cty t ^ "{}")) ts) ^ "}")
    | TUnion [ (TVar _ as v); TNone ] -> Some ("snakehead::none_of<" ^ cty v ^ ">()")
    | TUnion ts when List.mem TNone ts -> Some (cty t ^ "{std::monostate{}}")
    | TUnion (first :: _) -> Option.map (fun x -> cty t ^ "{" ^ x ^ "}") (unset first)
    | _ -> None in
  match (if v.raw || v.boxed then None else unset v.vty) with
  | Some init -> C.DText (Printf.sprintf "inline %s %s = %s;" (var_ty v) v.cname_ init)
  | None -> C.DText (Printf.sprintf "inline %s %s{};" (var_ty v) v.cname_)

(* The initialisation: it runs once (the first import of the module that runs it; a diamond of
   imports runs it once), registers the variables that hold references as roots of the
   collector, then runs the module's top (Check.module_init). *)
let lower_init (m : module_) src (f : func) (vars : var list) : C.decl list =
  in_fact_scope ~body:(func_key f) (fact_owner_func f) @@ fun () ->
  let traced = List.filter (fun (v : var) -> holds_references v.vty) vars in
  let tracer_name = Semantic.Names.cpp (Semantic.Names.hidden "trace") in
  (* hidden: a module variable that is a root may itself be named t *)
  let tracer_param = Semantic.Names.cpp (Semantic.Names.hidden "tracer") in
  (* in a program with threads those that no started thread's code touches apart (Thread_vars): the main thread's *)
  let own, traced = if !Syntax.Threads.on then List.partition Semantic.Thread_vars.is_own traced else ([], traced) in
  let own_name = Semantic.Names.cpp (Semantic.Names.hidden "trace_own") in
  let tracer_of comment name vars =
    if vars = [] then []
    else [ C.DFunc { comment = [ comment ]; ret = "void"; name;
                     params = [ "snakehead::Tracer& " ^ tracer_param; "void*" ]; qual = " noexcept"; inits = []; fields = []; fsrc = None; prefix = "inline ";
                     body = List.map (fun (v : var) -> C.s (C.ExprS (C.Call (C.Id "snakehead::trace", [ C.Id tracer_param; C.Id v.cname_ ])))) vars };
           C.DBlank ] in
  let tracer = tracer_of "The module variables that hold references: roots of the collector." tracer_name traced
    @ tracer_of "Those that only the main thread touches." own_name own in
  let lowered = Lctx.init_of := Some m.mod_name; Fun.protect ~finally:(fun () -> Lctx.init_of := None) (fun () -> lower_func m src f) in
  match lowered with
  | C.DFunc d ->
    let done_ = Semantic.Names.cpp (Semantic.Names.hidden "done") in
    let rooted = Semantic.Names.cpp (Semantic.Names.hidden "rooted") in
    let top = Semantic.Names.cpp (Semantic.Names.hidden "top") in
    (* the top itself, in a function of its own: a raise in it returns from there *)
    let top_fn = C.DFunc { d with comment = [ Printf.sprintf "%s's top, which the initialisation runs." m.file ]; name = top } in
    let roots =
      if traced = [] && own = [] then []
      else [ C.s (C.Decl ("static bool", rooted, C.Eq (C.Id "false")));
             C.s (C.If (C.Un ("!", C.Id rooted),
                        [ C.s (C.ExprS (C.Bin ("=", C.Id rooted, C.Id "true"))) ]
                          @ (if traced = [] then [] else [ C.s (C.ExprS (C.Call (C.Id (if !Syntax.Threads.on then "snakehead::add_module_roots" else "snakehead::add_root_tracer"), [ C.Id ("&" ^ tracer_name); C.Id "nullptr" ]))) ])
                          @ (if own = [] then [] else [ C.s (C.ExprS (C.Call (C.Id "snakehead::add_own_roots", [ C.Id ("&" ^ own_name); C.Id "nullptr" ]))) ]), [])) ] in
    let body =
      if !Syntax.Threads.on then
        (* two threads may import it at once: one runs the top, the other waits until it is done;
           on the thread that runs it (a cycle of imports) it goes on, as CPython's does *)
        [ C.s (C.Decl ("static constinit snakehead::threading::Import", done_, C.NoInit));
          C.s (C.If (C.Un ("!", C.Call (C.Dot (C.Id done_, "begin"), [])), [ C.s (C.Return None) ], [])) ]
        @ roots
        @ [ C.s (C.ExprS (C.Call (C.Id top, []))); C.s (C.ExprS (C.Call (C.Dot (C.Id done_, "end"), [ C.Un ("!", raised) ]))) ]
      else
      [ C.s (C.Decl ("static bool", done_, C.Eq (C.Id "false")));
        C.s (C.If (C.Id done_, [ C.s (C.Return None) ], []));
        C.s (C.ExprS (C.Bin ("=", C.Id done_, C.Id "true"))) ]
      @ roots
      @ [ C.s (C.ExprS (C.Call (C.Id top, [])));
          (* a top that raised runs again at the next import, as CPython imports a module whose
             top raised again (it is not left in sys.modules) *)
          C.s (C.If (raised, [ C.s (C.ExprS (C.Bin ("=", C.Id done_, C.Id "false"))) ], [])) ] in
    tracer @ [ top_fn; C.DBlank;
               C.DFunc { d with comment = [ Printf.sprintf "The module's initialisation (%s's top): it runs once, at the first import of the module (again after one that raised)." m.file ];
                                body } ]
  | d -> [ d ]

(* -- the module ------------------------------------------------------------------- *)

type output = {
  cppm : C.file;
  main_cpp : C.file option;
  facts : (string * (string * string) list) list;
      (** B6: the whole-program facts lowering read, by the function, method or class whose
          lowering read them (Semantic.Facts); empty unless the build is timed. *)
}

(* The line of the main guard's call (`if __name__ == "__main__": main()`): the generated main
   gives run_main a <module> frame at it (E3), CPython's outermost frame of an exception
   that main leaves, since the call itself is the generated main's and passes no test. *)
let guard_call_line (m : module_) =
  (* (most modules have none: a large one is not parsed again to find that) *)
  let named =
    let w = "__main__" and t = m.source in
    let rec at i = match String.index_from_opt t i '_' with
      | Some i when i + String.length w > String.length t -> false
      | Some i -> String.sub t i (String.length w) = w || at (i + 1)
      | None -> false in
    at 0 in
  if not named then None else
  match Syntax.Parse.module_ m.source with
  | exception _ -> None
  | ast ->
    List.fold_left (fun acc (st : Syntax.Ast.stmt) ->
        match (Syntax.Ast_walk.is_main_guard st, st.s) with
        | Some _, Syntax.Ast.If (_, [ call ], []) -> Some call.sloc.line
        | _ -> acc) None ast.body

(* [entry]: the C++ function the generated main calls (entry in [host] of snakehead.toml);
   without it, the module's `main`; with main in [host] no main is generated. *)
let lower_module ?entry ?runner ?(program_file = "") ?(hand_written_main = false) ?(registered = false) (m : module_) : output =
  (* B6: with --timings, record the whole-program facts the lowering reads, so that a
     lowering cache's key can include them (Semantic.Facts). *)
  if !Syntax.Timing.enabled then Semantic.Facts.start ();
  Hashtbl.reset includes;
  named_in := None;
  called_from_outside := hand_written_main;
  Hashtbl.reset An.quiet_calls;
  Hashtbl.reset An.asked;
  Syntax.Threads.in_library := Semantic.Stdmods.is_std_module m.mod_name;
  Known_classes.here := m.mod_name;
  uses_tests := false;
  uses_file := false;
  Hashtbl.reset used_modules;
  enter_mod m.mod_name;
  fixed_helper := false;
  Reflect_tables.reset ();
  union_helper := false;
  (* each closure's struct name: an ordinal within the module, in the order the checker
     collected them, so that it does not hold a line (B6) *)
  let seen = ref [] and n = ref 0 in
  let closure_funcs = List.map fst m.closures @ List.map fst m.method_closures in
  Cnames.set_closure_names (List.filter_map (fun (f : func) ->
      if List.exists (fun (g, _) -> g == f) !seen then None
      else begin
        let name = Printf.sprintf "%s_closure_%d" (closure_base f) !n in
        incr n;
        seen := (f, name) :: !seen;
        Some (f, name)
      end) closure_funcs);
  (* the names CPython gives the closures as function values (outer.<locals>.inner) *)
  Lexpr_calls.closure_names := closure_qualnames m;
  let src = source_of m in
  let ns = namespace_of m.mod_name in
  let order = Module_order.plan m in
  let m = { m with items = order.ordered } in
  let out_of_line = order.out_of_line and gens_in_body = order.gens_in_body in
  let used_early = order.used_early and forward = order.forward in
  prototyped := used_early;
  (* each item, and whether it is exported: private names (_x, or not in __all__) are not *)
  let prev_const = ref false in
  let pending = ref [] in   (* out-of-line methods, emitted after the last class *)
  let last_class = List.fold_left (fun acc x -> match x with IClass c -> Some c | _ -> acc) None m.items in
  (* the module's variables: after the classes (their types may be value classes), before the
     methods defined out of line, the generators and the functions, which may read them
     (Module_order moves the methods reading one out of line) *)
  let mod_vars, _ = module_vars m in
  (* a private one too is in the exported part: MSVC does not define an inline variable of the
     module interface that is not exported (LNK2001); no other module names it (Restrictions) *)
  let var_pieces = List.map (fun (v : var) -> (true, [ var_decl v ])) mod_vars in
  let var_pieces = if var_pieces = [] then [] else (fst (List.hd var_pieces), [ C.DBlank ]) :: var_pieces in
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
  (* The prototypes, each with the Protocol of this module it stands after: the last that
     constrains a type parameter of it (template_head names its concept); None: before every class *)
  let protos = Hashtbl.fold (fun _ (g : func) acc -> g :: acc) used_early []
               |> List.filter (fun (g : func) -> g.generator = None)
               |> List.sort (fun (a : func) b -> compare a.floc_.line b.floc_.line)
               |> List.concat_map (fun (g : func) ->
                   let constrains (c : cls) =
                     List.exists (fun (t : Syntax.Ast.type_param) -> match Hashtbl.find_opt protocol_tvars t.tname with Some p -> p == c | None -> false)
                       g.fast.type_params in
                   let after = List.fold_left (fun acc i -> match i with IClass c when constrains c -> Some c | _ -> acc) None m.items in
                   let proto prefix (f : func) name =
                     (after,
                      (not (List.mem g.name m.private_names),
                       C.DText (Printf.sprintf "%s%s %s(%s);" prefix (func_ret f) name
                                  (String.concat ", " (param_decls ~by_value:(assigned_params f.fsig.params f.body) ~defaults:false f.fsig.params))))) in
                   (* the explicit specialisations of a constrained one too (lower_mono): C++ takes none
                      after the call that would instantiate it *)
                   proto (template_prefix g ^ inline_prefix m g) g (func_decl_cpp g)
                   :: List.filter_map (fun (tys, (i : func)) ->
                       if i.fast.type_params <> [] then None
                       else Some (proto "template <> inline " i (func_decl_cpp g ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">"))) g.mono) in
  (* the methods checked once for each type that a method written before them calls: their specialisations are declared
     before the first body, as C++ takes none after the call that would instantiate it *)
  mono_protos := [];
  let mono_early =
    let early = ref [] and passed = ref [] in
    List.iter (function
        | IClass c ->
          List.iter (fun (me : meth) ->
              passed := me :: !passed;
              let used (o : meth) = if o.mmono <> [] && not (List.memq o !passed) && not (List.memq o !early) then early := o :: !early in
              List.iter (Semantic.Ordered_args.iter_all (fun (x : expr) -> match x.e with
                  | Call ((GenericMethod (o, _) | Method o), _, _) ->
                    used (match List.find_opt (fun (k : meth) -> k.mname = o.mname) (generic_of o.mcls).methods with Some k -> k | None -> o)
                  | _ -> ()))
                (if me.mmono = [] then [ me.mbody ] else List.map (fun (_, (g : meth)) -> g.mbody) me.mmono)) c.methods
        | _ -> ()) m.items;
    !early in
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
          let fwd = if (match first_gen with Some g -> g == f | None -> false) && made_later <> [] then
              List.concat_map (fun (g : func) ->
                  if g.mono <> [] then
                    C.DText (Printf.sprintf "%sstruct %s;" (template_head g.fast.type_params) (func_decl_cpp g))
                    :: List.map (fun (tys, (i : func)) -> C.DText (Printf.sprintf "%sstruct %s<%s>;"
                                                          (if i.fast.type_params = [] then "template <> " else template_head i.fast.type_params)
                                                          (func_decl_cpp g) (String.concat ", " (mono_args g tys i)))) g.mono
                  else [ C.DText (Printf.sprintf "struct %s;" (func_decl_cpp g)) ]) made_later @ [ C.DBlank ] else [] in
          List.concat closures @ fwd
          @ (if f.generator <> None then begin
              let ds, defs = if f.mono <> [] then lower_mono_generator ~deferred:(List.memq f deferred) m src f
                             else lower_generator ~deferred:(List.memq f deferred) m src f in
              gen_defs := !gen_defs @ defs;
              ds @ (if (match last_gen with Some g -> g == f | None -> false) then !gen_defs else [])
            end else if f.mono <> [] then lower_mono m src f
            else if f.name = init_name then lower_init m src f mod_vars
            else [ lower_func m src f ])
      in
      let is_const = match item with IConst _ -> true | _ -> false in
      let sep = if is_const && !prev_const then [] else [ C.DBlank ] in
      prev_const := is_const;
      let flush () =
        let p = !pending in
        pending := [];
        let declared = List.concat_map (fun ((me : meth), ds) ->
            if List.memq me mono_early then List.map (fun d -> (not (List.mem me.mcls.cname m.private_names), d)) ds else []) (List.rev !mono_protos) in
        List.map (fun (e, d) -> (e, [ d ])) (declared @ p) in
      let after = match (item, last_class, last_gen) with
        | IFunc f, _, Some g when methods_make_gens && f == g -> flush ()
        | IClass c, Some l, _ when c == l && not (methods_make_gens && last_gen <> None) -> var_pieces @ flush ()
        | IClass c, Some l, _ when c == l -> var_pieces
        | _ -> [] in
      let mine = match item with
        | IClass c -> List.filter_map (function Some p, (e, d) when p == c -> Some (e, [ C.DBlank; d ]) | _ -> None) protos
        | _ -> [] in
      (exported, sep @ ds) :: mine @ after) m.items in
  let protos = List.filter_map (fun (after, p) -> if after = None then Some p else None) protos in
  let fwd = List.map (fun (c : cls) -> (not (List.mem c.cname m.private_names),
                                        C.DText (Printf.sprintf "%sstruct %s;" (template_head c.tparams) (cls_name c)))) forward in
  let pre = fwd @ protos in
  (* the message of an OverflowError of i32(x) and the like; not inlined, so that the
     error is reported at the caller's line (whose number, unused, keeps two calls from being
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
        (helper "union_text_" "str_text" "None" @ [ "" ] @ helper "union_repr_" "repr_text" "None" @ [ "" ])
      @ pre
    end in
  (* snakehead.ffi's libraries, symbols and wrappers (Ffi_cpp), before the functions that call
     them *)
  let pre = List.map (fun d -> (false, d)) (Ffi_cpp.decls m.mod_name) @ pre in
  (* reflection's string pool, which the member tables point into (N6) *)
  let pre = List.map (fun d -> (false, d)) (Reflect_tables.pool_decls ()) @ pre in
  let pieces = if last_class = None then var_pieces @ pieces else pieces in
  let pieces = enum_pieces @ (if pre <> [] then List.map (fun (e, d) -> (e, [ d ])) pre @ [ (fst (List.hd pre), [ C.DBlank ]) ] else []) @ pieces in
  (* the names of a dynamic module's classes (Dyn_tables), after everything they reach, and a host's record of the
     module (Register_cpp) *)
  let pieces =
    let default_of = function
      | None | Some { e = Local { vglobal = None; _ }; _ } -> None
      | Some { e = Call (Builtin { bk = Dyn "builtin:omitted"; _ }, _, _); _ } as d -> Option.map default_cpp d
      | Some d -> (match lexpr (const_fctx ()) top_sx d with
          | [], e -> Some (Cppgen.Emit.expr e)
          (* (a dynamic operation held first, dict(): what it raises is tested with the other arguments) *)
          | { C.st = C.Decl (_, t, C.Eq x); _ } :: ([] | [ { C.st = C.Test _ | C.Check _; _ } ]), C.Id t' when t = t' -> Some (Cppgen.Emit.expr x)
          | _ -> None) in   (* (statements before it) *)
    let pieces =
      if not registered then pieces
      else begin
        let init = if List.exists (function IFunc f -> f.name = init_name | _ -> false) m.items then Some (Semantic.Names.cpp init_name) else None in
        pieces @ [ (true, C.DBlank :: Register_cpp.module_record ~cpp_name:method_cpp_name ~default_of ~init mod_vars m) ]
      end in
    match List.concat_map (function
        | IClass c -> Dyn_tables.class_decls ~cpp_name:method_cpp_name ~default_of mod_vars c
        | _ -> []) m.items with
    | [] -> pieces
    | ts -> pieces @ [ (true, C.DBlank :: List.concat_map (fun t -> [ C.DText t; C.DBlank ]) ts) ] in
  (* what C calls of the module's functions (snakehead.ffi's extern "Python"), after them *)
  let pieces =
    let cpp_name n = match List.find_map (function IFunc f when f.name = n -> Some (func_cpp f) | _ -> None) m.items with
      | Some c -> c
      | None -> failwith "internal error: a callback's function" in
    match Ffi_cpp.callbacks m.mod_name ~cpp_name with
    | [] -> pieces
    | ds -> pieces @ [ (false, ds) ] in
  (* (exported as a private variable is, above) *)
  let pieces =
    if not !uses_file then pieces
    else (true, [ C.DText (Printf.sprintf "inline constexpr const char* snk_file_ = %s;" (c_string m.file)); C.DBlank ]) :: pieces in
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
                 "Generated by Snakehead from " ^ m.file ^ ". Class and function definitions carry their Python";
                 "line and signature; a statement carries its Python line only where the C++";
                 "does not read like the Python." ]
               @ (match m.doc with Some d -> "" :: doc_comment (Some d) | None -> []) in
  (* (std::as_const, which the check's calls are written with: Shadow) *)
  if Lazy.force Shadow.checked then Hashtbl.replace includes "utility" ();
  let incs = List.sort compare (Hashtbl.fold (fun k () acc -> k :: acc) includes []) in
  let host_headers = List.filter_map (function HostHeader h -> Some (Filename.basename h) | HostModule _ -> None) m.host_imports in
  let host_modules = List.filter_map (function HostModule n -> Some n | HostHeader _ -> None) m.host_imports in
  (* the program's modules it imports, and those whose names it uses through them *)
  let user_modules = List.sort_uniq compare (m.imports @ Hashtbl.fold (fun k () acc -> k :: acc) used_modules []) in
  let local_includes = (if !uses_tests then [ "snakehead/check.hpp" ] else []) @ host_headers in
  let cppm = { C.header; pragma_once = false; includes = incs; local_includes; module_name = Some m.mod_name;
               imports = ("snakehead" :: host_modules) @ user_modules; decls; names = [] } in
  let guard = if entry = None && runner = None && m.main <> None && not hand_written_main then guard_call_line m else None in
  let entry = match (entry, m.main) with
    | Some e, _ -> Some e
    | None, _ when List.exists (function IFunc f -> f.name = start_name | _ -> false) m.items ->
      Some (ns ^ "::" ^ Semantic.Names.cpp start_name)   (* the initialisation, then main *)
    | None, Some f -> Some (ns ^ "::" ^ f.name)
    | None, None -> None
  in
  let main_cpp =
    if hand_written_main then None
    else match entry with
      | None -> internal "no entry point (Restrictions.entry_point rejects it)"
      | Some entry ->
        (* runner in [host]: the host's function runs the entry (and then, an engine, its frame
           loop at script depth 0); it comes from a host module the program's first module imports *)
        let run, host_imports = match runner with
          | Some r -> (r, host_modules)
          | None -> ("snakehead::run_main", []) in
        (* a runner also gets the first module's source file (absolute, with forward slashes) in a
           development build (source-path = true in [host]), where it finds the game's files as CPython
           finds them next to the script; otherwise nullptr: no path of the build machine is kept
           in the executable *)
        let program_arg = match runner with
          | None -> []
          | Some _ when program_file = "" -> [ C.Id "nullptr" ]
          | Some _ ->
            let f = if Filename.is_relative program_file then Filename.concat (Sys.getcwd ()) program_file else program_file in
            let f = String.map (fun c -> if c = Char.chr 92 then '/' else c) f in
            [ C.Id (c_string f) ] in
        Some { C.header = [ Printf.sprintf "The entry point of the %s program (generated by Snakehead). It is an ordinary" ns;
                            "translation unit, not part of the module, because `main` may not belong to a named module." ];
               pragma_once = false;
               includes = []; local_includes = []; module_name = None; imports = [ "snakehead" ] @ host_imports @ [ m.mod_name ];
               decls =
                 (* an int of a fixed size: the program and the runtime's headers must agree on it (runtime/mcu/build.py
                    reads the size here) *)
                 (if !Syntax.Int_mode.bigint then [] else
                    [ C.DText (Printf.sprintf "static_assert(snakehead::int_bits == %d, \"the program was compiled with int = %d\");"
                                 !Syntax.Int_mode.bits !Syntax.Int_mode.bits); C.DBlank ])
                 (* the main guard's <module> frame (guard_call_line) *)
                 @ (match guard with
                  | Some _ -> [ C.DText (Printf.sprintf "static constexpr snakehead::Function snk_module_{\"<module>\", %s, 1};" (c_string m.file)); C.DBlank ]
                  | None -> [])
                 @ [ C.DFunc { comment = []; ret = "int"; name = "main"; params = [ "int argc"; "char** argv" ];
                                   qual = ""; inits = []; prefix = ""; fields = []; fsrc = None;
                                   body = [ C.s (C.Return (Some (C.Call (C.Id run, [ C.Id entry; C.Id "argc"; C.Id "argv" ] @ program_arg
                                                                                   @ (match guard with
                                                                                       | Some l -> [ C.Id "&snk_module_"; C.Id (string_of_int l) ]
                                                                                       | None -> []))))) ] } ]; names = [] }
  in
  let facts = if !Syntax.Timing.enabled then (let r = Semantic.Facts.take () in Semantic.Facts.stop (); r) else [] in
  { cppm; main_cpp; facts }

(* The source map (specification 7.5): `file <C++ file> <Python file>`, then
   `<C++ line> <Python line> <Python source>` records, and the frame records of E3: `f`
   for a function of the program (its C++ lines, def line and name), `c` for a generator's machine
   function (part of the generator's frame), `l` for a guard's lambda (part of its function's).
   [thunks]: the lines of function values' thunks (Dyn_conv.thunk_lines), no lines of the program
   (`g`), where a traceback would show the place that names the function in
   place of the one that calls it. *)
let source_map (m : module_) ~cpp_name ~thunks (records : (int * int) list) =
  let src = source_of m in
  let b = Buffer.create 4096 in
  Buffer.add_string b "snakehead-sourcemap 1\n";
  Buffer.add_string b (Printf.sprintf "file %s %s\n" cpp_name m.file);
  (* the main guard's call, which no C++ line holds: its source line for the <module> frame the
     generated main gives run_main (guard_call_line), under C++ line 0 *)
  (match guard_call_line m with
   | Some l when m.main <> None -> Buffer.add_string b (Printf.sprintf "0 %d %s\n" l (String.trim (src_line src l)))
   | _ -> ());
  let last = ref (-1) in
  let thunks = ref thunks in
  let rec pass_thunks before = match !thunks with
    | n :: rest when n < before ->
      thunks := rest;
      Buffer.add_string b (Printf.sprintf "g %d\n" n);
      if !last > 0 && before > n + 1 && (match rest with r :: _ -> r <> n + 1 | [] -> true) then
        Buffer.add_string b (Printf.sprintf "%d %d %s\n" (n + 1) !last (String.trim (src_line src !last)));
      pass_thunks before
    | _ -> () in
  List.iter (fun (cpp_line, id) ->
      pass_thunks cpp_line;
      if id < 0 then begin
        (* a frame record (Cppgen.Emit.frame_record): `f <first> <last> <def line> <name>`, `l <first> <last>` *)
        match Cppgen.Emit.frame_of id with
        | Some (Cppgen.Emit.Func { last; def_line; fname; machine }) ->
          (* `c`: a generator's machine function, part of the generator's frame *)
          Buffer.add_string b (Printf.sprintf "%s %d %d %d %s\n" (if machine then "c" else "f") cpp_line last def_line fname)
        | Some (Cppgen.Emit.Lambda { last }) -> Buffer.add_string b (Printf.sprintf "l %d %d\n" cpp_line last)
        | None -> ()
      end else
      if Hashtbl.mem generated_srcs id then begin
        (* a generated method from here (generated_method): the runtime's record reads as the
           one before it, and an error reported at the caller passes it *)
        Buffer.add_string b (Printf.sprintf "g %d
" cpp_line);
        last := -1
      end else
      match Option.map Syntax.Ast.written (Hashtbl.find_opt m.stmt_locs id) with
      | Some (loc : Syntax.Ast.loc) when loc.line <> !last ->
        last := loc.line;
        Buffer.add_string b (Printf.sprintf "%d %d %s\n" cpp_line loc.line (String.trim (src_line src loc.line)))
      | _ -> ()) records;
  pass_thunks max_int;
  Buffer.contents b

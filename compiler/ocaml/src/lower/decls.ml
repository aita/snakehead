(* SPDX-License-Identifier: MIT *)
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

(* -- the facts a function's lowering reads (B6) -------------------------------- *)

(* The owner a fact read during lowering is recorded under (Semantic.Facts): a function's,
   method's or class's stable key, not a position. A closure is named by its ordinal within the
   module (Cnames); a function or method by its C++ name. *)
let fact_owner_func (f : func) =
  match closure_ordinal f with
  | Some n -> "f:" ^ f.fmod ^ ":" ^ n
  | None -> "f:" ^ f.fmod ^ ":" ^ Semantic.Context.func_cname f

let fact_owner_meth (me : meth) = meth_key me
let fact_owner_class (c : cls) = let g = generic_of c in "c:" ^ g.cmod ^ "." ^ g.cname

(* Run [f]'s lowering with [key] as the owner of the facts it reads. Recording itself is off
   unless the build is timed (Semantic.Facts.start in lower_module). *)
let in_fact_scope ?body key f =
  Semantic.Facts.enter ?body key;
  Fun.protect ~finally:Semantic.Facts.leave f

(* -- per-function setup ----------------------------------------------------------- *)

(* The variables a body mentions, its handlers' included (Semantic.Cpp_shape). *)
let collect_vars = Semantic.Cpp_shape.collect_vars

(* The C++ name of a parameter a closure shares, whose cell takes the name itself. *)
let boxed_param_name (v : var) = v.cname_ ^ "_arg"
let arg_name (v : var) = if v.boxed then boxed_param_name v else v.cname_

let module_names (m : module_) =
  List.concat_map (function
      | IClass c -> [ cls_name c ]
      | IFunc f -> [ func_decl_cpp f ]
      | IConst k -> [ Semantic.Names.cpp k.kname ]
      | IEnum en -> [ enum_cpp en ]) m.items

(* ... asked for each function of the module that is being lowered: as a table, from which each has its own *)
let named_in : (item list * (string, unit) Hashtbl.t) option ref = ref None
let names_in (m : module_) = match !named_in with
  | Some (items, t) when items == m.items -> Hashtbl.copy t
  | _ ->
    let t = Hashtbl.create 64 in
    List.iter (fun n -> Hashtbl.replace t n ()) (module_names m);
    named_in := Some (m.items, t);
    Hashtbl.copy t

let member_names (c : cls option) =
  match c with
  | None -> []
  | Some c ->
    (* (an instance's fields and methods are its generic class's) *)
    let rec all c = let c = generic_of c in
                    List.map (fun f -> Semantic.Names.cpp f.fname) c.fields
                    @ List.map method_cpp_name c.methods
                    @ (match c.base with Some b -> all b | None -> []) in
    all c

let def_id (m : module_) (loc : Syntax.Ast.loc) =
  let id = fresh_id () in
  Hashtbl.replace m.stmt_locs id loc;
  id

(* Whether the generator [name] of [m] has no frame in a traceback: a module of stdlib/, and the
   method that walks an iterator class (Syntax.Iterclass), which CPython has none of *)
let frameless (m : module_) name =
  Semantic.Stdmods.is_std_module m.mod_name || String.ends_with ~suffix:Syntax.Iterclass.iterate_name name

let make_fctx ?(captured = []) ?(frameless = false) (m : module_) src ~ret ~self_cls ~(params : param list) ~(body : stmt list) ~gen ~is_exit =
  let names = names_in m and shadow = Hashtbl.create 8 in
  let pvars = List.map (fun p -> p.pvar) params in
  let vars = collect_vars pvars body in
  List.iter (fun v -> Hashtbl.replace var_table v.vid v) vars;
  Lexpr.note_def_closures body;
  let members = member_names self_cls in
  List.iter (fun n -> Hashtbl.replace names n ()) members;
  List.iter (fun (v : var) ->
      Hashtbl.replace names v.cname_ ();
      if List.mem v.cname_ members then Hashtbl.replace shadow v.cname_ ()) vars;
  let place = An.place ~generator:(gen <> None) body ~params:(Semantic.Cpp_shape.place_params ~params body) in
  (* what relations between values prove of the body, for the record (B6): it rests on what callees
     may change *)
  Semantic.Facts.note "relations" (match body with s :: _ -> string_of_int s.id | [] -> "-") (fun () -> Semantic.Relations.answers body);
  (* in a program with threads, the lists a loop asks of once whether another thread reaches them *)
  if !Syntax.Threads.on then ignore (An.prove_indices place body);
  if Syntax.Threads.atomic () && gen = None then An.find_asks body;
  (* the locals whose old values are given back at once (after place, which marks the raw ones) *)
  Eager.compute ~params:pvars ~generator:(gen <> None) body;
  Eager.hoist place.decisions body;
  let tail_guard =
    match List.rev body with
    | ({ s = Try _ | With _; _ } as last) :: _ when An.always_returns [ last ] -> Some last.id
    | _ -> None
  in
  let fx = { m; src; ret; self_cls; names; shadow; temps = Hashtbl.create 8; place; gen; is_exit; machine_ret = None;
             need_result = false; need_returning = false; result_name = "result"; returning_name = "returning";
             tail_guard; self_via = None; frames = Hashtbl.create 4; asked = Hashtbl.create 4; frame_decls = ref []; framed = gen = None;
             entries = gen <> None && not frameless } in
  let fx = { fx with result_name = fresh_plain fx "result" } in
  let fx = { fx with returning_name = fresh_plain fx "returning" } in
  (* the strs that grow in place, each with its room *)
  Eager.grow ~generator:(gen <> None) body ~name:(fun v ->
      let room = fresh_plain fx (v.cname_ ^ "_room") in
      need "cstdint";
      fx.frame_decls := !(fx.frame_decls) @ [ C.s (C.Decl ("std::uint64_t", room, C.Eq (C.Id "0"))) ];
      room);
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
          let arg = match shaded_store v.vty arg with
            | C.Call (C.Id "snakehead::shaded", [ a ]) when !Syntax.Threads.on -> C.Call (C.Id "snakehead::stored_new", [ C.Id v.cname_; a ])
            | a -> a in
          fx.frame_decls := !(fx.frame_decls) @ [ C.s (C.ExprS (C.Bin ("=", C.Arrow (C.Id v.cname_, "value"), arg))) ]
        end
      end)
    (List.sort (fun (a : var) b -> compare a.vid b.vid) vars);
  fx

let dummy_module = { mod_name = ""; file = ""; source = ""; doc = None; items = []; main = None;
                     host_imports = []; private_names = [];
                     stmt_locs = Hashtbl.create 1; closures = []; method_closures = []; imports = [] }

let top_sx = { in_lambda = false; loop = None; crossed = false; guard_depth = 0; in_tail = false; miss = no_miss; clause = no_miss }

(* The cells of the locals that closures share, each made in the innermost block that has all that names it, right before
   the first that does: the branches of a long function that do without one make none. Not in a loop, whose rounds would
   each make their own: a call has one. *)
let sink_cells (decls : C.stmt list) (body : C.stmt list) =
  let named v x = Shadow.mentioned v (Shadow.mentions_of x) in
  let rec place d v (xs : C.stmt list) = match xs with
    | [] -> [ d ]
    | x :: rest when not (named v x) -> x :: place d v rest
    | x :: rest ->
      let alone = not (List.exists (named v) rest) in
      (match x.C.st with
       | C.If (c, a, e) when alone && not (Shadow.mentioned v (Shadow.mentions_in [ c ])) ->
         let into b = if List.exists (named v) b then place d v b else b in
         { x with C.st = C.If (c, into a, into e) } :: rest
       | C.Block a when alone -> { x with C.st = C.Block (place d v a) } :: rest
       | _ -> d :: xs) in
  let rec go = function
    | [] -> body
    | (d : C.stmt) :: rest ->
      let later = go rest in
      (match d.st with
       | C.Decl (_, v, C.Eq (C.Call (C.Id f, []))) when String.starts_with ~prefix:"snakehead::make<snakehead::Cell<" f -> place d v later
       | _ -> d :: later) in
  go decls

(* The body with the flow variables it needs. *)
let finish_body fx (body : C.stmt list) =
  let flow =
    (if fx.need_result && fx.ret <> TNone then
       [ C.s (C.Decl ((if fx.machine_ret <> None then raw_int () else cty fx.ret), fx.result_name, (match (if fx.machine_ret <> None then Some (C.Id "0") else error_value fx.ret) with Some e -> C.Eq e | None -> C.NoInit))) ]
     else [])
    @ (if fx.need_returning then [ C.s (C.Decl ("bool", fx.returning_name, C.Eq (C.Id "false"))) ] else [])
  in
  let body = flow @ renumber_temps fx body in
  let body = if fx.gen = None then sink_cells !(fx.frame_decls) body else !(fx.frame_decls) @ body in
  (* a function that returns a value, whose C++ does not visibly end in a return: the checker
     found every path returns or raises (a try whose except and else clauses return, an
     assert_never()), which the C++ compiler cannot see through the flags and the tests
     (-Wreturn-type) *)
  let rec ends (b : C.stmt list) = match List.rev b with
    | { st = C.Return _ | C.Test (C.TRaise _) | C.ExprS (C.Call (C.Id "snakehead::unreachable", _)); _ } :: _ -> true
    | { st = C.If (_, x, y); _ } :: _ -> ends x && ends y
    | { st = C.Block x; _ } :: _ -> ends x
    | _ -> false in
  if fx.ret = TNone && not fx.is_exit then drop_trailing_return body
  (* __exit__ -> bool may fall off its end (Defassign does not ask it to return): None, false *)
  else if fx.is_exit && fx.ret <> TNone && not (ends body) then body @ [ C.s (C.Return (Some (C.Id "false"))) ]
  else if fx.ret <> TNone && fx.gen = None && not (ends body) then body @ [ C.s (C.ExprS (C.Call (C.Id "snakehead::unreachable", []))) ]
  else body

(* A context for constant expressions (defaults, module constants). *)
let const_fctx () =
  { m = dummy_module; src = { lines = [||] }; ret = TNone; self_cls = None; names = Hashtbl.create 1;
    shadow = Hashtbl.create 1; temps = Hashtbl.create 1;
    place = { An.decisions = Hashtbl.create 1; raw_loops = Hashtbl.create 1; ranges = lazy (Semantic.Ranges.analyse ~params:[] []) }; gen = None; is_exit = false; machine_ret = None;
    need_result = false; need_returning = false; result_name = ""; returning_name = ""; tail_guard = None;
    self_via = None; frames = Hashtbl.create 1; asked = Hashtbl.create 1; frame_decls = ref []; framed = false; entries = false }

(* A default as C++ of no statements: dynamic code's `$omitted`, which stands for one its def
   computed (Dynamic.defaults), is written out *)
let rec default_cpp (d : expr) =
  match d.e with
  | Call (Builtin { bk = AnyBox; _ }, [ ({ ty = TAny; _ } as x) ], _) -> default_cpp x
  | Call (Builtin { bk = Dyn "builtin:omitted"; _ }, [], _) -> "snakehead::Any::of_type(&snakehead::dyn::omitted)"
  (* the variable of a default that its def computed, set before anything had the function: no test that it is, whose
     temporary would have no place here *)
  | Local ({ vglobal = Some _; _ } as v) -> Cppgen.Emit.expr (loaded_var v (C.Id (var_id v)))
  | _ -> let _, e = lexpr (const_fctx ()) top_sx d in Cppgen.Emit.expr e

(* a function value's defaults, boxed into dynamic code (Lexpr.box_value) *)
let () = Lexpr.lower_default := (fun d -> Some (default_cpp d))

let default_text (p : param) =
  match default_of_param p with
  | None -> ""
  | Some { e = Local _; _ } -> ""   (* computed when its def ran (Def_defaults, or a nested function's): each call passes it *)
  | Some d -> " = " ^ default_cpp d

(* A parameter; [by_value]: one the body assigns (a value struct is then copied, not const&);
   [defaults]: false on a prototype, whose definition has them. *)
let param_decl ?(q = "") ?(by_value = []) ?(defaults = true) (p : param) =
  (match Hashtbl.find_opt Semantic.Direct_fns.params p.pvar.vid with
   | Some t -> t
   | None -> if By_type.is_param p.pvar then By_type.type_name p.pvar else if p.pvar.raw then raw_int () else if List.mem p.pvar.vid by_value || p.pvar.boxed then cty ~q p.pty else param_ty ~q p.pty)
  ^ " " ^ (if p.pvar.boxed then boxed_param_name p.pvar else p.pvar.cname_) ^ (if defaults then default_text p else "")

(* A function's parameters: C++ default arguments only where every parameter after has one
   too (a keyword-only one with a default may follow *args, which has none). *)
let param_decls ?(q = "") ?(by_value = []) ?(defaults = true) (ps : param list) =
  let arr = Array.of_list ps in
  let trailing i = let r = ref true in Array.iteri (fun j (p : param) -> if j >= i && (match default_of_param p with None | Some { e = Local _; _ } -> true | _ -> false) then r := false) arr; !r in
  List.mapi (fun i p -> param_decl ~q ~by_value ~defaults:(defaults && trailing i) p) ps

(* snakehead-formal build: a function's or method's entry noting a call from host code (runtime trace.hpp),
   its name as `snakehead-formal interp` finds it (module:function, module:Class.method) *)
let machine_result k = Semantic.Field_ranges.(Keys.mem k !params)
let func_ret (f : func) = if machine_result (Semantic.Field_ranges.func_result f) then raw_int () else ret_cty f.fsig.ret
let meth_ret (m : meth) = if machine_result (Semantic.Field_ranges.meth_result m) then raw_int () else ret_cty m.msig.ret
let returning k fx = if machine_result k then { fx with machine_ret = Some k } else fx

let trace_entry name (self : string option) (ps : param list) =
  if not !Lctx.host_trace then []
  else
    let args = (match self with Some s -> [ C.Id s ] | None -> [])
               @ List.map (fun (p : param) -> C.Id (if p.pvar.boxed then "nullptr" else p.pvar.cname_)) ps in
    [ C.s (C.Decl ("snakehead::host_trace::Entry", "snk_trace_", C.Brace (C.Id (c_string name) :: args))) ]

(* -- frames (COMPILER.md "Exceptions", question 7) ------------------------------------- *)

(* A test directly in [b], not in a guard's lambda (which has a frame of its own). *)
let rec direct_test (b : C.stmt list) =
  List.exists (fun (x : C.stmt) ->
      match x.st with
      | C.Test _ -> true
      | C.Check (_, y) -> direct_test [ y ]
      | C.If (_, a, d) -> direct_test a || direct_test d
      | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) | C.Block a | C.Switch (_, a) -> direct_test a
      | C.WithGuard (_, _, _, _, after, l) -> l > 0 || direct_test after
      | _ -> false) b

(* A test anywhere in [b], its guards' lambdas included. *)
let rec any_test (b : C.stmt list) =
  List.exists (fun (x : C.stmt) ->
      match x.st with
      | C.Test _ -> true
      | C.Check (_, y) -> any_test [ y ]
      | C.If (_, a, d) -> any_test a || any_test d
      | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) | C.Block a | C.Switch (_, a) -> any_test a
      | C.WithGuard (_, _, _, a, after, l) -> l > 0 || any_test a || any_test after
      | C.TryGuard (a, hs, o, f) ->
        any_test a || List.exists (fun (_, _, h) -> any_test h) hs || any_test (Option.value o ~default:[])
        || any_test (Option.value f ~default:[])
      | _ -> false) b

(* SNK_FRAME(T), or SNK_LIB_FRAME(T) in a standard module's code, which has no fn_ and adds no
   traceback entries (4.8). *)
let frame_line ~lib ret = C.s (C.ExprS (C.Call (C.Id (if lib then "SNK_LIB_FRAME" else "SNK_FRAME"), [ C.Id ret ])))

(* Each guard's lambda that has a test gets its frame, which returns void. *)
let rec frame_lambdas ~lib (b : C.stmt list) : C.stmt list =
  let sub = frame_lambdas ~lib in
  let lam a = let a = sub a in if direct_test a then frame_line ~lib "void" :: a else a in
  List.map (fun (x : C.stmt) ->
      let st = match x.st with
        | C.TryGuard (a, hs, o, f) -> C.TryGuard (lam a, List.map (fun (t, v, h) -> (t, v, lam h)) hs, Option.map lam o, Option.map lam f)
        | C.WithGuard (m, t, v, a, after, l) -> C.WithGuard (m, t, v, lam a, sub after, l)
        | C.If (c, a, d) -> C.If (c, sub a, sub d)
        | C.While (c, a) -> C.While (c, sub a)
        | C.For (h, a) -> C.For (h, sub a)
        | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, sub a)
        | C.Block a -> C.Block (sub a)
        | C.Switch (c, a) -> C.Switch (c, sub a)
        | st -> st in
      { x with st }) b

(* A body with tests under its frame: the function's constant for its traceback entries
   (`static constexpr snakehead::Function fn_{name, snk_file_, line}`, [fn]: the Python name, file and
   def line; none in a standard module) and SNK_FRAME([ret]) where the body itself tests. *)
(* Whether the module being lowered has a test (Lctx.uses_tests). *)
let uses_tests = Lctx.uses_tests

(* The name of the module's file (snk_file_, defined at the top of its namespace), which each fn_ holds: whether the
   module being lowered has one. *)
let uses_file = ref false
let file_name () = uses_file := true; C.Id "snk_file_"

(* Whether the code of dynamic code's values is in it (snakehead::dyn::): such a function is a level of calls of its own
   (snakehead::call_level), by which the runtime tells the lists handed to one operation from those of the code it calls
   (dynamic.hpp, hand). Compiled code whose types are all known counts nothing. *)
let of_dynamic_code (body : C.stmt list) =
  let said s = Syntax.Find.first "snakehead::dyn::" s 0 <> None in
  let rec ex (e : C.expr) = match e with
    | C.Id s -> said s
    | C.Line _ -> false
    | C.Call (f, xs) -> ex f || List.exists ex xs
    | C.Bin (_, a, b) | C.Index (a, b) -> ex a || ex b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> ex a
    | C.Cond (a, b, c) -> ex a || ex b || ex c
    | C.Braced (t, xs) -> Option.fold ~none:false ~some:said t || List.exists ex xs
    | C.Rows (f, t, xs) -> said f || said t || List.exists ex xs in
  let rec st (x : C.stmt) =
    List.exists ex (Shadow.own_exprs x) || List.exists st (Shadow.sub_stmts x) in
  List.exists st body

(* [enter]: the function counts its depth (Semantic.Effects.counts_func), so it has a frame and
   SNK_ENTER() under it, tests or none; SNK_ENTER_POLL() where [poll], an entry that is a safe
   point (SPEC.md 4.6, Semantic.Effects.polls_at_entry_func). [room]: what its frame may take
   (Semantic.Effects.frame_bytes); a large one is that of a lambda, under a test for the room. *)
let with_frame ?(hidden = false) ?(enter = false) ?(poll = false) ?(room = 0) (m : module_) ~name ~line ~ret (body : C.stmt list) =
  let body = blank_lines m body in
  if not (enter || any_test body) then body
  else
    let () = uses_tests := true in
    (* a function the compiler made ($start, which runs the initialisation and main) has no
       frame of its own in a traceback either *)
    let lib = hidden || Semantic.Stdmods.is_std_module m.mod_name
              || m.mod_name = "_snakehead_exports"   (* (Driver.Exports.name: what gives a module to another; the compiler's own) *)
              || m.mod_name = "_snk_vm_library" in   (* (Driver.Std_library.root) *)
    let body = frame_lambdas ~lib body in
    (* (a decorated function and its wrapper go by their own names: Syntax.Decorate) *)
    let name = Syntax.Redefined.written_name (Option.value (Syntax.Ctxmgr.source_name name line) ~default:name) in
    let fn = if lib then []
      else [ C.s (C.Decl ("static constexpr snakehead::Function", "fn_",
                          C.Brace [ C.Id (c_string name); file_name (); C.Line line ])) ] in
    let large = enter && room > Semantic.Effects.large_frame in
    let macro name args = C.s (C.ExprS (C.Call (C.Id name, args))) in
    let enter = if enter then [ C.s (C.ExprS (C.Call (C.Id (if poll then "SNK_ENTER_POLL" else "SNK_ENTER"), []))) ] else [] in
    let enter = if enter <> [] && of_dynamic_code body then enter @ [ C.s (C.Decl ("const snakehead::call_level", "level_", C.NoInit)) ] else enter in
    let body = fn @ (if enter <> [] || direct_test body then [ frame_line ~lib ret ] else []) @ enter @ body in
    if large then macro (if room <= Semantic.Effects.large_frame_dev then "SNK_LARGE_FRAME_DEV" else "SNK_LARGE_FRAME") [ C.Id (string_of_int room); C.Id ret ] :: body @ [ macro "SNK_LARGE_FRAME_END" [] ] else body

(* Whether no object of class [c] refers to another: its fields, its bases' too, are floats, bools, enums. The collector is
   told so (a type without a trace function): it puts none of them in line to be traced, and a thread that shares one
   has nothing to follow. *)
let rec refers_to_nothing (c : cls) =
  c.tparams = [] && c.targs = [] && c.chost = None && (not c.cbuiltin) && (not (Dyn_tables.carries_extras c))
  && (match c.base with None -> true | Some b -> refers_to_nothing b)
  && List.for_all (fun (f : field) -> not (holds_references f.fty)) (c.fields @ c.dfields)

(* The methods the runtime calls by their C++ names:
   __eq__ and __hash__ (dict keys, set elements, == of containers), the text methods (print,
   str(), f-strings), __lt__, and a value struct's operators. *)
let runtime_called (me : meth) =
  List.mem me.mname [ "__eq__"; "__hash__"; "__lt__"; "__repr__"; "__str__"; "__format__"; "__add__"; "__sub__"; "__mul__"; "__truediv__" ]

(* A method of a value class runs on the place its object is read from. One that may store, to that place too (a module
   variable, a field), or in which a collection may run while the object has ints that only it holds, takes a copy first:
   in Python self stays the object the method was called on. *)
let owns_self (c : cls) (me : meth) =
  let rec names (x : expr) = (match x.e with Self | Closure _ -> true | _ -> false) || List.exists names (children x) in
  let rec uses (s : stmt) = List.exists names (stmt_exprs s) || List.exists (List.exists uses) (sub_blocks s) in
  c.value && not (static_member me)
  && (Semantic.Levels.callee_level (Method me) = Heap || (holds_references (TClass c) && Semantic.Effects.meth_steps me))
  && List.exists uses me.mbody

let assigned_params (ps : param list) (body : stmt list) =
  List.filter_map (fun p -> if An.assigns_var body p.pvar then Some p.pvar.vid else None) ps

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
  let sites, frame_decls = List.partition (fun (x : C.stmt) -> match x.st with C.Decl (t, _, _) -> t = Lexpr.site_ty | _ -> false) !(fx.frame_decls) in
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
  (* (a name that a local has too is written this->x, Lexpr.self_member; the constants of the class are no fields) *)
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
           default_text { pname = f.fname; pty = f.fty; pdefault = f.fdefault; pvar = Semantic.Check.new_var f.fname f.fty; pkind = Positional }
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
       its bit set, as every write of it does (Lexpr.field_cpp) *)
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

(* The same for an object that was just made and that nothing else has yet (Lexpr.fresh_init): the stores alone. *)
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
   program with threads (Lexpr.loaded); after their set bits were tested. *)
let load_fields (c : cls) (fields : field list) =
  if c.value || not (Syntax.Threads.atomic_fields ()) then []
  else List.filter_map (fun (f : field) ->
      let n = Semantic.Names.cpp f.fname in
      if Semantic.Thread_types.own_field (TClass c) f then None
      else Some (C.s (C.Decl ("const auto", n, C.Eq (Lexpr.loaded (C.Arrow (C.Id "this", n))))))) fields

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
  else let at = C.Arrow (C.Id other, n) in if Semantic.Thread_types.own_field (TClass c) f then at else Lexpr.loaded at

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
              [ Lexpr.loaded (C.Arrow (C.Id "this", n)) ]) in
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

let rec lower_class ?(out_of_line = false) (m : module_) src (c : cls) : C.decl list * C.decl list =
  in_fact_scope (fact_owner_class c) @@ fun () ->
  if is_protocol c then (Protocol_cpp.lower_protocol src c, []) else lower_class_ ~out_of_line m src c

and lower_class_ ?(out_of_line = false) (m : module_) src (c : cls) : C.decl list * C.decl list =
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
     field is written and tested where it is read (Lexpr.field_cpp) *)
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

let split_cpp_name s =
  match String.rindex_opt s ':' with
  | Some k when k > 0 && s.[k - 1] = ':' -> (Some (String.sub s 0 (k - 1)), String.sub s (k + 1) (String.length s - k - 1))
  | _ -> (None, s)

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
  Lexpr.closure_names := closure_qualnames m;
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

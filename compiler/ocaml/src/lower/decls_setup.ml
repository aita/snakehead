(* SPDX-License-Identifier: MIT *)
(* Declarations in C++ (Decls): what a function's lowering reads and keeps, and the frame that a body has for
   tracebacks. *)

open Hir
open Cnames
open Comments
open Lctx
open Temps
open Lexpr_values
open Lexpr_calls
open Lexpr
open Lstmt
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
  Lexpr_calls.note_def_closures body;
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

(* a function value's defaults, boxed into dynamic code (Lexpr_calls.box_value) *)
let () = Lexpr_calls.lower_default := (fun d -> Some (default_cpp d))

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

(* A body with tests under its frame: the function's constant for its traceback entries
   (`static constexpr snakehead::Function fn_{name, snk_file_, line}`, [fn]: the Python name, file and
   def line; none in a standard module) and SNK_FRAME([ret]) where the body itself tests. *)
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

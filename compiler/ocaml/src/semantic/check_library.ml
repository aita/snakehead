(* SPDX-License-Identifier: MIT *)
(* Checking calls of a module's functions, of cffi's, of sys.exit(), of logging, and of executors (jobs). *)

open Hir
open Context
open Types
open Builtins
open Check_base
open Check_tools
open Check_inferred
open Check_arguments
open Check_generics
open Check_classes
open Check_containers
module A = H1.Tree

(* -- jobs: concurrent.futures's InterpreterPoolExecutor (SPEC.md 5.3; runtime/include/snakehead/jobs.hpp) -- *)

(* InterpreterPoolExecutor(max_workers=None): max_workers an int (CPython's ValueError for one
   <= 0) or None, the default (the runtime's default_max_workers()). CPython's other parameters
   (thread_name_prefix, initializer, initargs) are not supported. *)
let executor_new fs loc (args : A.expr list) (kws : A.keyword list) =
  let workers =
    match (args, kws) with
    | [], [] -> None
    | [ a ], [] -> Some a
    | [], [ { arg = Some "max_workers"; value; _ } ] -> Some value
    | _, ks when List.exists (fun (k : A.keyword) -> k.arg <> Some "max_workers") ks ->
      let k = List.find (fun (k : A.keyword) -> k.arg <> Some "max_workers") ks in
      error loc "InterpreterPoolExecutor(%s=...) is not supported (only max_workers)" (Option.value k.arg ~default:"**")
    | _ -> error loc "InterpreterPoolExecutor() takes max_workers alone (thread_name_prefix, initializer and initargs are not supported)" in
  match workers with
  | None | Some { desc = A.Constant A.None_; _ } -> call_builtin ExecutorNew TExecutor loc []
  | Some a ->
    let x = check_expr fs ~expected:TInt a in
    (match x.ty with
     | TInt | TBool -> ()
     | t -> error a.loc "max_workers is an int or None here, not a %s" (ty_name t));
    call_builtin ExecutorNew TExecutor loc [ x ]

(* Why a value of type [t] cannot be sent to a job (None: it can). Sendable values are
   immutable and copied into the job's heap (snakehead::send): their copy is the value. *)
let rec sendable_why (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TNone | TFixed _ | TEnum _ | TLiteral _ -> None
  | TTuple ts | TUnion ts -> List.find_map sendable_why ts
  | TTupleOf t -> sendable_why t
  | TList _ | TDict _ | TSet _ -> Some "it can be changed"
  | TClass _ -> Some "an object; frozen dataclasses come in a later step"
  | TFrozenSet _ -> Some "a frozenset comes in a later step"
  | TOptional _ -> Some "an object or None"
  | _ -> Some "it is not a value that can be copied"

(* executor.submit(fn, *args): runs a module function on another thread, on a heap of its own;
   its arguments are sendable values, copied into that heap. *)
let executor_submit fs loc (ex : expr) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "submit() takes no keyword arguments here (keyword arguments of the function are not supported yet)";
  match args with
  | ({ desc = A.Lambda _; _ } as fa) :: _ ->
    error fa.loc
      "submit() takes a module-level function by its name: a job reaches nothing of its caller's, so not a lambda"
  | fa :: rest ->
    let fx = check_expr fs fa in
    let fn = match fx.e with
      | FuncRef fn when fn.extern = None -> fn
      | FuncRef _ -> error fa.loc "submit() takes a function of the program, not a host function"
      | GenericRef _ -> error fa.loc "submit() of a generic function is not supported yet: write a function of the types it takes"
      | _ ->
        error fa.loc
          "submit() takes a module-level function by its name: a job reaches nothing of its caller's, so not a lambda, a nested function, a method or a function value"
    in
    if fn.generator <> None || fn.fast.is_async then
      error fa.loc "submit() takes an ordinary function, not a generator or an async def";
    let ps = fn.fsig.params in
    List.iter (fun (p : param) ->
        if p.pkind <> Positional && p.pkind <> PosOnly then
          error fa.loc "submit() of %s: its parameter %s is not positional (not supported yet)" fn.name p.pname) ps;
    List.iter (fun (a : A.expr) ->
        match a.desc with
        | A.Starred _ -> error a.loc "submit(%s, *args): unpacking arguments at a submit is not supported yet; pass each argument" fn.name
        | _ -> ()) rest;
    if List.length rest <> List.length ps then
      error loc "submit(%s, ...) passes %d argument(s); %s takes %d (each is passed, defaults are not used yet)" fn.name
        (List.length rest) fn.name (List.length ps);
    let sendable (a : A.expr) (p : param) t =
      match sendable_why t with
      | None -> ()
      | Some why ->
        error a.loc "submit(): parameter %s of %s is a %s, which is not sendable (%s): a job takes ints, floats, bools, strs, None, fixed-width numbers, Enums, and tuples and unions of them, copied into its heap; pass a copy of the data in one of these (a tuple of a list's items)"
          p.pname fn.name (ty_name t) why in
    if implicit_func fn then begin
      (* an inference run: the function's instance for the arguments' types, as a call's *)
      let fkey = fn.fmod ^ "." ^ fn.name in
      let tys = implicit_args ~fkey fs loc fn.name ps rest [] in
      List.iteri (fun i t -> sendable (List.nth rest i) (List.nth ps i) t) tys;
      let r = template_instance loc ~fkey ~name:fn.name ~menv:(module_menv fs fn.fmod) ~mod_name:fn.fmod ~self_cls:None
          ~in_init:false ~body:fn.fast.body ~params:ps ~is_gen:false tys in
      call_builtin JobSubmit (TJob r) loc [ ex; fx ]
    end else
      let xs = List.map2 (fun (a : A.expr) (p : param) ->
          sendable a p p.pty;
          expect_ty a.loc ~target:p.pty (check_expr fs ~expected:p.pty a)) rest ps in
      call_builtin JobSubmit (TJob fn.fsig.ret) loc (ex :: fx :: xs)
  | [] -> error loc "submit() takes a function and its arguments"

(* executor.submit(fn, *args) and executor.shutdown(wait=True). *)
let executor_method fs loc (ex : expr) attr (args : A.expr list) (kws : A.keyword list) =
  match attr with
  | "submit" -> executor_submit fs loc ex args kws
  | "shutdown" -> (
    let wait =
      match (args, kws) with
      | [], [] -> None
      | [ w ], [] | [], [ { arg = Some "wait"; value = w; _ } ] -> Some w
      | _, ks when List.exists (fun (k : A.keyword) -> k.arg = Some "cancel_futures") ks ->
        error loc "shutdown(cancel_futures=...) is not supported: a queued job always runs"
      | _ -> error loc "InterpreterPoolExecutor.shutdown() takes wait alone" in
    let w = match wait with
      | None -> mk (Bool true) TBool loc
      | Some w -> expect_ty w.loc ~target:TBool (check_expr fs ~expected:TBool w) in
    call_builtin (JobOp "shutdown") TNone loc [ ex; w ])
  | "map" -> error loc "InterpreterPoolExecutor.map() is not supported yet: submit each call and take the results in order"
  | _ -> error loc "\"InterpreterPoolExecutor\" has no attribute \"%s\" (it has submit() and shutdown())" attr

(* -- struct (Struct_expand) -- *)

(* the module of stdlib/'s ThreadPoolExecutor, where [c] is it or derives from it *)
let rec thread_pool (c : cls) =
  let g = generic_of c in
  if g.cname = "ThreadPoolExecutor" && Hashtbl.find_opt mod_pynames g.cmod = Some pool_module && Stdmods.is_std_module g.cmod then Some g.cmod
  else Option.bind c.base thread_pool

(* sys.exit(status), a statement: raise SystemExit(status) (SPEC.md 4.2). The status is what
   typeshed's sys._ExitCode allows: an int, a str or None. *)
let sys_exit fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "sys.exit() takes no keyword arguments";
  let xs = match args with
    | [] -> []
    | [ a ] ->
      let x = check_expr fs a in
      let rec ok = function
        | TInt | TBool | TStr | TNone | TAny -> true
        | TLiteral (b, _) -> ok b
        | TOptional t -> ok t
        | TUnion ts -> List.for_all ok ts
        | _ -> false in
      if not (ok x.ty) && not (dynamic_now () && dyn_boxable [ x ]) then
        error a.loc "sys.exit() takes an int, a str or None (typeshed's sys._ExitCode), not %s" (ty_name x.ty);
      [ to_any a.loc x ]
    | _ -> error loc "sys.exit() takes at most 1 argument (%d given)" (List.length args) in
  (* None (or none given) gives a SystemExit with no args, as CPython's sys.exit makes it *)
  let name = match xs with [] -> "snakehead::exception_with<snakehead::SystemExit>" | _ -> "snakehead::system_exit" in
  call_rt (runtime ~allocates:(Some "allocates a SystemExit") ~level:Heap ~escape:(ArgsStored "stored in the exception's args")
             (CFunc name)) (TClass (Exceptions.find "SystemExit")) loc xs

(* A call of module [m]'s function [attr] (random). *)
let call_module_fn fs loc m attr (args : A.expr list) (kws : A.keyword list) =
  match (Hashtbl.find fs.menv.globals m, attr) with
  | GModule MRandom, "random" -> call_builtin RandomRandom TFloat loc (simple_args fs loc attr args kws 0)
  | GModule MRandom, "seed" -> (
    match simple_args fs loc attr args kws 1 with
    | [ ({ ty = TInt; _ } as x) ] -> call_builtin RandomSeed TNone loc [ x ]
    | _ -> error loc "random.seed() takes an int")
  | GModule MArray, ("array" | "ArrayType") -> array_new fs loc args kws
  | GModule MSys, "exit" -> error loc "sys.exit() is supported as a statement only (it raises SystemExit)"
  (* the process's recursion limit (SPEC.md 4.3): Ordered, a call apart from the ones it bounds *)
  | GModule MSys, "getrecursionlimit" ->
    ignore (simple_args fs loc attr args kws 0);
    call_rt (runtime ~allocates:nothing ~level:Ordered (CFunc "snakehead::sys::getrecursionlimit")) TInt loc []
  | GModule MSys, "setrecursionlimit" -> (
    match simple_args fs loc attr args kws 1 with
    | [ x ] when (match base_ty x.ty with TInt | TBool -> true | _ -> false) ->
      call_rt (runtime ~allocates:nothing ~fails:true ~level:Heap ~writes:true (CFunc "snakehead::sys::setrecursionlimit")) TNone loc [ expect_ty loc ~target:TInt x ]
    | _ -> error loc "sys.setrecursionlimit() takes an int")
  | GModule MSys, "exception" ->
    (* the exception being handled, or None (CPython 3.11 and later); an Ordered read: what is
       handled changes as clauses start and end *)
    ignore (simple_args fs loc attr args kws 0);
    call_rt (runtime ~allocates:nothing ~level:Ordered (CFunc "snakehead::handling")) (TOptional (TClass Exceptions.base_exc)) loc []
  | GModule (MCffi (cm, true)), _ -> (
    match Hashtbl.find_opt cffi_funcs (!cur_mod, cm, attr) with
    | Some fn ->
      (* cffi's functions take their arguments by position *)
      if kws <> [] then error loc "the C function %s.%s() takes no keyword arguments" m attr;
      if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args then
        error loc "the C function %s.%s() takes its arguments written out (no *args)" m attr;
      let n = List.length fn.fsig.params and k = List.length args in
      if n <> k then error loc "the C function %s.%s() takes %d argument%s (%d given)" m attr n (if n = 1 then "" else "s") k;
      let cmod = Ffi.find cm in
      let xs = Cdata_check.arguments ~by_value:Cdata_check.by_value (fun ?expected a -> check_expr fs ?expected a) cmod
          (List.find (fun (f : Cdef.fn) -> f.name = attr) cmod.fns) fn args (fun ps xs -> fst (bind_args fs loc ps xs [])) in
      mk (Call (Func fn, xs, List.init n Fun.id)) fn.fsig.ret loc
    | None -> cffi_unknown loc cm m attr)
  | GModule (MCffi (cm, false)), _ -> 
    let lib_module n = match Hashtbl.find_opt fs.menv.globals n with Some (GModule (MCffi (cm, true))) -> Some (Ffi.find cm) | _ -> None in
    Cdata_check.ffi_call (fun ?expected a -> check_expr fs ?expected a) ~lib_module ~modules:(List.map Ffi.find (Ffi.imports_of !cur_mod)) (Ffi.find cm) loc m attr args kws
  | _ -> error loc "%s.%s() is not supported" m attr

(* A call of a C function by its pointer [c]: of a library that ffi.dlopen opened (Cdata_check.callee) *)
let cdata_call fs loc (c : expr) (args : A.expr list) (kws : A.keyword list) =
  let what = Cdata_check.describe c.ty in
  match Cdata_check.callee (List.map Ffi.find (Ffi.imports_of !cur_mod)) c with
  | None when (match Cdata_check.data_of c.ty with Some (Data (_, { d = Cdef.Ptr { d = Cdef.Fn _; _ }; _ })) -> true | _ -> false) ->
    error loc "%s cannot be called here: only a function of a library that ffi.dlopen opened can, in a module that imports the ffi of its cdef (or C code can: write a helper in set_source)" what
  | None -> error loc "%s is not callable" what
  | Some (m, f) ->
    let fn = Hashtbl.find cffi_funcs (!cur_mod, m.mname, f.name) in
    if kws <> [] then error loc "%s takes no keyword arguments" what;
    if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args then
      error loc "%s takes its arguments written out (no *args)" what;
    let n = List.length f.args and k = List.length args in
    if n <> k then error loc "%s expects %d argument%s, got %d" what n (if n = 1 then "" else "s") k;
    let own = { fn with fsig = { fn.fsig with params = List.tl fn.fsig.params } } in
    let xs = c :: Cdata_check.arguments ~by_value:Cdata_check.by_value (fun ?expected a -> check_expr fs ?expected a) m f own args
                 (fun ps xs -> fst (bind_args fs loc ps xs [])) in
    mk (Call (Func fn, xs, List.init (n + 1) Fun.id)) fn.fsig.ret loc

let pool_function_call fs loc home name (b : expr) (args : A.expr list) (kws : A.keyword list) =
  let fn = pool_function loc home name (List.length args - if name = "_done" then 0 else 1) in
  bind_first ~always:true fs "pool" loc b (fun x ->
      match x.e with
      | Local v -> Hashtbl.replace fs.local_names v.vname (); generic_call fs loc fn (a_name v.vname loc :: args) kws
      | _ -> assert false)

let pool_call fs loc home (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  let most = if attr = "submit" then 6 else 3 in
  List.iter (fun (a : A.expr) -> match a.desc with
      | A.Starred _ -> error a.loc "%s() takes its arguments one by one here (no *)" attr | _ -> ()) args;
  let n = List.length args - 1 in
  if n < 0 then error loc "%s() takes the function to call" attr;
  if attr = "submit" then
    List.iter (fun (k : A.keyword) -> error k.kloc "submit() passes its arguments by position here: write a lambda, or a function that makes the call with its keywords") kws;
  if attr = "map" && n = 0 then error loc "map() takes an iterable for each parameter of the function";
  if n > most then
    (if attr = "submit" then error loc "submit() passes at most %d arguments here: pass an object" most
     else error loc "map() takes at most %d iterables here: zip() them" most);
  pool_function_call fs loc home ("_" ^ attr) b args kws

(* The arguments of log.Text() or log.Json() where the first is sys.stdout or sys.stderr, which are no values here *)
let log_std fs (args : A.expr list) =
  match args with
  | ({ desc = A.Attribute ({ desc = A.Name (m, _); _ }, ("stdout" | "stderr" as s)); _ } as a) :: rest
    when lookup_local fs m = None && global_of fs m = Some (GModule MSys) ->
    let std = Names.hidden "log_std" in
    Option.iter (Hashtbl.replace fs.menv.globals std) (Hashtbl.find_opt (module_menv fs Log_calls.log_module).globals "_Std");
    Some ({ a with desc = A.Call (A.mk (A.Name (std, A.Made)) a.loc, [ A.mk (A.Constant (A.Int (if s = "stdout" then "1" else "2"))) a.loc ], []) } :: rest)
  | _ -> None

(* A call of snakehead.log's that takes `**values` (Log_calls; docs/design/log.md, section 4): [what] of the module,
   or of the Logger or Record [recv]. What it logs is evaluated first, as CPython does, but for what evaluating
   later cannot tell; then the level is tested, and the values are converted and written inside the test:

     if on("app", 20):
         made = emit("app", 20, msg, "path items", "app.py", 12, "load", path, n)
         if made is not None: _deliver(made, ...)    # a sink of the program's is to see it *)
let log_call fs (loc : A.loc) (f : A.expr) what recv (args : A.expr list) (kws : A.keyword list) =
  let shown = match recv with Some (_, c) when c.cname = "Record" -> what | _ -> what in
  let keyed = List.map2 (fun (n, _) (k : A.keyword) -> (n, k.value)) (Log_calls.keywords shown (List.map A.keyword_to_syntax kws)) kws in
  (* what tells its locals from another call's: where it ends (a call on what a call gives begins where that does) *)
  let at = { loc with line = loc.end_line; col = loc.end_col } in
  let rec plain (x : expr) = match x.e with
    | Local v -> (not v.boxed) && v.vglobal = None && not (module_var fs v)
    | Self | Int _ | Float _ | Bool _ | Str _ | None_ | EnumMember _ -> true
    | ListLit xs | Call (Builtin { bk = AnyBox | DictLit; _ }, xs, _) -> List.for_all plain xs
    | _ -> false in
  let held = ref [] in
  let hold k (x : expr) =
    if plain x then x
    else begin
      let v, s = hold_hidden fs loc ("log_" ^ k) at x in
      v.cname_ <- Log_calls.held_cpp k at;
      held := s :: !held;
      mk (Local v) x.ty x.loc
    end in
  let given n = List.iteri (fun i (a : A.expr) ->
      match a.desc with
      | A.Starred _ -> error a.loc "* in a call of log.%s() is not supported" shown
      | _ -> if i >= n then error loc "log.%s() takes %d positional argument%s and values by keyword (%d given)" shown n (if n = 1 then "" else "s") (List.length args)) args;
    if List.length args < n then error loc "log.%s() takes %d positional argument%s (%d given)" shown n (if n = 1 then "" else "s") (List.length args) in
  let text (a : A.expr) = expect_ty a.loc ~target:TStr (check_expr fs ~expected:TStr a) in
  let number (a : A.expr) = expect_ty a.loc ~target:TInt (check_expr fs ~expected:TInt a) in
  (* a display holds values of any type, each as it is: [1, 2.5] is no list of floats here. One of what an
     Any cannot hold (an Enum's members) is of its items' type, as elsewhere. A tuple's display is a list's,
     as a record keeps it *)
  let rec data (a : A.expr) = match a.desc with
    | A.Tuple xs | A.List xs -> { a with desc = A.List (List.map data xs) }
    | A.Dict (ks, vs) -> { a with desc = A.Dict (ks, List.map data vs) }
    | _ -> a in
  let value (a : A.expr) =
    let a = data a in
    match a.desc with
    | A.List _ | A.Dict _ ->
      (try check_expr fs ~expected:TAny a with Syntax.Diag.Error _ as e -> (try check_expr fs a with Syntax.Diag.Error _ -> raise e))
    | _ -> check_expr fs a in
  let values () = List.map (fun (k, (a : A.expr)) ->
      let x = as_bound (value a) in
      (* (a member of an Enum of dynamic code: by its class and name, as the box says) *)
      let x = match x.ty with TClass c when Dynamic.is_enum_class c -> to_any a.loc x | _ -> x in
      Log_calls.check_value a.loc ~show:(fun t -> printable_check ~as_repr:true a.loc t) x.ty;
      hold k x) keyed in
  let str_ s = mk (Str s) TStr loc and int_ n = mk (Int n) TInt loc in
  let keys = str_ (String.concat " " (List.map fst keyed)) in
  let any_dict = TDict (TStr, TAny) in
  let rt ?(allocates = nothing) name ty xs =
    call_rt (runtime ~allocates ~level:Heap ~escape:ArgsPrinted (CFunc ("snakehead::log::" ^ name))) ty loc xs in
  let own name = match Hashtbl.find_opt (module_menv fs Log_calls.log_module).globals name with
    | Some (GFunc g) -> g
    | _ -> error loc "internal error: stdlib/_snakehead_log.py has no %s" name in
  let call_own name xs = let g = own name in mk (Call (Func g, xs, List.init (List.length xs) Fun.id)) g.fsig.ret loc in
  let converted xs = rt ~allocates:(Some "converts log values into a dict, which allocates") "converted" any_dict (keys :: xs) in
  (* (a Comp's value is read after its statements: in a local, as a comprehension's list is) *)
  let result (x : expr) =
    if !held = [] then x
    else begin
      let v, s = hold_hidden fs loc "log_made" at x in
      mk (Comp (List.rev (s :: !held), v)) x.ty loc
    end in
  let name = str_ (Log_calls.logger_of !cur_mod) in
  let field (b : expr) c n = match find_field c n with
    | Some fd -> mk (Field (b, c, fd)) (member_ty c fd.fty) loc
    | None -> error loc "internal error: stdlib/_snakehead_log.py has no field %s" n in
  let recv = Option.map (fun ((b : expr), c) -> ensure_fields fs.menv c ~reader:fs; (hold "logger" b, c)) recv in
  let on level = rt "on" TBool [ (if recv = None then name else str_ ""); int_ level ] in
  match (what, recv) with
  | "enabled", None ->
    given 1;
    if kws <> [] then error loc "log.enabled() takes no keyword arguments";
    let x = number (List.hd args) in
    (match x.e with
     | Int n when Int64.compare n (-1000000L) > 0 && Int64.compare n 1000000L < 0 -> on n
     | _ -> rt "wanted" TBool [ name; x ])
  | "bind", None -> given 0; let xs = values () in result (call_own "_logger" [ name; converted xs ])
  | "logger", None -> given 1; let n = hold "name" (text (List.hd args)) in let xs = values () in result (call_own "_logger" [ n; converted xs ])
  | ("bind" | "with_values"), Some (b, c) ->
    given 0;
    let xs = values () in
    let m = Option.get (find_method c ("_" ^ what)) in
    result (mk (Call (Method m, [ b; converted xs ], [ 0; 1 ])) m.msig.ret loc)
  | _ ->
    let level, test = match List.assoc_opt what Log_calls.levels with
      | Some n -> given 1; (int_ n, fun name -> match recv with None -> on n | Some _ -> mk (And [ on n; rt "wanted" TBool [ name; int_ n ] ]) TBool loc)
      | None -> given 2; let l = hold "level" (number (List.hd args)) in (l, fun name -> rt "wanted" TBool [ name; l ]) in
    let msg = hold "msg" (text (List.nth args (List.length args - 1))) in
    let xs = values () in
    let name = match recv with None -> name | Some (b, c) -> field b c "_name" in
    let place = [ str_ (Log_calls.file_of !cur_mod); int_ (Int64.of_int (Log_calls.line_of (A.to_syntax f) loc)); str_ (Log_calls.func_at !cur_mod loc) ] in
    let made_ty = Types.union_ty loc [ (loc, any_dict); (loc, TNone) ] in
    let allocates = Some "writes a log record, which allocates and may run a sink" in
    let emitted = match recv with
      | None -> rt ~allocates "emit" made_ty ([ name; level; msg; keys ] @ place @ xs)
      | Some (b, c) -> rt ~allocates "emit_bound" made_ty ([ field b c "_values"; name; level; msg; keys ] @ place @ xs) in
    let made, s = hold_hidden fs loc "log_values" at emitted in
    made.cname_ <- Log_calls.made_cpp at;
    let k = match made_ty with TUnion ts -> Option.get (List.find_index (fun t -> t <> TNone) ts) | _ -> 0 in
    let local = mk (Local made) made_ty loc in
    let handed = match made_ty with TUnion _ -> mk (UnionGet (local, k)) any_dict loc | _ -> mk (NotNone (local, Passed)) any_dict loc in
    let deliver = mk_stmt (ExprStmt (call_own "_deliver" ([ handed; name; level; msg ] @ place))) loc in
    let written = mk_stmt (If (test name, [ s; mk_stmt (If (mk (IsNone (local, false)) TBool loc, [ deliver ], [])) loc ], [])) loc in
    (* (as a lambda's body it is an expression, which gives None: a local that is never read stands for it) *)
    let v, mark = hold_hidden fs loc Log_calls.mark at (mk (Bool false) TBool loc) in
    mk (Comp (mark :: List.rev !held @ [ written ], v)) TNone loc

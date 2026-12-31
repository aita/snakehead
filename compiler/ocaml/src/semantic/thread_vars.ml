(* SPDX-License-Identifier: MIT *)
(* The module variables that no code of a started thread touches (docs/design/threads-gc.md section 9): they stay
   the main thread's, and the first start() does not publish what they reach.

   A walk from what a thread runs: the function values given to a Thread, run() of the classes below Thread, and what
   these call: functions, constructors, methods with their overrides, the function values the code makes, a
   module's top where a function imports it, and every dunder method of the classes whose values
   it may hold (the runtime calls some with no call in the HIR), as Jobs_check's walk of a job. Every
   module variable met on it, read or assigned, is shared. What the walk cannot follow widens it:

   - a function value it did not see made (a parameter, a field, a variable, a call's result; a Thread's target
     that is not named where the Thread is made), or an iterator, which may be a map's with a function in it: it may be
     any that the program makes;
   - what a C++ or C function was given to call later, wherever the program gave it (the log's delivery, a function under
     @ffi.def_extern()): it runs on the thread that has cause to;
   - an Any: a dunder method of any class may run;
   - a method of a Protocol: any class's method of that name;
   - dynamic code, reflection, a generator or iterator it did not make, the host API: anything
     may run, and every variable is shared.

   A host whose own threads run script code shares every variable by snakehead::begin_sharing(). *)

open Hir

(* The variables left to the main thread, by module and name. Lifetime: one program. *)
let own : (string * string, unit) Hashtbl.t = Hashtbl.create 16

let is_own (v : var) =
  match v.vglobal with
  | None -> false
  | Some m ->
    let r = Hashtbl.mem own (m, v.vname) in
    Facts.note "own-variable" (m ^ "." ^ v.vname) (fun () -> if r then "1" else "0");
    r

(* Why: of each shared variable, the function on the walk that names it first; or, where every variable is shared, what
   in which function the walk could not follow (`snakehead check --report=rewrites`). *)
let why : (string * string, string) Hashtbl.t = Hashtbl.create 16
let everything : string option ref = ref None

exception Anything of string

let is_dunder = Jobs_check.is_dunder

let rec is_thread (c : cls) = (c.cname = "Thread" && c.cmod = "threading") || (match c.base with Some b -> is_thread b | None -> false)

let program (p : program) =
  Hashtbl.reset own;
  Hashtbl.reset why;
  everything := None;
  if !Syntax.Threads.on then begin
    let std m = Stdmods.is_std_module m in
    let funcs = program_funcs p and classes = program_classes p in
    let shared : (string * string, unit) Hashtbl.t = Hashtbl.create 16 in
    let seen_f = ref [] and seen_m = ref [] and seen_c = ref [] and seen_e = ref [] in
    let any_seen = ref false and values_seen = ref false in
    let where = ref "" and who = ref "" in   (* the module of the function walked, and its name *)
    (* In threading's own call of a Thread's target: a Thread's methods, and what binds a target's arguments (_call0...).
       What it calls is a root by itself (given, below). Not the rest of the module: a Barrier's action is any function value. *)
    let launches = ref false in
    let anything what = raise (Anything (if !who = "" then what else !who ^ " " ^ what)) in
    let share (v : var) = match v.vglobal with
      | Some m ->
        if not (Hashtbl.mem shared (m, v.vname)) then begin
          Hashtbl.replace shared (m, v.vname) ();
          Hashtbl.replace why (m, v.vname) (if !who = "" then "given to a Thread" else "named by " ^ !who)
        end
      | None -> () in
    let rec func (f : func) =
      if not (List.memq f !seen_f) then begin
        seen_f := f :: !seen_f;
        if f.extern <> None then begin if not (std !where) then anything ("calls the host function " ^ f.name) end
        else begin
          let before = !where and caller = !who and launched = !launches in
          launches := f.fmod = "threading" && (String.starts_with ~prefix:"_call" f.name || (!launches && f.captures <> []));
          where := f.fmod;
          who := f.name;
          block f.body;
          List.iter (fun (ts, g) -> List.iter ty ts; func g) f.mono;
          List.iter (fun (p : param) -> ty p.pty) f.fsig.params;
          ty f.fsig.ret;
          launches := launched;
          where := before;
          who := caller
        end
      end
    and meth (m : meth) =
      if m.mhost <> None then anything ("calls the host's " ^ m.mcls.cname ^ "." ^ m.mname);
      if not (List.memq m !seen_m) then begin
        seen_m := m :: !seen_m;
        let before = !where and caller = !who and launched = !launches in
        launches := m.mcls.cmod = "threading" && is_thread m.mcls;
        where := m.mcls.cmod;
        who := m.mcls.cname ^ "." ^ m.mname;
        block m.mbody;
        List.iter (fun (p : param) -> ty p.pty) m.msig.params;
        ty m.msig.ret;
        launches := launched;
        where := before;
        who := caller;
        List.iter meth m.moverrides;
        if is_protocol m.mcls then named m.mname
      end
    and named n = List.iter (fun c -> List.iter (fun (m : meth) -> if m.mname = n then meth m) c.methods) classes
    and dunders (c : cls) =
      List.iter (fun (m : meth) -> if is_dunder m.mname then meth m) c.methods;
      List.iter (Option.iter meth) [ c.dstr; c.dfmt; c.dinit ]
    and cls (c : cls) =
      if not (List.memq c !seen_c) then begin
        seen_c := c :: !seen_c;
        if c.chost <> None then anything ("holds an object of the host class " ^ c.cname);
        let g = generic_of c in
        if g != c then cls g;
        List.iter ty c.targs;
        Option.iter cls c.base;
        (match c.ckind with CKErased e -> cls e | _ -> ());
        List.iter (fun (fd : field) -> ty fd.fty) (c.fields @ c.dfields);
        List.iter (fun (k : const) -> ty k.kty) c.classvars;
        dunders c;
        List.iter cls c.subclasses
      end
    and enum (e : enum_) =
      if not (List.memq e !seen_e) then begin
        seen_e := e :: !seen_e;
        List.iter (Option.iter func) [ e.estr; e.erepr ];
        List.iter (fun (n, f) -> if is_dunder n then func f) e.emethods
      end
    and ty (t : ty) =
      match t with
      | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TFixed _ | TExcType | TTraceback | TVar _ | TArray _ -> ()
      | TAny -> if not !any_seen then begin any_seen := true; List.iter dunders classes end
      | TList t | TTupleOf t | TOptional t | TIter t | TCoro t | TJob t | TSet t | TFrozenSet t | TType t | TMaybe t -> ty t
      | TExecutor -> ()
      | TTuple ts | TUnion ts -> List.iter ty ts
      | TGen (a, b, c) -> List.iter ty [ a; b; c ]
      | TDict (k, v) | TDictView (_, k, v) -> ty k; ty v
      | TFunc (ts, r) -> List.iter ty (r :: ts)
      | TClass c -> cls c
      | TEnum e -> enum e
      | TLiteral (t, _) -> ty t
    and callee = function
      | Func f -> func f
      | Generic (f, ts) -> List.iter ty ts; func f
      | GenericMethod (m, ts) -> List.iter ty ts; meth m
      | Method m | Super m -> meth m
      | Ctor (c, _) -> cls c; Option.iter meth (ctor_meth c)
      | Builtin { bk = Dyn _; _ } -> anything "runs dynamic code"
      | Builtin { bk = Reflect _; _ } -> anything "uses reflection"
      | Builtin _ -> ()
    (* any function value of the program *)
    and values () =
      if not !values_seen then begin
        values_seen := true;
        let one (x : expr) = match x.e with
          | Closure f | FuncRef f | GenericRef (f, _) -> func f
          | BoundMethod (_, m) -> meth m
          | _ -> () in
        everywhere one
      end
    and carries (t : ty) = match t with
      | TFunc _ -> true
      | TIter _ -> true   (* (a map's or a filter's: it calls the function it was made with. A generator is not resumed off its thread) *)
      | TOptional t | TMaybe t -> carries t
      | TUnion ts | TTuple ts -> List.exists carries ts
      | _ -> false
    and expr (x : expr) =
      (match x.e with
       | Local v -> share v
       | Call (c, _, _) -> callee c
       | Closure f | FuncRef f | GenericRef (f, _) -> func f
       | BoundMethod (_, m) | Operator (_, _, m, _, _) -> meth m
       | _ -> ());
      (* a value made elsewhere: a function's, or what runs a suspended body (threading's own code calls a
         Thread's target, which is a root by itself) *)
      let made = match x.e with
        | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | None_ -> true
        | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _), _, _) -> false
        | Call (Builtin _, _, _) -> (match x.ty with TIter _ -> true | _ -> false)   (* (of what is in its operands) *)
        | _ -> false in
      if (not made) && carries x.ty && not !launches then values ();
      (match (x.ty, x.e) with
       | (TGen _ | TIter _ | TCoro _), (Local { vglobal = Some _; _ } | Field _ | Index _) -> anything "resumes a generator that it did not make"
       | _ -> ());
      ty x.ty;
      List.iter expr (children x)
    and stmt (s : stmt) =
      let assigned = match s.s with
        | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> [ v ]
        | Unpack (vs, _) -> vs
        | With (_, Some v, _, _, _) | Yield (_, Some v) | YieldFrom (_, Some v) | Await (_, Some v) -> [ v ]
        | _ -> [] in
      List.iter (fun (v : var) -> share v; ty v.vty) assigned;
      (match s.s with
       | With (_, _, enter, exit, _) -> meth enter; meth exit
       | BaseInit (m, _, _) -> meth m
       | Try (_, hs, _, _) -> List.iter (fun h -> List.iter cls h.hclasses) hs
       | _ -> ());
      List.iter expr (stmt_exprs s);
      List.iter block (sub_blocks s)
    and block b = List.iter stmt b
    and everywhere (f : expr -> unit) =
      let body b = List.iter (iter_stmt (fun s -> List.iter (iter_expr f) (stmt_exprs s))) b in
      List.iter (fun (fn : func) -> body fn.body) funcs;
      List.iter (fun (m : meth) -> body m.mbody) (program_meths p);
      List.iter (fun (m : module_) -> Option.iter (fun (fn : func) -> body fn.body) m.main) p.modules in
    (* The arguments of a Thread made, which its thread calls and passes on: the function values in them, and where
       one is read from anywhere (a variable, a field, a container, a call's result), any that the program makes.
       (threading's own call of what it was given is passed over by [expr], so this is where that is seen.) *)
    let rec given (x : expr) =
      match x.e with
      | Closure f | FuncRef f | GenericRef (f, _) -> func f
      | BoundMethod (o, m) -> meth m; given o
      | None_ -> ()
      | Call ((Func f | Generic (f, _)), xs, _) when f.fmod = "threading" -> List.iter given xs
      | _ ->
        (match x.e with Local v -> share v | _ -> ());   (* (evaluated by the caller; no harm) *)
        if carries x.ty then values ();
        ty x.ty;
        List.iter given (children x) in
    let thread_made (x : expr) = match x.e with
      | Call (Ctor (c, _), xs, _) when is_thread c -> List.iter given xs
      | _ -> () in
    (* a function value that C++ keeps (threading's _thread_start is what the walk begins from) *)
    let kept (x : expr) = match x.e with
      | Call ((Func f | Generic (f, _)), xs, _) when f.extern <> None && f.fmod <> "threading" ->
        List.iter (fun (y : expr) -> if carries y.ty then given y) xs
      | _ -> () in
    let user_vars : (string * string, unit) Hashtbl.t = Hashtbl.create 16 in
    let var (v : var) = match v.vglobal with
      | Some m when not (std m) -> Hashtbl.replace user_vars (m, v.vname) ()
      | _ -> () in
    try
      everywhere thread_made;
      everywhere kept;
      List.iter (fun (f : func) -> if Ffi.called_by_c f.fmod f.name then func f) funcs;
      List.iter (fun (c : cls) -> if is_thread c then List.iter (fun (m : meth) -> if m.mname = "run" then meth m) c.methods) classes;
      (* a Thread's __init__ called by a subclass: super().__init__(target=...); and self._target = f *)
      let bodies = List.concat_map (fun (c : cls) -> if is_thread c && not (std c.cmod) then List.map (fun (m : meth) -> m.mbody) c.methods else []) classes in
      List.iter (List.iter (iter_stmt (fun s -> match s.s with BaseInit (_, xs, _) -> List.iter given xs | _ -> ()))) bodies;
      let stored (s : stmt) = match s.s with
        | SetField (_, c, f, x) when is_thread c && carries f.fty -> given x
        | _ -> () in
      List.iter (fun (f : func) -> if f.fmod <> "threading" then List.iter (iter_stmt stored) f.body) funcs;
      List.iter (fun (m : meth) -> if m.mcls.cmod <> "threading" then List.iter (iter_stmt stored) m.mbody) (program_meths p);
      List.iter (fun (m : module_) -> Option.iter (fun (f : func) -> List.iter (iter_stmt stored) f.body) m.main) p.modules;
      (* every module variable the program names *)
      let assigned (s : stmt) = match s.s with
        | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> var v
        | Unpack (vs, _) -> List.iter var vs
        | With (_, Some v, _, _, _) -> var v
        | _ -> () in
      let bodies = List.map (fun (f : func) -> f.body) funcs @ List.map (fun (m : meth) -> m.mbody) (program_meths p)
        @ List.filter_map (fun (m : module_) -> Option.map (fun (f : func) -> f.body) m.main) p.modules in
      List.iter (List.iter (iter_stmt assigned)) bodies;
      everywhere (fun (x : expr) -> match x.e with Local v -> var v | _ -> ());
      Hashtbl.iter (fun k () -> if not (Hashtbl.mem shared k) then Hashtbl.replace own k ()) user_vars
    with Anything what -> Hashtbl.reset own; everything := Some what
  end

(* What may make a second thread, said for `check --report=rewrites`; None: nothing in the program, whether reached or not. A
   constructor of Thread or of a class below it, or such a class as a value; and what may do so out of sight: reflection
   and dynamic code, an executor's jobs, and a host's function or a C library's, which may call back from a thread of its own. *)
let second : string option ref = ref None
let find_alone (p : program) =
  second := None;
  Syntax.Threads.alone := false;
  if !Syntax.Threads.on then begin
    let found what where = if !second = None then second := Some (what ^ " in " ^ where) in
    let rec names_thread (t : ty) = match t with
      | TClass c -> is_thread c
      | TType t | TOptional t | TMaybe t -> names_thread t
      | TUnion ts -> List.exists names_thread ts
      | _ -> false in
    let expr where (x : expr) = match x.e with
      | Call (Ctor (c, _), _, _) when is_thread c -> found "a Thread is made" where
      | TypeRef t when names_thread t -> found "the class Thread is a value" where
      | Call (Builtin { bk = Dyn _; _ }, _, _) -> found "dynamic code" where
      | Call (Builtin { bk = Reflect _; _ }, _, _) -> found "reflection" where
      | Call (Builtin { bk = ExecutorNew; _ }, _, _) -> found "an executor is made" where
      | Call ((Func f | Generic (f, _)), _, _) when f.extern <> None && not (Stdmods.is_std_module f.fmod) -> found ("a call of the host function " ^ f.name) where
      | Call ((Method m | GenericMethod (m, _) | Super m), _, _) when m.mhost <> None -> found ("a call of the host's " ^ m.mcls.cname ^ "." ^ m.mname) where
      | _ -> () in
    let body where b = List.iter (iter_stmt (fun s -> List.iter (iter_expr (expr where)) (stmt_exprs s))) b in
    List.iter (fun (f : func) -> body (f.fmod ^ "." ^ f.name) f.body) (program_funcs p);
    List.iter (fun (m : meth) -> body (m.mcls.cname ^ "." ^ m.mname) m.mbody) (program_meths p);
    List.iter (fun (m : module_) -> Option.iter (fun (f : func) -> body m.mod_name f.body) m.main) p.modules;
    if List.exists (fun (c : cls) -> c.chost <> None) (program_classes p) then found "a host's class" "the program";
    if Hashtbl.length Ffi.modules > 0 then found "a C library" "the program";
    Syntax.Threads.alone := !second = None && !Syntax.Threads.whole && not !Syntax.Threads.always
  end

(* `snakehead check --report=rewrites`: each module variable of a program with threads, and whether a started thread may come to
   it, by what. *)
let report () =
  if not !Syntax.Threads.on then []
  else if !second = None then [ "threads: nothing makes a second thread: a stand-alone program is built without what more than one needs" ]
  else ("threads: a second thread may run: " ^ Option.get !second) :: match !everything with
    | Some what -> [ "threads: every module variable is shared at the first start(): " ^ what ]
    | None ->
      let line (m, v) text = Printf.sprintf "threads: %s.%s: %s" m v text in
      let all = Hashtbl.fold (fun k () acc -> line k "stays the main thread's" :: acc) own [] in
      List.sort compare (Hashtbl.fold (fun ((m, _) as k) text acc -> if Stdmods.is_std_module m then acc else line k ("shared, " ^ text) :: acc) why all)

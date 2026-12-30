(* SPDX-License-Identifier: MIT *)
(* What a job may reach (SPEC.md 5.3 J1, J2; COMPILER.md, Jobs): a function submitted
   with InterpreterPoolExecutor.submit() runs on another thread, on a heap of its own, so it and every
   function and method it may call must not touch what the caller's thread owns:

   - module variables (read or assigned): they live in the main heap, and the main thread may
     change them meanwhile. Constants (Finals and ClassVars) of an immutable type (a number, a
     str, an Enum, a tuple or frozenset of them) are fine; one of a list, a dict, an object, and
     the runtime's and host's values (sys.argv, a host module variable) are not;
   - the host API, in any form: a host function called or named as a value, a
     host class made, its methods and operators, a host object used as a context manager, and
     any value of a host class: not thread-safe yet;
   - the random module's functions: one stream for the process;
   - gc's: they are of the program's own heap;
   - another job's submission (not supported yet), and a thread.

   The walk follows calls, constructors, methods with their overrides, and the function values
   the code makes (a closure, a function or method named as a value). The runtime calls some
   methods itself, with no call in the HIR (__eq__ and __hash__ for `in`, a dict or a set,
   __repr__, __str__ and __format__ for repr(), str(), print and f-strings, through containers
   too): so for every class whose values the job may hold (the types of its parameters, locals,
   results and expressions, their elements, a class's fields, bases and subclasses, and so on),
   every dunder method is walked too, conservatively. A function value it is
   given cannot come from outside: a job's arguments are sendable values. Each error names the
   job's function and the chain of calls down to the site. *)

open Hir

let is_dunder n = String.length n > 4 && String.sub n 0 2 = "__" && String.sub n (String.length n - 2) 2 = "__"

(* Whether a constant of type [t] is immutable, so that reading it from another thread is safe: a
   number, a str, an Enum, a value struct, a type, and tuples, frozensets and unions of them. *)
let rec immutable (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TNone | TFixed _ | TEnum _ | TLiteral _ | TType _ -> true
  | TTuple ts | TUnion ts -> List.for_all immutable ts
  | TTupleOf t | TFrozenSet t -> immutable t
  | TClass c -> c.value && c.chost = None
  | _ -> false

let pyname md = Option.value (Hashtbl.find_opt mod_pynames md) ~default:md

(* threading.Thread, or a class derived from it. *)
let rec is_thread (c : cls) =
  exc_type_name c = "threading.Thread" || (match c.base with Some b -> is_thread b | None -> false)

let check_job (site : loc) (root : func) =
  let seen_f = ref [] and seen_m = ref [] and seen_c = ref [] and seen_e = ref [] in
  (* in a module of stdlib/: where the program's code entered it, and by what *)
  let entered : (loc * string) option ref = ref None in
  let within md loc name f =
    if !entered = None && Stdmods.is_std_module md then begin
      entered := Some (loc, name);
      Fun.protect ~finally:(fun () -> entered := None) f
    end else f () in
  let fail path loc what =
    match !entered with
    | Some (at, name) ->
      Syntax.Diag.error at "%s, which runs as a job (submit() at line %d), uses %s, which a job cannot use yet (it %s): a job runs on another thread and reaches nothing of the caller's"
        root.name site.line name what
    | None ->
    let chain = match List.rev path with
      | [] | [ _ ] -> ""
      | _ :: rest -> Printf.sprintf " (through %s)" (String.concat ", " rest) in
    Syntax.Diag.error loc "%s, which runs as a job (submit() at line %d), %s%s: a job runs on another thread and reaches nothing of the caller's"
      root.name site.line what chain
  in
  let rec func path (f : func) =
    if not (List.memq f !seen_f) then begin
      seen_f := f :: !seen_f;
      if f.extern = None then begin
        let path = f.name :: path in
        block path f.body;
        List.iter (fun (p : param) -> ty path f.floc_ p.pty) f.fsig.params;
        ty path f.floc_ f.fsig.ret
      end
    end
  and meth ?(implicit = false) path loc (m : meth) =
    within m.mcls.cmod loc (pyname m.mcls.cmod ^ "." ^ m.mcls.cname) @@ fun () ->
    if m.mhost <> None then
      fail path loc
        (Printf.sprintf "%s %s.%s of a host class" (if implicit then "may call (implicitly)" else "calls") m.mcls.cname m.mname);
    if not (List.memq m !seen_m) then begin
      seen_m := m :: !seen_m;
      let name = m.mcls.cname ^ "." ^ m.mname ^ if implicit then " (implicitly)" else "" in
      let mpath = name :: path in
      block mpath m.mbody;
      List.iter (fun (p : param) -> ty mpath m.mloc p.pty) m.msig.params;
      ty mpath m.mloc m.msig.ret;
      List.iter (meth ~implicit path loc) m.moverrides
    end
  (* A class whose values the job may hold: every dunder method of it, its bases' and its
     subclasses' (the runtime may call them without a call in the HIR), and the classes of its
     fields. *)
  and cls path loc (c : cls) =
    within c.cmod loc (pyname c.cmod ^ "." ^ c.cname) @@ fun () ->
    if not (List.memq c !seen_c) then begin
      seen_c := c :: !seen_c;
      if c.chost <> None then fail path loc (Printf.sprintf "uses a value of the host class %s" c.cname);
      let g = generic_of c in
      if g != c then cls path loc g;
      List.iter (ty path loc) c.targs;
      Option.iter (cls path loc) c.base;
      (match c.ckind with CKErased e -> cls path loc e | _ -> ());
      List.iter (fun (fd : field) -> ty path loc fd.fty) (c.fields @ c.dfields);
      List.iter (fun (k : const) -> ty path loc k.kty) c.classvars;
      let implicit = meth ~implicit:true path loc in
      List.iter (fun (m : meth) -> if is_dunder m.mname then implicit m) c.methods;
      List.iter (Option.iter implicit) [ c.dstr; c.dfmt; c.dinit ];
      List.iter (cls path loc) c.subclasses
    end
  and enum path (e : enum_) =
    if not (List.memq e !seen_e) then begin
      seen_e := e :: !seen_e;
      List.iter (Option.iter (func path)) [ e.estr; e.erepr ];
      List.iter (fun (n, f) -> if is_dunder n then func path f) e.emethods
    end
  and ty path loc (t : ty) =
    match t with
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TFixed _ | TExcType | TTraceback | TVar _ | TAny -> ()
    | TList t | TTupleOf t | TOptional t | TIter t | TCoro t | TJob t | TSet t | TFrozenSet t | TType t | TMaybe t -> ty path loc t
    | TArray _ -> fail path loc "holds an array.array, which a job does not take or give yet (pass its tobytes() or tolist())"
    | TExecutor -> fail path loc "uses an InterpreterPoolExecutor (a job inside a job is not supported yet)"
    | TTuple ts | TUnion ts -> List.iter (ty path loc) ts
    | TGen (a, b, c) -> List.iter (ty path loc) [ a; b; c ]
    | TDict (k, v) | TDictView (_, k, v) -> ty path loc k; ty path loc v
    | TFunc (ts, r) -> List.iter (ty path loc) (r :: ts)
    | TClass c -> cls path loc c
    | TEnum e -> enum path e
    | TLiteral (t, _) -> ty path loc t
  and callee path loc = function
    (* a log call's way to a sink of the program's: the runtime does not give it a job's records *)
    | Func f when Log_calls.is_log_module f.fmod && f.name = "_deliver" -> ()
    | Func f | Generic (f, _) when f.extern <> None -> fail path loc (Printf.sprintf "calls the host function %s" f.name)
    | Func f | Generic (f, _) -> within f.fmod loc (pyname f.fmod ^ "." ^ f.name) (fun () -> func path f)
    | Method m | GenericMethod (m, _) | Super m -> meth path loc m
    | Ctor (c, _) when c.chost <> None -> fail path loc (Printf.sprintf "makes an object of the host class %s" c.cname)
    | Ctor (c, _) when is_thread c -> fail path loc "makes a Thread (a job starts no threads)"
    | Ctor (c, _) -> cls path loc c; Option.iter (meth path loc) (ctor_meth c)
    | Builtin { bk = RandomRandom | RandomSeed; _ } -> fail path loc "uses the random module"
    | Builtin { info = { bcall = CFunc n; _ }; _ } when String.length n > 19 && String.sub n 0 19 = "snakehead::random::" ->
      fail path loc "uses the random module"
    | Builtin { info = { bcall = CFunc ("snakehead::heap::collect" | "snakehead::heap::hold" | "snakehead::heap::held" | "snakehead::heap::freeze" | "snakehead::heap::unfreeze" | "snakehead::heap::frozen"); _ }; _ } ->
      fail path loc "uses the gc module"
    | Builtin { info = { bcall = CFunc n; _ }; _ } when Ffi.programs_destructor n -> fail path loc "calls ffi.gc, whose destructor is a host function"
    | Builtin { bk = JobSubmit; _ } -> fail path loc "submits a job (a job inside a job is not supported yet)"
    | Builtin _ -> ()
  and expr path (x : expr) =
    (match x.e with
     | Local { vglobal = Some _; vname; _ } -> fail path x.loc (Printf.sprintf "reads the module variable %s" vname)
     | Const { kruntime = Some SysArgv; _ } -> fail path x.loc "reads sys.argv"
     | Const { kruntime = Some (HostValue _); kname; _ } -> fail path x.loc (Printf.sprintf "reads the host value %s" kname)
     | Const { kname; kty; kcls; _ } when not (immutable kty) ->
       let what = match kcls with Some c -> "the class variable " ^ c.cname ^ "." ^ kname | None -> "the module constant " ^ kname in
       fail path x.loc (Printf.sprintf "reads %s, of the mutable type %s" what (ty_name kty))
     | Call (c, _, _) -> callee path x.loc c
     | (FuncRef f | GenericRef (f, _)) when f.extern <> None ->
       fail path x.loc (Printf.sprintf "names the host function %s as a value" f.name)
     | Closure f | FuncRef f | GenericRef (f, _) -> func path f
     | BoundMethod (_, m) | Operator (_, _, m, _, _) -> meth path x.loc m
     | _ -> ());
    ty path x.loc x.ty;
    List.iter (expr path) (children x)
  and stmt path (s : stmt) =
    let assigned = match s.s with
      | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> [ v ]
      | Unpack (vs, _) -> vs
      | _ -> [] in
    List.iter (fun (v : var) ->
        if v.vglobal <> None then fail path s.sloc (Printf.sprintf "assigns the module variable %s" v.vname)) assigned;
    (match s.s with
     | With (_, _, enter, exit, _) -> meth path s.sloc enter; meth path s.sloc exit
     | BaseInit (m, _, _) -> meth path s.sloc m
     | _ -> ());
    List.iter (expr path) (stmt_exprs s);
    (* (the types after the expressions: a host class's object made is reported as made) *)
    List.iter (fun (v : var) -> ty path s.sloc v.vty) assigned;
    (match s.s with Try (_, hs, _, _) -> List.iter (fun h -> List.iter (cls path h.hloc) h.hclasses) hs | _ -> ());
    List.iter (block path) (sub_blocks s)
  and block path b = List.iter (stmt path) b in
  func [] root

let program (p : program) =
  let check (x : expr) =
    match x.e with
    | Call (Builtin { bk = JobSubmit; _ }, _ :: { e = FuncRef f; _ } :: _, _) -> check_job x.loc f
    | _ -> () in
  let body b = List.iter (iter_stmt (fun s -> List.iter (iter_expr check) (stmt_exprs s))) b in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> body f.body
          | IClass c -> List.iter (fun (me : meth) -> body me.mbody) c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((f : func), _) -> body f.body) m.closures;
      List.iter (fun ((f : func), _) -> body f.body) m.method_closures) p.modules

(* SPDX-License-Identifier: MIT *)
(* The whole program in the terms of the Rocq HIR, for the verified interpreter only (`snakehead-formal interp`):
   every function and method, with what the typed slice leaves out (floats, containers, exceptions as objects,
   closures, comprehensions...) as the interpreter-only node X (Syntax.v). Nothing here is checked: the interpreter's
   definition (Semantics.v, Prims.v) is what runs, and the corpus test compares its output with CPython's. A program
   using something this translation does not cover is not run. Generators are state machines: a resume function over
   the generator object, a list of its state and its saved locals.

   It is made of the files below, each of which uses only those before it; what runs the program is here. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
include Interp_tables
include Interp_func
include Interp_random
include Interp_objects
include Interp_runtime
include Interp_builtins
include Interp_code
include Interp_units
include Interp_host
module F = Formal_hir

let () = Interp_func.translate_expr := Interp_code.any_expr

(* -- the program ---------------------------------------------------------------------- *)

(* The methods the runtime calls by itself, by the object's class alone *)
let by_class = [ "__repr__"; "__str__"; "__format__"; "__eq__"; "__ne__"; "__hash__"; "__lt__"; "__bool__"; "__len__" ]

(* Such a method of a class with a constrained type parameter (Numeric's too), of which the compiler has a copy for each
   combination: an object here does not know its own, so the copies must do the same *)
let same_copies env (m : meth) =
  let copies = List.map (fun (ks, _) -> mono_m m ks) m.mmono in
  match List.sort_uniq Stdlib.compare (List.map (fun n -> translate env (KMeth n)) copies) with
  | [ _ ] -> List.hd copies
  | _ -> outside "%s of a constrained type parameter, called by the object's class" m.mname

let meta env (c : cls) : F.cmeta =
  let mro = user_mro c in
  (* the methods along the mro, the class's own last (overriding) *)
  let vt = Hashtbl.create 8 in
  List.iter (fun (k : cls) ->
      List.iter (fun (m : meth) ->
          if m.mhost = None && m.mname <> "__init__" && not (generated m) && m.mmono = [] && not (constrained_method m) then Hashtbl.replace vt (mname env m.mname) (fidx env (KMeth m))
          else if m.mhost = None && m.mmono <> [] && not (generated m) && List.mem m.mname by_class then
            Hashtbl.replace vt (mname env m.mname) (fidx env (KMeth (same_copies env m)))) k.methods;
      (* a dataclass's generated __repr__ replaces an inherited one *)
      if k.dataclass && k.drepr && not (List.exists (fun (m : meth) -> m.mname = "__repr__") k.methods) then Hashtbl.remove vt 1) (List.rev mro);
  if hierarchy_unset c || nests_itself c then begin
    if not (Hashtbl.mem vt 1) && List.exists (fun (k : cls) -> k.dataclass && k.drepr) mro then Hashtbl.replace vt 1 (fidx env (KDataRepr c));
  end;
  if is_typeddict c then begin
    Hashtbl.replace vt 1 (fidx env (KTdRepr c));
    Hashtbl.replace vt (mname env "__eq__") (fidx env (KTdEq c))
  end;
  (let eqn = mname env "__eq__" in
   if not (Hashtbl.mem vt eqn) && data_eq_custom c then Hashtbl.replace vt eqn (fidx env (KDataEq c)));
  List.iter (fun n -> let k = mname env n in if not (Hashtbl.mem vt k) then Hashtbl.replace vt k (fidx env (KDefault n))) [ "__eq__"; "__ne__" ];
  let xbase = match builtin_base c with Some b -> Some (xb b.cname) | None -> None in
  (* the nearest dataclass making the repr: the fields it shows *)
  let data = List.find_opt (fun (k : cls) -> k.dataclass && k.drepr) mro in
  let shown (f : field) = match data with
    | Some d -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.frepr) d.dfields
    | None -> false in
  (* (the repr of a NamedTuple in a class says its __name__, a dataclass's its __qualname__) *)
  { F.m_name = cps (if is_namedtuple c then Syntax.Nested.own_name c.cname else c.cname);
    m_fields = (if !track_order && not (is_exc_class c) then [ [] ] else [])
               @ List.map (fun (f : field) -> if shown f then cps (pub c f.fname) else []) (layout c)
               @ (if is_typeddict c then [ [] ] else []);
    m_data = data <> None;
    (* == from the fields: the nearest dataclass's generated __eq__ (where it does not compare
       them all, or the class has more, data_eq_custom writes it out: KDataEq) *)
    m_eq = List.exists (fun (k : cls) -> k.dataclass && k.deq) mro;
    m_tuple = is_namedtuple c || c.value;
    m_mro = List.map (cls_index env) mro;
    m_xbase = xbase;
    m_vt = Hashtbl.fold (fun k v acc -> (k, v) :: acc) vt [] }

(* -- a dump of the translation (SNAKEHEAD_INTERP_DUMP), for debugging ------------------- *)

let rec dump_e (e : F.expr) : string =
  let l es = String.concat ", " (List.map dump_e es) in
  match e with
  | F.Int n -> Z.to_string n
  | F.Bool b -> string_of_bool b
  | F.None_ -> "None"
  | F.Local i -> Printf.sprintf "l%d" i
  | F.Global g -> Printf.sprintf "g%d" g
  | F.Str s -> Printf.sprintf "%S" (Runtime.utf_8 s)
  | F.Call (F.Func f, es) -> Printf.sprintf "f%d(%s)" f (l es)
  | F.Call (F.Ctor (c, _), es) -> Printf.sprintf "C%d(%s)" c (l es)
  | F.Call (F.Virt (tbl, _), es) -> Printf.sprintf "v[%s](%s)" (String.concat "," (List.map (fun (c, f) -> Printf.sprintf "%d:f%d" c f) tbl)) (l es)
  | F.Field (o, _, i) -> Printf.sprintf "%s.%d" (dump_e o) i
  | F.And (a, b) -> Printf.sprintf "(%s and %s)" (dump_e a) (dump_e b)
  | F.Or (a, b) -> Printf.sprintf "(%s or %s)" (dump_e a) (dump_e b)
  | F.IfExp (c, a, b) -> Printf.sprintf "(%s if %s else %s)" (dump_e a) (dump_e c) (dump_e b)
  | F.ListLit (_, es) -> Printf.sprintf "[%s]" (l es)
  | F.Format es -> Printf.sprintf "fmt(%s)" (l es)
  | F.X (op, es) ->
    let o = match op with
      | F.XFloat f -> string_of_float f | F.XTuple -> "tuple" | F.XTupleGet i -> Printf.sprintf "item%d" i | F.XIsKind _ -> "iskind" | F.XAnyGet _ -> "anyget" | F.XDictNew _ -> "dictnew" | F.XDictGet -> "dictget" | F.XDictSet -> "dictset" | F.XDictHas -> "dicthas" | F.XDictLen -> "dictlen" | F.XDictKeys -> "dictkeys" | F.XPrim _ -> "prim" | F.XInvoke m -> Printf.sprintf "invoke%d" m
      | F.XCurExc -> "curexc" | F.XFn f -> Printf.sprintf "fn%d" f | F.XCallV -> "callv"
      | F.XShow r -> if r then "repr" else "str" | F.XRaise -> "raise" | F.XExc _ -> "exc" | F.XOpaque _ -> "opaque" in
    Printf.sprintf "%s(%s)" o (l es)
  | F.Arith _
  | F.Neg _
  | F.Not _
  | F.Compare _
  | F.IsNone _
  | F.NotNone _
  | F.Concat _
  | F.StrCompare _
  | F.Len _
  | F.Index _
  | F.Append _ -> "?"

let rec dump_s ind (s : F.stmt) : string =
  let b ss = String.concat "" (List.map (dump_s (ind ^ "  ")) ss) in
  let line x = ind ^ x ^ "
" in
  match s with
  | F.Assign (i, e) -> line (Printf.sprintf "l%d = %s" i (dump_e e))
  | F.SetField (o, _, i, e) -> line (Printf.sprintf "%s.%d = %s" (dump_e o) i (dump_e e))
  | F.ExprStmt e -> line (dump_e e)
  | F.If (c, a, e) -> line ("if " ^ dump_e c) ^ b a ^ line "else" ^ b e
  | F.While (c, a) -> line ("while " ^ dump_e c) ^ b a
  | F.ForRange (i, a, c, st, body) -> line (Printf.sprintf "for l%d in range(%s, %s, %s)" i (dump_e a) (dump_e c) (Z.to_string st)) ^ b body
  | F.ListLoop (x, t, k, body) -> line (Printf.sprintf "for l%d in l%d (l%d)" x t k) ^ b body
  | F.SetGlobal (g, e) -> line (Printf.sprintf "g%d = %s" g (dump_e e))
  | F.Print es -> line ("print " ^ String.concat ", " (List.map dump_e es))
  | F.Return e -> line ("return " ^ (match e with Some e -> dump_e e | None -> ""))
  | F.Try (body, hs, o, f) -> line "try" ^ b body ^ String.concat "" (List.map (fun (_, h) -> line "except" ^ b h) hs) ^ line "else" ^ b o ^ line "finally" ^ b f
  | F.Break -> line "break" | F.Continue -> line "continue" | F.Pass -> line "pass"
  | F.Raise _ -> line "raise const"
  | F.SetIndex _ -> line "setindex"

let contains s sub =
  let n = String.length s and m = String.length sub in
  let rec go i = i + m <= n && (String.sub s i m = sub || go (i + 1)) in
  go 0

type outcome = Finished | Raised of string * int  (* the exception's text (stderr) and the exit status *)
  | Interrupted of string  (* an uncaught KeyboardInterrupt's text: the process ends as Ctrl+C ends it *)
  | Not_run of string

let run (p : program) : string * outcome =
  let buf = Buffer.create 256 in
  track_order := !Hir.program_reflects;
  (* __context__ (and sys.exception(), the exception being handled) is read only by name: a
     program without them needs no record *)
  sort_watch := List.exists (fun (m : module_) ->
      let n = String.length m.source and w = "key=" in
      let k = String.length w in
      let rec has i = i + k <= n && (String.sub m.source i k = w || has (i + 1)) in
      has 0) p.modules;
  uses_jobs := List.exists (fun (m : module_) ->
      let n = String.length m.source and w = "InterpreterPoolExecutor" in
      let k = String.length w in
      let rec has i = i + k <= n && (String.sub m.source i k = w || has (i + 1)) in
      has 0) p.modules;
  Hashtbl.reset mod_files;
  List.iter (fun (m : module_) -> Hashtbl.replace mod_files m.mod_name (m.file, Array.of_list (String.split_on_char '\n' m.source))) p.modules;
  tb_watch := List.exists (fun (m : module_) ->
      let src = String.lowercase_ascii m.source and w = "traceback" in
      let n = String.length src and k = String.length w in
      let rec has i = i + k <= n && (String.sub src i k = w || has (i + 1)) in
      not (Semantic.Stdmods.is_std_module m.mod_name) && has 0) p.modules;
  track_context := List.exists (fun (m : module_) ->
      let n = String.length m.source in
      let rec has w i = let k = String.length w in i + k <= n && (String.sub m.source i k = w || has w (i + 1)) in
      has "__context__" 0 || has "exception()" 0 || has "exc_info()" 0) p.modules
    || (* a bare raise outside an except clause: it raises the exception being handled then *)
    (let rec bare (b : stmt list) = List.exists (fun (s : stmt) ->
         match s.s with
         | Raise (None, None) -> true
         | Try (b, _, o, f) -> bare b || bare o || bare f
         | Assign _
         | SetField _
         | SetIndex _
         | AugLocal _
         | AugField _
         | AugIndex _
         | Unpack _
         | ExprStmt _
         | If _
         | While _
         | ForRange _
         | ForList _
         | ForIter _
         | Return _
         | Break
         | Continue
         | Pass
         | Raise _
         | With _
         | Yield _
         | YieldFrom _
         | Await _
         | SuperInit
         | BaseInit _ -> List.exists bare (sub_blocks s)) b in
     List.exists (fun (f : func) -> bare f.body) (program_funcs p)
     || List.exists (fun (c : cls) -> List.exists (fun (m : meth) -> bare m.mbody) c.methods) (program_classes p));
  scan_gen_locals ~root:p.root.mod_name (program_funcs p) (List.concat_map (fun (c : cls) -> c.methods) (program_classes p));
  let result =
    try
      let entry = match List.find_opt (fun (f : func) -> f.name = "$start") (program_funcs p) with
        | Some f -> Some f
        | None -> p.root.main in
      match entry with
      | None when not !host_on -> Not_run "the program has nothing to run"
      | main ->
        let classes = List.filter (fun (c : cls) -> not c.cbuiltin && (c.chost = None || !host_on) && c.origin = None) (program_classes p) in
        (* replayed, the stubs' classes too: their objects are proxies, numbered as the trace's *)
        let classes = if not !host_on then classes
          else List.rev (List.filter (fun (c : cls) -> c.chost <> None && not (is_exc_class c) && not (List.memq c classes)) !all_classes) @ classes in
        host_funcs_of := program_funcs p;
        host_classes_of := classes;
        let env = { classes; guards = []; keys = []; funcs = []; todo = []; next = 0; globals = Hashtbl.create 16; mnames = Hashtbl.create 16; enums = [] } in
        ignore (mname env "__str__");
        ignore (mname env "__repr__");
        (* a program whose main is the host's (replayed): the host from the start *)
        let start = match main with Some main -> fidx env (KFunc main) | None -> fidx env (KHostLoop true) in
        let metas = List.map (meta env) classes in
        let rec drain () =
          match env.todo with
          | [] -> ()
          | (k, i) :: r ->
            env.todo <- r;
            env.funcs <- (i, translate env k) :: env.funcs;
            drain () in
        drain ();
        (* the Enums used: their classes' metas (str, repr, the default == and != by identity) *)
        let enum_metas = List.mapi (fun i (e, _) ->
            let ci = List.length classes + i in
            let vt = [ (0, (match e.estr with Some f -> fidx env (KFunc f) | None -> fidx env (KEnumStr e)));
                       (1, (match e.erepr with Some f -> fidx env (KFunc f) | None -> fidx env (KEnumRepr e)));
                       (mname env "__eq__", fidx env (KDefault "__eq__")); (mname env "__ne__", fidx env (KDefault "__ne__")) ] in
            { F.m_name = cps e.ename; m_fields = [ cps "name"; cps "value" ]; m_data = false; m_eq = false; m_tuple = false; m_mro = [ ci ]; m_xbase = None; m_vt = vt })
            env.enums in
        drain ();
        let enum_inits = List.mapi (fun i (e, _) ->
            let ci = List.length classes + i in
            F.SetGlobal (enum_global env ci,
                         F.ListLit (F.TNone, List.map (fun (n, v) ->
                             F.Call (F.Ctor (ci, 0), [ str n; (match v with EInt k -> F.Int (Z.of_int64 k) | EStr t -> str t) ])) e.members)))
            env.enums
          @ List.concat (List.mapi (fun i (e, _) ->
              if not (is_flag e) then [] else
              let ci = List.length classes + i in
              let d = F.Global (flags_global env ci) in
              F.SetGlobal (flags_global env ci, xp F.PDict [])
              :: List.mapi (fun k _ -> F.ExprStmt (xp F.PSetDefault [ d; F.Int (flag_value e k); xp F.PGetItem [ F.Global (enum_global env ci); int k ] ])) e.members)
              env.enums) in
        (* the entry: the depth and the initialisations' flags set, then the start *)
        let d = depth_global env in
        let entry = env.next in
        env.next <- entry + 1;
        (* the program's end: the frames an uncaught exception's traceback kept (the innermost
           first), then the first module's variables in the order it first assigned them, each
           owned generator still suspended closed, as CPython's finalisation clears them *)
        let ectx = new_ctx None in
        let any_owned = Hashtbl.fold (fun _ ok a -> a || ok) owned_gens false in
        let host_inits =
          if not !host_on then []
          else [ F.SetGlobal (trace_global env, F.ListLit (F.TNone, List.map host_event_expr !host_events));
                 F.SetGlobal (tpos_global env, int 0); F.SetGlobal (objs_global env, F.ListLit (F.TNone, []));
                 F.SetGlobal (count_global env, int 0); F.SetGlobal (unseen_global env, F.ListLit (F.TNone, []));
                 F.SetGlobal (cbexc_global env, F.None_); F.SetGlobal (sp_global env, int 0) ] in
        let host_rest = if !host_on then [ F.ExprStmt (F.Call (F.Func (fidx env (KHostLoop true)), [])) ] else [] in
        let run_start =
          if not any_owned then [ F.ExprStmt (F.Call (F.Func start, [])) ] @ host_rest
          else begin
            let pg = pending_global env in
            let globals_end = on_owned env ectx (List.map fst !owned_globals) (close_if_live ectx) in
            let e = fresh ectx and it = fresh ectx and src = fresh ectx and k = fresh ectx in
            [ F.SetGlobal (pg, F.ListLit (F.TNone, [])) ]
            @ List.map (fun ((v : var), _) -> F.SetGlobal (global env v, F.None_)) !owned_globals
            @ [ F.Try ([ F.ExprStmt (F.Call (F.Func start, [])) ],
                       [ ([ xb "BaseException" ],
                          [ F.Assign (e, F.X (F.XCurExc, []));
                            F.Assign (src, xp F.PListOf [ F.Global pg ]);
                            F.Assign (k, int 0);
                            F.ListLoop (it, src, k,
                                        [ F.If (xp F.PIs [ xp F.PGetItem [ F.Local it; int 0 ]; F.Local e ],
                                                close_if_live ectx (xp F.PGetItem [ F.Local it; int 1 ]), []) ]) ]
                          @ globals_end @ [ raise_ (F.Local e) ]) ], [], []) ]
            @ globals_end
          end in
        env.funcs <- (entry, { F.fparams = []; fextra = List.init ectx.n (fun _ -> F.TNone); fret = F.TNone;
                               fbody = F.SetGlobal (d, int 0) :: List.map (fun (_, g) -> F.SetGlobal (g, F.Bool false)) env.guards
                                       @ enum_inits @ [ F.SetGlobal (causes_global env, xp F.PDict []); F.SetGlobal (notes_global env, xp F.PDict []); F.SetGlobal (clock_global env, int 0); F.SetGlobal (htab_global env, xp F.PDict []);
                                               F.SetGlobal (mt_global env, F.ListLit (F.TNone, [])); F.SetGlobal (mti_global env, int (-1));
                                               F.SetGlobal (reprs_global env, F.ListLit (F.TNone, [])) ]
                                       @ (if !uses_jobs then [ F.SetGlobal (injob_global env, int 0) ] else [])
                                       @ (if !sort_watch then [ F.SetGlobal (sorting_global env, F.None_); F.SetGlobal (grown_global env, F.Bool false) ] else [])
                                       @ (if !track_context then [ F.SetGlobal (handling_global env, xp F.PList []);
                                                                  F.SetGlobal (contexts_global env, xp F.PDict []) ] else [])
                                       @ host_inits @ run_start }) :: env.funcs;
        drain ();
        let fp = { F.classes = List.map (fun (c : cls) -> List.init (slots c) (fun _ -> F.TNone)) classes
                               @ List.map (fun _ -> [ F.TNone; F.TNone ]) env.enums;
                   funcs = List.init env.next (fun i -> List.assoc i env.funcs); meta = metas @ enum_metas; rt = Runtime.runtime } in
        if Sys.getenv_opt "SNAKEHEAD_INTERP_DUMP" <> None then
          List.iteri (fun i (f : F.func) ->
              prerr_string (Printf.sprintf "f%d(%d params, %d locals):
%s" i (List.length f.fparams) (List.length f.fextra)
                              (String.concat "" (List.map (dump_s "  ") f.fbody)))) fp.funcs;
        let printed (h : F.heap) =
          List.iter (fun vs -> List.iter (fun v -> match F.text v with Some s -> Buffer.add_string buf (Runtime.utf_8_out s) | None -> ()) vs) (List.rev h.out) in
        let left_in_try (h : F.heap) =
          List.exists (fun (o : F.obj) -> match[@warning "-4"] o with
              | F.OList _, F.VFun (f, _) :: F.VInt k :: _ ->
                (match Hashtbl.find_opt gen_try_table f with
                 | Some ks ->
                   let left = List.mem (Z.to_int k) ks in
                   if left && Sys.getenv_opt "SNAKEHEAD_INTERP_DUMP" <> None then
                     prerr_endline (Printf.sprintf "left suspended: f%d at %s" f (Z.to_string k));
                   left
                 | None -> false)
              | _ -> false) (List.map (fun (t, v) -> (t, F.vlist v)) (F.vlist h.F.ostore)) in
        let closed_late = Not_run "a generator left suspended inside a try (CPython runs its handlers or finally when it is collected)" in
        (match F.call fp F.no_opq max_int entry [] F.empty_heap with
         | F.Ok (_, h) when left_in_try h -> closed_late
         | F.Exn (_, h) when left_in_try h -> closed_late
         | F.Ok (_, h) -> printed h; Finished
         | F.Exn (x, h) ->
           printed h;
           let v, h = F.exc_value x h in
           let name = Runtime.utf_8 (F.type_name fp h v) in
           let text = match[@warning "-4"] F.show fp F.no_opq max_int false v h with F.Ok (s, _) -> Runtime.utf_8 s | _ -> "" in
           let mro = F.exc_mro x in
           if List.exists (fun e -> e = xb "KeyboardInterrupt") mro then
             Interrupted ("Traceback (most recent call last):\n" ^ name ^ (if text = "" then "" else ": " ^ text))
           else if name = "SystemExit" then
             let args = match F.exc_args h v with Some a -> a | None -> [] in
             (match[@warning "-4"] args with
              | [] | [ F.VNone ] -> Raised ("", 0)
              | [ F.VInt n ] -> Raised ("", Z.to_int n)
              | [ F.VBool b ] -> Raised ("", if b then 1 else 0)
              | _ -> Raised (text, 1))
           else Raised ("Traceback (most recent call last):\n" ^ name ^ (if text = "" then "" else ": " ^ text), 1)
         | F.Halt (m, h) ->
           (* a fatal error: what was printed, its report, status 1, no handler or finally run *)
           printed h;
           Raised ((match F.text (F.VStr m) with Some t -> Runtime.utf_8 t | None -> "Fatal error"), 1)
         | F.Timeout -> Not_run "out of fuel"
         | F.Stuck -> Not_run "stuck: the interpreter met a value it cannot use here")
    with
    | Outside why -> Not_run why
    | Invalid_argument m when contains m "Unicode scalar" ->
      (* a lone surrogate printed: CPython's UnicodeEncodeError at that print *)
      Buffer.clear buf; Not_run "a str with a lone surrogate printed" in
  (Buffer.contents buf, result)

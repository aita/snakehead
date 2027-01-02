(* SPDX-License-Identifier: MIT *)
(* The HIR for the interpreter (Interp): a host's calls replayed from a trace, and the whole program's translation. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Interp_tables
open Interp_func
open Interp_objects
open Interp_code
open Interp_units
module F = Formal_hir

(* -- the host replayed (host_on) ----------------------------------------------------------- *)

(* A value of the trace, decoded at translation: ("v", the value), ("o", n) for an object seen
   before, ("h", n, its class's name) for one host code made, ("?",) for one not written out. *)
let host_value (t : string) : F.expr =
  let tup xs = xp F.PTuple xs in
  let after = if String.length t >= 2 then String.sub t 2 (String.length t - 2) else "" in
  match String.split_on_char ':' t with
  | [ "n" ] -> tup [ str "v"; F.None_ ]
  | "b" :: _ -> tup [ str "v"; F.Bool (after = "1") ]
  | "i" :: _ -> tup [ str "v"; F.Int (Z.of_string after) ]
  | "f" :: _ -> tup [ str "v"; F.X (F.XFloat (float_of_string after), []) ]
  | "s" :: _ -> tup [ str "v"; str after ]
  | [ ("o" | "h"); n ] -> tup [ str "o"; F.Int (Z.of_string n) ]
  | "h" :: n :: name -> tup [ str "h"; F.Int (Z.of_string n); str (String.concat ":" name) ]
  | _ -> tup [ str "?" ]

let host_event_expr (e : host_event) =
  let values = match e.hkind with
    | "C" -> []
    | "B" -> List.map host_value e.hraw
    | "R" -> [ host_value e.hname ]
    | _ -> [] in
  xp F.PTuple [ str e.hkind; str e.hname; xp F.PTuple (List.map str e.hraw); xp F.PTuple values ]

(* the script functions and methods host code calls (the trace's B events), by their names *)
let host_callee env (name : string) (args : F.expr list) : F.expr option =
  match String.index_opt name ':' with
  | None -> None
  | Some i ->
    let md = String.sub name 0 i and rest = String.sub name (i + 1) (String.length name - i - 1) in
    match String.index_opt rest '.' with
    | None ->
      List.find_opt (fun (f : func) -> f.fmod = md && f.name = rest) !host_funcs_of
      |> Option.map (fun f -> F.Call (F.Func (fidx env (KFunc f)), args))
    | Some j ->
      let cn = String.sub rest 0 j and mn = String.sub rest (j + 1) (String.length rest - j - 1) in
      if List.exists (fun (c : cls) -> c.cmod = md && c.cname = cn) !host_classes_of then Some (F.X (F.XInvoke (mname env mn), args))
      else None

let host_func env (k : key) : F.func =
  let mk np nl body = { F.fparams = List.init np (fun _ -> F.TNone); fextra = List.init nl (fun _ -> F.TNone); fret = F.TNone; fbody = body } in
  let g f = F.Global (f env) in
  let ix e i = xp F.PGetItem [ e; int i ] in
  let eq a b = xp (F.PCmp F.Eq0) [ a; b ] in
  let incr_g gl =
    let st = F.SetGlobal (gl env, xp (F.PBin F.Add) [ g gl; int 1 ]) in
    (* the next event: the safe points are counted from here *)
    if gl == tpos_global then F.If (F.Bool true, [ st; F.SetGlobal (sp_global env, int 0) ], []) else st in
  let disagree at = F.ExprStmt (xp F.PFatal [ F.Format [ str "snakehead-formal interp: the program and its host trace disagree at event "; at ] ]) in
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  match[@warning "-4"] k with
  | KHostRender ->
    let v = F.Local 0 and e = 1 and kk = 2 and src = 3 in
    let repl s a b = xp F.PReplace [ s; str a; str b; F.None_ ] in
    mk 1 3
      [ F.If (xp F.PIs [ v; F.None_ ], [ F.Return (Some (str "n")) ], []);
        F.If (xp (F.PTypeIs 1) [ v ], [ F.Return (Some (F.IfExp (v, str "b:1", str "b:0"))) ], []);
        F.If (xp (F.PTypeIs 0) [ v ], [ F.Return (Some (F.Format [ str "i:"; v ])) ], []);
        F.If (xp (F.PTypeIs 2) [ v ], [ F.Return (Some (F.Format [ str "f:"; F.X (F.XShow false, [ v ]) ])) ], []);
        F.If (xp (F.PTypeIs 3) [ v ], [ F.Return (Some (F.Format [ str "s:"; repl (repl (repl v "\\" "\\\\") "\t" "\\t") "\n" "\\n" ])) ], []);
        F.Assign (kk, int 0); F.Assign (src, g objs_global);
        F.ListLoop (e, src, kk,
                    [ F.If (xp F.PIs [ ix (F.Local e) 0; v ], [ F.Return (Some (F.Format [ ix (F.Local e) 1; str ":"; ix (F.Local e) 2 ])) ], []) ]);
        incr_g count_global;
        F.ExprStmt (xp F.PAppend [ g objs_global; F.ListLit (F.TNone, [ v; str "o"; g count_global ]) ]);
        F.Return (Some (F.Format [ str "o:"; g count_global ])) ]
  | KHostDecode ->
    let d = F.Local 0 and e = 1 and kk = 2 and o = 3 and src = 4 in
    let make =
      List.fold_right (fun (c : cls) rest ->
          F.If (eq (ix d 2) (str c.cname), [ F.Assign (o, F.Call (F.Ctor (cls_index env c, 0), List.init (slots c) (fun _ -> F.None_))) ], [ rest ]))
        (List.filter (fun (c : cls) -> c.chost <> None) !host_classes_of)
        (F.If (eq (ix d 2) (str "?"), [ F.Assign (o, F.ListLit (F.TNone, [])); F.ExprStmt (xp F.PAppend [ g unseen_global; F.Local o ]) ], [ stuck ])) in
    mk 1 4
      [ F.If (eq (ix d 0) (str "v"), [ F.Return (Some (ix d 1)) ], []);
        F.If (eq (ix d 0) (str "?"), [ stuck ], []);
        F.Assign (kk, int 0); F.Assign (src, g objs_global);
        F.ListLoop (e, src, kk, [ F.If (eq (ix (F.Local e) 2) (ix d 1), [ F.Return (Some (ix (F.Local e) 0)) ], []) ]);
        F.If (eq (ix d 0) (str "o"), [ stuck ], []);
        make;
        incr_g count_global;
        F.ExprStmt (xp F.PAppend [ g objs_global; F.ListLit (F.TNone, [ F.Local o; str "h"; ix d 1 ]) ]);
        F.Return (Some (F.Local o)) ]
  | KHostCall ->
    (* (name, args) *)
    let name = F.Local 0 and args = F.Local 1 and pos = 2 and ev = 3 and a = 4 and kk = 5 and j = 6 in
    let render x = F.Call (F.Func (fidx env KHostRender), [ x ]) in
    mk 2 5
      [ F.Assign (pos, g tpos_global);
        F.If (xp (F.PCmp F.GtE) [ F.Local pos; xp F.PLen [ g trace_global ] ], [ disagree (F.Local pos) ], []);
        F.Assign (ev, xp F.PGetItem [ g trace_global; F.Local pos ]);
        incr_g tpos_global;
        F.If (F.And (eq (ix (F.Local ev) 0) (str "C"), F.And (eq (ix (F.Local ev) 1) name, eq (xp F.PLen [ ix (F.Local ev) 2 ]) (xp F.PLen [ args ]))),
              [], [ F.ExprStmt (xp F.PFatal [ F.Format [ str "snakehead-formal interp: the program and its host trace disagree at event "; F.Local pos; str ": the program calls "; name ] ]) ]);
        F.Assign (kk, int 0); F.Assign (j, int 0);
        F.ListLoop (a, 1, kk,
                    [ F.If (eq (render (F.Local a)) (xp F.PGetItem [ ix (F.Local ev) 2; F.Local j ]), [],
                            [ F.ExprStmt (xp F.PFatal [ F.Format [ str "snakehead-formal interp: the program and its host trace disagree at event "; F.Local pos; str ": "; name; str " given "; render (F.Local a) ] ]) ]);
                      F.Assign (j, xp (F.PBin F.Add) [ F.Local j; int 1 ]) ]);
        F.Return (Some (F.Call (F.Func (fidx env (KHostLoop false)), []))) ]
  | KHostLoop top ->
    let ev = 0 and kind = 1 and x = 2 and nx = 3 in
    let decode v = F.Call (F.Func (fidx env KHostDecode), [ v ]) in
    let names = List.sort_uniq Stdlib.compare (List.filter_map (fun e -> if e.hkind = "B" then Some (e.hname, List.length e.hraw) else None) !host_events) in
    let dispatch =
      List.fold_right (fun (n, arity) rest ->
          match host_callee env n (List.init arity (fun i -> decode (ix (ix (F.Local ev) 3) i))) with
          | Some call -> F.If (F.And (eq (ix (F.Local ev) 1) (str n), eq (xp F.PLen [ ix (F.Local ev) 3 ]) (int arity)), [ F.ExprStmt call ], [ rest ])
          | None -> rest) names (disagree (g tpos_global)) in
    let raise_named =
      List.fold_right (fun (_, (c : cls)) rest -> F.If (eq (ix (F.Local ev) 1) (str c.cname), [ raise_ (new_exc c.cname [ ix (ix (F.Local ev) 2) 0 ]) ], [ rest ]))
        Semantic.Exceptions.classes (disagree (g tpos_global)) in
    let next_is kd = F.And (xp (F.PCmp F.Lt0) [ g tpos_global; xp F.PLen [ g trace_global ] ], eq (ix (xp F.PGetItem [ g trace_global; g tpos_global ]) 0) (str kd)) in
    mk 0 4
      [ F.While (F.Bool true,
                 (if top then [ F.If (xp (F.PCmp F.GtE) [ g tpos_global; xp F.PLen [ g trace_global ] ], [ F.Return (Some F.None_) ], []) ] else [])
                 @ [ F.If (xp (F.PCmp F.GtE) [ g tpos_global; xp F.PLen [ g trace_global ] ], [ disagree (g tpos_global) ], []);
                     F.Assign (ev, xp F.PGetItem [ g trace_global; g tpos_global ]);
                     incr_g tpos_global;
                     F.Assign (kind, ix (F.Local ev) 0);
                     F.If (eq (F.Local kind) (str "R"), [ F.Return (Some (decode (ix (ix (F.Local ev) 3) 0))) ], []);
                     F.If (eq (F.Local kind) (str "E"),
                           [ F.If (xp F.PIs [ g cbexc_global; F.None_ ], [ raise_named ],
                                   [ F.Assign (x, g cbexc_global); F.SetGlobal (cbexc_global env, F.None_); raise_ (F.Local x) ]) ], []);
                     F.If (eq (F.Local kind) (str "F"), [ F.ExprStmt (xp F.PFatal [ ix (F.Local ev) 1 ]) ], []);
                     F.If (eq (F.Local kind) (str "O"), [ F.Print [ ix (F.Local ev) 1 ] ], []);
                     F.If (eq (F.Local kind) (str "B"),
                           [ F.Assign (nx, F.None_);
                             F.Try ([ dispatch ], [ ([ xb "BaseException" ], [ F.Assign (nx, F.X (F.XCurExc, [])) ]) ], [], []);
                             F.If (next_is "Q", [ F.If (xp F.PIs [ F.Local nx; F.None_ ], [], [ disagree (g tpos_global) ]); incr_g tpos_global ], []);
                             F.If (next_is "X", [ F.If (xp F.PIs [ F.Local nx; F.None_ ], [ disagree (g tpos_global) ], []); incr_g tpos_global ], []);
                             F.SetGlobal (cbexc_global env, F.Local nx) ], []);
                     F.If (F.Or (eq (F.Local kind) (str "C"), F.Or (eq (F.Local kind) (str "Q"), eq (F.Local kind) (str "X"))), [ disagree (g tpos_global) ], []) ]) ]
  | KHostSafe ->
    let ev = 0 in
    mk 0 1
      [ F.SetGlobal (sp_global env, xp (F.PBin F.Add) [ F.Global (sp_global env); int 1 ]);
        F.If (xp (F.PCmp F.Lt0) [ g tpos_global; xp F.PLen [ g trace_global ] ],
              [ F.Assign (ev, xp F.PGetItem [ g trace_global; g tpos_global ]);
                F.If (F.And (eq (ix (F.Local ev) 0) (str "I"), eq (ix (F.Local ev) 1) (F.Format [ F.Global (sp_global env) ])),
                      [ incr_g tpos_global; raise_ (new_exc "KeyboardInterrupt" []) ], []) ], []) ]
  | _ -> invalid_arg "host_func"

(* replayed: a function's entry, a safe point where it is on a cycle of calls (Effects.polls_at_entry) *)
let entry_safe env (f : F.func) : F.func = { f with fbody = F.ExprStmt (F.Call (F.Func (fidx env KHostSafe), [])) :: f.fbody }

let rec translate_plain env (k : key) : F.func =
  match k with
  | KHostCall | KHostLoop _ | KHostRender | KHostDecode | KHostSafe -> host_func env k
  | KFunc f when f.generator <> None || body_yields f.body ->
    (* making the generator: its resume function, state 0, the arguments *)
    let np = (if f.captures_self <> None then 1 else 0) + List.length f.captures + List.length f.fsig.params in
    { F.fparams = List.init np (fun _ -> F.TNone); fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (F.ListLit (F.TNone, F.X (F.XFn (fidx env (KGenF f)), []) :: int 0 :: F.None_ :: List.init np (fun i -> F.Local i)))) ] }
  | KGenF f when List.mem_assq f !func_binds && !cur_binds == [] ->
    cur_binds := List.assq f !func_binds;
    Fun.protect ~finally:(fun () -> cur_binds := []) (fun () -> translate_plain env k)
  | KGenF f ->
    let ctx = new_ctx (if f.captures_self <> None then Some 3 else None) in
    ignore (fresh ctx); ignore (fresh ctx); ignore (fresh ctx);
    if f.captures_self <> None then ignore (fresh ctx);
    ctx.varargs <- varargs_of f.fsig;
    ctx.frame <- frame_of f.fmod f.name (Semantic.Names.is_made f.name);
    let r = gen_func env ctx ~caps:f.captures (param_vars f.fsig) f.body in
    Hashtbl.replace gen_try_table (fidx env k) !gen_try_states;
    r
  | KMeth m when m.mhost = None && not (generated m) && body_yields m.mbody ->
    let np = 1 + List.length m.msig.params in
    { F.fparams = List.init np (fun _ -> F.TNone); fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (F.ListLit (F.TNone, F.X (F.XFn (fidx env (KGenM m)), []) :: int 0 :: F.None_ :: List.init np (fun i -> F.Local i)))) ] }
  | KGenM m when List.mem_assq m !inst_binds && !cur_binds == [] ->
    cur_binds := List.assq m !inst_binds;
    Fun.protect ~finally:(fun () -> cur_binds := []) (fun () -> translate_plain env k)
  | KGenM m ->
    let ctx = new_ctx (Some 3) in
    ignore (fresh ctx); ignore (fresh ctx); ignore (fresh ctx); ignore (fresh ctx);
    ctx.varargs <- varargs_of m.msig;
    ctx.frame <- frame_of m.mcls.cmod m.mname false;
    let r = gen_func env ctx ~caps:[] (param_vars m.msig) m.mbody in
    Hashtbl.replace gen_try_table (fidx env k) !gen_try_states;
    r
  | KFunc f when List.mem_assq f !func_binds && !cur_binds == [] ->
    cur_binds := List.assq f !func_binds;
    Fun.protect ~finally:(fun () -> cur_binds := []) (fun () -> translate_plain env k)
  | KFunc ({ extern = Some h; _ } as f) when !host_on ->
    let n = List.length f.fsig.params in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some (host_called env h (List.init n (fun i -> F.Local i)))) ] }
  | KMeth ({ mhost = Some _; _ } as m) when !host_on && m.mname = "__init__" ->
    (* a host class's constructor: the object, a proxy; not traced (the compiled program's C++ constructor) *)
    { F.fparams = List.init (1 + List.length m.msig.params) (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return None ] }
  | KMeth ({ mhost = Some h; _ } as m) when !host_on ->
    let n = 1 + List.length m.msig.params in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some (host_called env h (List.init n (fun i -> F.Local i)))) ] }
  | KFunc f ->
    if f.extern <> None then outside "a host function";
    let ctx = new_ctx (if f.captures_self <> None then Some 0 else None) in
    if f.captures_self <> None then ignore (fresh ctx);
    ctx.varargs <- varargs_of f.fsig;
    ctx.frame <- frame_of f.fmod (if f.name = "$init" then "<module>" else if f.name = "lambda" then "<lambda>" else f.name)
                   (Semantic.Names.is_made f.name && f.name <> "$init");
    func_body env ctx ~caps:f.captures (param_vars f.fsig) f.body
  | KMeth m when generated m -> generated_body env m
  | KMeth m when List.mem_assq m !inst_binds && !cur_binds == [] ->
    cur_binds := List.assq m !inst_binds;
    Fun.protect ~finally:(fun () -> cur_binds := []) (fun () -> translate_plain env k)
  | KMeth m ->
    if m.mhost <> None then outside "a host method";
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    ctx.varargs <- varargs_of m.msig;
    ctx.frame <- frame_of m.mcls.cmod m.mname (Semantic.Decl.trampoline_of_name m.mname);
    func_body env ctx ~caps:[] (param_vars m.msig) m.mbody
  | KInvoke m ->
    let n = List.length m.msig.params + 1 in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (F.X (F.XInvoke (mname env m.mname), List.init n (fun i -> F.Local i)))) ] }
  | KEnumStr e ->
    let ci = enum_index env e in
    { F.fparams = [ F.TNone ]; fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (match e.ekind with
          (* IntEnum, StrEnum and IntFlag: str() is the value's (3.11 on) *)
          | EIntEnum | EStrEnum | EIntFlag -> F.X (F.XShow false, [ F.Field (F.Local 0, ci, 1) ])
          | EFlag ->
            F.IfExp (xp F.PIs [ F.Field (F.Local 0, ci, 0); F.None_ ],
                     F.Format [ str (e.ename ^ "("); F.X (F.XShow false, [ F.Field (F.Local 0, ci, 1) ]); str ")" ],
                     F.Format [ str (e.ename ^ "."); F.Field (F.Local 0, ci, 0) ])
          | EPlain -> F.Format [ str (e.ename ^ "."); F.Field (F.Local 0, ci, 0) ])) ] }
  | KEnumRepr e ->
    let ci = enum_index env e in
    { F.fparams = [ F.TNone ]; fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (if is_flag e then
          F.Format [ str ("<" ^ e.ename);
                     F.IfExp (xp F.PIs [ F.Field (F.Local 0, ci, 0); F.None_ ], str "", F.Format [ str "."; F.Field (F.Local 0, ci, 0) ]);
                     str ": "; F.X (F.XShow false, [ F.Field (F.Local 0, ci, 1) ]); str ">" ]
        else F.Format [ str ("<" ^ e.ename ^ "."); F.Field (F.Local 0, ci, 0); str ": ";
                        F.X (F.XShow true, [ F.Field (F.Local 0, ci, 1) ]); str ">" ])) ] }
  | KFlagOf e ->
    (* the value's member, or a new combination named by its members of one bit in the order
       they are defined (bits no member has as a number); None when it has none of their bits *)
    let ci = enum_index env e in
    let d = F.Global (flags_global env ci) in
    let r = 1 and parts = 2 and rest = 3 in
    let bits =
      List.filter_map (fun k -> let v = flag_value e k in
                        (* the first member of that value *)
                        if index_of (fun a (_, b) -> (match b with EInt x -> Z.equal (Z.of_int64 x) a | (EStr _) -> false)) v e.members = Some k
                        then Some (v, fst (List.nth e.members k)) else None) (canonical_index e) in
    let band a b = xp (F.PBin F.BitAnd) [ a; b ] in
    let name = [ F.Assign (parts, F.ListLit (F.TNone, [])); F.Assign (rest, F.Local 0) ]
               @ List.map (fun (bv, n) ->
                   F.If (xp (F.PCmp F.NotEq) [ band (F.Local 0) (F.Int bv); int 0 ],
                         [ F.ExprStmt (xp F.PAppend [ F.Local parts; str n ]);
                           F.Assign (rest, band (F.Local rest) (F.Int (Z.lognot bv))) ], [])) bits
               @ [ F.If (xp (F.PCmp F.NotEq) [ F.Local rest; int 0 ],
                         [ F.ExprStmt (xp F.PAppend [ F.Local parts; F.X (F.XShow false, [ F.Local rest ]) ]) ], []) ] in
    let made = F.IfExp (xp (F.PCmp F.Eq0) [ F.Local rest; F.Local 0 ], F.None_, xp F.PJoin [ str "|"; F.Local parts ]) in
    { F.fparams = [ F.TNone ]; fextra = [ F.TNone; F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.Assign (r, xp F.PDGet [ d; F.Local 0; F.None_ ]);
                F.If (xp F.PIs [ F.Local r; F.None_ ],
                      name @ [ F.Assign (r, F.Call (F.Ctor (ci, 0), [ made; F.Local 0 ]));
                               F.ExprStmt (xp F.PSetItem [ d; F.Local 0; F.Local r ]) ], []);
                F.Return (Some (F.Local r)) ] }
  | KIterGen ("list", _) ->
    let g = F.Local 0 and k = 3 and l = 4 in
    let done_ = [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ] in
    { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = [ F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.If (xp (F.PCmp F.Eq0) [ F.Local 1; int 1 ], [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local 2) ], []);
                F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 1 ]; int (-1) ], [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ], []);
                F.Assign (k, xp F.PGetItem [ g; int 3 ]);
                F.Assign (l, xp F.PGetItem [ g; int 4 ]);
                F.If (xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local l ] ], [], done_);
                F.ExprStmt (xp F.PSetItem [ g; int 3; xp (F.PBin F.Add) [ F.Local k; int 1 ] ]);
                F.Return (Some (xp F.PTuple [ F.Bool true; xp F.PGetItem [ F.Local l; F.Local k ] ])) ] }
  | KIterGen ("view", _) ->
    let ctx = new_ctx None in
    for _ = 0 to 2 do ignore (fresh ctx) done;
    let g = F.Local 0 in
    let pos = fresh ctx and left = fresh ctx and used0 = fresh ctx and ver0 = fresh ctx and key = fresh ctx and d = fresh ctx in
    let none = F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) in
    let stop = [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); none ] in
    let save = [ F.ExprStmt (xp F.PSetItem [ g; int 3; F.Local pos ]); F.ExprStmt (xp F.PSetItem [ g; int 4; F.Local left ]) ] in
    let step back = dict_iter_step ctx (F.Local d) ~back ~pos ~left ~used0 ~ver0 ~key ~stop in
    (* what a step changes kept, raising too *)
    let guarded back = let ex = fresh ctx in
      [ F.Try (step back, [ ([ xb "BaseException" ], (F.Assign (ex, F.X (F.XCurExc, [])) :: save) @ [ raise_ (F.Local ex) ]) ], [], []) ] in
    let body =
      [ F.If (xp (F.PCmp F.Eq0) [ F.Local 1; int 1 ], [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local 2) ], []);
        F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 1 ]; int (-1) ], [ none ], []);
        F.Assign (pos, xp F.PGetItem [ g; int 3 ]); F.Assign (left, xp F.PGetItem [ g; int 4 ]);
        F.Assign (d, xp F.PGetItem [ g; int 5 ]); F.Assign (used0, xp F.PGetItem [ g; int 6 ]);
        F.Assign (ver0, xp F.PGetItem [ g; int 7 ]);
        F.If (xp F.PGetItem [ g; int 9 ], guarded true, guarded false) ]
      @ save
      @ [ F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 8 ]; int 0 ],
                [ F.Return (Some (xp F.PTuple [ F.Bool true; F.Local key ])) ], []);
          F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 8 ]; int 1 ],
                [ F.Return (Some (xp F.PTuple [ F.Bool true; sized_elem 1 (F.Local d) (F.Local key) ])) ], []);
          F.Return (Some (xp F.PTuple [ F.Bool true; sized_elem 2 (F.Local d) (F.Local key) ])) ] in
    { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = List.init (ctx.n - 3) (fun _ -> F.TNone); fret = F.TNone; fbody = body }
  | KIterGen ("rlist", _) ->
    let g = F.Local 0 and k = 3 and l = 4 in
    let done_ = [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ] in
    { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = [ F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.If (xp (F.PCmp F.Eq0) [ F.Local 1; int 1 ], [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local 2) ], []);
                F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 1 ]; int (-1) ], [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ], []);
                F.Assign (k, xp F.PGetItem [ g; int 3 ]);
                F.Assign (l, xp F.PGetItem [ g; int 4 ]);
                F.If (F.And (xp (F.PCmp F.GtE) [ F.Local k; int 0 ], xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local l ] ]), [], done_);
                F.ExprStmt (xp F.PSetItem [ g; int 3; xp (F.PBin F.Sub) [ F.Local k; int 1 ] ]);
                F.Return (Some (xp F.PTuple [ F.Bool true; xp F.PGetItem [ F.Local l; F.Local k ] ])) ] }
  | KIterGen (kind, n) ->
    let g = F.Local 0 in
    (* not latched, as CPython's map and zip: each step asks the sources again *)
    let done_ = [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ] in
    let r = 3 in
    let x i = 4 + i in
    let take i =
      [ F.Assign (r, resume (xp F.PGetItem [ g; int (4 + i) ]) F.None_);
        F.If (xp F.PGetItem [ F.Local r; int 0 ], [], done_);
        F.Assign (x i, xp F.PGetItem [ F.Local r; int 1 ]) ] in
    let items = List.init n (fun i -> F.Local (x i)) in
    let extra = xp F.PGetItem [ g; int 3 ] in
    let result, after = match kind with
      | "map" -> (F.X (F.XCallV, extra :: items), [])
      | "enumerate" -> (xp F.PTuple [ extra; List.hd items ], [ F.ExprStmt (xp F.PSetItem [ g; int 3; xp (F.PBin F.Add) [ extra; int 1 ] ]) ])
      | _ -> (xp F.PTuple items, []) in
    let t = 4 + n in
    let take_all, result, after =
      match kind with
      | "filter" | "filter_true" ->
        (* the next item the function (or its own truth) finds true *)
        let test = if kind = "filter" then truth (F.X (F.XCallV, [ extra; F.Local (x 0) ])) else truth (F.Local (x 0)) in
        ([ F.While (F.Bool true, take 0 @ [ F.If (test, [ F.Break ], []) ]) ], F.Local (x 0), [])
      | _ -> (List.concat (List.init n take), result, after) in
    (* a StopIteration of the function's own ends the iteration, as whoever asks __next__ takes it; the next step goes on *)
    let ends steps = if kind = "map" || kind = "filter" then [ F.Try (steps, [ ([ xb "StopIteration" ], done_) ], [], []) ] else steps in
    { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = List.init (n + 2) (fun _ -> F.TNone); fret = F.TNone;
      fbody = [ F.If (xp (F.PCmp F.Eq0) [ F.Local 1; int 1 ], [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local 2) ], []);
                F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ g; int 1 ]; int (-1) ], [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ], []) ]
              @ ends (take_all @ [ F.Assign (t, result) ]) @ after
              @ [ F.Return (Some (xp F.PTuple [ F.Bool true; F.Local t ])) ] }
  | KF32 ->
    let t = 1 and r = 2 in
    let inf v = xp F.PContains [ v; F.ListLit (F.TNone, [ F.X (F.XFloat infinity, []); F.X (F.XFloat neg_infinity, []) ]) ] in
    { F.fparams = [ F.TNone ]; fextra = [ F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.Assign (t, xp F.PToFloat [ F.Local 0 ]);
                F.Assign (r, xp (F.PFloatOp 27) [ F.Local t ]);
                F.If (F.And (inf (F.Local r), xp F.PNot [ inf (F.Local t) ]),
                      [ raise_ (new_exc "OverflowError" [ F.Format [ F.X (F.XShow false, [ F.Local t ]); str " does not fit in f32" ] ]) ], []);
                F.Return (Some (F.Local r)) ] }
  | KTdRepr c ->
    let ci = cls_index env c in
    let parts = 1 and l = 2 and it = 3 and k = 4 in
    let case (f : field) =
      F.If (xp (F.PCmp F.Eq0) [ F.Local it; str f.fname ],
            [ F.ExprStmt (xp F.PAppend [ F.Local parts; F.Format [ str ("'" ^ f.fname ^ "': ");
                                                                   F.X (F.XShow true, [ F.Field (F.Local 0, ci, field_index c f) ]) ] ]) ], []) in
    { F.fparams = [ F.TNone ]; fextra = [ F.TNone; F.TNone; F.TNone; F.TNone ]; fret = F.TNone;
      fbody = [ F.Assign (parts, F.ListLit (F.TNone, [])); F.Assign (l, F.Field (F.Local 0, ci, keys_slot c)); F.Assign (k, int 0);
                F.ListLoop (it, l, k, List.map case (layout c));
                F.Return (Some (F.Format [ str "{"; xp F.PJoin [ str ", "; F.Local parts ]; str "}" ])) ] }
  | KTdEq c when List.exists (fun (f : field) ->
      user_eq f.fty && (match f.fty with TClass k | TList (TClass k) -> not (is_typeddict (canon k)) | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> true)) (layout c) ->
    (* a value whose == may be a user's: CPython's dict_equal, the keys of the first in their
       order, each value compared as PyObject_RichCompareBool (the same object, else ==) *)
    let ci = cls_index env c in
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    ignore (fresh ctx);
    let ka = F.Field (F.Local 0, ci, keys_slot c) and kb = F.Field (F.Local 1, ci, keys_slot c) in
    let no = [ F.Return (Some (F.Bool false)) ] in
    let l = fresh ctx and it = fresh ctx and k = fresh ctx in
    let check (f : field) =
      let fi = field_index c f in
      let sub = ref [] in
      let e = deep_eq env ctx sub f.fty (F.Field (F.Local 0, ci, fi)) (F.Field (F.Local 1, ci, fi)) in
      F.If (xp (F.PCmp F.Eq0) [ F.Local it; str f.fname ],
            [ F.If (xp F.PContains [ str f.fname; kb ], stmts_of sub @ [ F.If (e, [], no) ], no) ], []) in
    let body = [ F.If (xp F.PIs [ F.Local 0; F.Local 1 ], [ F.Return (Some (F.Bool true)) ], []);
                 F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ ka ]; xp F.PLen [ kb ] ], no, []);
                 F.Assign (l, xp F.PListOf [ ka ]); F.Assign (k, int 0);
                 F.ListLoop (it, l, k, List.map check (layout c));
                 F.Return (Some (F.Bool true)) ] in
    { F.fparams = [ F.TNone; F.TNone ]; fextra = List.init (ctx.n - 2) (fun _ -> F.TNone); fret = F.TNone; fbody = body }
  | KTdEq c ->
    (* the same keys, each with an equal value *)
    let ci = cls_index env c in
    let ka = F.Field (F.Local 0, ci, keys_slot c) and kb = F.Field (F.Local 1, ci, keys_slot c) in
    let no = [ F.Return (Some (F.Bool false)) ] in
    let n = ref 2 in
    let local () = let i = !n in incr n; i in
    let td_eq x y = xp F.PTruth [ F.X (F.XInvoke (mname env "__eq__"), [ x; y ]) ] in
    let check (f : field) =
      let fi = field_index c f in
      let x = F.Field (F.Local 0, ci, fi) and y = F.Field (F.Local 1, ci, fi) in
      let same = match f.fty with
        | TClass k when is_typeddict (canon k) -> [ F.If (td_eq x y, [], no) ]
        | TList (TClass k) when is_typeddict (canon k) ->
          (* a list of TypedDicts: element by element *)
          let lx = local () and ly = local () and i = local () in
          [ F.Assign (lx, x); F.Assign (ly, y);
            F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ F.Local lx ]; xp F.PLen [ F.Local ly ] ], no, []);
            F.Assign (i, int 0);
            F.While (xp (F.PCmp F.Lt0) [ F.Local i; xp F.PLen [ F.Local lx ] ],
                     [ F.If (td_eq (xp F.PGetItem [ F.Local lx; F.Local i ]) (xp F.PGetItem [ F.Local ly; F.Local i ]), [], no);
                       F.Assign (i, xp (F.PBin F.Add) [ F.Local i; int 1 ]) ]) ]
        | t when user_eq t -> outside "a TypedDict's value with a user's =="
        | TInt
        | TFloat
        | TBool
        | TStr
        | TBytes
        | TByteArray
        | TArray _
        | TNone
        | TList _
        | TTuple _
        | TTupleOf _
        | TClass _
        | TOptional _
        | TIter _
        | TGen _
        | TCoro _
        | TJob _
        | TExecutor
        | TDict _
        | TDictView _
        | TSet _
        | TFrozenSet _
        | TExcType
        | TTraceback
        | TEnum _
        | TFixed _
        | TFunc _
        | TVar _
        | TUnion _
        | TAny
        | TType _
        | TLiteral _ | TMaybe _ -> [ F.If (same_item x y, [], no) ] in
      F.If (xp F.PContains [ str f.fname; ka ],
            F.If (xp F.PContains [ str f.fname; kb ], [], no) :: same, []) in
    let checks = List.map check (layout c) in
    { F.fparams = [ F.TNone; F.TNone ]; fextra = List.init (!n - 2) (fun _ -> F.TNone); fret = F.TNone;
      fbody = [ F.If (xp F.PIs [ F.Local 0; F.Local 1 ], [ F.Return (Some (F.Bool true)) ], []);
                F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ ka ]; xp F.PLen [ kb ] ], no, []) ]
              @ checks @ [ F.Return (Some (F.Bool true)) ] }
  | KDataRepr c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    let pre = ref [] in
    let data = List.find (fun (k : cls) -> k.dataclass && k.drepr) (user_mro c) in
    let shown = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.frepr) data.dfields) (layout c) in
    let parts = List.concat (List.mapi (fun i (f : field) ->
        let v = if may_be_unset c f then checked_field env ctx pre (F.Local 0) c f else F.Field (F.Local 0, cls_index env c, field_index c f) in
        (if i > 0 then [ str ", " ] else []) @ [ str (pub c f.fname ^ "="); F.X (F.XShow true, [ v ]) ]) shown) in
    let rg = F.Global (reprs_global env) in
    let i = fresh ctx and r = fresh ctx in
    let body =
      [ F.Assign (i, int 0);
        F.While (xp (F.PCmp F.Lt0) [ F.Local i; xp F.PLen [ rg ] ],
                 [ F.If (xp F.PIs [ xp F.PGetItem [ rg; F.Local i ]; F.Local 0 ], [ F.Return (Some (str "...")) ], []);
                   F.Assign (i, xp (F.PBin F.Add) [ F.Local i; int 1 ]) ]);
        F.ExprStmt (xp F.PAppend [ rg; F.Local 0 ]);
        F.Try (stmts_of pre @ [ F.Assign (r, F.Format ((xp F.PTypeName [ F.Local 0 ] :: str "(" :: parts) @ [ str ")" ])) ],
               [], [], [ F.ExprStmt (xp F.PPop [ rg ]) ]);
        F.Return (Some (F.Local r)) ] in
    { F.fparams = [ F.TNone ]; fextra = List.init (ctx.n - 1) (fun _ -> F.TNone); fret = F.TNone; fbody = body }
  | KDataEq c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    ignore (fresh ctx);
    let pre = ref [] in
    let data = List.find (fun (k : cls) -> k.dataclass && k.deq) (user_mro c) in
    let compared = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.fcompare) data.dfields) (layout c) in
    let read sub o (f : field) = if may_be_unset c f then checked_field env ctx sub o c f else F.Field (o, cls_index env c, field_index c f) in
    (* CPython 3.13 on: True of the same object, whatever its fields' == say; then self.x == other.x and self.y == other.y ... *)
    let checks = List.concat_map (fun (f : field) ->
        let x = fresh ctx and y = fresh ctx in
        let sub = ref [] in
        let ax = read sub (F.Local 0) f in
        push sub (F.Assign (x, ax));
        let by = read sub (F.Local 1) f in
        push sub (F.Assign (y, by));
        let eq = match f.fty with
          (* (a NamedTuple is a tuple: its items are asked for the same object, or nan, first) *)
          | t when is_namedtuple c -> deep_eq env ctx sub t (F.Local x) (F.Local y)
          | TClass _ | TOptional (TClass _) when user_eq f.fty -> rich_eq env ctx sub ~ne:false f.fty f.fty (F.Local x) (F.Local y)
          | t when user_eq t -> deep_eq env ctx sub t (F.Local x) (F.Local y)
          | TInt
          | TFloat
          | TBool
          | TStr
          | TBytes
          | TByteArray
          | TArray _
          | TNone
          | TList _
          | TTuple _
          | TTupleOf _
          | TClass _
          | TOptional _
          | TIter _
          | TGen _
          | TCoro _
          | TJob _
          | TExecutor
          | TDict _
          | TDictView _
          | TSet _
          | TFrozenSet _
          | TExcType
          | TTraceback
          | TEnum _
          | TFixed _
          | TFunc _
          | TVar _
          | TUnion _
          | TAny
          | TType _
          | TLiteral _ | TMaybe _ -> xp (F.PCmp F.Eq0) [ F.Local x; F.Local y ] in
        stmts_of sub @ [ F.If (eq, [], [ F.Return (Some (F.Bool false)) ]) ]) compared in
    let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ F.Local 0 ]; xp F.PTypeName [ F.Local 1 ] ] in
    { F.fparams = [ F.TNone; F.TNone ]; fextra = List.init (ctx.n - 2) (fun _ -> F.TNone); fret = F.TNone;
      fbody = [ F.If (xp F.PIs [ F.Local 0; F.Local 1 ], [ F.Return (Some (F.Bool true)) ], []);
                F.If (same, stmts_of pre @ checks @ [ F.Return (Some (F.Bool true)) ],
                      [ F.Return (Some (xp F.PIs [ F.Local 0; F.Local 1 ])) ]) ] }
  | KDefault "__eq__" -> { F.fparams = [ F.TNone; F.TNone ]; fextra = []; fret = F.TNone; fbody = [ F.Return (Some (xp (F.PCmp F.Eq0) [ F.Local 0; F.Local 1 ])) ] }
  | KDefault _ ->
    (* not __eq__'s answer, a NotImplemented as it is *)
    { F.fparams = [ F.TNone; F.TNone ]; fextra = [ F.TNone ]; fret = F.TNone;
      fbody = [ F.Assign (2, F.X (F.XInvoke (mname env "__eq__"), [ F.Local 0; F.Local 1 ]));
                F.Return (Some (F.IfExp (has_declined (F.Local 2), F.Local 2, xp F.PNot [ F.Local 2 ]))) ] }
  | KPerm (f, perm) ->
    (* called with the arguments in the order given: calls f with them in parameter order *)
    let n = List.length perm in
    let args = List.init n (fun i -> F.Local (Option.get (index_of ( = ) i perm))) in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some (F.Call (F.Func f, args))) ] }
  | KCtor (c, n, lead, targs) ->
    let ci = cls_index env c in
    let nf = List.length (layout c) + field_offset c in
    let off = field_offset c in
    let lay = Array.of_list (layout c) in
    let fields = List.init nf (fun i ->
        if i < off then (if is_exc_class c && i = 0 then xp F.PTuple [] else if is_exc_class c && i = tb_slot then F.None_ else xp F.PList [])
        else if may_be_unset c lay.(i - off) then unset_mark else F.None_) in
    let self = n in
    let args = List.init n (fun i -> F.Local i) in
    let init =
      match (try Some (init_fn ~targs env c) with Outside _ -> None) with
      | Some f ->
        (match lead with
         | Some k -> [ F.ExprStmt (xp F.PSetArgs [ F.Local self; xp F.PTuple (List.filteri (fun i _ -> i < k) args) ]) ]
         | None -> [])
        @ [ F.ExprStmt (F.Call (F.Func f, F.Local self :: args)) ]
      | None when is_exc_class c -> [ F.ExprStmt (xp F.PSetArgs [ F.Local self; xp F.PTuple args ]) ]
      | None -> if n = 0 then [] else outside "a class without __init__ called with arguments (%s)" c.cname in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = [ F.TNone ]; fret = F.TNone;
      fbody = (F.Assign (self, F.Call (F.Ctor (ci, 0), fields)) :: init) @ [ F.Return (Some (F.Local self)) ] }
  | KDcInit c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    let params = Semantic.Decl.dc_init_params c in
    let pvars = List.map (fun (p : param) -> (p.pname, fresh ctx)) params in
    let ci = cls_index env c in
    let stores = List.concat_map (fun (f : field) ->
        if f.fopts.finitvar then []
        else match List.assoc_opt f.fname pvars with
          | Some i when f.fopts.finit -> set_field c ci (F.Local 0) (field_index c f) f.fname (F.Local i)
          | _ ->
            let d = match f.fopts.ffactory_x with Some x -> Some x | None -> f.fdefault in
            match d with
            | Some d ->
              let pre = ref [] in
              let e = expr env ctx pre d in
              let t = fresh ctx in
              (* init=False with a plain default: CPython's __init__ leaves it to the class
                 attribute (not in the object's __dict__); the slot holds its value *)
              if (not f.fopts.finit) && f.fopts.ffactory = None then stmts_of pre @ [ F.SetField (F.Local 0, ci, field_index c f, e) ]
              else stmts_of pre @ [ F.Assign (t, e) ] @ set_field c ci (F.Local 0) (field_index c f) f.fname (F.Local t)
            | None -> []) c.dfields in
    let nparams = List.length pvars + 1 in
    let post = match find_method c "__post_init__" with
      | Some m ->
        let initvars = List.filter_map (fun (f : field) -> if f.fopts.finitvar then Option.map (fun i -> F.Local i) (List.assoc_opt f.fname pvars) else None) c.dfields in
        [ F.ExprStmt (F.X (F.XInvoke (mname env m.mname), F.Local 0 :: initvars)) ]
      | None -> [] in
    { F.fparams = List.init nparams (fun _ -> F.TNone); fextra = List.init (ctx.n - nparams) (fun _ -> F.TNone); fret = F.TNone; fbody = stores @ post }

let translate env (k : key) : F.func =
  match k with
  | KFunc f when f.name = "$start" -> guarded env f (translate_plain env k)   (* not a frame of CPython's: it runs the modules *)
  | KFunc f when !host_on && Semantic.Effects.polls_at_entry_func f -> counted env (entry_safe env (guarded env f (translate_plain env k)))
  | KFunc f -> counted env (guarded env f (translate_plain env k))
  | KMeth m when !host_on && Semantic.Effects.polls_at_entry_meth m -> counted env (entry_safe env (translate_plain env k))
  | KMeth _ | KDcInit _ | KGenF _ | KGenM _ | KDataEq _ -> counted env (translate_plain env k)
  (* a dataclass's generated __repr__ is two frames in CPython (reprlib's recursive_repr wrapper) *)
  | KDataRepr _ -> counted env (counted env (translate_plain env k))
  | KCtor _
  | KInvoke _
  | KPerm _
  | KDefault _
  | KEnumStr _
  | KEnumRepr _
  | KTdRepr _
  | KTdEq _
  | KIterGen _
  | KF32
  | KFlagOf _
  | KHostCall | KHostLoop _ | KHostRender | KHostDecode | KHostSafe -> translate_plain env k

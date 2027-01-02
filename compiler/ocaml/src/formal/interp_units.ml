(* SPDX-License-Identifier: MIT *)
(* The HIR for the interpreter (Interp): a program's functions and methods, numbered. *)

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
module F = Formal_hir

(* -- functions -------------------------------------------------------------------------- *)

(* A function's traceback entry (ctx.frame): none in a standard module or the compiler's own *)
let frame_of (md : string) name hidden =
  if hidden || Semantic.Stdmods.is_std_module md then None
  else match Hashtbl.find_opt mod_files md with Some (file, lines) -> Some (name, file, lines) | None -> None

let new_ctx self = { tbl = Hashtbl.create 16; n = 0; self; handlers = []; varargs = []; frame = None; tb_last = None; tb_line = None; in_gen = false }

(* The boxed locals a body assigns that are not parameters: their cells are made on entry. *)
let boxed_locals (params : var list) (body : stmt list) =
  let seen = Hashtbl.create 8 in
  let add (v : var) = if v.boxed && v.vglobal = None && not (List.memq v params) then Hashtbl.replace seen v.vid v in
  let rec in_e (x : expr) = iter_expr (fun (x : expr) -> match x.e with Local v -> add v | Comp (ss, v) -> add v; List.iter in_s ss | (Int _ | Float _ | Bool _ | Str _ | None_ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Bytes _ | BigInt _) -> ()) x
  and in_s (s : stmt) =
    iter_stmt (fun (s : stmt) ->
        (match s.s with
         | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> add v
         | Unpack (vs, _) -> List.iter add vs
         | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter add h.hvar) hs
         | SetField _
         | SetIndex _
         | AugField _
         | AugIndex _
         | ExprStmt _
         | If _
         | While _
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
         | BaseInit _ -> ());
        List.iter in_e (stmt_exprs s)) s in
  List.iter in_s body;
  Hashtbl.fold (fun _ v acc -> v :: acc) seen []

(* The owned generator locals a body assigns, the last mentioned first (CPython clears a frame's
   locals in that order) *)
let owned_of (body : stmt list) : var list =
  List.sort_uniq (fun (a : var) b ->
      let k (v : var) = Option.value (Hashtbl.find_opt first_ref v.vid) ~default:(0, 0) in
      let c = Stdlib.compare (k b) (k a) in if c <> 0 then c else Int.compare b.vid a.vid)
    (List.concat_map (fun st -> fold_stmt (fun acc (s : stmt) ->
         match[@warning "-4"] s.s with
         | Assign (v, _) when v.vglobal = None && Hashtbl.find_opt owned_gens v.vid = Some true && Hashtbl.mem visible_gens v.vid -> v :: acc
         | _ -> acc) [] st) body)

let gen_live (g : F.expr) = F.And (xp (F.PTypeIs 5) [ g ], xp (F.PCmp F.Gt0) [ xp F.PGetItem [ g; int 1 ]; int 0 ])

(* Each value read (into a local of its own, None where never assigned), then [act] on each *)
let on_owned env ctx (vs : var list) (act : F.expr -> F.stmt list) : F.stmt list =
  let reads = List.map (fun (v : var) -> let t = fresh ctx in
                         (t, F.Try ([ F.Assign (t, read_var env ctx v) ], [ ([ xb "UnboundLocalError" ], [ F.Assign (t, F.None_) ]) ], [], []))) vs in
  List.map snd reads @ List.concat_map (fun (t, _) -> act (F.Local t)) reads

(* closed as CPython's frame clearing closes it (what the close raises reported and dropped) *)
let close_if_live ctx (g : F.expr) =
  [ F.If (gen_live g, [ F.Try (gen_close ctx g, [ ([ xb "BaseException" ], []) ], [], []) ], []) ]

(* The frames an exception leaves, with the owned generators they still hold: kept by its
   traceback, freed (the innermost first) when it goes; at the program's end for an uncaught one *)
let pending_global env = global env { (Semantic.Context.new_var "$pending" TInt) with vglobal = Some "$" }

let func_body env ctx ~(caps : var list) (params : var list) (body : stmt list) =
  List.iter (fun v -> ignore (local ctx v)) caps;
  List.iter (fun v -> ignore (local ctx v)) params;
  let nparams = ctx.n in
  let own_boxed = List.filter (fun (v : var) -> v.boxed) params in
  let others = boxed_locals (caps @ params) body in
  List.iter (fun v -> ignore (local ctx v)) others;
  let owned = owned_of body in
  let tb_init = if ctx.frame <> None && !tb_watch then (let l = fresh ctx in ctx.tb_last <- Some l; [ F.Assign (l, F.None_) ]) else [] in
  let body = tb_init @ block env ctx body in
  let body =
    if owned = [] then body
    else begin
      (* returned normally: each such generator still suspended is closed, as CPython clears the
         frame, its locals the last first; what a close raises is reported and dropped *)
      let raised = fresh ctx and ex = fresh ctx in
      (* left by an exception: its traceback keeps the frame, the generators noted with it *)
      let note g = [ F.If (gen_live g, [ F.ExprStmt (xp F.PAppend [ F.Global (pending_global env); xp F.PTuple [ F.Local ex; g ] ]) ], []) ] in
      [ F.Assign (raised, F.Bool false);
        F.Try (body, [ ([ xb "BaseException" ], [ F.Assign (raised, F.Bool true); F.Assign (ex, F.X (F.XCurExc, []));
                                                  raise_ (F.Local ex) ]) ], [],
               [ F.If (F.Local raised, on_owned env ctx owned note, on_owned env ctx owned (close_if_live ctx)) ]) ]
    end in
  let wrap = List.map (fun (v : var) -> let i = local ctx v in F.Assign (i, F.ListLit (F.TNone, [ F.Local i ]))) own_boxed
             @ List.map (fun (v : var) -> F.Assign (local ctx v, F.ListLit (F.TNone, [ F.None_ ]))) others in
  { F.fparams = List.init nparams (fun _ -> F.TNone); fextra = List.init (ctx.n - nparams) (fun _ -> F.TNone); fret = F.TNone; fbody = wrap @ body }

(* A generator's resume function (gen_body), its locals set out as func_body's. *)
let gen_func env ctx ~(caps : var list) (params : var list) (body : stmt list) =
  List.iter (fun v -> ignore (local ctx v)) caps;
  List.iter (fun v -> ignore (local ctx v)) params;
  let np = ctx.n - 3 in
  let own_boxed = List.filter (fun (v : var) -> v.boxed) params in
  let others = boxed_locals (caps @ params) body in
  List.iter (fun v -> ignore (local ctx v)) others;
  let wrap = List.map (fun (v : var) -> let i = local ctx v in F.Assign (i, F.ListLit (F.TNone, [ F.Local i ]))) own_boxed
             @ List.map (fun (v : var) -> F.Assign (local ctx v, F.ListLit (F.TNone, [ F.None_ ]))) others in
  let wrap = if ctx.frame <> None && !tb_watch then begin
      let last = fresh ctx and line = fresh ctx in
      ctx.tb_last <- Some last; ctx.tb_line <- Some line;
      wrap @ [ F.Assign (last, F.None_); F.Assign (line, int 0) ]
    end else wrap in
  let owned = owned_of body in
  let fbody = gen_body env ctx ~np ~wrap body in
  let fbody =
    if owned = [] then fbody
    else begin
      (* ended (returned, or closed: GeneratorExit out of it), CPython clears its frame: the
         generators it alone holds closed, the last mentioned first; ended by another exception,
         the traceback keeps the frame (not modelled: the run's end finds them suspended) *)
      let ex = fresh ctx in
      let ended = F.And (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ F.Local 0; int 1 ]; int (-1) ],
                         F.Or (xp F.PIs [ F.Local ex; F.None_ ], xp (F.PIsExc [ xb "GeneratorExit" ]) [ F.Local ex ])) in
      [ F.Assign (ex, F.None_);
        F.Try (fbody, [ ([ xb "BaseException" ], [ F.Assign (ex, F.X (F.XCurExc, [])); raise_ (F.Local ex) ]) ], [],
               [ F.If (ended, on_owned env ctx owned (close_if_live ctx), []) ]) ]
    end in
  { F.fparams = [ F.TNone; F.TNone; F.TNone ]; fextra = List.init (ctx.n - 3) (fun _ -> F.TNone); fret = F.TNone; fbody }

let generated_body env (m : meth) : F.func =
  let c = canon m.mcls in
  let n = List.length m.msig.params + 1 in
  let fields o = xp F.PTuple (List.map (fun (f : field) -> F.Field (o, cls_index env c, field_index c f)) (List.filter (fun (f : field) -> f.fopts.fcompare) c.dfields)) in
  let ret e = { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some e) ] } in
  let self = F.Local 0 and other = F.Local 1 in
  match m.mname with
  | "__str__" | "__format__" -> ret (F.X (F.XShow false, [ self ]))
  | "__repr__" -> ret (F.X (F.XShow true, [ self ]))
  | "__eq__" -> ret (xp (F.PCmp F.Eq0) [ self; other ])
  | "__ne__" -> ret (xp (F.PCmp F.NotEq) [ self; other ])
  | "__lt__" -> ret (xp (F.PCmp F.Lt0) [ fields self; fields other ])
  | "__le__" -> ret (xp (F.PCmp F.LtE) [ fields self; fields other ])
  | "__gt__" -> ret (xp (F.PCmp F.Gt0) [ fields self; fields other ])
  | "__ge__" -> ret (xp (F.PCmp F.GtE) [ fields self; fields other ])
  | "__hash__" -> ret (xp F.PHash [ fields self ])
  | n -> outside "the generated method %s" n

let param_vars (sg : signature) = List.map (fun (p : param) -> p.pvar) sg.params
let varargs_of (sg : signature) = List.filter_map (fun (p : param) -> if p.pkind = VarArgs then Some p.pvar.vid else None) sg.params

let recursion_limit = 1000

let counted env (f : F.func) : F.func =
  let d = depth_global env in
  let dg = F.Global d in
  { f with fbody =
             [ F.SetGlobal (d, xp (F.PBin F.Add) [ dg; int 1 ]);
               F.If (xp (F.PCmp F.Gt0) [ dg; int recursion_limit ],
                     [ F.SetGlobal (d, xp (F.PBin F.Sub) [ dg; int 1 ]);
                       raise_ (new_exc "RecursionError" [ str "maximum recursion depth exceeded" ]) ], []);
               F.Try (f.fbody, [], [], [ F.SetGlobal (d, xp (F.PBin F.Sub) [ dg; int 1 ]) ]) ] }

(* A module's initialisation runs once: an import cycle's second import of it runs nothing. *)
let guarded env (fn : func) (f : F.func) : F.func =
  if fn.name <> "$init" then f
  else
    let g = global env { (Semantic.Context.new_var ("$init_" ^ fn.fmod) TBool) with vglobal = Some "$" } in
    env.guards <- (fn.fmod, g) :: env.guards;
    { f with fbody = F.If (F.Global g, [ F.Return None ], []) :: F.SetGlobal (g, F.Bool true) :: f.fbody }

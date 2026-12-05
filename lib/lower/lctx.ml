(* The lowering's contexts: the function being lowered (fctx) and the place in it (sctx),
   fresh C++ names, and what leaving the function or a loop from here takes. *)

open Hir
module C = Cppgen.Cpp
module An = Analysis
open Cnames
open Comments

type loop = { mutable break_flag : string option; mutable cont_flag : string option }

(* What the machines of one generator share. A region (a try, a with, or a for loop
   over a generator that closes, whose body has a yield) has its body in a machine of
   its own, the member function body_k; [members] collects those and their fields,
   each with its region's number (they are emitted in that order) and whether its body
   is a machine (whose locals must become fields). *)
type gen_shared = {
  mutable regions : int;
  mutable members : (int * Cppgen.Cpp.member * bool) list;
  closes : bool;  (** closing it can run code (a finally, __exit__): loops over it close it *)
  sends : bool;  (** its send type is not None: each yield takes what send() passed *)
  elt_ty : string;  (** the C++ type of the yielded values *)
  send_ty : Hir.ty;  (** the type of what it is sent *)
}

(* A generator's state machine: [state_var] picks where to resume; leaving it
   (finished, or an exception) sets it to [exit_value]. [top]: next() itself, not a
   region's body. *)
type gen = {
  mutable next_state : int;
  state_var : string;
  exit_value : string;
  top : bool;
  shared : gen_shared;
}

type fctx = {
  m : module_;
  src : source;
  ret : ty;
  self_cls : cls option;
  names : (string, unit) Hashtbl.t;  (** C++ names in use *)
  shadow : (string, unit) Hashtbl.t;  (** member names a local or parameter hides *)
  temps : (string, unit) Hashtbl.t;
  place : An.placement;
  gen : gen option;
  is_exit : bool;  (** __exit__: returns bool *)
  mutable need_result : bool;
  mutable need_returning : bool;
  result_name : string;
  returning_name : string;
  mutable tail_guard : int option;
  self_via : string option;  (** in a closure in a method: the field holding the captured self *)
  frames : (int, string) Hashtbl.t;  (** an object in the frame: its site (Hir.Ctor) -> its storage *)
  frame_decls : Cppgen.Cpp.stmt list ref;  (** the storage, declared first in the body *)
}

type sctx = {
  in_lambda : bool;
  loop : loop option;
  crossed : bool;  (** a lambda boundary lies between here and the innermost loop *)
  guard_depth : int;  (** guards entered since the function's tail guard *)
  in_tail : bool;  (** inside the tail guard *)
}

(* Lowering the body of an __init__ (Decls.lower_method): a write of self's field there stamps
   it in the object's order of first assignments, where the class keeps one (Semantic.Unset). *)
let in_init = ref false

(* Lowering a module's initialisation (Decls.lower_init): the module. Its own variables are
   read there directly; elsewhere one the top may leave unassigned is read through its flag
   (Hir.var.vmaybe, Lexpr). *)
let init_of : string option ref = ref None

let fresh fx base =
  let base = if base = "" then "tmp" else base in
  let rec go k =
    let n = Printf.sprintf "%s_%d" base k in
    if Hashtbl.mem fx.names n then go (k + 1) else n
  in
  let n = go 1 in
  Hashtbl.replace fx.names n ();
  n

let fresh_plain fx base =
  if Hashtbl.mem fx.names base then fresh fx base else (Hashtbl.replace fx.names base (); base)

let raised = C.Call (C.Id "snakehead::raised", [])

(* What to do after a call that raised, in this context. *)
let exit_stmt fx sx : C.stmt list =
  if sx.in_lambda then [ C.s (C.Return None) ]
  else
    match fx.gen with
    | Some g -> [ C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id g.exit_value))); C.s (C.Return (Some (C.Id "false"))) ]
    | None ->
      if fx.is_exit then [ C.s (C.Return (Some (C.Id "false"))) ]
      else [ C.s (C.Return (error_value fx.ret)) ]

(* A generator finishing: next() says there is nothing more. *)
let gen_finish src = [ C.s ?src (C.ExprS (C.Bin ("=", C.Id "state", C.Id "-1"))); C.s ?src (C.Return (Some (C.Id "false"))) ]

(* The C++ statements lowered from the statement [id]: those without a Python line of their
   own take its (the source map's records). *)
let with_src id (xs : C.stmt list) = List.map (fun (x : C.stmt) -> if x.src = None then { x with C.src = Some id } else x) xs

(* if (c) stmts: one statement without braces *)
let when_ c (stmts : C.stmt list) : C.stmt =
  match stmts with
  | [ one ] -> C.s (C.Check (c, one))
  | many -> C.s (C.If (c, many, []))

let check_stmt fx sx : C.stmt = when_ raised (exit_stmt fx sx)

(* After a try, a with or a generator loop: the check when Effects finds an exception may escape
   the statement; otherwise the runtime's safety net, which sends on as a fault one that escaped
   all the same (a class missing from Effects' tables), as no code after it checks. In a
   generator's body the net leaves pending the GeneratorExit that close() delivers at a yield,
   which Effects does not count (onward_unless_closing). *)
let safety_net fx : C.stmt =
  C.s (C.ExprS (C.Call (C.Id (if fx.gen <> None then "snakehead::onward_unless_closing" else "snakehead::onward_if_raised"), [])))

let after_raising fx sx (raises : _ list) : C.stmt list = if raises <> [] then [ check_stmt fx sx ] else [ safety_net fx ]

let after_guard fx sx (s : stmt) : C.stmt list = after_raising fx sx (Semantic.Effects.stmt_raises s)

(* Does a statement list contain a return, or a break/continue leaving it? *)
let rec escapes (body : stmt list) ~in_loop =
  List.fold_left (fun (r, b, c) (s : stmt) ->
      let r', b', c' =
        match s.s with
        | Return _ -> (true, false, false)
        | Break -> (false, not in_loop, false)
        | Continue -> (false, false, not in_loop)
        | While (_, x) | ForRange (_, _, _, _, x) | ForList (_, _, x) | ForIter (_, _, x) ->
          let r, _, _ = escapes x ~in_loop:true in
          (r, false, false)
        | _ ->
          List.fold_left (fun (r, b, c) blk ->
              let r', b', c' = escapes blk ~in_loop in
              (r || r', b || b', c || c')) (false, false, false) (An.blocks_of s)
      in
      (r || r', b || b', c || c')) (false, false, false) body

(* A loop's break and continue flags, declared before its body. *)
let loop_flags lp body =
  let flag f = C.s (C.Decl ("bool", f, C.Eq (C.Id "false"))) in
  (match lp.break_flag with Some f -> [ flag f ] | None -> [])
  @ (match lp.cont_flag with Some f -> [ flag f ] | None -> [])
  @ body

(* What leaves the function after a guard whose body returned. *)
let return_action fx sx : C.sdesc =
  fx.need_returning <- true;
  if sx.in_lambda then C.Return None
  else if fx.ret = TNone && not fx.is_exit then C.Return None
  else if fx.is_exit && fx.ret = TNone then C.Return (Some (C.Id "false"))
  else (fx.need_result <- true; C.Return (Some (C.Id fx.result_name)))

(* What leaves the function once a return has been flagged (in a lambda, or in a
   region's body: the flag stays set for the code after it). *)
let return_exit fx sx : C.stmt list =
  if sx.in_lambda then [ C.s (C.Return None) ]
  else
    match fx.gen with
    | Some g when g.top -> gen_finish None
    | Some _ -> exit_stmt fx sx
    | None -> [ C.s (return_action fx sx) ]

(* if (flag) break; (or continue), or leave this lambda or machine where it lies between
   here and the loop *)
let loop_exit fx sx flag ~brk =
  if sx.crossed then when_ (C.Id flag) (exit_stmt fx sx)
  else C.s (C.Check (C.Id flag, C.s (if brk then C.Break else C.Continue)))

(* The flags a jump out of [b] sets: the else clause runs only when none is set. *)
let jump_flags fx sx (b : stmt list) =
  let r, brk, cnt = escapes b ~in_loop:false in
  (if r then (fx.need_returning <- true; [ fx.returning_name ]) else [])
  @ (match sx.loop with
      | Some lp -> (if brk then Option.to_list lp.break_flag else []) @ (if cnt then Option.to_list lp.cont_flag else [])
      | None -> [])

(* An except clause taking an exception: a return, break or continue the try's body [b]
   had flagged was cancelled by it (a finally raised on the way out), so its flags are
   cleared. *)
let cancel_jumps fx sx (b : stmt list) =
  List.map (fun f -> C.s (C.ExprS (C.Bin ("=", C.Id f, C.Id "false")))) (jump_flags fx sx b)

(* The locals of the function being lowered, by id. *)
let var_table : (int, var) Hashtbl.t = Hashtbl.create 64

(* The statements' lowering (Lstmt.lblock, set there), for a comprehension inside an expression
   and a generator region's body. *)
let lblock_ref : (fctx -> sctx -> stmt list -> C.stmt list) ref = ref (fun _ _ _ -> [])


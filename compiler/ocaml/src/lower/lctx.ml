(* SPDX-License-Identifier: MIT *)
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
  mutable handles : bool;
      (** an except clause or a finally is code of a machine (snakehead::generator_handle): the
          generator keeps the exception it handles across suspensions (its handles_exc) *)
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
  machine_ret : Semantic.Field_ranges.key option;  (** its result, where that is a machine integer *)
  mutable need_result : bool;
  mutable need_returning : bool;
  result_name : string;
  returning_name : string;
  mutable tail_guard : int option;
  self_via : string option;  (** in a closure in a method: the field holding the captured self *)
  frames : (int, string) Hashtbl.t;  (** an object in the frame: its site (Hir.Ctor) -> its storage *)
  asked : (int * int, string) Hashtbl.t;
      (** a loop's id and a list's vid -> the local that says no other thread reaches the list
          (Analysis.find_asks) *)
  frame_decls : Cppgen.Cpp.stmt list ref;  (** the storage, declared first in the body *)
  framed : bool;
      (** its tests are snakehead/check.hpp's macros under a frame (Decls_setup.with_frame): a function, a
          method, a closure, a module's top; not a generator's machines, whose failed test also
          sets the state (C3 rewrites them) *)
  entries : bool;
      (** a generator's machines (and their regions' members), which are not framed: a test that
          the macros would give an entry calls snakehead::tb_here with the generator's fn_, which
          each of its machine functions declares (Decls_functions.lower_generator; E3) *)
}

type sctx = {
  in_lambda : bool;
  loop : loop option;
  crossed : bool;  (** a lambda boundary lies between here and the innermost loop *)
  guard_depth : int;  (** guards entered since the function's tail guard *)
  in_tail : bool;  (** inside the tail guard *)
  miss : cls -> string option;
      (** in the body of a try, in no other lambda: the flag set for its clause where an exception of the class
          would be raised, if the clause cannot tell (Semantic.Quiet) *)
  clause : cls -> handler option;  (** ... and that clause *)
}
let no_miss _ = None

(* Lowering the body of an __init__ (Decls_classes.lower_method): a write of self's field there stamps
   it in the object's order of first assignments, where the class keeps one (Semantic.Unset). *)
let in_init = ref false

(* snakehead-formal build: host calls through snakehead::trace's, and each function and method of the
   program noting where host code calls it (runtime trace.hpp), for `snakehead-formal interp` *)
let host_trace = ref false

(* Lowering a module's initialisation (Decls.lower_init): the module. Its own variables are
   read there directly; elsewhere one the top may leave unassigned is read through its flag
   (Hir.var.vmaybe, Lexpr). *)
let init_of : string option ref = ref None

(* A fresh name's stem, [base] without what C++ reserves once "_1" follows it: a run of
   underscores is one, a trailing one goes (int_ -> int_1, not int__1; _ ^ "_end" -> _end), and so
   does a leading one before a capital (_X); a hidden name ($...) is its C++ form. Unique all the same: fresh numbers it against every
   name the function has. *)
let fresh_stem base =
  (* a hidden name's (a trampoline $dflt_f called) is its C++ form: snk_h_dflt_f *)
  let base = if Semantic.Names.is_hidden base then Semantic.Names.cpp base else base in
  (* (nor a "$" within: a decorated function's, _decorated_f$_2) *)
  let base = String.concat "" (String.split_on_char '$' (Syntax.Own_member.written base)) in
  (* (nor a "." within: an inner class's, A.B, or that of a function's own class, f.<locals>.C; nor what an instance of a Protocol has, Source[int]) *)
  let base = String.map (fun c -> if String.contains ".[], |()*'\"<>" c then '_' else c) base in
  let b = Buffer.create (String.length base) in
  String.iteri (fun i c -> if not (c = '_' && i > 0 && base.[i - 1] = '_') then Buffer.add_char b c) base;
  let s = Buffer.contents b in
  let n = String.length s in
  let s = if n > 0 && s.[n - 1] = '_' then String.sub s 0 (n - 1) else s in
  let s = if String.length s >= 2 && s.[0] = '_' && s.[1] >= 'A' && s.[1] <= 'Z' then String.sub s 1 (String.length s - 1) else s in
  if s = "" then "tmp" else s

let fresh fx base =
  let base = fresh_stem base in
  let rec go k =
    let n = Printf.sprintf "%s_%d" base k in
    if Hashtbl.mem fx.names n then go (k + 1) else n
  in
  let n = go 1 in
  Hashtbl.replace fx.names n ();
  n

let fresh_plain fx base =
  let base = fresh_stem base in
  (* (a C++ keyword, of a parameter named default: numbered) *)
  if Hashtbl.mem fx.names base || Semantic.Names.cpp base = base ^ "_" then fresh fx base else (Hashtbl.replace fx.names base (); base)

let raised = C.Call (C.Id "snakehead::raised", [])

(* The Python lines of the statement being lowered (first and last; 0 outside one), and the
   last line an operand of it was lowered on: lexpr_k gives an operation on a later line of its
   own place in the source map, and a test there takes that line for its traceback entry. *)
let stmt_lines = ref (0, 0)
let cur_line = ref 0

(* What to do after a call that raised, in this context. *)
let exit_stmt fx sx : C.stmt list =
  if sx.in_lambda then [ C.s (C.Return None) ]
  else
    match fx.gen with
    | Some g when g.top ->
      (* the generator leaving with an exception: a StopIteration becomes RuntimeError (PEP 479) *)
      (* (itertools' own are C's iterators, not generators: a StopIteration of a function given to one is its end) *)
      let left = if !Hir.cur_mod = "itertools" then "snakehead::ended_or_raised" else "snakehead::raised_out" in
      [ C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id g.exit_value)));
        C.s (C.Return (Some (C.Call (C.Id left, [ C.Id "this" ])))) ]
    | Some g -> [ C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id g.exit_value))); C.s (C.Return (Some (C.Id "false"))) ]
    | None ->
      if fx.is_exit then [ C.s (C.Return (Some (C.Id "false"))) ]
      else [ C.s (C.Return (if fx.machine_ret <> None then Some (C.Id "0") else error_value fx.ret)) ]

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

(* A generator machine's traceback entry at a Python line (entries): what SNK_CHECK, SNK_REQUIRE
   and SNK_RAISE add in a framed function. *)
let tb_entry fx line : C.stmt list =
  if fx.entries && line > 0 then [ C.s (C.ExprS (C.Call (C.Id "snakehead::tb_here", [ C.Id "&fn_"; C.Line line ]))) ]
  else []

(* The test after a call, or an operation only the flag reports: SNK_CHECK at the line being
   lowered, which adds this frame's traceback entry (COMPILER.md "Exceptions", questions 3 and 7). *)
let check_stmt fx sx : C.stmt =
  if fx.framed then C.s (C.Test (C.TCheck !cur_line)) else when_ raised (tb_entry fx !cur_line @ exit_stmt fx sx)

(* The test after an operation whose own result says it failed (a false status, a null place):
   SNK_REQUIRE(ok) at the line being lowered. *)
let require_stmt fx sx (ok : C.expr) : C.stmt =
  if fx.framed then C.s (C.Test (C.TRequire (ok, !cur_line))) else when_ (C.Un ("!", ok)) (tb_entry fx !cur_line @ exit_stmt fx sx)

(* ... whose failure is an exception of class c: the clause's flag alone, where the try's clause cannot tell. [met]: the
   operation's test that raises nothing. [None]: the operation as it is. *)
let missed sx c (met : C.expr Lazy.t) : C.stmt option =
  match sx.miss c with
  | Some flag -> Some (C.s (C.Test (C.TMissed (Lazy.force met, flag))))
  | None -> None

(* The test after a guard, whose body added the entry where the exception passed it: SNK_PASS. *)
let pass_stmt fx sx : C.stmt =
  if fx.framed then C.s (C.Test C.TPass) else when_ raised (exit_stmt fx sx)

(* After a try, a with or a generator loop: the test when Effects finds an exception may escape
   the statement; otherwise the runtime's safety net, a fatal error for one that escaped all the same
   (a class missing from Effects' tables), as no code after it tests. In a generator's body the net
   lets pass the GeneratorExit that close() delivers at a yield, which Effects does not count. *)
let safety_net fx : C.stmt =
  C.s (C.ExprS (C.Call (C.Id (if fx.gen <> None then "snakehead::expect_only_exit_left" else "snakehead::expect_none_left"), [])))

(* After a loop over a generator, which calls its next(): SNK_CHECK at the loop's line. *)
let after_raising fx sx (raises : _ list) : C.stmt list = if raises <> [] then [ check_stmt fx sx ] else [ safety_net fx ]

(* Whether an exception may leave a statement of the function being lowered. *)
let may_raise fx (s : stmt) =
  Semantic.Effects.in_generator := fx.gen <> None;
  Semantic.Effects.stmt_raises s <> []

(* After a guard: SNK_PASS. *)
let after_guard fx sx (s : stmt) : C.stmt list =
  if may_raise fx s then [ pass_stmt fx sx ] else [ safety_net fx ]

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

(* Whether the module being lowered has a test: it then includes snakehead/check.hpp, whose
   macros do not cross a module boundary (in the global module fragment; the header form's header). *)
let uses_tests = ref false

(* A loop's safe point (SPEC.md 4.6), the first statement of its body, where Effects.polls says
   it polls: SNK_POLL at the loop's line in a function with a frame, elsewhere (a
   generator's body) a test of SNK_POLLED() that leaves as an exception does. *)
let polled fx sx (s : stmt) (body : C.stmt list) =
  if not (Semantic.Effects.polls s) then body
  else begin
    uses_tests := true;
    let sp = if fx.framed then C.s (C.Test (C.TSafepoint s.sloc.line))
      else when_ (C.Un ("!", C.Call (C.Id "SNK_POLLED", []))) (exit_stmt fx sx) in
    { sp with C.src = Some s.id } :: body
  end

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


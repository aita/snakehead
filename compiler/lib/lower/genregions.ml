(* SPDX-License-Identifier: MIT *)
(* Generators (specification 7.4): what a generator does that its lowering depends on, and
   its regions, whose bodies are state machines of their own. *)

open Hir
module C = Cppgen.Cpp
module An = Analysis
open Cnames
open Comments
open Lctx
open Lexpr

(* A block's statements, lowered by Lstmt (set there). *)
let lblock fx sx (b : stmt list) = !lblock_ref fx sx b

(* The generator a call makes, whether a block suspends, whether closing a generator runs
   code: Semantic.Cpp_shape, which the restrictions read too. *)
let direct_gen = Semantic.Cpp_shape.direct_gen
let all_stmts = Semantic.Cpp_shape.all_stmts
let has_yield = Semantic.Cpp_shape.has_yield
let gen_closes = Semantic.Cpp_shape.gen_closes

(* The generator a for loop iterates. *)
let iterated (g : expr) = match direct_gen g with Some (f, _) -> f | None -> assert false

(* The struct a generator call makes: a generic generator's names its type arguments. *)
let gen_struct (g : expr) =
  match g.e with
  | Call (Generic (f, tys), _, _) -> func_cpp f ^ "<" ^ String.concat ", " (List.map cty tys) ^ ">"
  | _ -> func_cpp (iterated g)

(* -- regions of a generator ----------------------------------------------------------

   A try, a with, or a for loop over a generator that closes, with a yield inside, is a
   region. Its body is a machine of its own: the member function body_k, with its own
   state tstate_k, false when the body has ended (normally, by return, break or continue,
   which set a flag, or with an exception pending). The enclosing machine resumes it by
   snakehead::region_step, and acts after it on how the body ended. Regions nest: body_k may
   resume body_j. Clauses with yields (except, else, finally) are code of the enclosing
   machine; a try with both except clauses and a finally is a try/finally around a
   try/except. A jump is an operation's error, which the runtime still raises by longjmp
   until the conversion (COMPILER.md "Exceptions", question 1, step 3): region_step makes it
   the pending exception (C3), so the enclosing machine acts on it as on any, and a
   finally with a yield suspends there with it held. Only an error that stays a fault (an
   int's overflow) runs the region's cleanup inside region_step ([on_unwind]: finally_k, where
   a yield does not suspend, __exit__(nullptr), close()) and goes on outward. *)

let next_region fx =
  let sh = (Option.get fx.gen).shared in
  sh.regions <- sh.regions + 1;
  sh.regions

let add_member fx k ?(machine = false) (m : C.member) =
  let sh = (Option.get fx.gen).shared in
  sh.members <- sh.members @ [ (k, m, machine) ]

(* fx with another generator machine, or none; the flags it sets go back to fx. *)
let in_ctx fx (fx' : fctx) f =
  let r = f fx' in
  if fx'.need_returning then fx.need_returning <- true;
  if fx'.need_result then fx.need_result <- true;
  r

(* A member function of the generator running code without suspending (the finally a
   error's cleanup runs): the locals are fields already. *)
let field_ctx fx =
  let decisions = Hashtbl.create 4 in
  Hashtbl.iter (fun v d -> match d with An.Param _ -> Hashtbl.replace decisions v d | _ -> ()) fx.place.decisions;
  { fx with gen = None; place = { fx.place with An.decisions }; ret = TNone; is_exit = false; framed = false }

(* Region k: its body (lowered by [lower_body] in its own machine) becomes body_k, and the
   enclosing machine resumes it here (region_step: a jump becomes the pending exception;
   [on_unwind] runs for one that stays a fault). hexc_k: what the generator handled when the
   region began, handled again when its body ends. *)
let region_resume fx sx (s : stmt) k ~what ?on_unwind (lower_body : fctx -> sctx -> C.stmt list) : C.stmt list =
  let g = Option.get fx.gen in
  let fn = Printf.sprintf "body_%d" k and tstate = Printf.sprintf "tstate_%d" k in
  let sub = { next_state = 0; state_var = tstate; exit_value = "0"; top = false; shared = g.shared } in
  let sx_body = { in_lambda = false; loop = sx.loop; crossed = sx.loop <> None; guard_depth = 0; in_tail = false } in
  let body = in_ctx fx { fx with gen = Some sub } (fun fx' -> lower_body fx' sx_body) in
  let hexc = Printf.sprintf "hexc_%d" k in
  add_member fx k (C.MField ("int", tstate, C.Eq (C.Id "0")));
  add_member fx k (C.MField ("snakehead::BaseException*", hexc, C.Eq (C.Id "nullptr")));
  add_member fx k ~machine:true
    (C.MFunc { comment = [ Printf.sprintf "L%d: %s the body, to its next yield (false when it ends)" s.sloc.line what ];
               ret = "bool"; name = fn; params = [ g.shared.elt_ty ^ "& out" ]; qual = ""; inits = []; prefix = ""; fsrc = None;
               body = [ C.s (C.Switch (C.Id tstate, C.s (C.Case "case 0:") :: body));
                        C.s (C.ExprS (C.Bin ("=", C.Id tstate, C.Id "0")));
                        C.s (C.Return (Some (C.Id "false"))) ] });
  g.next_state <- g.next_state + 1;
  let kk = g.next_state in
  let call = Printf.sprintf "%s(out)" fn in
  let cleanup = match on_unwind with None -> "[] {}" | Some cleanup -> Printf.sprintf "[&] { %s; }" cleanup in
  let cond = C.Call (C.Id "snakehead::region_step",
                     [ C.Id "this"; C.Id tstate; C.Id hexc; C.Id (Printf.sprintf "[&] { return %s; }" call); C.Id cleanup ]) in
  [ C.s (C.Case (Printf.sprintf "case %d:;" kk));
    { C.st = C.If (cond, [ C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id (string_of_int kk)))); C.s (C.Return (Some (C.Id "true"))) ], []);
      src = Some s.id } ]

(* After a region whose body [b] (the part in body_k) may have left by return, break or
   continue: act on the flag it set. *)
let after_jumps fx sx (b : stmt list) : C.stmt list =
  let has_return, has_break, has_cont = escapes b ~in_loop:false in
  (if has_return then (fx.need_returning <- true; [ when_ (C.Id fx.returning_name) (return_exit fx sx) ]) else [])
  @ (match sx.loop with
      | Some lp -> (if has_break then Option.to_list (Option.map (fun f -> loop_exit fx sx f ~brk:true) lp.break_flag) else [])
                   @ (if has_cont then Option.to_list (Option.map (fun f -> loop_exit fx sx f ~brk:false) lp.cont_flag) else [])
      | None -> [])

(* The first line of a statement's source, as a comment above a region. *)
let header_comment_of fx (s : stmt) = C.s (C.Comment [ List.hd (stmt_comment fx.src s.sloc) ])

(* Before a break or continue that leaves [xs] (an except clause's code in a machine) for a loop
   around it in the same machine: [stmt], which ends the clause's handling. A return leaves the
   machine (region_step, or the generator's end, takes care of it), and a yield's return keeps
   the clause's handling across the suspension. *)
let unhandle_before_jumps (stmt : C.stmt) (xs : C.stmt list) =
  let rec go ~brk ~cnt (xs : C.stmt list) = List.concat_map (one ~brk ~cnt) xs
  and one ~brk ~cnt (x : C.stmt) =
    match x.st with
    | C.Break when brk -> [ { stmt with src = x.src }; x ]
    | C.Continue when cnt -> [ { stmt with src = x.src }; x ]
    | C.If (c, a, b) -> [ { x with st = C.If (c, go ~brk ~cnt a, go ~brk ~cnt b) } ]
    | C.Check (c, y) -> (match one ~brk ~cnt y with [ y' ] -> [ { x with st = C.Check (c, y') } ] | ys -> [ { x with st = C.If (c, ys, []) } ])
    | C.Block a -> [ { x with st = C.Block (go ~brk ~cnt a) } ]
    | C.Switch (c, a) -> [ { x with st = C.Switch (c, go ~brk:false ~cnt a) } ]
    | C.While _ | C.For _ | C.ForEach _ -> [ x ]
    | _ -> [ x ] in
  go ~brk:true ~cnt:true xs

(* try/except/else with a yield: the body is region k; the clauses are code of this
   machine, run on the exception the body left pending (an except clause matching it
   takes it, otherwise it goes on), or else when the body ran to its end. *)
let lgen_except fx sx (s : stmt) (b : stmt list) hs o ~comment =
  let k = next_region fx in
  let resume = region_resume fx sx s k ~what:"try (except):" (fun fx' sx' -> lblock fx' sx' b) in
  (* the clause handles what it took (sys.exception(), a bare raise, a new raise's context), also
     after a yield in it: the generator's own exc_ (snakehead::generator_handle), and what it
     handled before (hprev_k) again when the clause ends, or leaves by break or continue *)
  let hprev = Printf.sprintf "hprev_%d" k in
  (Option.get fx.gen).shared.handles <- true;
  add_member fx k (C.MField ("snakehead::BaseException*", hprev, C.Eq (C.Id "nullptr")));
  let unhandle = C.s (C.ExprS (C.Call (C.Id "snakehead::generator_unhandle", [ C.Id "this"; C.Id hprev ]))) in
  let handler (h : handler) =
    let name c = desc_owner c in   (* a host exception class is its C++ class *)
    let t = name h.htype in
    let handle e = C.ExprS (C.Call (C.Id "snakehead::generator_handle", [ C.Id "this"; e; C.Id hprev ])) in
    let take = match h.hvar with
      | Some v -> [ C.ExprS (C.Bin ("=", C.Id v.cname_, C.Call (C.Id ("snakehead::take_raised<" ^ t ^ ">"), []))); handle (C.Id v.cname_) ]
      | None -> [ handle (C.Call (C.Id "snakehead::take_raised", [])) ] in
    let head = Printf.sprintf "L%d: %s" h.hloc.line (String.trim (src_line fx.src h.hloc.line)) in
    let test c = C.Call (C.Id ("snakehead::raised_is<" ^ name c ^ ">"), []) in
    let body = unhandle_before_jumps unhandle (lblock fx sx h.hbody) in
    (List.fold_left (fun acc c -> C.Bin ("||", acc, test c)) (test (List.hd h.hclasses)) (List.tl h.hclasses),
     C.s (C.Comment [ head ]) :: List.map (fun st -> { C.st; src = Some s.id }) take @ cancel_jumps fx sx b @ body @ [ unhandle ])
  in
  let handlers = List.map handler hs in
  let otherwise =
    if o = [] then None
    else
      let flags = jump_flags fx sx b in
      let body = C.s (C.Comment [ "else:" ]) :: lblock fx sx o in
      Some (match flags with
          | [] -> body
          | f :: rest ->
            let none = List.fold_left (fun acc g -> C.Bin ("&&", acc, C.Un ("!", C.Id g))) (C.Un ("!", C.Id f)) rest in
            [ C.s (C.If (none, body, [])) ])
  in
  let rec chain = function
    | [] -> [ { C.st = C.If (raised, exit_stmt fx sx, Option.value otherwise ~default:[]); src = Some s.id } ]
    | (c, body) :: rest -> [ { C.st = C.If (c, body, chain rest); src = Some s.id } ]
  in
  (if comment then [ header_comment_of fx s ] else [])
  @ resume @ chain handlers @ after_jumps fx sx b

(* try/finally with a yield: the body is region k. When the body has ended, the exception it
   left pending (an operation's error too, which region_step made pending) is held (held_k)
   while the finally runs as code of this machine (finally_k() when it has no yield), handled
   as CPython's finally handles it (sys.exception(), a bare raise), then pending again: a yield
   in the finally suspends with it held. finally_k, where a yield does not suspend, also runs
   for an error that stays a fault (region_step). *)
let lgen_finally fx sx (s : stmt) (b : stmt list) (f : stmt list) lower_body =
  let k = next_region fx in
  let fin = Printf.sprintf "finally_%d" k and held = Printf.sprintf "held_%d" k and fprev = Printf.sprintf "fprev_%d" k in
  let resume = region_resume fx sx s k ~what:"try (finally):" ~on_unwind:(fin ^ "()") lower_body in
  let fbody = in_ctx fx (field_ctx fx) (fun fx' -> lblock fx' { sx with in_lambda = false; loop = None; crossed = false } f) in
  (* where it stops at a yield from or an await (unwind_stop), the rest of its block is not run *)
  let rec cut (xs : C.stmt list) = match xs with
    | [] -> []
    | ({ C.st = C.Return None; _ } as r) :: _ -> [ r ]
    | x :: rest -> sub x :: cut rest
  and sub (x : C.stmt) = match x.st with
    | C.If (c, a, b) -> { x with st = C.If (c, cut a, cut b) }
    | C.While (c, a) -> { x with st = C.While (c, cut a) }
    | C.For (h, a) -> { x with st = C.For (h, cut a) }
    | C.ForEach (t, n, r, a) -> { x with st = C.ForEach (t, n, r, cut a) }
    | C.Block a -> { x with st = C.Block (cut a) }
    | _ -> x in
  let fbody = cut fbody in
  add_member fx k (C.MField ("snakehead::BaseException*", held, C.Eq (C.Id "nullptr")));
  add_member fx k (C.MField ("snakehead::BaseException*", fprev, C.Eq (C.Id "nullptr")));
  (Option.get fx.gen).shared.handles <- true;
  add_member fx k (C.MFunc { comment = [ Printf.sprintf "L%d: finally: (when an error that stays a fault unwinds the try%s)" s.sloc.line
                                           (if has_yield f then ", without suspending at its yields" else "") ];
                             ret = "void"; name = fin; params = []; qual = ""; inits = []; prefix = ""; fsrc = None; body = fbody });
  let src = Some s.id in
  let run_finally =
    if has_yield f then C.s (C.Comment [ "finally:" ]) :: lblock fx sx f
    else [ { C.st = C.ExprS (C.Call (C.Id fin, [])); src } ] in
  [ header_comment_of fx s ] @ resume
  @ [ { C.st = C.ExprS (C.Bin ("=", C.Id held, C.Call (C.Id "snakehead::take_raised", []))); src };
      { C.st = C.ExprS (C.Call (C.Id "snakehead::generator_handle", [ C.Id "this"; C.Id held; C.Id fprev ])); src } ]
  @ run_finally
  @ [ { C.st = C.ExprS (C.Call (C.Id "snakehead::generator_unhandle", [ C.Id "this"; C.Id fprev ])); src };
      { (when_ (C.Call (C.Id "snakehead::after_finally", [ C.Id held ])) (exit_stmt fx sx)) with src } ]
  @ after_jumps fx sx b

let lgen_try fx sx (s : stmt) (b : stmt list) hs o (f : stmt list) =
  if f = [] then lgen_except fx sx s b hs o ~comment:true
  else if hs = [] && o = [] then lgen_finally fx sx s b f (fun fx' sx' -> lblock fx' sx' b)
  else begin
    let inner = { s with s = Try (b, hs, o, []) } in
    let lower_inner fx' sx' =
      if List.exists has_yield (b :: o :: List.map (fun h -> h.hbody) hs) then lgen_except fx' sx' inner b hs o ~comment:false
      else lblock fx' sx' [ inner ] in
    lgen_finally fx sx s [ inner ] f lower_inner
  end

(* with around a yield: the manager is a field (with_k); its body is region k. When the body
   has ended, exit_with gives __exit__ the exception it left pending (an operation's error
   too), which it may suppress; __exit__(nullptr) only for an error that stays a fault. *)
let lgen_with fx sx (s : stmt) (m : expr) (v : var option) (enter : meth) (exit_ : meth) (b : stmt list) =
  let k = next_region fx in
  let mgr = Printf.sprintf "with_%d" k in
  add_member fx k (C.MField (cty m.ty, mgr, C.NoInit));
  let pre, cm = lexpr fx sx m in
  let src = Some s.id in
  let call_enter = C.Call (C.Arrow (C.Id mgr, "enter_"), []) in
  let enter_stmt = match v with
    | Some v -> C.ExprS (C.Bin ("=", C.Id v.cname_, call_enter))
    | None -> C.ExprS call_enter in
  let resume = region_resume fx sx s k ~what:"with:" ~on_unwind:(mgr ^ if Semantic.Cpp_shape.exit_takes_anys exit_ then "->exit_(snakehead::Any(), snakehead::Any(), snakehead::Any())" else if Semantic.Cpp_shape.exit_takes_three exit_ then "->exit_(nullptr, nullptr, nullptr)" else "->exit_(nullptr)") (fun fx' sx' -> lblock fx' sx' b) in
  let mark = with_src s.id in
  (* __exit__ suppressing what a finally raised cancels the jump the finally interrupted *)
  let cancel = if exit_returns_truth exit_ then cancel_jumps fx sx b else [] in
  let flag = if cancel = [] then None else Some (fresh fx "suppressed") in
  let exit_call = match flag with
    | None -> C.Call (C.Id "snakehead::exit_with", [ C.Id mgr ])
    | Some f -> C.Call (C.Id "snakehead::exit_with", [ C.Id mgr; C.Id f ]) in
  let flag_decl = match flag with Some f -> [ C.s ~src:s.id (C.Decl ("bool", f, C.Eq (C.Id "false"))) ] | None -> [] in
  let cancel_stmts = match flag with Some f -> [ { (when_ (C.Id f) cancel) with src } ] | None -> [] in
  [ header_comment_of fx s ]
  @ mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id mgr, cm))); C.s enter_stmt ] @ (if Semantic.Effects.callee_raises (Method enter) <> [] then [ check_stmt fx sx ] else []))
  @ resume
  @ flag_decl
  @ [ { (when_ exit_call (exit_stmt fx sx)) with src } ]
  @ cancel_stmts
  @ after_jumps fx sx b

(* for over a generator that closes, with a yield in the loop: the loop is region k; when the
   loop has ended, by an exception too, the inner generator is closed (nothing happens if it
   finished), as CPython drops it. *)
let lgen_for_closing fx sx (s : stmt) (v : var) (g : expr) (b : stmt list) =
  let fn = iterated g in
  let k = next_region fx in
  let pre, cg = match g.e with Call (c, a, o) -> lcall fx sx ~top:true g c a o | _ -> lexpr fx sx g in
  let gv = fresh fx fn.name in
  add_member fx k (C.MField (gen_struct g ^ "*", gv, C.NoInit));
  let lower_body fx' sx' =
    let lp = { break_flag = None; cont_flag = None } in
    let sx'' = { sx' with loop = Some lp; crossed = false } in
    let body = loop_flags lp (polled fx' sx'' s (lblock fx' sx'' b)) in
    C.s (C.While (C.Call (C.Arrow (C.Id gv, hidden_cpp "next"), [ C.Id v.cname_ ]), body))
    :: after_raising fx' sx' fn.raises
  in
  let src = Some s.id in
  let resume = region_resume fx sx s k ~what:"for:" ~on_unwind:("snakehead::close_generator(" ^ gv ^ ")") lower_body in
  let mark = with_src s.id in
  [ header_comment_of fx s ]
  @ mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id gv, cg))) ])
  @ resume
  @ mark ([ C.s (C.ExprS (C.Call (C.Id "snakehead::close_generator", [ C.Id gv ]))) ]
          @ after_guard fx sx s)
  @ after_jumps fx sx [ s ]

(* for over a generator known only by its type (a generator value, or an overridden generator
   method's): its next() through the base class. A loop over a call's generator closes it when
   the loop ends, as CPython drops it; one held in a variable stays open. *)
let lfor_value fx sx (s : stmt) (v : var) (g : expr) (b : stmt list) =
  let lp = { break_flag = None; cont_flag = None } in
  let pre, cg = lexpr fx sx g in
  let gv = fresh fx "generator" in
  (* nothing to close: a value held elsewhere, or an iterator that owns no generator (a list's,
     or map() and filter() of lists and borrowed sources) *)
  let rec held (g : expr) = match g.e with
    | Local _ | Field _ | Self -> true
    | Call (Builtin { bk = IterOp ("iter" | "reversed" | "borrow"); _ }, _, _) -> true
    | Call (Builtin { bk = IterOp ("map" | "filter"); _ }, _ :: sources, _)
    | Call (Builtin { bk = IterOp ("filter_true" | "zip"); _ }, sources, _) -> List.for_all held sources
    | Call (Builtin { bk = IterOp "enumerate"; _ }, source :: _, _) -> held source
    | _ -> false in
  let held = held g in
  let src = Some s.id in
  let mark = with_src s.id in
  if fx.gen <> None && has_yield b then begin
    (* a region: the loop is body_k, which a jump or the loop's end closes *)
    let k = next_region fx in
    add_member fx k (C.MField (cty g.ty, gv, C.Eq (C.Id "nullptr")));
    let lower_body fx' sx' =
      let sx'' = { sx' with loop = Some lp; crossed = false } in
      let body = loop_flags lp (polled fx' sx'' s (lblock fx' sx'' b)) in
      [ C.s (C.While (C.Call (C.Arrow (C.Id gv, "next"), [ C.Id v.cname_ ]), body)); check_stmt fx' sx' ]
    in
    let resume = region_resume fx sx s k ~what:"for:" ?on_unwind:(if held then None else Some ("snakehead::close_generator(" ^ gv ^ ")")) lower_body in
    [ header_comment_of fx s ]
    @ mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id gv, cg))) ])
    @ resume
    @ (if held then [] else mark [ C.s (C.ExprS (C.Call (C.Id "snakehead::close_generator", [ C.Id gv ]))) ])
    @ [ { (check_stmt fx sx) with src } ]
    @ after_jumps fx sx [ s ]
  end
  else begin
    let decl = C.s (C.Decl (cty g.ty, gv, C.Eq cg)) in
    let comment = C.s (C.Comment (stmt_comment fx.src s.sloc)) in
    if held then begin
      let sx' = { sx with loop = Some lp; crossed = false } in
      let w = C.s (C.While (C.Call (C.Arrow (C.Id gv, "next"), [ C.Id v.cname_ ]), loop_flags lp (polled fx sx' s (lblock fx sx' b)))) in
      comment :: mark (pre @ [ decl; w; check_stmt fx sx ])
    end else begin
      let inner = { in_lambda = true; crossed = false; loop = Some lp; guard_depth = sx.guard_depth + 1; in_tail = false } in
      let w = C.s (C.While (C.Call (C.Arrow (C.Id gv, "next"), [ C.Id v.cname_ ]), loop_flags lp (polled fx inner s (lblock fx inner b)))) in
      let has_return, _, _ = escapes b ~in_loop:true in
      let after =
        [ check_stmt fx sx ]
        @ (if has_return then (fx.need_returning <- true; [ when_ (C.Id fx.returning_name) (return_exit fx sx) ]) else [])
      in
      comment :: mark (pre
        @ [ decl;
            C.s ~src:s.id (C.TryGuard ([ w ], [], None, Some [ C.s (C.ExprS (C.Call (C.Id "snakehead::close_generator", [ C.Id gv ]))) ])) ]
        @ after)
    end
  end

(* yield from g, and await of a coroutine: g runs inside this generator, its values handed
   on, what this one is sent or thrown passed to it; its return value is the statement's. *)
let rec ldelegate fx sx (s : stmt) (x : expr) (v : var option) ~what =
  match fx.gen with
  | None -> unwind_stop fx sx s x
  | Some g -> ldelegate_in fx sx s x v g ~what

(* yield from or await in a finally the cleanup of an error that stays a fault runs (finally_k):
   the finally stops there, where it would suspend (a fault cannot be held at a suspension, and
   what follows needs its result); what it is given is evaluated first, as Python evaluates it. *)
and unwind_stop fx sx (s : stmt) (x : expr) =
  let pre, cx = lexpr fx sx x in
  let keep = match x.e with Local _ | Field _ -> [] | _ -> [ C.s (C.ExprS (C.Call (C.Id "static_cast<void>", [ cx ]))) ] in
  C.s (C.Comment (stmt_comment fx.src s.sloc @ [ "(a fault is unwinding: the finally ends here, where it would suspend)" ]))
  :: with_src s.id (pre @ keep @ [ C.s (C.Return None) ])

and ldelegate_in fx sx (s : stmt) (x : expr) (v : var option) g ~what =
  let src = Some s.id in
  let mark = with_src s.id in
  let x, ty = match direct_gen x with Some (_, x') -> (x', gen_struct x' ^ "*") | None -> (x, cty x.ty) in
  let pre, cx = match x.e with Call (c, a, o) -> lcall fx sx ~top:true x c a o | _ -> lexpr fx sx x in
  let sub = fresh fx what in
  add_member fx g.shared.regions (C.MField (ty, sub, C.Eq (C.Id "nullptr")));
  g.next_state <- g.next_state + 1;
  let k = g.next_state in
  (* what this generator was sent goes on to the inner one *)
  let pass = match x.ty with
    | TGen (_, sty, _) when g.shared.sends && sty <> TNone ->
      (* sent another type (a subclass, a member of the inner one's union): converted *)
      let v = if equal_ty sty g.shared.send_ty then C.Id "sent"
        else C.Call (C.Id ("snakehead::as_element<decltype(" ^ sub ^ "->sent)>"), [ C.Id "sent" ]) in
      [ C.s (C.ExprS (C.Bin ("=", C.Arrow (C.Id sub, "sent"), v))); C.s (C.ExprS (C.Bin ("=", C.Id "sent", C.Call (C.Id "snakehead::none_value<decltype(sent)>", [])))) ]
    | _ -> [] in
  let result = match v with
    | Some v -> [ C.s (C.ExprS (C.Bin ("=", C.Id v.cname_, C.Arrow (C.Id sub, "returned")))) ]
    | None -> [] in
  C.s (C.Comment (stmt_comment fx.src s.sloc))
  :: mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id sub, cx))) ])
  @ [ C.s (C.Case (Printf.sprintf "case %d:;" k)) ]
  @ mark (pass
          @ [ C.s (C.If (C.Call (C.Id "snakehead::delegate", [ C.Id sub; C.Id "out" ]),
                         [ C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id (string_of_int k)))); C.s (C.Return (Some (C.Id "true"))) ], []));
              check_stmt fx sx ]
          @ result)

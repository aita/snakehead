(* SPDX-License-Identifier: MIT *)
(* What a for loop lets go of when it is left. CPython drops the loop's iterator at a break, a return or an exception, and a
   generator that nothing else holds is closed then. The compiled program counts no references: it closes the generator where the
   program shows that the loop's iterable made it, and that nobody else has it ([made]). Of any other iterable (an element, what
   a function read out of a field or stored in one, a call through a function value) it is not known: that one stays open, and one
   that was dropped is closed when the collector finds it (SPEC.md 5.2 A8). Closing it instead would end a generator that the
   program goes on with. *)

open Hir

(* The local defs of the program: a variable given one def and nothing else, and that def. Lifetime: one program ([program]). *)
let defs : (int, func option) Hashtbl.t = Hashtbl.create 16

let note (v : var) (f : func option) = Hashtbl.replace defs v.vid (if Hashtbl.mem defs v.vid then None else f)

let program (p : program) =
  Hashtbl.reset defs;
  let body (params : param list) (b : stmt list) =
    List.iter (fun (p : param) -> note p.pvar None) params;
    List.iter (iter_stmt (fun (s : stmt) ->
        match s.s with
        | Assign (v, { e = Closure f; _ }) -> note v (Some f)
        | _ -> List.iter (fun v -> note v None) (binds s))) b in
  List.iter (fun (f : func) -> body f.fsig.params f.body) (program_funcs p);
  List.iter (fun (m : meth) -> body m.msig.params m.mbody) (program_meths p)

(* Do the bodies of the local defs and lambdas in the block name the variable? They may be called later: they hold it. *)
let rec captured (v : var) (b : stmt list) =
  List.exists (exists_expr (fun (x : expr) -> match x.e with
      | Closure c -> captured v c.body || List.exists (exists_expr (fun (y : expr) -> match y.e with Local w -> w.vid = v.vid | _ -> false)) (block_exprs c.body)
      | _ -> false)) (block_exprs b)

(* Does evaluating [x] make the iterator it gives, held by nothing else? [seen]: the functions being asked about (a cycle of calls
   gives what its other returns give). *)
let made (x : expr) =
  let rec made seen (x : expr) =
    match x.e with
    | Call ((Func f | Generic (f, _)), _, _) | CallValue ({ e = Closure f; _ }, _, _) -> func seen f
    | CallValue ({ e = Local v; _ }, _, _) -> (match Hashtbl.find_opt defs v.vid with Some (Some f) -> func seen f | _ -> false)
    | Call ((Method m | GenericMethod (m, _)), _, _) -> meths seen m
    | Call (Super m, _, _) -> meth seen m
    | Call (Builtin { bk = IterOp op; _ }, _, _) -> op <> "borrow"
    | IfExp (_, a, b) -> made seen a && made seen b
    | NotNone (y, _) | NarrowedAs (y, _, _, _) -> made seen y
    | None_ -> true
    | _ -> false
  and func seen (f : func) = f.generator <> None || List.memq f.body seen || returned (f.body :: seen) f.fsig.params f.body
  and meth seen (m : meth) =
    (not (is_protocol m.mcls)) && (List.memq m.mbody seen || returned (m.mbody :: seen) m.msig.params m.mbody)
  and meths seen (m : meth) = meth seen m && List.for_all (meths seen) m.moverrides
  (* every return gives one made here: at the return, or into a local that is only returned, or resumed *)
  and returned seen params (b : stmt list) =
    b <> []
    && List.for_all (fun (s : stmt) -> match s.s with
        | Return (Some { e = Local v; _ }) -> kept_only_by seen params b v
        | Return (Some x) -> made seen x
        | _ -> true) (Cpp_shape.all_stmts b)
  and kept_only_by seen params b (v : var) =
    v.vglobal = None && (not v.boxed) && (not (captured v b))
    && (not (List.exists (fun (p : param) -> p.pvar.vid = v.vid) params))
    && begin
      let ok = ref true and given = ref false and uses = ref 0 in
      let is (x : expr) = match x.e with Local w -> w.vid = v.vid | _ -> false in
      List.iter (iter_stmt (fun (s : stmt) ->
          match s.s with
          | Assign (w, x) when w.vid = v.vid -> given := true; if not (made seen x) then ok := false
          | Return (Some x) when is x -> decr uses
          | _ -> if List.exists (fun (w : var) -> w.vid = v.vid) (binds s) then ok := false)) b;
      List.iter (iter_expr (fun (x : expr) ->
          if is x then incr uses
          else match x.e with Call (Builtin { bk = GenOp _; _ }, g :: _, _) when is g -> decr uses | _ -> ())) (block_exprs b);
      !given && !ok && !uses = 0
    end in
  made [] x

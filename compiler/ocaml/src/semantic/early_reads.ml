(* SPDX-License-Identifier: MIT *)
(* The names that a module's functions may read while the module's top still runs (Check.check_init_order).

   An operation of dynamic code may call any function that it can come to: `f(x)` of an Any, `x + y` of two. At a statement
   of the top that is a function whose name some code has mentioned that has run by then, or that such a function
   mentions; a method, of a class so mentioned (there is no object of another), and a lambda. A module variable that
   none of them reads has its value before any function reads it, and needs no test.

   A name counts as in Unreached: as a name, an attribute, or a str that is it. Where a name may be computed, or the module's
   names listed, every function counts. The other modules of an import cycle may run while this one's top does: what they
   mention counts from its start ([beside]). Where the program loads modules as it runs, any function may be called of a module
   that they may come to ([open_to_loaded]), from the first statement of its top that runs any code. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* The modules of the program (by their C++ names) that a module loaded as it runs may come to: those that the program lets it
   import (register=), and what these import. Set by Front. Lifetime: one program. *)
let open_to_loaded : (string, unit) Hashtbl.t = Hashtbl.create 8

type known = {
  live : (string, unit) Hashtbl.t;  (** what the code that may have run mentions *)
  read : (string, unit) Hashtbl.t;  (** of those, what its functions and lambdas do *)
  up_to : int -> bool;  (** takes the statements of the top up to a line too; false: any function may have been called *)
}

let start ~beside (body : A.stmt list) : known =
  let live = Hashtbl.create 64 and read = Hashtbl.create 64 and todo = Queue.create () in
  let use n = if not (Hashtbl.mem live n) then (Hashtbl.replace live n (); Queue.add n todo) in
  let reads n = Hashtbl.replace read n (); use n in
  let inside b = Unreached.stmts reads (fun _ _ _ -> false) None b in
  (* the functions and classes by name, a method by its own and its class's *)
  let by = Hashtbl.create 64 in
  let rec define cls (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let once = ref false in   (* (looked at under its name or its class's, whichever comes first) *)
      Hashtbl.add by f.fname (`Def (f, once));
      Option.iter (fun c -> Hashtbl.add by c (`Def (f, once))) cls
    | A.ClassDef c ->
      Hashtbl.add by c.cname (`Class c);
      Option.iter (fun o -> Hashtbl.add by o (`Class c)) cls;
      List.iter (define (Some c.cname)) c.cbody
    | _ -> List.iter (List.iter (define cls)) (W.blocks s) in
  List.iter (define None) body;
  (* what the top runs: a def's decorators and defaults, a class's body *)
  let rec lambdas (e : A.expr) = match e.desc with
    | A.Lambda _ | A.GeneratorExp _ -> Unreached.expr reads e
    | _ -> List.iter lambdas (W.children e) in
  let expr e = Unreached.expr use e; lambdas e in
  let rec top (s : A.stmt) = match s.s with
    | A.FunctionDef f -> List.iter expr (f.decorators @ Unreached.defaults f)
    | A.ClassDef c ->
      let given = c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators in
      List.iter expr given;
      if given <> [] then use c.cname;   (* (a base's __init_subclass__, an Enum's members, a decorator) *)
      List.iter top c.cbody
    | A.Delete ts -> List.iter expr ts
    | A.Assign ([ { desc = A.Name "__all__"; _ } ], _) -> ()   (* (names for an import that is not running) *)
    | A.Match (_, cases) ->
      List.iter (fun (c : A.match_case) -> Unreached.pattern use c.pattern) cases;
      List.iter expr (W.own_exprs s); List.iter (List.iter top) (W.blocks s)
    | _ -> List.iter expr (W.own_exprs s); List.iter (List.iter top) (W.blocks s) in
  let left = ref body and closed = ref true in
  let follow () =
    while not (Queue.is_empty todo) do
      List.iter (function
          | `Def (_, { contents = true }) -> ()
          | `Def ((f : A.funcdef), once) -> once := true; List.iter (Unreached.expr use) (f.decorators @ Unreached.defaults f); inside f.body
          | `Class (c : A.classdef) -> List.iter (Unreached.expr use) (c.bases @ c.cdecorators)) (Hashtbl.find_all by (Queue.pop todo))
    done in
  let guarded f = if !closed then try f (); follow () with Unreached.Open -> closed := false in
  guarded (fun () ->
      List.iter (fun (m : A.module_) -> Unreached.stmts use (fun _ _ _ -> false) None m.body) beside;
      if Hashtbl.mem live "*" then raise Unreached.Open);
  let up_to line =
    guarded (fun () ->
        let now, later = List.partition (fun (s : A.stmt) -> s.sloc.line <= line) !left in
        left := later;
        List.iter top now);
    !closed in
  { live; read; up_to }

(* Whether a function may read the module variable [n] by the statement of the top at [line] *)
let may_read ?(beside = []) (body : A.stmt list) =
  let known = lazy (start ~beside body) in
  let named = lazy (
    let names = Hashtbl.create 64 in
    let rec stmt (s : A.stmt) =
      List.iter (fun e -> ignore (W.exists_expr (fun (e : A.expr) -> (match e.desc with A.Name n -> Hashtbl.replace names n () | _ -> ()); false) e)) (W.own_exprs s);
      match s.s with
      | A.FunctionDef f -> List.iter stmt f.body
      | A.ClassDef c -> List.iter stmt c.cbody
      | _ -> List.iter (List.iter stmt) (W.blocks s) in
    List.iter stmt body; names) in
  fun ~line n ->
    let { live; read; up_to } = Lazy.force known in
    not (up_to (if line <= 0 then max_int else line))
    || match Syntax.Made.parts n with
    (* (made of a class's attribute or a parameter's default: read where the class or the function is used) *)
    | Some (_, parts) -> List.exists (fun p -> List.exists (Hashtbl.mem live) (String.split_on_char '.' p)) parts
    | None -> Hashtbl.mem read n || not (Hashtbl.mem (Lazy.force named) n)

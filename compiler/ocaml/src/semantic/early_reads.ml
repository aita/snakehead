(* SPDX-License-Identifier: MIT *)
(* The names that a module's functions may read while the module's top still runs (Check.check_init_order).

   An operation of dynamic code may call any function that it can come to: `f(x)` of an Any, `x + y` of two. At a statement
   of the top that is a function whose name some code has mentioned that has run by then, or that such a function
   mentions; a method, of a class so mentioned (there is no object of another), and a lambda. A module variable that
   none of them reads has its value before any function reads it, and needs no test.

   A name counts as a name, an attribute, or a str that is it (or has it between dots). Where a name may be computed, or the module's
   names listed, every function counts. The other modules of an import cycle may run while this one's top does: what they
   mention counts from its start ([beside]). *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

exception Open   (* a name may be computed *)

(* What gives the names an object or a module has, or takes one that is computed *)
let listing = [ "dir"; "vars"; "globals"; "locals"; "eval"; "exec"; "__dict__"; "getmembers"; "find_type" ]
let by_name = [ "getattr"; "setattr"; "hasattr"; "delattr"; "attrgetter"; "methodcaller" ]

let words s =
  let word w = w <> "" && not (w.[0] >= '0' && w.[0] <= '9')
               && String.for_all (fun c -> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || Char.code c >= 128) w in
  let parts = String.split_on_char '.' s in
  if List.for_all word parts then parts else []

let rec expr use (e : A.expr) =
  (match e.desc with
   | A.Name n | A.Attribute (_, n) when List.mem n listing -> raise Open
   | A.Name n | A.Attribute (_, n) -> use n
   | A.Constant (A.Str s) -> List.iter use (words s)
   | A.Call (f, args, _) when (match f.desc with A.Name n | A.Attribute (_, n) -> List.mem n by_name | _ -> false) ->
     let n = match f.desc with A.Name n | A.Attribute (_, n) -> n | _ -> "" in
     let named = match n, args with
       | ("attrgetter" | "methodcaller"), xs -> xs
       | _, _ :: x :: _ -> [ x ]
       | _ -> raise Open in
     if not (List.for_all (fun (x : A.expr) -> match x.desc with A.Constant _ -> true | _ -> n = "methodcaller" && x != List.hd args) named) then raise Open
   | _ -> ());
  List.iter (expr use) (W.children e)

let rec pattern use (p : A.pattern) = match p.p with
  | A.MatchClass (_, ps, names, qs) -> List.iter use names; List.iter (pattern use) (ps @ qs)
  | A.MatchSequence ps | A.MatchOr ps -> List.iter (pattern use) ps
  | A.MatchMapping (_, ps, _) -> List.iter (pattern use) ps
  | A.MatchAs (Some p, _) -> pattern use p
  | A.MatchValue _ | A.MatchSingleton _ | A.MatchStar _ | A.MatchAs (None, _) -> ()

let defaults (f : A.funcdef) = f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults

let rec stmts use (body : A.stmt list) = List.iter (stmt use) body
and stmt use (s : A.stmt) =
  match s.s with
  | A.Expr { desc = A.Constant (A.Str _); _ } -> ()   (* (a docstring) *)
  | A.FunctionDef f -> List.iter (expr use) (f.decorators @ defaults f); stmts use f.body
  | A.ClassDef c ->
    List.iter (expr use) (c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators);
    stmts use c.cbody
  | A.ImportFrom (_, names, _) -> List.iter (fun (a : A.alias) -> use a.aname) names
  | _ ->
    (match s.s with
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> pattern use c.pattern) cases
     | A.Delete ts -> List.iter (expr use) ts   (* (not among own_exprs) *)
     | _ -> ());
    List.iter (expr use) (W.own_exprs s);
    List.iter (stmts use) (W.blocks s)

type known = {
  live : (string, unit) Hashtbl.t;  (** what the code that may have run mentions *)
  read : (string, unit) Hashtbl.t;  (** of those, what its functions and lambdas do *)
  up_to : int -> bool;  (** takes the statements of the top up to a line too; false: any function may have been called *)
}

let start ~beside (body : A.stmt list) : known =
  let live = Hashtbl.create 64 and read = Hashtbl.create 64 and todo = Queue.create () in
  let use n = if not (Hashtbl.mem live n) then (Hashtbl.replace live n (); Queue.add n todo) in
  let reads n = Hashtbl.replace read n (); use n in
  let inside b = stmts reads b in
  (* the functions and classes by name, a method by its own and its class's *)
  let by = Hashtbl.create 64 in
  let rec define cls (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      Hashtbl.add by f.fname (`Def f);
      Option.iter (fun c -> Hashtbl.add by c (`Def f)) cls
    | A.ClassDef c ->
      Hashtbl.add by c.cname (`Class c);
      Option.iter (fun o -> Hashtbl.add by o (`Class c)) cls;
      List.iter (define (Some c.cname)) c.cbody
    | _ -> List.iter (List.iter (define cls)) (W.blocks s) in
  List.iter (define None) body;
  (* what the top runs: a def's decorators and defaults, a class's body *)
  let rec lambdas (e : A.expr) = match e.desc with
    | A.Lambda _ | A.GeneratorExp _ -> expr reads e
    | _ -> List.iter lambdas (W.children e) in
  let run e = expr use e; lambdas e in
  let rec top (s : A.stmt) = match s.s with
    | A.FunctionDef f -> List.iter run (f.decorators @ defaults f)
    | A.ClassDef c ->
      let given = c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators in
      List.iter run given;
      if given <> [] then use c.cname;   (* (a base's __init_subclass__, an Enum's members, a decorator) *)
      List.iter top c.cbody
    | A.Delete ts -> List.iter run ts
    | A.Assign ([ { desc = A.Name "__all__"; _ } ], _) -> ()   (* (names for an import that is not running) *)
    | A.Match (_, cases) ->
      List.iter (fun (c : A.match_case) -> pattern use c.pattern) cases;
      List.iter run (W.own_exprs s); List.iter (List.iter top) (W.blocks s)
    | _ -> List.iter run (W.own_exprs s); List.iter (List.iter top) (W.blocks s) in
  let left = ref body and closed = ref true in
  let follow () =
    while not (Queue.is_empty todo) do
      List.iter (function
          | `Def (f : A.funcdef) -> List.iter (expr use) (f.decorators @ defaults f); inside f.body
          | `Class (c : A.classdef) -> List.iter (expr use) (c.bases @ c.cdecorators)) (Hashtbl.find_all by (Queue.pop todo))
    done in
  let guarded f = if !closed then try f (); follow () with Open -> closed := false in
  guarded (fun () ->
      List.iter (fun (m : A.module_) -> stmts use m.body) beside;
      if Hashtbl.mem live "*" then raise Open);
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

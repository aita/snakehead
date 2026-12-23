(* SPDX-License-Identifier: MIT *)
(* The names of dynamic modules that are Anys (docs/design/dynamic-speed.md, 2).

   A module with the marker of dynamic code is taken in one of three ways: as an ordinary module; with
   the types of its names inferred but for a set of names, the exceptions, which are Anys; with every
   name it leaves without a hint an Any. Front.load_program goes from one to the next, and within the
   second from a set to a larger one, each time the checker stops: an error's place says which names to
   add (widen). The sets only grow, so this ends, and the last way takes whatever it did before.

   Dynamic.module_ writes the exceptions into the tree as annotations. *)
open Syntax
module A = Ast
module W = Ast_walk

type key =
  | Local of string * (int * int) * string  (** a function's parameter or local: the module's path, the def's place, the name *)
  | Result of string * (int * int)
  | Global of string * string
  | Field of string  (** of every class: an Any's `o.x = v` names no class *)
  | Ordinary  (** no name: the modules with the marker still checked as ordinary ones, taken with exceptions too *)

let names : (key, unit) Hashtbl.t = Hashtbl.create 64

(* the modules taken with exceptions, and those with every name an Any, by path *)
let some : (string, unit) Hashtbl.t = Hashtbl.create 4
let whole : (string, unit) Hashtbl.t = Hashtbl.create 4

(* The modules with the marker that are checked as ordinary ones: the name diagnostics give them, the path *)
let marked : (string, string) Hashtbl.t = Hashtbl.create 4

(* The modules' trees as Dynamic.module_ is given them, by path, with the name diagnostics give the
   module. *)
let trees : (string, string * A.module_) Hashtbl.t = Hashtbl.create 4

(* What dynamic operations reached in the last run without the compiler seeing which: attributes read,
   set or called of an Any, functions made into Anys (their names) *)
type reach = Read of string | Set of string | Called of string | Value of string | Result_of of string | Everything
let reached : (reach, unit) Hashtbl.t = Hashtbl.create 64

(* What stopped the checker in the last run, in order: the file, the place, the text *)
(* ... and the name to blame, where the checker knows it: a parameter by its file and place, a field *)
type blamed = Param_at of string * A.loc | Attr of string
let suspect : blamed option ref = ref None
let cascade = "it depends on a statement that failed"
let failures : (string * A.loc * string * blamed option) list ref = ref []
let fail file loc msg =
  if msg <> cascade then
  if not (List.exists (fun (f, l, _, _) -> f = file && l = loc) !failures) then failures := (file, loc, msg, !suspect) :: !failures;
  suspect := None

(* Whether an error in [file] can be dealt with there: a module with the marker *)
let ours file = Hashtbl.mem marked file || Hashtbl.fold (fun _ (d, _) acc -> acc || d = file) trees false

(* What a statement that failed would have given a type, in this run: locals by their ids, names of a module's
   top, fields, results by their instances. A statement that reads one fails with [cascade], which blames
   nothing: the next run knows more. *)
let lost_vars : (int, unit) Hashtbl.t = Hashtbl.create 16
let lost_names : (string, unit) Hashtbl.t = Hashtbl.create 16   (* "field:x", "global:x", "result:f(int)" *)
let lost k = Hashtbl.length lost_names > 0 && Hashtbl.mem lost_names k

(* The run went on past failures, or reached what the set leaves out: the program is loaded anew *)
exception Widened
let finish_run () = if !failures <> [] then raise Widened
let start_run () = Hashtbl.reset lost_vars; Hashtbl.reset lost_names; suspect := None; failures := []; Hashtbl.reset reached


let reset () = List.iter Hashtbl.reset [ some; whole ]; Hashtbl.reset names; Hashtbl.reset trees; Hashtbl.reset reached; failures := []

let at (l : A.loc) = (l.line, l.col)
let is path k = Hashtbl.mem whole path || Hashtbl.mem names k

(* The functions of the trees *)
type fn = { path : string; f : A.funcdef; sloc : A.loc; cls : string option }

let functions () =
  let out = ref [] in
  Hashtbl.iter (fun path (_, (m : A.module_)) ->
      let rec stmt cls (s : A.stmt) =
        match s.s with
        | A.FunctionDef f -> out := { path; f; sloc = s.sloc; cls } :: !out; List.iter (stmt None) f.body
        | A.ClassDef c -> List.iter (stmt (Some c.cname)) c.cbody
        | _ -> List.iter (List.iter (stmt cls)) (W.blocks s) in
      List.iter (stmt None) m.body) trees;
  !out

let is_static (f : A.funcdef) = List.exists (fun (d : A.expr) -> match d.desc with A.Name "staticmethod" -> true | _ -> false) f.decorators

(* The parameters without a hint, a method's self left out *)
let params fn =
  let a = fn.f.fargs in
  let ps = a.posonlyargs @ a.args in
  let ps = if fn.cls <> None && not (is_static fn.f) then (match ps with _ :: r -> r | [] -> []) else ps in
  List.filter_map (fun (x : A.arg) -> if x.annotation = None then Some (Local (fn.path, at fn.sloc, x.name)) else None)
    (ps @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)

let result fn = if fn.f.returns = None && fn.f.fname <> "__init__" then [ Result (fn.path, at fn.sloc) ] else []

let why = Sys.getenv_opt "SNAKEHEAD_DYNAMIC_WHY" <> None   (* (tells on standard error) *)
let text = function
  | Local (_, (l, c), n) -> Printf.sprintf "%s of the function at %d:%d" n l c
  | Result (_, (l, _)) -> Printf.sprintf "the result of the function at line %d" l
  | Global (_, n) -> n
  | Field n -> "." ^ n
  | Ordinary -> "(the other modules' names)"

(* What this round added: an error that names one of them too is dealt with *)
let added : (key, unit) Hashtbl.t = Hashtbl.create 64
let start_round () = Hashtbl.reset added

(* Adds the keys not in the set yet; whether there were any, or some were new in this round *)
let add ks =
  let fresh = List.sort_uniq compare (List.filter (fun k -> not (Hashtbl.mem names k)) ks) in
  if why && fresh <> [] then prerr_endline ("  Anys: " ^ String.concat ", " (List.map text fresh));
  List.iter (fun k -> Hashtbl.replace names k (); Hashtbl.replace added k ()) fresh;
  List.exists (Hashtbl.mem added) ks

(* -- from an error's place to names ------------------------------------------------ *)

let holds (l : A.loc) (s : A.stmt) = at l >= at s.sloc && (l.line, l.col) <= (s.sloc.end_line, s.sloc.end_col)

(* The innermost statement of [body] that holds [l], and the functions around it, the innermost first *)
let rec find path cls fns (body : A.stmt list) l =
  match List.find_opt (holds l) body with
  | None -> None
  | Some s ->
    let inner = match s.s with
      | A.FunctionDef f ->
        let fn = { path; f; sloc = s.sloc; cls } in
        (match find path None (fn :: fns) f.body l with None -> Some (s, fn :: fns) | r -> r)
      | A.ClassDef c -> find path (Some c.cname) fns c.cbody l
      | _ -> List.fold_left (fun r b -> match r with None -> find path cls fns b l | r -> r) None (W.blocks s) in
    match inner with None -> Some (s, fns) | r -> r

let bound_in (f : A.funcdef) n = Hashtbl.mem (W.assigned_names f.body) n && not (List.mem n (W.nonlocal_names f.body))
let has_param (f : A.funcdef) n =
  let a = f.fargs in
  List.exists (fun (x : A.arg) -> x.name = n) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)

(* A name read or bound in the functions [fns]: whose it is *)
let rec name_key path fns n =
  match fns with
  | [] -> Global (path, n)
  | fn :: outer ->
    if has_param fn.f n || (bound_in fn.f n && not (List.mem_assoc n (W.global_decls fn.f.body))) then Local (path, at fn.sloc, n)
    else name_key path outer n

(* the names a target gives a value: a local, a field; of `x[i] = v`, x *)
let rec targets path fns (t : A.expr) =
  match t.desc with
  | A.Name n -> [ name_key path fns n ]
  | A.Attribute (_, x) -> [ Field x ]
  | A.Tuple xs | A.List xs -> List.concat_map (targets path fns) xs
  | A.Starred x | A.Subscript (x, _) -> targets path fns x
  | _ -> []

let rec sub (e : A.expr) = e :: List.concat_map sub (W.children e)

(* what an expression reads: names, fields; the functions it names, called or as values *)
let reads path fns all es =
  List.concat_map (fun (e : A.expr) -> match e.desc with
      | A.Name n when n <> "self" ->
        [ name_key path fns n ]
      | A.Attribute (_, x) when not (List.exists (fun fn -> fn.f.fname = x && fn.cls <> None) all) -> [ Field x ]
      | _ -> []) (List.concat_map sub es)

let callees all es =
  let called = List.filter_map (fun (e : A.expr) -> match e.desc with
      | A.Name n | A.Attribute (_, n) -> Some n
      | _ -> None) (List.concat_map sub es) in
  let named n = List.filter (fun fn -> fn.f.fname = n || (n <> "__init__" && fn.f.fname = "__init__" && fn.cls = Some n)) all in
  List.concat_map (fun n -> List.concat_map (fun fn -> result fn @ params fn) (named n)) (List.sort_uniq compare called)

(* Whether a key names something that has no hint: what a hint gives stays *)
let unhinted path fns = function
  | Local (p, pos, n) when p = path -> (
    match List.find_opt (fun fn -> at fn.sloc = pos) fns with
    | Some fn ->
      let a = fn.f.fargs in
      let ps = a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg in
      (match List.find_opt (fun (x : A.arg) -> x.name = n) ps with Some x -> x.annotation = None | None -> true)
    | None -> true)
  | _ -> true

let everything ?(for_ = "") path =
  if why && for_ <> "" then prerr_endline (path ^ ": every name an Any, for: " ^ for_);
  Hashtbl.replace whole path (); true

(* The error at [l] in [file], of text [msg], stopped the checker: names are added to the set, the first of
   these steps that has any new: what the statement gives a value; what the expression at the place reads;
   what the statement reads; the results and parameters of the functions it names; every name of the
   function; the module's. An error deeper in the statement is about an operand: those come first. False
   where the place is of no module of the second kind. *)
let rec widen (file, (l : A.loc), (msg : string), blamed) =
  let of_blamed = match blamed with
    | None -> []
    | Some (Attr f) -> [ Field f ]
    | Some (Param_at (file, l)) ->
      List.filter_map (fun fn -> match Hashtbl.find_opt trees fn.path with
          | Some (d, _) when d = file ->
            let a = fn.f.fargs in
            Option.map (fun (x : A.arg) -> Local (fn.path, at fn.sloc, x.name))
              (List.find_opt (fun (x : A.arg) -> at x.aloc = at l) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg))
          | _ -> None) (functions ()) in
  add of_blamed || widen_at (file, l, msg)

and widen_at (file, (l : A.loc), (msg : string)) =
  match Hashtbl.fold (fun path (d, m) acc -> if d = file then Some (path, m) else acc) trees None with
  | None -> false   (* an ordinary module's *)
  | Some (path, _) when Hashtbl.mem whole path -> false
  | Some (path, m) ->
    let all = functions () in
    let l = A.written l in
    let has sub_ = let n = String.length sub_ in
      let rec go i = i + n <= String.length msg && (String.sub msg i n = sub_ || go (i + 1)) in go 0 in
    let function_names fn =
      params fn @ result fn
      @ List.filter_map (fun n -> if has_param fn.f n then None else Some (Local (fn.path, at fn.sloc, n)))
        (Hashtbl.fold (fun n () acc -> n :: acc) (W.assigned_names fn.f.body) []) in
    let steps = match find path None [] m.body l with
      | None -> []
      | Some ({ s = A.FunctionDef _; _ }, fn :: _) ->
        (* "cannot infer one type for parameter x of f" *)
        let named = List.filter (function Local (_, _, n) -> has ("for parameter " ^ n ^ " of") | _ -> false) (params fn) in
        named ::
        if has "without returning" || has "result" then [ result fn; result fn @ params fn; function_names fn ]
        else [ params fn @ result fn; function_names fn ]
      | Some ({ s = A.ClassDef _; _ }, _) -> []
      | Some (s, fns) ->
        let es = W.own_exprs s in
        let given = match s.s with
          | A.Assign (ts, _) -> List.concat_map (targets path fns) ts
          | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> targets path fns t
          | A.With (items, _) -> List.concat_map (fun (w : A.withitem) -> List.concat_map (targets path fns) (Option.to_list w.optional_vars)) items
          | A.Return _ -> (match fns with fn :: _ -> result fn | [] -> [])
          | _ -> [] in
        let value = match s.s with
          | A.Assign (_, v) | A.AugAssign (_, _, v) | A.Return (Some v) | A.AnnAssign (_, _, Some v, _) -> Some v
          | _ -> None in
        let here = List.filter (fun (e : A.expr) -> at e.loc = at l) (List.concat_map sub es) in
        let deeper = here <> [] && (match (s.s, value) with
            | A.For _, _ -> true
            | _, Some v -> at v.loc <> at l && at s.sloc <> at l
            | _ -> false) in
        let local = reads path fns all here and whole_ = reads path fns all es in
        let fn_names = List.concat_map function_names (match fns with fn :: _ -> [ fn ] | [] -> []) in
        (* "the type of C.x is not known yet here (C.__init__ has parameters without hints ...)" *)
        (match fns with fn :: _ when has "no call before this use" -> [ params fn ] | _ -> [])
        @ (if deeper then [ local; given ] else [ given; local ])
        @ [ whole_; callees all here; callees all es; [ Ordinary ]; fn_names ] in
    let keep = match find path None [] m.body l with Some (_, fns) -> unhinted path fns | None -> fun _ -> true in
    let builtin = function Global (_, n) -> not (List.exists (fun (s : A.stmt) -> List.mem n (Hashtbl.fold (fun k () a -> k :: a) (W.assigned_names [ s ]) [])) m.body) | _ -> false in
    let clean ks = List.filter (fun k -> keep k && not (builtin k)) ks in
    let steps = if Hashtbl.length marked = 0 then List.filter (( <> ) [ Ordinary ]) steps else steps in
    List.exists (fun ks -> add (clean ks)) steps || everything ~for_:(Printf.sprintf "%d:%d: %s" l.line (l.col + 1) msg) path

(* The names a scope may leave unbound where its functions read them, or an except clause unbinds although
   they are assigned elsewhere too: only an Any is held unbound, and the checker takes the clause's name
   for a variable of its own. In the set from the start. *)
let start path =
  let rec nested (s : A.stmt) = match s.s with
    | A.FunctionDef f -> free f
    | A.ClassDef c -> List.concat_map nested c.cbody
    | _ -> List.concat_map lambdas (W.own_exprs s) @ List.concat_map (List.concat_map nested) (W.blocks s)
  and every (s : A.stmt) = match s.s with
    | A.FunctionDef f -> free f
    | A.ClassDef c -> List.concat_map every c.cbody
    | _ -> List.concat_map names_in (W.own_exprs s) @ List.concat_map (List.concat_map every) (W.blocks s)
  and free f =
    List.filter (fun n -> not (has_param f n || bound_in f n)) (List.concat_map every f.body)
  and lambdas e = List.concat_map (fun (e : A.expr) -> match e.desc with A.Lambda (_, b) -> names_in b | _ -> []) (sub e)
  and names_in e = List.filter_map (fun (e : A.expr) -> match e.desc with A.Name n -> Some n | _ -> None) (sub e) in
  match Hashtbl.find_opt trees path with
  | None -> false
  | Some (_, m) ->
    let scope key ~captured_too (body : A.stmt list) =
      let clauses = W.handler_names body and bound = W.assigned_names body in
      let inner = List.concat_map nested body in
      let plainly n = List.exists (fun (s : A.stmt) -> match s.s with
          | A.Assign (ts, _) -> List.exists (fun t -> List.mem n (W.target_names t)) ts
          | A.AnnAssign (t, _, Some _, _) -> List.mem n (W.target_names t)
          | A.FunctionDef f -> f.fname = n
          | A.ClassDef c -> c.cname = n
          | A.Import _ | A.ImportFrom _ -> true
          | _ -> false) body in
      Hashtbl.fold (fun n () acc -> if Hashtbl.mem bound n || List.mem n inner then key n :: acc else acc) clauses []
      @ (if captured_too then Hashtbl.fold (fun n () acc -> if List.mem n inner && not (plainly n) then key n :: acc else acc) bound [] else []) in
    let fns = List.filter (fun fn -> fn.path = path) (functions ()) in
    add (scope (fun n -> Global (path, n)) ~captured_too:false m.body
         @ List.concat_map (fun fn -> scope (fun n -> Local (path, at fn.sloc, n)) ~captured_too:true fn.f.body) fns)

(* The failures to deal with now: not those that others may be the cause of (no call was seen, since the
   statement with it failed), if there are others *)
let first failures =
  let starts p m = String.starts_with ~prefix:p m in
  let caused (_, _, m, _) = starts "the type of " m || starts "is never called" m || starts "local variable " m in
  match List.filter (fun f -> not (caused f)) failures with [] -> failures | fs -> fs

(* What the last run reached unseen (docs/design/dynamic-speed.md, 3): the parameters and fields any
   value may be given that way are Anys. Whether any was not. *)
let close () =
  if Hashtbl.length some = 0 then false else begin
    let all = functions () in
    let methods n = List.filter (fun fn -> fn.cls <> None && fn.f.fname = n) all in
    let given fns = List.concat_map params fns in
    Hashtbl.fold (fun r () acc ->
        (match r with
         | Read n | Called n -> add (given (methods n))   (* (a method read may be called) *)
         | Set n -> add [ Field n ]
         | Result_of n -> add (List.concat_map result (methods n))
         | Value n -> add (given (List.filter (fun fn -> fn.f.fname = n || (fn.f.fname = "__init__" && fn.cls = Some n)) all))
         | Everything -> Hashtbl.fold (fun p () a -> if Hashtbl.mem whole p then a else everything ~for_:"getattr() or setattr() of a name computed" p || a) some false)
        || acc) reached false
  end

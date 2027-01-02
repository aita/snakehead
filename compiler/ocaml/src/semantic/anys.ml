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
  | Ends of string * (int * int)  (** no Any: a function that gives a value on some paths and may reach its end, where it gives None *)
  | Display of string * (int * int)  (** a display's object, by the file as errors name it: made as dynamic code's *)

let names : (key, unit) Hashtbl.t = Hashtbl.create 64

(* What dynamic operations reached in the last run without the compiler seeing which: attributes read,
   set or called of an Any, functions made into Anys (their names) *)
type reach = Read of string | Set of string | Called of string | Value of string | Result_of of string
           | Any_read | Any_set   (* getattr(), setattr() of a name computed when the program runs *)
           | Class_asked   (* type(x) of an Any: what it gives may be called to make an object *)

(* Why a name is in the set, for the reports (Untyped): the error it was added for, with its file; that no call of
   its function is seen; that it may be unbound (start); what a dynamic operation reached; or that it takes the
   value of another name of the set *)
type cause = Stopped of string * A.loc * string | No_call_seen | Unbound | By of reach | Follows of key
let causes : (key, cause) Hashtbl.t = Hashtbl.create 64
let cause : cause ref = ref Unbound   (* of the names added now *)
let whole_for = ref ""   (* why every name is an Any (all_of_them) *)

(* the modules taken with exceptions, and those with every name an Any, by path *)
let some : (string, unit) Hashtbl.t = Hashtbl.create 4
let whole : (string, unit) Hashtbl.t = Hashtbl.create 4

(* The modules with the marker that are checked as ordinary ones: the name diagnostics give them, the path *)
let marked : (string, string) Hashtbl.t = Hashtbl.create 4

(* The modules' trees as Dynamic.module_ is given them, by path, with the name diagnostics give the
   module. *)
let trees : (string, string * A.module_) Hashtbl.t = Hashtbl.create 4

(* What the imports of the modules' tops bind, by the module's path and the name ("n", "a.b"): another module's
   definition, or a module (Front.load_program_once) *)
type bound = Name_of of string * string | Module of string
let bound : (string * string, bound) Hashtbl.t = Hashtbl.create 32

(* (each with the standard module whose code has the operation, by its C++ name; "" of the program's own) *)
let reached : (reach * string, unit) Hashtbl.t = Hashtbl.create 64
let origins : (string, unit) Hashtbl.t = Hashtbl.create 8
let origin : (unit -> string) ref = ref (fun () -> "")
(* Whether an operation of the code of [origin] may be given an object of the class, by its module's path and its name (Flow.may_reach).
   An operation of the program's on a name that is written there may be, whatever the object *)
let reaches : (origin:string -> computed:[ `Reads | `Stores ] option -> string -> string -> bool) ref = ref (fun ~origin:_ ~computed:_ _ _ -> true)
(* Whether a store by a name that is computed, of the code of [origin], may give the attribute to an object that may be anything to the program *)
let stored_so : (origin:string -> string -> bool) ref = ref (fun ~origin:_ _ -> true)
(* Whether what may be anything to the program may be an object of a class of the standard module, by its C++ name *)
let std_objects : (string -> bool) ref = ref (fun _ -> true)
let std_raised : (unit -> bool) ref = ref (fun () -> true)   (* (or of one of its exceptions, which a clause has caught) *)
(* Whether an object of the class may be in a place that holds anything, by the class's module's path and its name *)
let held_as_any : (string -> string -> bool) ref = ref (fun _ _ -> true)
let new_ : (reach * string) list ref = ref []   (* (those of the questions under way) *)
let reach ?by r =
  let k = (r, match by with Some o -> o | None -> !origin ()) in
  if not (Hashtbl.mem reached k) then (Hashtbl.replace reached k (); Hashtbl.replace origins (snd k) (); new_ := k :: !new_)
let from r = Hashtbl.fold (fun o () l -> if Hashtbl.mem reached (r, o) then o :: l else l) origins []
let is_reached r = from r <> []
let reaches_by ~origin r path cls = (origin = "" && r <> Any_read && r <> Any_set) || !reaches ~origin ~computed:(match r with Any_read -> Some `Reads | Any_set -> Some `Stores | _ -> None) path cls
(* ... an attribute of the class [cls] of the module at [path], by what [r] says *)
let reached_of r path cls = List.exists (fun origin -> reaches_by ~origin r path cls) (from r)

(* [f ()], a question about an expression that the program does not evaluate there: it reaches nothing *)
let unreached f =
  let before = !new_ in
  new_ := [];
  Fun.protect f ~finally:(fun () -> List.iter (Hashtbl.remove reached) !new_; new_ := before)

(* The expressions and statements that this load checked as an ordinary module has them (Check_tools.as_ordinary), by the file. An error
   in one after that, that its value would be copied into an Any or one of a later pass, makes it dynamic code's from the start
   (Display) before any name becomes an Any for it *)
let ordinary : (string, (A.loc, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 4
let note_ordinary file l =
  let ls = match Hashtbl.find_opt ordinary file with
    | Some ls -> ls
    | None -> let ls = Hashtbl.create 256 in Hashtbl.replace ordinary file ls; ls in
  Hashtbl.replace ls l ()
let ordinary_of file = match Hashtbl.find_opt ordinary file with Some ls -> Hashtbl.fold (fun l () acc -> l :: acc) ls [] | None -> []

(* What stopped the checker in the last run, in order: the file, the place, the text *)
(* ... and the name to blame, where the checker knows it: a parameter by its file and place, a field *)
type blamed = Param_at of string * A.loc | Attr of string
            | Result_at of string * A.loc | Name_at of string * string  (* of a module by its file: what typed code gets of it (Border) *)
let suspect : blamed option ref = ref None
(* (of a copy of a function for a constant, which the next load is without: Const_params, sets it) *)
let of_copy : (string -> A.loc -> string -> bool) ref = ref (fun _ _ _ -> false)
let cascade = "it depends on a statement that failed"
let failures : (string * A.loc * string * blamed option) list ref = ref []
(* A function whose hints have several forms (Infer), and whose body the checker rejects in the first: whether the
   next was taken for the error at a place, and whether any was in this run, whose other errors may be of that *)
let next_form : (file:string -> A.loc -> bool) ref = ref (fun ~file:_ _ -> false)
let forms_moved = ref false
exception Another_form
let fail file loc msg =
  if msg <> cascade && not !forms_moved then
  if not (List.exists (fun (f, l, _, _) -> f = file && l = loc) !failures) then failures := (file, loc, msg, !suspect) :: !failures;
  suspect := None

(* Whether an error in [file] can be dealt with there: a module with the marker *)
let ours file = Hashtbl.mem marked file || Hashtbl.fold (fun _ (d, _) acc -> acc || d = file) trees false

(* [f ()], a check whose error its caller catches, to check the same body in another way: no error in it adds names, and
   the place of the next is not of the module that this one was in *)
let trying = ref false
let tried f =
  let saved = !trying and file = !Syntax.Diag.file in
  trying := true;
  match Fun.protect ~finally:(fun () -> trying := saved) f with
  | r -> r
  | exception e -> suspect := None; Syntax.Diag.file := file; raise e

(* The standard modules that are typed code's in a module taken with exceptions (Syntax.Twins.by_module) until an error or an
   Any wants dynamic code's form: those that have it, in the whole program. They only grow, as the names do *)
let std_modules : (string, unit) Hashtbl.t = Hashtbl.create 4
(* ... those that this load of the program added, and what names one that is typed code's: the module's path and the place *)
let std_added : (string, unit) Hashtbl.t = Hashtbl.create 4
let std_uses : (string * (int * int), string) Hashtbl.t = Hashtbl.create 16

(* What a statement that failed would have given a type, in this run: locals by their ids, names of a module's
   top, fields, results by their instances. A statement that reads one fails with [cascade], which blames
   nothing: the next run knows more. *)
let lost_vars : (int, unit) Hashtbl.t = Hashtbl.create 16
let lost_names : (string, unit) Hashtbl.t = Hashtbl.create 16   (* "field:x", "global:x", "result:f(int)" *)
let lost k = Hashtbl.length lost_names > 0 && Hashtbl.mem lost_names k

let imports_asked_now = ref false   (* (imports_asked, below) *)
(* The run went on past failures, or reached what the set leaves out: the program is loaded anew *)
exception Widened
(* What this load of the program added to the set: an error that names one of them too is dealt with *)
let added : (key, unit) Hashtbl.t = Hashtbl.create 64
(* ... and whether the run went on with some of them: another of its errors may be of that *)
let went_on = ref false
let start_round () = Hashtbl.reset added; Hashtbl.reset std_added; Hashtbl.reset std_uses; went_on := false
let finish_run () =
  if !forms_moved then raise Another_form;
  went_on := Hashtbl.length added > 0;
  if !failures <> [] || !went_on || Hashtbl.length std_added > 0 then raise Widened
(* The typed form of a standard module's function (Twins): the load ends here, and the next has it. No name becomes an Any
   for want of it *)
let ask_typed_function m n =
  if not (Hashtbl.mem Twins.wanted (m, n)) then begin
    Twins.ask m n;
    imports_asked_now := true;
    raise Widened
  end
let start_run () = Hashtbl.reset ordinary; forms_moved := false; Hashtbl.reset lost_vars; Hashtbl.reset lost_names; suspect := None; failures := []; Hashtbl.reset reached; Hashtbl.reset origins; new_ := []


(* Whether something but a def, a class or an import gives the name [n] of a module's top a value *)
let variables : (string, A.module_ * (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 4
let variable path (m : A.module_) n =
  let names = match Hashtbl.find_opt variables path with
    | Some (m', names) when m' == m -> names
    | _ ->
      let names = Hashtbl.create 32 in
      let target (t : A.expr) = List.iter (fun n -> Hashtbl.replace names n ()) (W.target_names t) in
      let rec expr (e : A.expr) = (match e.desc with A.NamedExpr (t, _) -> target t | _ -> ()); List.iter expr (W.children e) in
      let rec stmt (s : A.stmt) =
        List.iter expr (W.own_exprs s);
        (match s.s with
         | A.Assign (ts, _) -> List.iter target ts
         | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target t
         | A.With (items, _) -> List.iter (fun (w : A.withitem) -> Option.iter target w.optional_vars) items
         | A.FunctionDef f -> List.iter (fun (n, _) -> Hashtbl.replace names n ()) (W.global_decls f.body); List.iter stmt f.body
         | A.ClassDef c -> List.iter stmt c.cbody
         | A.Match _ -> Hashtbl.iter (fun n () -> Hashtbl.replace names n ()) (W.assigned_names [ s ])
         | _ -> ());
        (match s.s with A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter (fun n -> Hashtbl.replace names n ()) h.hname) hs | _ -> ());
        List.iter (List.iter stmt) (W.blocks s) in
      List.iter stmt m.body;
      Hashtbl.replace variables path (m, names); names in
  Hashtbl.mem names n

(* What a function's body assigns, and names nonlocal and global, worked out once *)
let bound_names : (string * A.loc, A.funcdef * ((string, unit) Hashtbl.t * string list * string list)) Hashtbl.t = Hashtbl.create 64

(* Whether the set is still being looked for: such a run takes what the inference of the one before settled,
   whose types a larger set may make wrong. The run whose result counts starts from nothing. *)
let trial = ref false

(* Whether an error takes every name of its function at once: after many loads, so that there are no more of
   them than functions (Front.load_program) *)
let coarse = ref false

(* the modules whose names of [start] are in the set *)
let started : (string, unit) Hashtbl.t = Hashtbl.create 4
(* The names that [start] put there; and those that it leaves out, as they are typed in the program before (Front.go_on_from) *)
let from_start : (key, unit) Hashtbl.t = Hashtbl.create 4
let not_at_start : (key, unit) Hashtbl.t = Hashtbl.create 4

(* The places whose error is left: what every name an Any would do there is done there alone. A typed value made into an Any with no
   name left to be one (a standard module's or the compiler's own functions give it) is copied then, as where the whole program is Anys.
   By the error's text too: with another type there (a load that tries a name without its Any) it is another error *)
let left : (string * (int * int) * string, unit) Hashtbl.t = Hashtbl.create 4

(* The statements checked as where every name is an Any, no name of theirs being left to be one: an error there is about values that
   have types all the same, of hints, of standard modules and of what the compiler writes. An Any that goes to a name of one type is an error
   there too: that type may be a wrong guess, and the conversion a TypeError that CPython does not have. By the places of the statement and of
   the error; with the names that the error is about: while one of them is tried with a type again, the statement is checked as any other *)
let left_stmts : (string * (int * int), key list) Hashtbl.t = Hashtbl.create 4
let flow_of = ref (-1)   (* of how many trees find_flow knows the flow *)
let reset_names () = Hashtbl.reset left; Hashtbl.reset left_stmts; flow_of := -1; trial := false; coarse := false; Hashtbl.reset bound_names; List.iter Hashtbl.reset [ some; whole; started ]; List.iter Hashtbl.reset [ names; from_start; not_at_start ]; Hashtbl.reset causes; whole_for := ""; Hashtbl.reset trees; Hashtbl.reset bound; Hashtbl.reset reached; Hashtbl.reset origins; failures := []

(* A class that a type of a marked module names and that the module does not import (a parameter whose
   objects another module makes): imported for its types alone, by a name of ours, as `if TYPE_CHECKING:`
   does (Infer asks for it, and the program is loaded again). By the module's path. *)
let type_imports : (string, string * string) Hashtbl.t = Hashtbl.create 4
let imports_asked = imports_asked_now   (* (or something else that wants the program loaded again) *)
let type_name (m, c) = "_dyn_type_" ^ String.map (fun ch -> if ch = '.' then '_' else ch) m ^ "_" ^ c
let ask_import path from =
  if not (List.mem from (Hashtbl.find_all type_imports path)) then (Hashtbl.add type_imports path from; imports_asked := true)
(* Whether the hint [text] has the name [n] *)
let names_word n text =
  let len = String.length n in
  let word i = i >= 0 && i < String.length text && (match text.[i] with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) in
  let rec go i = i + len <= String.length text && ((String.sub text i len = n && not (word (i - 1)) && not (word (i + len))) || go (i + 1)) in
  go 0
(* A hint's text with the classes' own names in place of ours *)
let own_names path text =
  List.fold_left (fun text (m, c) ->
      let ours = type_name (m, c) in
      let n = String.length ours and out = Buffer.create (String.length text) in
      let word i = i < String.length text && (match text.[i] with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) in
      let rec go i =
        if i + n > String.length text then Buffer.add_string out (String.sub text i (String.length text - i))
        else if String.sub text i n = ours && not (word (i + n)) then (Buffer.add_string out c; go (i + n))
        else (Buffer.add_char out text.[i]; go (i + 1)) in
      go 0;
      Buffer.contents out) text (Hashtbl.find_all type_imports path)
let with_type_imports path (m : A.module_) : A.module_ =
  match List.sort compare (Hashtbl.find_all type_imports path) with
  | [] -> m
  | wanted ->
    let loc = { (match m.body with s :: _ -> s.sloc | [] -> A.no_loc) with line = 0; end_line = 0 } in
    let import m n asname = { A.s = A.ImportFrom (Some m, [ { A.aname = n; asname; alias_loc = loc } ], 0); sloc = loc } in
    let block = List.map (fun (m, c) -> import m c (Some (type_name (m, c)))) wanted in
    let added = [ import "typing" "TYPE_CHECKING" None; { A.s = A.If (A.mk (A.Name "TYPE_CHECKING") loc, block, []); sloc = loc } ] in
    (match m.body with
     | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> { body = doc :: added @ rest }
     | body -> { body = added @ body })

(* What was an Any at a time, to be so again: a run whose cause is mended adds none (Late_fields) *)
let kept () =
  let copy t = Hashtbl.copy t and back t old = Hashtbl.reset t; Hashtbl.iter (Hashtbl.replace t) old in
  let ns = copy names and cs = copy causes in
  fun () -> back names ns; back causes cs; Hashtbl.reset added

(* The fields of tuples that an operation on an Any reads, in a program that asks which object a value is: each read makes another tuple of a typed
   one. Found by a load (Front.dynamic_copies), for the next *)
let remade : (string, unit) Hashtbl.t = Hashtbl.create 4
let reset () = reset_names (); Hashtbl.reset remade; Hashtbl.reset type_imports; Twins.reset (); List.iter Hashtbl.reset [ std_modules; std_added ]; Hashtbl.reset std_uses; imports_asked := false

let at (l : A.loc) = (l.line, l.col)
let is_display file l = Hashtbl.length names > 0 && Hashtbl.mem names (Display (file, at l))
let is_left file l msg = Hashtbl.length left > 0 && Hashtbl.mem left (file, at (A.written_there l), msg)
let is path k = Hashtbl.mem whole path || Hashtbl.mem names k

(* The attributes that the trees assign or declare: another's name (a method's, a module's) is no field *)
let fields : (int * (string, unit) Hashtbl.t) ref = ref (-1, Hashtbl.create 1)
let is_field x =
  let n = Hashtbl.fold (fun _ (_, (m : A.module_)) n -> n + List.length m.body) trees (Hashtbl.length trees) in
  if fst !fields <> n then begin
    let found = Hashtbl.create 64 in
    let rec target (t : A.expr) = match t.desc with
      | A.Attribute (_, x) -> Hashtbl.replace found x ()
      | A.Tuple xs | A.List xs -> List.iter target xs
      | A.Starred t -> target t
      | _ -> () in
    let rec stmt in_class (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) -> List.iter target ts
       | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target t
       | A.With (items, _) -> List.iter (fun (w : A.withitem) -> Option.iter target w.optional_vars) items
       | A.FunctionDef f -> List.iter (stmt false) f.body
       | A.ClassDef c -> List.iter (stmt true) c.cbody
       | _ -> ());
      if in_class then (match s.s with
          | A.Assign (ts, _) -> List.iter (fun t -> List.iter (fun n -> Hashtbl.replace found n ()) (W.target_names t)) ts
          | A.AnnAssign (t, _, _, _) -> List.iter (fun n -> Hashtbl.replace found n ()) (W.target_names t)
          | _ -> ());
      List.iter (List.iter (stmt in_class)) (W.blocks s) in
    Hashtbl.iter (fun _ (_, (m : A.module_)) -> List.iter (stmt false) m.body) trees;
    fields := (n, found)
  end;
  Hashtbl.mem (snd !fields) x

(* The functions of the trees *)
type fn = { path : string; f : A.funcdef; sloc : A.loc; cls : string option }

let known_functions : (A.module_ list * fn list) ref = ref ([], [])   (* of which trees *)
let functions () =
  let now = Hashtbl.fold (fun _ (_, m) acc -> m :: acc) trees [] in
  if List.compare_lengths now (fst !known_functions) = 0 && List.for_all2 ( == ) now (fst !known_functions) then snd !known_functions else
  let out = ref [] in
  Hashtbl.iter (fun path (_, (m : A.module_)) ->
      let rec stmt cls (s : A.stmt) =
        match s.s with
        | A.FunctionDef f -> out := { path; f; sloc = s.sloc; cls } :: !out; List.iter (stmt None) f.body
        | A.ClassDef c -> List.iter (stmt (Some c.cname)) c.cbody
        | _ -> List.iter (List.iter (stmt cls)) (W.blocks s) in
      List.iter (stmt None) m.body) trees;
  known_functions := (now, !out);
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
  | Ends (_, (l, _)) -> Printf.sprintf "no name: the function at line %d gives None at its end" l
  | Field n -> "." ^ n
  | Display (_, (l, c)) -> Printf.sprintf "the display at %d:%d" l c

(* While a run goes on (in_run): the keys the last step was about, and whether only new ones count *)
let running = ref false
let fresh_only = ref false
let step : key list ref = ref []

(* For [why]: the error that names are added for, told with the first of them, and those added *)
let because = ref ""
let put_now : key list ref = ref []

(* The names that stay lists or tuples (of Anys) in the set, by their hints (Bare_hints): what is given their
   value need be no Any *)
let keeps_kind : (key -> bool) ref = ref (fun _ -> false)

(* The names that a name's value goes to as it is (flow, below) *)
let goes_to : (key -> key list) ref = ref (fun _ -> [])

(* The flow of types (Flow; docs/design/flow-types.md, 4). When the set is settled, the names of it for which
   the solver has a type are tried without their Any, in a load of their own ([upgrading]): nothing is added in
   it. An error there is for the names tried that it is about ([flow_blamed], by flow_blame of involved), which
   are Anys again in the next try; one that is about none of them, or a name that would be new in the set, ends
   the trying ([flow_failed]). *)
let flow_live : (key -> bool) ref = ref (fun _ -> false)
let flow_blame : (key list list -> key list) ref = ref (fun _ -> [])
(* (whether the type tried is one that a call from dynamic code converts to exactly: a built-in type, a class, None) *)
(* (whether the solver has no one type for the name: it may be an Any by what the inference finds, and is not in the set then) *)
let flow_untyped : (key -> bool) ref = ref (fun _ -> false)
let flow_operand : (key -> string -> bool) ref = ref (fun _ _ -> false)   (* (whether the solver gives the parameter of the operator's method a hint) *)
let flow_plain : (key -> bool) ref = ref (fun _ -> false)
let upgrading = ref false
let stmt_left file l = Hashtbl.length left_stmts > 0 && match Hashtbl.find_opt left_stmts (file, at (A.written_there l)) with
    | Some names -> not (!upgrading && List.exists (fun k -> !flow_live k) names)
    | None -> false
(* The parameters whose default no call of the program takes and whose hint it does not fit (`x=0` of an x that every call
   gives a float): by the module's C++ name and the place. They are written without it, so a call that would take it is
   an error where it is checked, and the names go back to Anys *)
let unused_defaults : (string * Syntax.Ast.loc, unit) Hashtbl.t = Hashtbl.create 16
(* (the solver comes first: its hints are there from the first load, and names are added beside them) *)
let flow_first = ref false
(* (the names that an Any reached beside their hint: without it in the next load, and tried again at the end) *)
let flow_postponed : key list ref = ref []
let flow_blamed : key list ref = ref []
let flow_failed = ref false
(* While the names an error is about are only asked for: they are gathered here, and none is added *)
let asked : key list list ref option ref = ref None

(* Adds the keys not in the set yet, and the names that they are the values of; whether there were any,
   or some were new in this load *)
let hints_too = ref false   (* (every step of the error about [ks] has been gone through, and gave nothing new) *)
let rec add ks =
  match !asked with Some acc -> acc := !acc @ [ ks ]; false | None ->
  if not (!upgrading || !flow_first) then add_ ks
  else match !cause with
    | Unbound | Follows _ -> add_ ks
    | c when not !upgrading ->
      (* (a name with the solver's hint is not added: it loses the hint in the next load, where its type is one
         that the cause does not go with) *)
      let mine, others = List.partition (fun k -> !flow_live k) ks in
      (match c with
       (* (an error: the names of the step that have no hint of the solver's are Anys, as ever; a step of none but
          names with one is theirs, and they lose it) *)
       | Stopped _ -> (others <> [] && add_ others) || (mine <> [] && (others = [] || !hints_too) && (flow_postponed := mine @ !flow_postponed; true))
       | No_call_seen | By (Read _ | Called _ | Value _) -> flow_postponed := List.filter (fun k -> not (!flow_plain k)) mine @ !flow_postponed; add_ others
       | _ -> flow_postponed := mine @ !flow_postponed; add_ others)
    | c ->
      let mine, others = List.partition (fun k -> !flow_live k) (List.filter (fun k -> not (Hashtbl.mem names k)) ks) in
      (match c with
       (* (no call seen, a dynamic operation that reaches a method by its name: the solver saw those calls, and
          the call converts its arguments, where the type is one that it converts to exactly. So with a function that is a
          value in an Any: what calls it there is among them, or its parameters would hold anything) *)
       | No_call_seen | By (Read _ | Called _ | Value _) -> flow_blamed := List.filter (fun k -> not (!flow_plain k)) mine @ !flow_blamed
       | _ -> flow_blamed := mine @ !flow_blamed);
      if others <> [] then flow_failed := true;
      if why && (mine <> [] || others <> []) then
        prerr_endline (Printf.sprintf "flow: %s: %s%s" (match c with
            | No_call_seen -> "no call seen" | By (Read n) -> "read as ." ^ n | By (Called n) -> "called as ." ^ n | By (Set n) -> "set as ." ^ n
            | By (Value n) -> n ^ " is a value in an Any" | By (Result_of n) -> "the result of ." ^ n | By _ -> "a name that is computed"
            | Stopped (_, _, m) -> m | Unbound | Follows _ -> "")
            (String.concat ", " (List.map text mine)) (if others = [] then "" else "; new: " ^ String.concat ", " (List.map text others)));
      false
and add_ ks =
  let fresh = List.sort_uniq compare (List.filter (fun k -> not (Hashtbl.mem names k)) ks) in
  let rec put cause k =
    if not (Hashtbl.mem names k) then begin
      Hashtbl.replace causes k cause;
      if why then put_now := k :: !put_now;
      Hashtbl.replace names k (); Hashtbl.replace added k ();
      if not (!keeps_kind k) then List.iter (put (Follows k)) (!goes_to k)
    end in
  let put_now_before = !put_now in
  List.iter (put !cause) fresh;
  if why && !put_now != put_now_before then begin
    if !because <> "" then prerr_endline !because;
    because := "";
    prerr_endline ("  Anys: " ^ String.concat ", " (List.rev_map text !put_now));
    put_now := []
  end;
  step := ks;
  if !fresh_only then fresh <> [] else List.exists (Hashtbl.mem added) ks

(* -- from an error's place to names ------------------------------------------------ *)

let holds (l : A.loc) (s : A.stmt) = at l >= at s.sloc && (A.constant_copy l = A.constant_copy s.sloc || (match s.s with A.FunctionDef _ -> false | _ -> A.constant_copy s.sloc = 0))
                                      && (l.line, l.col) <= (s.sloc.end_line, s.sloc.end_col)

(* The innermost statement of [body] that holds [l], and the functions around it, the innermost first *)
let rec find path cls fns (body : A.stmt list) l =
  (* (a function that the compiler makes of an expression, a lambda of Dynamic.starred_lambdas, stands before the statement, in whose
     place it is: of what is there only its body is its own) *)
  let holds l (s : A.stmt) = holds l s && match s.s with
    | A.FunctionDef f when String.starts_with ~prefix:"_snk_lambda_" f.fname -> at l = at s.sloc || List.exists (fun (b : A.stmt) -> holds l b && at l >= at b.sloc) f.body
    | _ -> true in
  (* (the last to start: a function's place holds that of its decorators, which are applied in statements after it) *)
  match List.fold_left (fun last (s : A.stmt) -> if not (holds l s) then last else match last with
      | Some (t : A.stmt) when at t.sloc >= at s.sloc -> last
      | _ -> Some s) None body with
  | None -> None
  | Some s ->
    let inner = match s.s with
      | A.FunctionDef f ->
        let fn = { path; f; sloc = s.sloc; cls } in
        (match find path None (fn :: fns) f.body l with None -> Some (s, fn :: fns) | r -> r)
      | A.ClassDef c -> find path (Some c.cname) fns c.cbody l
      | _ -> List.fold_left (fun r b -> match r with None -> find path cls fns b l | r -> r) None (W.blocks s) in
    match inner with None -> Some (s, fns) | r -> r

let names_of (f : A.funcdef) =
  let key = (f.fname, match f.body with s :: _ -> s.sloc | [] -> A.no_loc) in
  match List.find_opt (fun (g, _) -> g == f) (Hashtbl.find_all bound_names key) with
  | Some (_, names) -> names
  | None ->
    let names = (W.assigned_names f.body, W.nonlocal_names f.body, List.map fst (W.global_decls f.body)) in
    Hashtbl.add bound_names key (f, names); names
let bound_in (f : A.funcdef) n = let assigned, nonlocal, _ = names_of f in Hashtbl.mem assigned n && not (List.mem n nonlocal)
let global_in (f : A.funcdef) n = let _, _, globals = names_of f in List.mem n globals
let has_param (f : A.funcdef) n =
  let a = f.fargs in
  List.exists (fun (x : A.arg) -> x.name = n) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)

(* The variable a name of a module's top is: of the module that defines it *)
let global path n = match Hashtbl.find_opt bound (path, n) with
  | Some (Name_of (p, x)) when Hashtbl.mem trees p -> Global (p, x)
  | _ -> Global (path, n)

(* A name read or bound in the functions [fns]: whose it is *)
let rec name_key path fns n =
  match fns with
  | [] -> global path n
  | fn :: outer ->
    if has_param fn.f n || (bound_in fn.f n && not (global_in fn.f n)) then Local (path, at fn.sloc, n)
    else name_key path outer n

(* `e.x`: a variable of the module that e names, or a field *)
let attribute path fns (e : A.expr) x =
  let module_of n = match Hashtbl.find_opt bound (path, n) with
    | Some (Module p) when Hashtbl.mem trees p -> Some p
    | _ -> None in
  match W.dotted_name e with
  | Some d when (match name_key path fns (List.hd (String.split_on_char '.' d)) with Local _ -> false | _ -> true) -> (
    match module_of d with Some p -> global p x | None -> Field x)
  | _ -> Field x

(* the names a target gives a value: a local, a field; of `x[i] = v`, x *)
let rec targets path fns (t : A.expr) =
  match t.desc with
  | A.Name n -> [ name_key path fns n ]
  | A.Attribute (e, x) -> [ attribute path fns e x ]
  | A.Tuple xs | A.List xs -> List.concat_map (targets path fns) xs
  | A.Starred x | A.Subscript (x, _) -> targets path fns x
  | _ -> []

let rec sub (e : A.expr) = e :: List.concat_map sub (W.children e)

(* The flow of values between names, from the trees alone: `x = y`, `return y`, `x = f(y)` of a function of a
   module's top. An Any there makes the other an Any in any case, one step of a run each; a chain of them is
   followed at once. (Not of a name that an isinstance() of its function may narrow.) *)
let flow : (key, key) Hashtbl.t = Hashtbl.create 64

(* Whether a body yields, its nested functions left out *)
let rec yields (body : A.stmt list) =
  List.exists (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef _ | A.ClassDef _ -> false
      | _ ->
        List.exists (fun e -> List.exists (fun (e : A.expr) -> match e.desc with A.Yield _ | A.YieldFrom _ -> true | _ -> false) (sub e)) (W.own_exprs s)
        || List.exists yields (W.blocks s)) body

(* The names that have a hint, which stays: a field, where each class that assigns one of that name has it *)
let hinted : (key, unit) Hashtbl.t = Hashtbl.create 16
let bare_fields () =
  let bare = Hashtbl.create 16 in
  let rec walk (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let given = Hashtbl.create 8 and with_hint = Hashtbl.create 8 in
      let field (t : A.expr) into = match t.desc with A.Attribute ({ desc = A.Name _; _ }, x) -> Hashtbl.replace into x () | _ -> () in
      let rec of_method (s : A.stmt) =
        (match s.s with
         | A.AnnAssign (t, _, _, _) -> field t with_hint; List.iter (fun n -> Hashtbl.replace with_hint n ()) (W.target_names t)
         | A.Assign (ts, _) -> List.iter (fun t -> List.iter (fun e -> field e given) (sub t)) ts
         | A.For (t, _, _, _) | A.AugAssign (t, _, _) -> List.iter (fun e -> field e given) (sub t)
         | A.With (items, _) -> List.iter (fun (w : A.withitem) -> Option.iter (fun t -> List.iter (fun e -> field e given) (sub t)) w.optional_vars) items
         | A.FunctionDef f -> List.iter of_method f.body
         | _ -> ());
        List.iter (List.iter of_method) (W.blocks s) in
      List.iter of_method c.cbody;
      Hashtbl.iter (fun x () -> if not (Hashtbl.mem with_hint x) then Hashtbl.replace bare x ()) given
    | _ -> List.iter (List.iter walk) (W.blocks s) in
  Hashtbl.iter (fun _ (_, (m : A.module_)) -> List.iter walk m.body) trees;
  bare

let find_flow () =
  Hashtbl.reset flow;
  flow_of := Hashtbl.length trees;
  let all = functions () in
  let tops : (string * string, fn) Hashtbl.t = Hashtbl.create 16 in
  List.iter (fun fn -> if fn.cls = None then
                match Hashtbl.find_opt trees fn.path with
                | Some (_, m) when List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> f == fn.f | _ -> false) m.body ->
                  Hashtbl.replace tops (fn.path, fn.f.fname) fn
                | _ -> ()) all;
  Hashtbl.reset hinted;
  let edge a b = if a <> b && not (Hashtbl.mem hinted b) && not (List.mem b (Hashtbl.find_all flow a)) then Hashtbl.add flow a b in
  let rec hints path cls fns (s : A.stmt) = match s.s with
    | A.AnnAssign (t, _, _, _) -> List.iter (fun k -> Hashtbl.replace hinted k ()) (targets path fns t @ (if cls then List.map (fun n -> Field n) (W.target_names t) else []))
    | A.FunctionDef f ->
      let a = f.fargs in
      List.iter (fun (x : A.arg) -> if x.annotation <> None then Hashtbl.replace hinted (Local (path, at s.sloc, x.name)) ())
        (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
      List.iter (hints path false ({ path; f; sloc = s.sloc; cls = None } :: fns)) f.body
    | A.ClassDef c -> List.iter (hints path true fns) c.cbody
    | _ -> List.iter (List.iter (hints path cls fns)) (W.blocks s) in
  Hashtbl.iter (fun path (_, (m : A.module_)) -> List.iter (hints path false []) m.body) trees;
  Hashtbl.iter (fun path (_, (m : A.module_)) ->
      let rec scope cls fns narrowed (body : A.stmt list) =
        let callee (f : A.expr) = match f.desc with
          | A.Name n -> (match name_key path fns n with Global (p, x) -> Hashtbl.find_opt tops (p, x) | _ -> None)
          | _ -> None in
        (* the names whose values an expression may give as they are *)
        let rec from (e : A.expr) = match e.desc with
          | A.Name n when not (Hashtbl.mem narrowed n) -> [ name_key path fns n ]
          | A.Attribute (x, a) when (match x.desc with A.Name n -> not (Hashtbl.mem narrowed n) | _ -> true) -> [ attribute path fns x a ]
          | A.IfExp (_, a, b) -> from a @ from b
          | A.Call (f, _, _) -> (match callee f with Some fn when fn.f.returns = None && not fn.f.is_async -> result fn | _ -> [])
          | _ -> [] in
        let rec calls (e : A.expr) =
          (match e.desc with
           | A.Call (f, args, _) -> (
             match callee f with
             | Some fn ->
               let ps = fn.f.fargs.posonlyargs @ fn.f.fargs.args in
               List.iteri (fun i a -> match List.nth_opt ps i with
                   | Some (p : A.arg) when p.annotation = None -> List.iter (fun k -> edge k (Local (fn.path, at fn.sloc, p.name))) (from a)
                   | _ -> ()) (if List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args then [] else args)
             | None -> ())
           | _ -> ());
          match e.desc with A.Lambda _ -> () | _ -> List.iter calls (W.children e) in
        let rec stmt (s : A.stmt) =
          match s.s with
          | A.FunctionDef f ->
            let fn = { path; f; sloc = s.sloc; cls } in
            let own : (string, unit) Hashtbl.t = Hashtbl.copy narrowed in
            let rec tests (e : A.expr) =
              (match e.desc with
               | A.Call ({ desc = A.Name "isinstance"; _ }, a :: _, _) -> List.iter (fun (x : A.expr) -> match x.desc with A.Name n -> Hashtbl.replace own n () | _ -> ()) (sub a)
               | A.Compare (a, _, bs) when List.exists (fun (b : A.expr) -> b.desc = A.Constant A.None_) bs ->
                 List.iter (fun (x : A.expr) -> match x.desc with A.Name n -> Hashtbl.replace own n () | _ -> ()) (sub a)
               | _ -> ());
              List.iter tests (W.children e) in
            let rec each (s : A.stmt) = List.iter tests (W.own_exprs s); List.iter (List.iter each) (W.blocks s) in
            List.iter each f.body;
            scope None (fn :: fns) own f.body
          | A.ClassDef c -> scope (Some c.cname) fns narrowed c.cbody
          | _ ->
            List.iter calls (W.own_exprs s);
            (match s.s with
             | A.Assign (ts, v) ->
               let vs = from v in
               List.iter (fun (t : A.expr) -> match t.desc with
                   | A.Name _ | A.Attribute _ -> List.iter (fun k -> List.iter (edge k) (targets path fns t)) vs
                   | _ -> ()) ts
             | A.Return (Some v) -> (
               match fns with
               | fn :: _ when not (yields fn.f.body) -> List.iter (fun k -> List.iter (edge k) (result fn)) (from v)
               | _ -> ())
             | _ -> ());
            List.iter (List.iter stmt) (W.blocks s) in
        List.iter stmt body in
      scope None [] (Hashtbl.create 1) m.body) trees

(* The trees changed by [f], given a module's path *)
let map_trees f =
  Hashtbl.filter_map_inplace (fun path (d, m) -> Some (d, f path m)) trees;
  flow_of := -1

let up_to_date () = if !flow_of <> Hashtbl.length trees then find_flow ()
let () = goes_to := (fun k -> up_to_date (); Hashtbl.find_all flow k)
let has_hint k = up_to_date (); Hashtbl.mem hinted k && (match k with Field x -> not (Hashtbl.mem (bare_fields ()) x) | _ -> true)


(* what an expression reads: names, fields; the functions it names, called or as values *)
let reads ?within path fns all es =
  (* (a comprehension's own names are no names of the program's) *)
  let own = List.concat_map (fun (e : A.expr) -> match e.desc with
      | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) -> List.concat_map (fun (g : A.comprehension) -> W.target_names g.target) gs
      | A.Lambda (a, _) -> List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)
      | _ -> []) (List.concat_map sub (Option.value within ~default:es)) in
  List.concat_map (fun (e : A.expr) -> match e.desc with
      | A.Name n when List.mem n own -> []
      | A.Name n when n <> "self" ->
        [ name_key path fns n ]
      | A.Attribute (e, x) when not (List.exists (fun fn -> fn.f.fname = x && fn.cls <> None) all) -> [ attribute path fns e x ]
      | _ -> []) (List.concat_map sub es)

(* [only_results]: what a call gives, before what it is given: the error is about a value, and one about an argument
   says which parameter it goes to *)
let callees ?(only_results = false) all es =
  let called = List.filter_map (fun (e : A.expr) -> match e.desc with
      | A.Name n | A.Attribute (_, n) -> Some n
      | _ -> None) (List.concat_map sub es) in
  let named n = List.filter (fun fn -> fn.f.fname = n || (n <> "__init__" && fn.f.fname = "__init__" && fn.cls = Some n)) all in
  List.concat_map (fun n -> List.concat_map (fun fn -> result fn @ (if only_results then [] else params fn)) (named n)) (List.sort_uniq compare called)

(* The displays in [es], those inside others left out: where a value's identity asks for an object, it is one from
   the start. [inner]: those inside too, and the calls that make a set or a dict as one does *)
let displays ?(inner = false) file es =
  let rec outer (e : A.expr) =
    let below () = List.concat_map outer (W.children e) in
    match e.desc with
    | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.ListComp _ | A.SetComp _ | A.DictComp _ ->
      Display (file, at (A.written_there e.loc)) :: (if inner then below () else [])
    | A.Call ({ desc = A.Name ("set" | "dict" | "frozenset"); _ }, _, _) when inner -> Display (file, at (A.written_there e.loc)) :: below ()
    | _ -> below () in
  List.concat_map outer es

(* The functions around [fns] in the program: those they name, those that name it and those of its class, then theirs *)
let around all fns =
  let named = Hashtbl.create 64 in
  let mentions f = match Hashtbl.find_opt named f.f.fname with
    | Some (g, ns) when g == f.f -> ns
    | _ ->
      let rec exprs (s : A.stmt) = W.own_exprs s @ List.concat_map (List.concat_map exprs) (W.blocks s) @ (match s.s with A.FunctionDef g -> List.concat_map exprs g.body | _ -> []) in
      let ns = Hashtbl.create 16 in
      List.iter (fun (e : A.expr) -> match e.desc with A.Name n | A.Attribute (_, n) -> Hashtbl.replace ns n () | _ -> ()) (List.concat_map sub (List.concat_map exprs f.f.body));
      Hashtbl.replace named f.f.fname (f.f, ns); ns in
  let names f g = Hashtbl.mem (mentions f) (match g.cls with Some c when g.f.fname = "__init__" -> c | _ -> g.f.fname) in
  let near f g = (f.path = g.path && f.cls <> None && f.cls = g.cls) || names f g || names g f in
  let rec grow seen last () =
    let next = List.filter (fun g -> not (List.exists (fun f -> f.f == g.f) seen) && List.exists (fun f -> near f g) last) all in
    if next = [] then Seq.Nil else Seq.Cons (next, grow (next @ seen) next) in
  grow fns fns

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

let everything path = Hashtbl.replace whole path ()

(* The names that hold the list, set, dict or tuple that the expression at a place of a file gives, and the display that makes it, as
   the flow of types has them (Flow.holders): one of them is made an Any where a typed one would be copied to become an Any *)
let holders : (string -> A.loc -> key list) ref = ref (fun _ _ -> [])

(* Gives a name in the statement at a place of a file the hint back that was dropped (Dropped_hints.back_at): tried before more names than the error's are Anys *)
let hint_back : (string -> A.loc -> bool) ref = ref (fun _ _ -> false)

(* ... of all the program's modules taken with exceptions: what they share must be the same in each *)
let all_of_them for_ =
  if why then prerr_endline ("every name an Any, for: " ^ for_);
  if !whole_for = "" then whole_for := for_;
  Hashtbl.iter (fun path () -> everything path) some; true

(* Dynamic code's form of the standard module [m], from the next load on: whether this load found that. (A load that tries
   names without their Any adds nothing: it is not taken.) *)
let std_other ~for_ path pos m =
  if !upgrading then (if not (Hashtbl.mem std_modules m) then flow_failed := true; false)
  else Hashtbl.mem std_added m || (not (Hashtbl.mem std_modules m) && begin
      Hashtbl.replace std_added m (); Hashtbl.replace std_modules m ();
      if why then prerr_endline (Printf.sprintf "%s:%d:%d: dynamic code's %s, for: %s" path (fst pos) (snd pos + 1) m for_);
      true
    end)

(* The places of what the statement [s] says before the statements in it *)
let head (s : A.stmt) =
  let blocks = match s.s with A.FunctionDef f -> [ f.body ] | A.ClassDef c -> [ c.cbody ] | _ -> W.blocks s in
  (at s.sloc, match List.concat blocks with (x : A.stmt) :: _ -> at x.sloc | [] -> (s.sloc.end_line, s.sloc.end_col))

(* The words of a message, for the names of classes in it *)
let words msg = String.split_on_char ' ' (String.map (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' as c -> c | _ -> ' ') msg)
let std_classes = [ ("collections", [ "deque"; "defaultdict"; "Counter"; "OrderedDict"; "ChainMap" ]); ("re", [ "Pattern"; "Match" ]) ]

(* An error in a statement that names a standard module's function or class, or whose text names such a class: the other
   form of the module, before any name is an Any. [every]: that of all the program names, for an error that nothing else is left for *)
let std_error ?(every = false) path (m : A.module_) (l : A.loc) msg =
  if !asked <> None || !upgrading || Hashtbl.length std_uses = 0 then false
  else begin
    let other p = Hashtbl.fold (fun ((path, pos) as k) md any -> (p k md && std_other ~for_:msg path pos md) || any) std_uses false in
    if every then other (fun _ _ -> true)
    else
      (match find path None [] m.body (A.written_there l) with
       | None -> false
       | Some (s, _) -> let from, until = head s in other (fun (p, pos) _ -> p = path && pos >= from && pos < until))
      || (let said = lazy (words msg) in
          other (fun _ md -> match List.assoc_opt md std_classes with
              | Some cs -> List.exists (fun c -> List.mem c (Lazy.force said)) cs
              | None -> false))
  end

(* The error at [l] in [file], of text [msg], stopped the checker: names are added to the set, the first of
   these steps that has any new: what the statement gives a value; what the expression at the place reads;
   what the statement reads; the results and parameters of the functions it names; every name of the
   function; the module's. An error deeper in the statement is about an operand: those come first. False
   where the place is of no module of the second kind. *)
let paths_of file = Hashtbl.fold (fun path (d, _) l -> if d = file then path :: l else l) trees []

let rec widen (file, (l : A.loc), (msg : string), blamed) =
  cause := Stopped (file, A.written l, msg);
  let of_blamed = match blamed with
    | None -> []
    | Some (Attr f) -> [ Field f ]
    | Some (Result_at (file, l)) -> List.map (fun path -> Result (path, at l)) (paths_of file)
    | Some (Name_at (file, n)) -> List.map (fun path -> Global (path, n)) (paths_of file)
    | Some (Param_at (file, l)) ->
      List.filter_map (fun fn -> match Hashtbl.find_opt trees fn.path with
          | Some (d, _) when d = file ->
            let a = fn.f.fargs in
            Option.map (fun (x : A.arg) -> Local (fn.path, at fn.sloc, x.name))
              (List.find_opt (fun (x : A.arg) -> at x.aloc = at l) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg))
          | _ -> None) (functions ()) in
  let inside (o : A.loc) = at o <= at l && at l <= (o.end_line, o.end_col) in
  let checked_so = if !upgrading then [] else
      List.filter (fun k -> not (Hashtbl.mem names k))
        (List.sort_uniq compare (List.filter_map (fun (o : A.loc) -> if A.constant_copy o = A.constant_copy l && inside o then Some (Display (file, at (A.written_there o))) else None) (ordinary_of file))) in
  (checked_so <> [] && add checked_so) || add of_blamed || widen_at (file, l, msg)

and no_result = "cannot infer the result of "
and widen_at (file, (l : A.loc), (msg : string)) =
  match Hashtbl.fold (fun path (d, m) acc -> if d = file then Some (path, m) else acc) trees None with
  | None -> false   (* an ordinary module's *)
  | Some (path, _) when Hashtbl.mem whole path -> false
  | Some (path, m) when std_error path m l msg -> true
  | Some (path, m) ->
    let all = functions () in
    let l = A.written_there l in
    let has sub_ = let n = String.length sub_ in
      let rec go i = i + n <= String.length msg && (String.sub msg i n = sub_ || go (i + 1)) in go 0 in
    let function_names fn =
      params fn @ result fn
      @ List.filter_map (fun n -> if has_param fn.f n then None else Some (Local (fn.path, at fn.sloc, n)))
        (Hashtbl.fold (fun n () acc -> n :: acc) (W.assigned_names fn.f.body) []) in
    (* an error at a default is about its parameter (the statement there may be one that makes the default: Def_defaults) *)
    let of_default = List.concat_map (fun fn ->
        if fn.path <> path then [] else
          let a = fn.f.fargs in
          let ps = a.posonlyargs @ a.args in
          let skip = List.length ps - List.length a.defaults in
          let own = List.mapi (fun i d -> (List.nth ps (i + skip), Some d)) a.defaults @ List.combine a.kwonlyargs a.kw_defaults in
          List.filter_map (fun ((p : A.arg), d) -> match d with
              | Some (d : A.expr) when at d.loc = at l && p.annotation = None -> Some (Local (path, at fn.sloc, p.name))
              | _ -> None) own) all in
    (* (the functions that the text names, by how the inference writes one: ?fn:MODULE.NAME) *)
    let of_text = List.concat_map (fun w -> match String.rindex_opt w '.' with
        | Some i when String.starts_with ~prefix:"?fn:" w ->
          let n = String.sub w (i + 1) (String.length w - i - 1) in
          List.concat_map (fun fn -> if fn.f.fname = n then params fn @ result fn else []) all
        | Some _ when has ".<locals>." ->   (* (type[f.<locals>.C]: of the function f) *)
          let parts = List.filter (( <> ) "") (String.split_on_char '.' (String.map (function '[' | ']' -> '.' | c -> c) w)) in
          List.concat_map (fun fn -> if List.mem fn.f.fname parts then function_names fn else []) (if List.mem "<locals>" parts then all else [])
        | _ -> []) (List.sort_uniq compare (String.split_on_char ' ' msg)) in
    let steps = of_default :: of_text :: match find path None [] m.body l with
      (* "cannot infer the result of f", which has no place *)
      | None when at l = at A.no_loc && String.starts_with ~prefix:no_result msg ->
        let after = String.length no_result in
        let name = match String.index_from_opt msg after ':' with Some i -> String.sub msg after (i - after) | None -> "" in
        let name = match String.rindex_opt name '.' with Some i -> String.sub name (i + 1) (String.length name - i - 1) | None -> name in
        let named = List.filter (fun fn -> fn.f.fname = name) all in
        [ List.concat_map result named; List.concat_map function_names named ]
      | None -> []
      | Some ({ s = A.FunctionDef _; _ }, fn :: _) ->
        (* "cannot infer one type for parameter x of f" *)
        let named = List.filter (function Local (_, _, n) -> has ("for parameter " ^ n ^ " of") | _ -> false) (params fn) in
        (if has "can reach its end without returning" && fn.f.returns = None then [ Ends (fn.path, at fn.sloc) ] else []) :: named ::
        if has "without returning" || has "result" then [ result fn; result fn @ params fn; function_names fn ]
        else
          (* "m overrides C.m with a different signature": then C's own *)
          let overridden = List.filter (fun g -> match g.cls with
              | Some c -> g.f.fname = fn.f.fname && has (" overrides " ^ c ^ "." ^ g.f.fname ^ " with a different signature")
              | None -> false) all in
          [ params fn @ result fn; List.concat_map (fun g -> params g @ result g) overridden; function_names fn;
            (* (the methods of its name: one of the classes around it gives the type) *)
            (if fn.cls = None then [] else List.concat_map (fun g -> if g.cls <> None && g.f.fname = fn.f.fname then params g @ result g else []) all) ]
      | Some (({ s = A.ClassDef c; _ } as s), fns) ->
        (* (the functions that the class names at the place: a decorator, a field's default_factory) *)
        let here = List.filter (fun (e : A.expr) -> at e.loc = at l) (List.concat_map sub (W.own_exprs s @ c.cdecorators @ c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ List.concat_map W.own_exprs c.cbody)) in
        let named = List.filter (fun fn -> fn.cls = None && List.exists (fun (e : A.expr) -> e.desc = A.Name fn.f.fname) here) all in
        (* (and its own name, where that is a variable too) *)
        let own = match fns with fn :: _ when bound_in fn.f c.cname || has_param fn.f c.cname -> [ Local (fn.path, at fn.sloc, c.cname) ] | _ -> [] in
        [ List.concat_map result named; List.concat_map function_names named; displays ~inner:true file here; own ]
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
        let local = reads ~within:es path fns all here and whole_ = reads path fns all es in
        let fn_names = List.concat_map function_names (match fns with fn :: _ -> [ fn ] | [] -> []) in
        (* "the type of C.x is not known yet here (C.__init__ has parameters without hints ...)" *)
        (match fns with fn :: _ when has "no call before this use" -> [ params fn ] | _ -> [])
        @ (if deeper then [ local; given ] else [ given; local ])
        |> (fun steps -> if !coarse then [ fn_names ] else steps)
        |> fun steps -> steps @ [ whole_; callees ~only_results:true all here; callees ~only_results:true all es; displays file es; displays ~inner:true file es;
                                  (if has "made into an Any" then !holders file l else []); callees all here; callees all es ]
                        @ (if !running || !went_on then [] else [ fn_names ]) in
    let keep = match find path None [] m.body l with Some (_, fns) -> unhinted path fns | None -> fun _ -> true in
    (* (a name that only a def, a class or an import binds is not one either) *)
    let builtin = function Global (p, n) -> (match Hashtbl.find_opt trees p with Some (_, m) -> not (variable p m n) | None -> true) | _ -> false in
    let no_field = function Field x -> not (is_field x) | _ -> false in
    let clean ks = List.filter (fun k -> keep k && not (builtin k) && not (no_field k) && not (has_hint k)) ks in
    (* (not one that the compiler writes, <standard> and the adapters of the modules that a program loads: no one's types are lost there, and each
       step is a load of the whole standard library) *)
    let written = not (String.starts_with ~prefix:"<" file) in
    (* (not a function that a value gives: what its parameters are called, which is a *args and what their defaults are is known where it is
       made alone; nor one whose parameters have types, which is called with anything from then on. A def's own name in it, `w.calls += 1`
       where w has star parameters, is left) *)
    let leave () =
      let typed_function = has "a Callable[" || has "a function of Callable[" && not (List.exists (fun ps -> has ("a function of Callable[[" ^ ps ^ "], "))
          [ ""; "tuple[Any, ...]"; "dict[str, Any]"; "tuple[Any, ...], dict[str, Any]" ]) in
      let once = (file, at l, msg) in
      (has " made into an Any" || has " may be unbound here") && not typed_function && not (Hashtbl.mem left once) && begin
        if why then prerr_endline (Printf.sprintf "%s:%d:%d: left as it is: %s" file l.line (l.col + 1) msg);
        Hashtbl.replace left once (); true
      end in
    let leave_stmt () =
      let key = (file, at l) in
      let about = List.sort_uniq compare (List.concat_map clean steps) in
      l <> A.written_there A.no_loc && not (Hashtbl.mem left_stmts key || has "where only ") && begin
        if why then prerr_endline (Printf.sprintf "%s:%d:%d: the statement left as it is: %s" file l.line (l.col + 1) msg);
        Hashtbl.replace left_stmts key about;
        (match find path None [] m.body l with
         | Some (s, _) -> Hashtbl.replace left_stmts (file, at (A.written_there s.sloc)) about
         | None -> ());
        true
      end in
    (* every name of the functions around it, the nearest first, before every name in the program; what is made in them too *)
    let wider () = if not written then (match find path None [] m.body l with
        | Some (_, fn :: _) -> Seq.exists (fun fns -> add (clean (List.concat_map function_names fns))) (around all [ fn ])
        | _ -> false) else
      let rec exprs (s : A.stmt) = W.own_exprs s @ List.concat_map exprs (match s.s with
          | A.FunctionDef f -> List.map (fun (d : A.expr) -> { s with s = A.Expr d }) (f.decorators @ f.fargs.defaults) @ f.body
          | A.ClassDef c -> c.cbody
          | _ -> List.concat (W.blocks s)) in
      let made s = displays ~inner:true file (exprs s) in
      let of_fn fn = function_names fn @ List.concat_map made fn.f.body in
      let grown fns = add (clean (List.concat_map of_fn fns)) || Seq.exists (fun fns -> add (clean (List.concat_map of_fn fns))) (around all fns) in
      add (clean [ Display (file, at l) ])
      || match find path None [] m.body l with
      | Some ({ s = A.ClassDef _; _ } as s, fns) ->
        (* (what a class statement does may be of any of its methods, and of the values of its body) *)
        let own = List.filter (fun fn -> fn.path = path && at fn.sloc >= at s.sloc && at fn.sloc <= (s.sloc.end_line, s.sloc.end_col)) all in
        let fields = List.concat_map (fun fn -> List.concat_map (fun s -> List.concat_map (fun (e : A.expr) -> match e.desc with
            | A.Attribute ({ desc = A.Name "self"; _ }, x) -> [ Field x ] | _ -> []) (List.concat_map sub (exprs s))) fn.f.body) own in
        add (clean (made s)) || add (clean (List.concat_map function_names own)) || add (clean fields) || grown (own @ (match fns with fn :: _ -> [ fn ] | [] -> []))
      | Some (_, fn :: _) -> Seq.exists (fun fns -> add (clean (List.concat_map function_names fns))) (around all [ fn ]) || grown [ fn ]
      | Some (s, []) ->
        (* (a statement of the module's own: what it reads and makes, then the functions that it names) *)
        let es = List.concat_map sub (exprs s) in
        let names = List.filter_map (fun (e : A.expr) -> match e.desc with A.Name n | A.Attribute (_, n) -> Some n | _ -> None) es in
        add (clean (made s)) || grown (List.filter (fun fn -> List.mem fn.f.fname names || (match fn.cls with Some c -> List.mem c names | None -> false)) all)
      | None -> false in
    let steps = if not written then steps else
    (* (the function whose def is there, where another statement has the place too: one that the compiler puts before it) *)
    let steps = steps @ List.map function_names (List.filter (fun fn -> fn.path = path && at fn.sloc = at l) all) in
    (* (and the other statements there: a decorator's function and the call that gives it to the decorator have one place) *)
    let steps =
      let rec there (b : A.stmt list) = List.concat_map (fun (s : A.stmt) ->
          if not (holds l s) then [] else
            W.own_exprs s @ there (match s.s with A.FunctionDef f -> f.body | A.ClassDef c -> c.cbody | _ -> List.concat (W.blocks s))) b in
      let es = there m.body in
      steps @ [ callees ~only_results:true all es; callees all es ] in
    steps in
    List.exists (fun ks -> add (clean ks)) steps
    (* (a step may be of an Any and of names with the solver's hint: they lose it, or the error comes again in every load) *)
    || (!flow_first && !asked = None && (hints_too := true; Fun.protect ~finally:(fun () -> hints_too := false) (fun () -> List.exists (fun ks -> add (clean ks)) steps)))
    || !asked = None && not !upgrading && not (!running || !went_on) && (std_error ~every:true path m l msg || !hint_back file l || (written && (leave () || leave_stmt ())) || wider () || all_of_them (Printf.sprintf "%s:%d:%d: %s" file l.line (l.col + 1) msg))

(* The names that an error is about, the nearest first: what widen would add for it, step after step, with none
   added; then what the calls of its statement take and give, the parameters and results of the functions,
   methods and classes that they name *)
let involved ((file, (l : A.loc), _, _) as failure) =
  let acc = ref [] and was = !cause in
  asked := Some acc;
  Fun.protect ~finally:(fun () -> asked := None; cause := was) (fun () -> ignore (widen failure));
  (match Hashtbl.fold (fun path (d, m) found -> if d = file then Some (path, m) else found) trees None with
   | Some (path, (m : A.module_)) -> (
     match find path None [] m.body (A.written_there l) with
     | Some (st, _) when (match st.s with A.FunctionDef _ | A.ClassDef _ -> false | _ -> true) ->
       let all = functions () in
       (* (the __init__ that a class named so runs: its own, or those of the classes above it) *)
       let rec classes (b : A.stmt list) = List.concat_map (fun (s : A.stmt) -> match s.s with
           | A.ClassDef c -> c :: classes c.cbody
           | A.FunctionDef f -> classes f.body
           | _ -> List.concat_map classes (W.blocks s)) b in
       let known = Hashtbl.fold (fun _ (_, (m : A.module_)) found -> classes m.body @ found) trees [] in
       let rec inits seen n =
         if List.mem n seen then [] else
           match List.filter (fun fn -> fn.f.fname = "__init__" && fn.cls = Some n) all with
           | [] -> List.concat_map (fun (c : A.classdef) -> if c.cname = n then List.concat_map (fun (b : A.expr) -> match b.desc with
               | A.Name b -> inits (n :: seen) b | _ -> []) c.bases else []) known
           | fs -> fs in
       List.iter (fun (e : A.expr) -> match e.desc with
           | A.Call ({ desc = A.Name n | A.Attribute (_, n); _ }, _, _) ->
             acc := !acc @ [ List.concat_map (fun fn -> params fn @ result fn) (List.filter (fun fn -> fn.f.fname = n) all @ inits [] n) ]
           | _ -> ()) (List.concat_map sub (W.own_exprs st))
     | _ -> ())
   | None -> ());
  !acc

(* The function at [l] of [file], that no call the checker sees reaches: what calls it gives it anything *)
let unseen file (l : A.loc) =
  match List.find_opt (fun fn -> at fn.sloc = at l && (match Hashtbl.find_opt trees fn.path with Some (d, _) -> d = file | None -> false)) (functions ()) with
  | Some fn ->
    if why then because := Printf.sprintf "%s:%d:%d: Anys, for: %s is called by nothing seen" file l.line (l.col + 1) fn.f.fname;
    cause := No_call_seen;
    ignore (add (params fn @ result fn)); because := ""; true
  | None -> false

(* The names a scope may leave unbound where its functions read them, or an except clause unbinds although
   they are assigned elsewhere too: only an Any is held unbound, and the checker takes the clause's name
   for a variable of its own. In the set from the start. *)
let first_values : (string -> bool) ref = ref (fun _ -> false)   (* (Dynamic.has_first_value) *)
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
  and lambdas (e : A.expr) = match e.desc with
    | A.Lambda (a, _) -> List.concat_map lambdas (a.defaults @ List.filter_map Fun.id a.kw_defaults) @ names_in e
    | _ -> List.concat_map lambdas (W.children e)
  (* (not a lambda's own parameters, nor a comprehension's variables) *)
  and names_in (e : A.expr) =
    let but own names = List.filter (fun n -> not (List.mem n own)) names in
    match e.desc with
    | A.Name n -> [ n ]
    | A.Lambda (a, b) ->
      let own = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
      List.concat_map names_in (a.defaults @ List.filter_map Fun.id a.kw_defaults) @ but own (names_in b)
    | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) ->
      let own = List.concat_map (fun (g : A.comprehension) -> W.target_names g.target) gs in
      (match gs with g :: _ -> names_in g.iter | [] -> []) @ but own (List.concat_map names_in (W.children e))
    | _ -> List.concat_map names_in (W.children e) in
  match Hashtbl.find_opt trees path with
  | _ when Hashtbl.mem started path -> false
  | None -> false
  | Some (_, m) ->
    Hashtbl.replace started path ();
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
      (* (`del n` leaves it unbound) *)
      List.map key (W.deleted_names body)
      @ Hashtbl.fold (fun n () acc -> if Hashtbl.mem bound n || List.mem n inner then key n :: acc else acc) clauses []
      @ (if captured_too then Hashtbl.fold (fun n () acc -> if List.mem n inner && not (plainly n) then key n :: acc else acc) bound [] else []) in
    let fns = List.filter (fun fn -> fn.path = path) (functions ()) in
    let ks = scope (fun n -> Global (path, n)) ~captured_too:false m.body
         @ List.map (fun n -> Global (path, n)) (Syntax.Early_names.built_ins_first ~known:!first_values m.body)
         @ List.concat_map (fun fn -> scope (fun n -> Local (path, at fn.sloc, n)) ~captured_too:true fn.f.body
                                       @ List.map (fun n -> Local (path, at fn.sloc, n)) (Syntax.Early_names.S.elements (Syntax.Early_names.of_function fn.f))) fns in
    let ks = List.filter (fun k -> not (Hashtbl.mem not_at_start k)) ks in
    List.iter (fun k -> Hashtbl.replace from_start k ()) ks;
    cause := Unbound;
    add ks

(* An error that others may be the cause of: no call was seen, since the statement with it failed *)
let caused m = List.exists (fun p -> String.starts_with ~prefix:p m) [ "the type of "; "is never called"; "local variable "; cascade ]

(* The failures to deal with now: not those that others may be the cause of, if there are others *)
let first failures =
  match List.filter (fun (_, _, m, _) -> not (caused m)) failures with
  | [] -> if Hashtbl.length added > 0 then [] else failures
  | fs -> fs

(* The error of a statement dealt with while the run goes on, which then checks the statement again: the
   names added that its function sees, now Anys (the next load writes them into the tree). None where only
   the module's or another function's names are left to add, or the error may have another cause. [again]:
   the statement failed once more, and what was added for it does not count. *)
let in_run ~again file (l : A.loc) msg =
  if !of_copy file l msg then None
  else if !upgrading then begin
    (* (a load that tries names without their Any: the statement fails, and the names tried that it is about go back) *)
    if not (caused msg) then begin
      match !flow_blame (involved (file, l, msg, !suspect)) with
      | [] -> flow_failed := true
      | hints -> flow_blamed := hints @ !flow_blamed
    end;
    None
  end else
  if caused msg || !forms_moved then None else begin
    let blamed = !suspect in
    running := true; fresh_only := again; step := [];
    if why then because := Printf.sprintf "%s:%d:%d: Anys, for: %s" file l.line ((A.written l).col + 1) msg;
    let any = Fun.protect ~finally:(fun () -> running := false; fresh_only := false; because := "") (fun () -> widen (file, l, msg, blamed)) in
    (* (a standard module's other form is there from the next load on: the statement fails in this one) *)
    if not any || (!step = [] && Hashtbl.length std_added > 0) then None else begin
      suspect := None;
      let fns = Hashtbl.fold (fun path (d, (m : A.module_)) acc ->
          if d <> file then acc else match find path None [] m.body (A.written_there l) with Some (_, fns) -> fns | None -> acc) trees [] in
      Some (List.filter (function
          | Local (_, pos, _) -> List.exists (fun fn -> at fn.sloc = pos) fns
          | Result (_, pos) -> (match fns with fn :: _ -> at fn.sloc = pos | [] -> false)
          | Global _ | Field _ | Display _ | Ends _ -> true) !step)
    end
  end

(* What is told of the functions that a value may come to unseen, for their hints that say no None (Flow: Wider_hints) *)
let given_unseen : (string -> A.loc -> A.funcdef -> unit) ref = ref (fun _ _ _ -> ())
(* ... and of the fields of a name that such code sets. (Not where the name is computed as the program runs: each field of each class would
   have a None to test, for one that seldom comes.) *)
let set_unseen : (string -> unit) ref = ref ignore

(* What the last run reached unseen (docs/design/dynamic-speed.md, 3): the parameters and fields any
   value may be given that way are Anys. Whether any was not. *)
let close () =
  if Hashtbl.length some = 0 then false else begin
    let all = functions () in
    let methods n = List.filter (fun fn -> fn.cls <> None && fn.f.fname = n) all in
    (* (in a try of the flow of types: what dynamic code may call gives its result to dynamic code, which takes a
       built-in type, a class or None as it is, and no other) *)
    let given fns =
      List.iter (fun fn -> !given_unseen fn.path fn.sloc fn.f) fns;
      if !upgrading || !flow_first then flow_blamed := List.filter (fun k -> !flow_live k && not (!flow_plain k)) (List.concat_map result fns) @ !flow_blamed;
      List.concat_map params fns in
    (* (in an order of their own: what a standard module reaches changes nothing in that of the rest) *)
    List.fold_left (fun acc (r, origin) ->
        cause := By r;
        if why then because := if origin = "" then "" else "what the code of " ^ origin ^ " does by name:";
        let methods n = List.filter (fun fn -> reaches_by ~origin r fn.path (Option.get fn.cls)) (methods n) in
        (* (a standard module knows by name its own functions, and those of the modules that it imports) *)
        let all = if origin = "" then all else List.filter (fun fn -> Stdmods.in_dir fn.path) all in
        (match r with
         | Read n | Called n -> add (given (methods n))   (* (a method read may be called) *)
         (* (a store by a standard module, where the class of the program that has the field may be given to it: Front.dynamic_copies) *)
         | Set _ when origin <> "" -> false
         | Set n -> add [ Field n ]
         | Result_of n -> add (List.concat_map result (methods n))
         | Value n -> add (given (List.filter (fun fn -> fn.f.fname = n || (fn.f.fname = "__init__" && fn.cls = Some n)) all))
         | Any_read -> add (given (List.filter (fun fn -> match fn.cls with Some c -> reaches_by ~origin r fn.path c | None -> false) (functions ())))
         | Class_asked ->
           let asked fn = match fn.cls with
             | Some c -> fn.f.fname = "__init__" && (if origin = "" then !held_as_any fn.path c else reaches_by ~origin r fn.path c)
             | None -> false in
           add (given (List.filter asked (functions ())))
         | Any_set -> false (* (Front.dynamic_copies names the fields) *))
        || acc) false (List.sort (fun (r, o) (r', o') -> compare (o, r) (o', r')) (Hashtbl.fold (fun k () l -> k :: l) reached []))
  end

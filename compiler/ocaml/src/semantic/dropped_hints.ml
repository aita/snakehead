(* SPDX-License-Identifier: MIT *)
(* The hints of dynamic code that count as none (docs/no-hints.md, "Hints that say nothing").

   CPython reads no hint as a program runs. In a module that did not pass as an ordinary one, a hint whose type cannot be made
   (`n: range`, an Iterable as a field) is dropped, the whole hint of that one name, which is as one without; and so is one of a type as which no
   Any can be read, where an Any is given (`words: list[list[bytes]] = found`).
   A hint whose type can be made keeps its meaning, and one that the program contradicts is an error. In a class body the field stays, of any value, and so do ClassVar,
   InitVar and Final around the type. Each one dropped is told of by `--report=types` (Anys_report).

   The program is loaded again without them, as with the names that become Anys (Front.load_program). *)
open Syntax
module A = Ast
module W = Ast_walk

(* By the module's path and the hint's place: whose it is, and why. Lifetime: one program. *)
let dropped : (string * (int * int), string * string) Hashtbl.t = Hashtbl.create 4
(* The trees of the program's dynamic modules, by path, with the name errors give each (Anys.trees has not those whose every
   name is an Any) *)
let trees : (string, string * A.module_) Hashtbl.t = Hashtbl.create 4
(* What stands for one that is not left out whole: a Callable that takes or gives a list of dynamic code (without_lists) *)
let in_place : (string * (int * int), A.expr) Hashtbl.t = Hashtbl.create 4
(* Those of lists that typed code is given (given_to_typed): they stay, by the same places. And the names of those that do not *)
let kept : (string * (int * int), unit) Hashtbl.t = Hashtbl.create 4
type owner =
  | Variable of string * A.loc option  (** and the function whose it is; None: a module's *)
  | Attribute of string
  | Gives of string  (** the result of a function or a method *)
let owners : (string * (int * int), owner) Hashtbl.t = Hashtbl.create 4
let items : (string * (int * int), Typed_loops.kind) Hashtbl.t = Hashtbl.create 4   (* of what a list of plain values is *)
let of_function : (string * (int * int), string) Hashtbl.t = Hashtbl.create 4   (* the function whose parameter or result it is *)
let callables : (string * (int * int), A.expr) Hashtbl.t = Hashtbl.create 4   (* those of Callables, and what stands for one *)
(* Those of class attributes with a value (`kinds: list[str] = ["k"]` in a class whose hints are not its fields): no class has one with such a hint *)
let class_values : (string * (int * int), unit) Hashtbl.t = Hashtbl.create 4
(* What the hints of lists say that python mode leaves out itself (Syntax.Plain_hints), by the module's path; and whether the program loads modules, where
   the lists made for these names are stored as ones of such items, so that typed code which is given one and the module have it both. Lifetime: one program *)
let said : (string, (owner * Typed_loops.kind) list) Hashtbl.t = Hashtbl.create 4
let expecting = ref false
let reset () = Hashtbl.reset dropped; Hashtbl.reset said; expecting := false; Hashtbl.reset trees; Hashtbl.reset in_place; Hashtbl.reset kept; Hashtbl.reset owners; Hashtbl.reset callables; Hashtbl.reset items; Typed_loops.forget_expected (); Hashtbl.reset of_function; Hashtbl.reset class_values

(* what a wrapper holds: `ClassVar[T]` *)
let inner (h : A.expr) = match h.desc with
  | A.Subscript ({ desc = A.Name ("ClassVar" | "InitVar" | "Final") | A.Attribute (_, ("ClassVar" | "InitVar" | "Final")); _ }, t) -> Some t
  | _ -> None

(* (a function's copy for a constant has its hints at places of their own: as they are written) *)
let key path (h : A.expr) = (path, Anys.at (A.written h.loc))
let gone path h = Hashtbl.mem dropped (key path h)


(* The hints of a module, each with whose it is *)
let hints (m : A.module_) =
  let out = ref [] in
  let add what (h : A.expr) = out := (Option.value (inner h) ~default:h, what) :: !out in
  let rec stmt (s : A.stmt) =
    match s.s with
    | A.FunctionDef f ->
      let a = f.fargs in
      List.iter (fun (x : A.arg) -> Option.iter (add (Printf.sprintf "%s of %s()" x.name f.fname)) x.annotation)
        (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg);
      Option.iter (add (Printf.sprintf "the result of %s()" f.fname)) f.returns;
      List.iter stmt f.body
    | A.ClassDef c -> List.iter stmt c.cbody
    | A.AnnAssign (t, h, _, _) ->
      add (match t.desc with A.Name n | A.Attribute (_, n) -> n | _ -> "a name") h
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body;
  !out

(* A class whose hints are its fields; the value of another's is an attribute of the class, with a hint or without *)
let by_hints (c : A.classdef) =
  c.cdecorators <> [] || List.exists (fun (b : A.expr) -> match b.desc with
      | A.Name n | A.Attribute (_, n) | A.Call ({ desc = A.Name n | A.Attribute (_, n); _ }, _, _) -> List.mem n [ "NamedTuple"; "TypedDict"; "Protocol" ]
      | _ -> false) c.bases

(* The module without them *)
let without path (m : A.module_) : A.module_ =
  let said = if !expecting then Option.value (Hashtbl.find_opt said path) ~default:[] else [] in
  if said = [] && not (Hashtbl.fold (fun (p, _) _ any -> any || p = path) dropped false) then m
  else begin
    let expect kind = function
      | Attribute n -> Hashtbl.replace Typed_loops.expected_attrs (path, n) kind
      | Variable (n, _) -> Hashtbl.replace Typed_loops.expected_names (path, n) kind
      | Gives _ -> () in
    List.iter (fun (o, kind) -> expect kind o) said;
    let other h = Hashtbl.find_opt in_place (key path h) in
    Hashtbl.iter (fun ((q, _) as k) kind ->
        if q = path && Hashtbl.mem dropped k then Option.iter (expect kind) (Hashtbl.find_opt owners k)) items;
    (* (a list made where its name gets it: one of such items, for the loops that are written for them. Typed_loops) *)
    let typed (t : A.expr) (v : A.expr) =
      let kind = match t.desc with
        | A.Attribute ({ desc = A.Name "self"; _ }, n) -> Hashtbl.find_opt Typed_loops.expected_attrs (path, n)
        | A.Name n -> Hashtbl.find_opt Typed_loops.expected_names (path, n)
        | _ -> None in
      match kind with
      | Some k when !Typed_loops.enabled && Typed_loops.makes_list v ->
        { v with desc = A.Call (A.mk (A.Name Typed_loops.typed_list) v.loc, [ v; A.mk (A.Constant (A.Int (string_of_int (Typed_loops.number_of k)))) v.loc ], []) }
      | _ -> v in
    let hint = function Some h when gone path h -> other h | h -> h in
    let any (h : A.expr) = { h with desc = A.Name "Any" } in
    let arg (a : A.arg) = { a with annotation = hint a.annotation } in
    (* (`Rows = list[Row]` that only such hints name is an alias all the same, and no variable) *)
    let named = Hashtbl.create 4 in
    let rec of_hint (h : A.expr) =
      ignore (W.exists_expr (fun (e : A.expr) -> (match e.desc with
          | A.Name n when not (Hashtbl.mem named n) ->
            Hashtbl.replace named n ();
            List.iter (fun (s : A.stmt) -> match s.s with A.Assign ([ { desc = A.Name x; _ } ], v) when x = n && W.type_alias m.body s <> None -> of_hint v | _ -> ()) m.body
          | A.Constant (A.Str s) -> (match W.parse_string_annotation e.loc s with e -> of_hint e | exception Diag.Error _ -> ())
          | _ -> ()); false) h) in
    List.iter (fun (h, _) -> of_hint h) (hints m);
    let alias (s : A.stmt) = match s.s with
      | A.Assign ([ ({ desc = A.Name n; _ } as t) ], v) when Hashtbl.mem named n && W.type_alias m.body s <> None ->
        { s with s = A.AnnAssign (t, A.mk (A.Name "TypeAlias") A.no_loc, Some v, true) }
      | _ -> s in
    (* (within: the function around, none in a class or at the top) *)
    let rec stmts ?within ~in_class ss = List.concat_map (fun (s : A.stmt) -> match s.s with
        (* (`y: range` alone makes y the function's own, which a read before a value finds unbound) *)
        | A.AnnAssign (({ desc = A.Name n; _ } as t), h, None, _) when gone path h && Option.fold ~none:false ~some:(fun f -> W.only_declared f n) within ->
          [ { s with s = A.Assign ([ t ], { h with desc = A.Constant A.None_ }) }; { s with s = A.Delete [ t ] } ]
        | _ -> [ stmt ?within ~in_class s ]) ss
    and stmt ?within ~in_class (s : A.stmt) : A.stmt =
      match s.s with
      | A.FunctionDef f ->
        let a = f.fargs in
        let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                             kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
        { s with s = A.FunctionDef { f with fargs; returns = hint f.returns; body = stmts ~within:f ~in_class:`No f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (stmt ~in_class:(if by_hints c then `Fields else `Attributes)) c.cbody } }
      | A.AnnAssign (t, h, v, simple) -> (
        match inner h with
        | Some i when gone path i ->
          let class_var = match h.desc with A.Subscript ({ desc = A.Name n | A.Attribute (_, n); _ }, _) -> n = "ClassVar" | _ -> false in
          if class_var && v <> None then { s with s = A.Assign ([ t ], Option.get v) } else
          { s with s = A.AnnAssign (t, (match h.desc with A.Subscript (w, _) -> { h with desc = A.Subscript (w, any i) } | _ -> h), v, simple) }
        | _ when not (gone path h) -> s
        | _ when other h <> None -> { s with s = A.AnnAssign (t, Option.get (other h), v, simple) }
        | _ when in_class = `Fields || (in_class = `Attributes && v = None) -> { s with s = A.AnnAssign (t, any h, v, simple) }
        | _ -> { s with s = (match v with Some v -> A.Assign ([ t ], typed t v) | None -> A.Pass) })
      | A.Assign ([ t ], v) -> { s with s = A.Assign ([ t ], typed t v) }
      | _ -> W.map_blocks (stmts ?within ~in_class) s in
    { A.body = List.map (fun s -> stmt ~in_class:`No (alias s)) m.body }
  end

let holds (l : A.loc) (h : A.expr) =
  let o = A.written h.loc and l = A.written l in
  (o.line, o.col) <= (l.line, l.col) && (l.line, l.col) < (o.end_line, o.end_col)

let drop path (h : A.expr) what why =
  let h = Option.value (inner h) ~default:h in
  if gone path h || h.desc = A.Name "Any" then false
  else (Hashtbl.replace dropped (key path h) (what, why); true)

let tree file = Hashtbl.fold (fun path (d, m) acc -> if d = file then Some (path, m) else acc) trees None

(* An error of a hint itself: its type cannot be made. (One of a class's ClassVar[T] is dropped with the ClassVar where the
   value says all: `kinds = range(3)`) *)
let unmade (file, (l : A.loc), msg, _) =
  match tree file with
  | None -> false
  | Some (path, m) ->
    (match List.find_opt (fun (h, _) -> holds l h) (hints m) with
     | Some (h, what) -> drop path h what msg
     | None -> false)

(* An Any where a value of the hint's type is expected, of a type that no Any is read as (a list of lists: a copy of it would be another
   list): the hint of the name it is assigned to, or of the function that returns it. *)
let unreadable (file, (l : A.loc), msg, _) =
  match tree file with
  | Some (path, m) when String.starts_with ~prefix:Types.any_unread msg ->
    let l = A.written_there l in
    (* (at the value, or at the statement) *)
    let there (s : A.loc) (v : A.expr) = Anys.at v.loc = Anys.at l || Anys.at s = Anys.at l in
    (match Anys.find path None [] m.body l with
     | Some ({ s = A.Return (Some v); sloc }, fn :: _) when there sloc v ->
       (match fn.f.returns with Some h -> drop path h (Printf.sprintf "the result of %s()" fn.f.fname) msg | None -> false)
     | Some ({ s = A.AnnAssign ({ desc = A.Name n; _ }, h, Some v, _); sloc }, _) when there sloc v -> drop path h n msg
     | Some ({ s = A.Assign ([ { desc = A.Name n; _ } ], v); sloc }, fns) when there sloc v ->
       let body, args = match fns with
         | fn :: _ -> let a = fn.f.fargs in (fn.f.body, a.posonlyargs @ a.args @ a.kwonlyargs)
         | [] -> (m.body, []) in
       let rec declared (s : A.stmt) = match s.s with
         | A.AnnAssign ({ desc = A.Name x; _ }, h, _, _) when x = n -> [ h ]
         | _ -> List.concat_map (List.concat_map declared) (W.blocks s) in
       List.exists (fun h -> drop path h n msg)
         (List.filter_map (fun (x : A.arg) -> if x.name = n then x.annotation else None) args @ List.concat_map declared body)
     | _ -> false)
  | _ -> false

(* -- the lists of a program that loads modules ----------------------------------------------------

   A `list[int]` has another layout than a list of dynamic code, and one is made into the other by copying (docs/design/dynamic-speed.md, 4). What a
   module that is loaded while the program runs does with a list is not known here: it keeps one that it puts into the program's `dict[int, list[str]]`,
   and changes it later. So in such a program's own dynamic code a hint that gives the type of a list's items, wherever in it (`rows: dict[str, list[int]]`),
   counts as none: the names hold the one list that the module has too, as in CPython. A list that no loaded module can reach is found to be a list[int]
   as one without a hint is. The hints of typed modules bind, at their border. *)

(* Whether such hints stay, as the program does not compile without them; and whether the load has left out any, or made a name of a typed list an Any *)
let keep_lists = ref false
let lists_dropped = ref false
(* Whether all of them go: the program does not compile with those of lists that no loaded module can get at (shown). And whether there are any *)
let all_lists = ref false
let any_lists = ref false

let lists = [ "list"; "List"; "Sequence"; "MutableSequence"; "Collection"; "Iterable"; "Reversible"; "Container" ]

(* Whether a type holds a list of other items than Anys *)
let rec holds_list (t : Hir.ty) = match t with
  | TList e -> e <> TAny
  | TDict (a, b) -> holds_list a || holds_list b
  | TOptional t | TMaybe t | TTupleOf t | TSet t | TFrozenSet t | TIter t -> holds_list t
  | TUnion ts | TTuple ts -> List.exists holds_list ts
  | TFunc (ps, r) -> List.exists holds_list (r :: ps)
  | _ -> false

(* Whether the hint [h] says the items of a list. [alias n]: the type that the name n stands for; [params]: type parameters, whose lists stay *)
let gives_items ~alias ~params (h : A.expr) =
  let name (e : A.expr) = match e.desc with A.Name n | A.Attribute (_, n) -> Some n | _ -> None in
  let rec any_param (e : A.expr) = W.exists_expr (fun (e : A.expr) -> match e.desc with
      | A.Name n -> List.mem n params
      | A.Constant (A.Str s) -> (match W.parse_string_annotation e.loc s with e -> any_param e | exception Diag.Error _ -> false)
      | _ -> false) e in
  let rec look (e : A.expr) = match e.desc with
    | A.Constant (A.Str s) -> (match W.parse_string_annotation e.loc s with e -> look e | exception Diag.Error _ -> false)
    | A.Subscript (g, args) when (match name g with Some n -> List.mem n lists | None -> false) -> name args <> Some "Any" || look args
    | A.Subscript ({ desc = A.Name "Literal" | A.Attribute (_, "Literal"); _ }, _) -> false
    | A.Subscript (_, args) -> look args
    | A.Tuple es | A.List es -> List.exists look es
    | A.BinOp (a, A.BitOr, b) -> look a || look b
    | A.Name n | A.Attribute (_, n) -> (match alias n with Some t -> holds_list t | None -> false)
    | _ -> false in
  look h && not (any_param h)

(* A Callable, or one or None, with Anys for the types in it that [gone] says; None: another hint *)
let rec callable gone (h : A.expr) : A.expr option =
  let part (e : A.expr) = if gone e then { e with desc = A.Name "Any" } else e in
  match h.desc with
  | A.Subscript (({ desc = A.Name "Callable" | A.Attribute (_, "Callable"); _ } as c), ({ desc = A.Tuple [ ps; r ]; _ } as args)) ->
    let ps = match ps.desc with A.List ts -> { ps with desc = A.List (List.map part ts) } | _ -> ps in
    Some { h with desc = A.Subscript (c, { args with desc = A.Tuple [ ps; part r ] }) }
  | A.BinOp (a, A.BitOr, ({ desc = A.Constant A.None_; _ } as n)) -> Option.map (fun a -> { h with A.desc = A.BinOp (a, A.BitOr, n) }) (callable gone a)
  | _ -> None

(* The names that classes of a module have a property, or another thing by a decorator, by *)
let note_properties (m : A.module_) =
  let rec stmt in_class (s : A.stmt) = match s.s with
    | A.FunctionDef f -> if in_class then Hashtbl.replace Typed_loops.properties f.fname (); List.iter (stmt false) f.body
    | A.ClassDef c -> List.iter (stmt true) c.cbody
    | _ -> List.iter (List.iter (stmt in_class)) (W.blocks s) in
  List.iter (stmt false) m.body

(* The names of the type parameters in a module *)
let type_params (m : A.module_) =
  let rec stmt (s : A.stmt) =
    let own = match s.s with
      | A.FunctionDef f -> List.map (fun (p : A.type_param) -> p.tname) f.type_params @ List.concat_map stmt f.body
      | A.ClassDef c -> List.map (fun (p : A.type_param) -> p.tname) c.ctype_params @ List.concat_map stmt c.cbody
      | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call ({ desc = A.Name "TypeVar" | A.Attribute (_, "TypeVar"); _ }, _, _); _ }) -> [ n ]
      | _ -> [] in
    own @ List.concat_map (List.concat_map stmt) (W.blocks s) in
  List.concat_map stmt m.body

(* The hints of a module, each with the name it is of *)
let owned path (m : A.module_) =
  let out = ref [] and values = ref [] in
  let add o (h : A.expr) = out := (Option.value (inner h) ~default:h, o) :: !out in
  let rec stmt ~fn ~in_class (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let a = f.fargs in
      let add o h = Hashtbl.replace of_function (key path (Option.value (inner h) ~default:h)) f.fname; add o h in
      List.iter (fun (x : A.arg) -> Option.iter (add (Variable (x.name, Some s.sloc))) x.annotation)
        (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg);
      Option.iter (add (Gives f.fname)) f.returns;
      List.iter (stmt ~fn:(Some s.sloc) ~in_class:false) f.body
    | A.ClassDef c ->
      if not (by_hints c) then
        List.iter (fun (s : A.stmt) -> match s.s with A.AnnAssign (_, h, Some _, _) -> values := Option.value (inner h) ~default:h :: !values | _ -> ()) c.cbody;
      List.iter (stmt ~fn ~in_class:true) c.cbody
    | A.AnnAssign ({ desc = A.Name n; _ }, h, _, _) -> add (if in_class then Attribute n else Variable (n, fn)) h
    | A.AnnAssign ({ desc = A.Attribute (_, n); _ }, h, _, _) -> add (Attribute n) h
    | _ -> List.iter (List.iter (stmt ~fn ~in_class)) (W.blocks s) in
  List.iter (stmt ~fn:None ~in_class:false) m.body;
  (!out, !values)

(* Keeps what the hints of a module say of its lists' items, as it is written *)
let note_said path (m : A.module_) =
  let rec plain (h : A.expr) = match h.desc with
    | A.Subscript ({ desc = A.Name ("list" | "List"); _ }, { desc = A.Name n; _ }) -> List.assoc_opt n Typed_loops.item_kinds
    | A.BinOp (a, A.BitOr, { desc = A.Constant A.None_; _ }) | A.Subscript ({ desc = A.Name "Optional"; _ }, a) -> plain a
    | A.Constant (A.Str s) -> (match W.parse_string_annotation h.loc s with e -> plain e | exception Diag.Error _ -> None)
    | _ -> None in
  match List.filter_map (fun (h, o) -> Option.map (fun k -> (o, k)) (plain h)) (fst (owned path m)) with
  | [] -> Hashtbl.remove said path
  | l -> Hashtbl.replace said path l

(* Drops those of a module; whether there was one that had not been *)
let without_lists path ~alias ~goes (m : A.module_) =
  let params = type_params m in
  let all, values = owned path m in
  let rec plain (h : A.expr) = match h.desc with
    | A.Subscript ({ desc = A.Name ("list" | "List"); _ }, { desc = A.Name n; _ }) -> List.assoc_opt n Typed_loops.item_kinds
    | A.BinOp (a, A.BitOr, { desc = A.Constant A.None_; _ }) | A.Subscript ({ desc = A.Name "Optional"; _ }, a) -> plain a
    | A.Name n | A.Attribute (_, n) -> (match alias n with
        | Some (Hir.TList TInt) -> Some Int | Some (TList TFloat) -> Some Float | Some (TList TBool) -> Some Bool | Some (TList TStr) -> Some Text | _ -> None)
    | _ -> None in
  let others = Hashtbl.create 8 in
  List.iter (fun ((h : A.expr), o) ->
      Option.iter (Hashtbl.replace items (key path h)) (plain h);
      match o, h.desc with
      | Attribute n, A.Name ("int" | "float" | "bool") -> Hashtbl.replace Typed_loops.number_attrs (path, n) ()
      | Attribute n, _ -> Hashtbl.replace others n ()
      | _ -> ()) all;
  Hashtbl.iter (fun n () -> Hashtbl.remove Typed_loops.number_attrs (path, n)) others;
  List.iter (fun h -> Hashtbl.replace class_values (key path h) ()) values;
  List.iter (fun (h, o) -> if gives_items ~alias ~params h then begin
      Hashtbl.replace owners (key path h) o;
      Option.iter (Hashtbl.replace callables (key path h)) (callable (gives_items ~alias ~params) h)
    end) all;
  List.fold_left (fun any (h, what) ->
      (gives_items ~alias ~params h && (any_lists := true; true) && not (Hashtbl.mem kept (key path h)) && (Hashtbl.mem class_values (key path h) || goes (key path h))
       && drop path h what "a list of that type would be a copy of the one that a module loaded while the program runs has"
       && (Option.iter (Hashtbl.replace in_place (key path h)) (callable (gives_items ~alias ~params) h); lists_dropped := true; true))
      || any) false (hints m)

(* The classes whose objects a loaded module may come to have, which then sets their fields and calls their methods: of the values that are made
   into Anys anywhere in the program, of what it gives by name ([given]), and of what these hold *)
let handed_out ~(given : Hir.ty list) (p : Hir.program) =
  let open Hir in
  let found = Hashtbl.create 16 in
  let rec ty (t : ty) = match t with
    | TClass c -> cls c
    | TOptional t | TMaybe t | TList t | TTupleOf t | TSet t | TFrozenSet t | TIter t | TType t -> ty t
    | TDict (a, b) -> ty a; ty b
    | TGen (a, b, c) -> List.iter ty [ a; b; c ]
    | TUnion ts | TTuple ts -> List.iter ty ts
    | TFunc (ps, r) -> List.iter ty (r :: ps)
    | _ -> ()
  and cls c =
    if not (Hashtbl.mem found (c.cmod, c.cname)) then begin
      Hashtbl.replace found (c.cmod, c.cname) c;
      Option.iter cls c.base; Option.iter cls c.origin;
      List.iter cls c.subclasses;
      List.iter ty c.targs;
      List.iter (fun (f : field) -> ty f.fty) c.fields;
      List.iter (fun (m : meth) -> ty m.msig.ret) c.methods
    end in
  let rec body b = List.iter (iter_expr (fun (x : expr) -> match x.e with
      | Call (Builtin { bk = AnyBox | Dyn _; _ }, xs, _) -> List.iter (fun (y : expr) -> match y.e with TypeRef t -> ty t | _ -> ty y.ty) xs
      | Closure f -> body f.body
      | _ -> ())) (block_exprs b) in
  List.iter ty given;
  List.iter (fun (f : func) -> body f.body) (program_funcs p);
  List.iter (fun (m : meth) -> body m.mbody) (program_meths p);
  Hashtbl.fold (fun _ c l -> c :: l) found []

(* -- the lists that others get at ------------------------------------------------------------------

   Whether the hint of a name has to go: its list may be one that a loaded module, or dynamic code without a hint, has made. The hint of another stays,
   and its list is as fast as in typed code: made into an Any it is that list, by reference. A list that holds lists, or a dict of them, goes too where it
   is made into an Any, as others may then put theirs into it.

   So it is asked where the lists come from: from an Any; into the fields of the objects that loaded modules may have (handed_out), and the parameters
   of functions that are values; and from there by assignments, arguments, results and stores into containers. What is not understood counts as such. *)

type place = Var of int | Of_objects of string | Result_of of string

let rec lists (t : Hir.ty) = match t with
  | TDictView (_, a, b) -> lists a || lists b
  | TGen (a, b, c) -> List.exists lists [ a; b; c ]
  | TIter t | TCoro t | TJob t -> lists t
  | TVar _ -> true
  | t -> holds_list t
(* a list of no lists, or None *)
let rec flat (t : Hir.ty) = match t with
  | TList t -> not (lists t) && t <> TAny
  | TOptional t | TMaybe t | TUnion [ TNone; t ] | TUnion [ t; TNone ] -> flat t
  | _ -> false

let shown ~(file_of : string -> string option) ~(given : Hir.ty list) ~(named : Hir.var list * Hir.func list) (p : Hir.program) : (string * (int * int)) -> bool =
  let open Hir in
  (* (the variables, by what the hints call them: the module's path, the name, and a place of it) *)
  let variables : (string * string, int * A.loc option) Hashtbl.t = Hashtbl.create 64 and known = Hashtbl.create 64 and nested = Hashtbl.create 16 in
  let places = Hashtbl.create 64 and edges = ref [] and theirs = Hashtbl.create 16 and boxed = Hashtbl.create 16 in
  let here = ref None in
  let place x t = Hashtbl.replace places x (); if not (flat t) then Hashtbl.replace nested x (); x in
  let var ?at (v : var) =
    (match v.vglobal with
     | Some md -> Option.iter (fun path -> if not (Hashtbl.mem known (v.vid, 0)) then (Hashtbl.replace known (v.vid, 0) (); Hashtbl.add variables (path, v.vname) (v.vid, None))) (file_of md)
     | None -> Option.iter (fun path ->
         Option.iter (fun (l : A.loc) ->
             let l = A.written l in
             if not (Hashtbl.mem known (v.vid, l.line)) then (Hashtbl.replace known (v.vid, l.line) (); Hashtbl.add variables (path, v.vname) (v.vid, Some l))) at) !here);
    place (Var v.vid) v.vty in
  let field (f : field) = place (Of_objects f.fname) f.fty in
  (* the places whose list, or one in it, the value of [x] may be; None: one of others *)
  let rec roots (x : expr) =
    if not (lists x.ty) then []
    else match x.e with
      | Local v | Comp (_, v) -> [ Some (var ~at:x.loc v) ]
      | Field (_, _, f) -> [ Some (field f) ]
      | Call (Builtin { bk = DynTo _; _ }, _, _) -> [ None ]
      | Call ((Func f | Generic (f, _)), _, _) -> [ Some (place (Result_of f.name) x.ty) ]
      | Call ((Method m | GenericMethod (m, _) | Super m), _, _) -> [ Some (place (Result_of m.mname) x.ty) ]
      | CallValue _ | Const _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ -> [ None ]
      | _ -> List.concat_map roots (children x) in
  let from_others = List.iter (fun x -> Hashtbl.replace theirs x ()) in
  let flow srcs dsts = List.iter (fun d -> List.iter (function None -> from_others [ d ] | Some s -> edges := (s, d) :: !edges) srcs) dsts in
  let box xs = List.iter (Option.iter (fun x -> Hashtbl.replace boxed x ())) xs in
  let params_of at md (ps : param list) =
    let was = !here in
    here := file_of md;
    let r = List.map (fun (p : param) -> if lists p.pty then [ var ~at p.pvar ] else []) ps in
    here := was; r in
  let value_of_func (f : func) = from_others (List.concat (params_of f.floc_ f.fmod f.fsig.params)); if lists f.fsig.ret then box [ Some (place (Result_of f.name) f.fsig.ret) ] in
  let value_of_meth (m : meth) = from_others (List.concat (params_of m.mloc m.mcls.cmod m.msig.params)); if lists m.msig.ret then box [ Some (place (Result_of m.mname) m.msig.ret) ] in
  let args params xs =
    if List.length params = List.length xs then List.iter2 (fun p x -> flow (roots x) p) params xs
    else (from_others (List.concat params); box (List.concat_map roots xs)) in
  let rec family (m : meth) = m :: List.concat_map family m.moverrides in
  let call_meth (m : meth) xs = List.iter (fun (m : meth) -> args (params_of m.mloc m.mcls.cmod m.msig.params) xs) (family m) in
  let some = List.filter_map Fun.id in
  (* (an operation of dynamic code that leaves nothing of its operands anywhere) *)
  let leaves_none spec = List.mem spec [ "len"; "truth"; "repr"; "str"; "format"; "contains"; "notcontains"; "eq"; "ne"; "builtin:len"; "builtin:repr"; "builtin:str"; "builtin:print"; "builtin:bool" ] in
  let expr (x : expr) = match x.e with
    | Call (Builtin { bk = Dyn spec; _ }, _, _) when leaves_none spec -> ()
    | Call (Builtin { bk = AnyBox | Dyn _ | Reflect _; _ }, xs, _) -> box (List.concat_map roots xs)
    | Call (Builtin b, (l :: _ as xs), _) when b.info.writes_receiver -> flow (List.concat_map roots (List.tl xs)) (some (roots l))
    | Call ((Func f | Generic (f, _)), xs, _) -> args (params_of f.floc_ f.fmod f.fsig.params) xs
    | Call ((Method m | GenericMethod (m, _)), _ :: xs, _) -> call_meth m xs
    | Call (Super m, _ :: xs, _) -> args (params_of m.mloc m.mcls.cmod m.msig.params) xs
    | Call (Ctor (c, _), xs, _) -> (
      match init_source c with
      | `Own m when not (is_dinit m) -> args (params_of m.mloc m.mcls.cmod m.msig.params) xs
      | _ -> flow (List.concat_map roots xs) (List.filter_map (fun (f : field) -> if lists f.fty then Some (field f) else None) (c.dfields @ c.fields)))
    | CallValue (_, xs, _) -> box (List.concat_map roots xs)
    | FuncRef f | GenericRef (f, _) | Closure f -> value_of_func f
    | BoundMethod (_, m) -> List.iter value_of_meth (family m)
    | _ -> () in
  let body ~ret b =
    let rec stmt (s : stmt) =
      let bound (v : var) = if lists v.vty then [ var ~at:s.sloc v ] else [] in
      (match s.s with
       | Assign (v, x) | AugLocal (v, _, x) | ForList (v, x, _) | ForIter (v, x, _) -> flow (roots x) (bound v)
       | Unpack (vs, x) -> flow (roots x) (List.concat_map bound vs)
       | SetField (_, _, f, x) | AugField (_, _, f, _, x) -> if lists f.fty then flow (roots x) [ field f ]
       | SetIndex (l, i, x) | AugIndex (l, i, _, x) -> flow (roots i @ roots x) (some (roots l))
       | Return (Some x) -> flow (roots x) ret
       | Yield (x, v) | YieldFrom (x, v) | Await (x, v) ->
         flow (roots x) ret;
         let sent = List.concat_map bound (Option.to_list v) in
         flow (roots x) sent; if sent <> [] then from_others sent
       | BaseInit (m, xs, _) -> if is_dinit m then (from_others (some (List.concat_map roots xs)); box (List.concat_map roots xs)) else args (params_of m.mloc m.mcls.cmod m.msig.params) xs
       | _ -> ());
      List.iter (iter_expr expr) (stmt_exprs s);
      List.iter (List.iter stmt) (sub_blocks s) in
    List.iter stmt b in
  let func (f : func) =
    here := file_of f.fmod;
    ignore (params_of f.floc_ f.fmod f.fsig.params);
    body ~ret:(if lists f.fsig.ret || f.generator <> None then [ place (Result_of f.name) f.fsig.ret ] else []) f.body in
  List.iter func (program_funcs p);
  List.iter (fun (m : module_) -> Option.iter func m.main) p.modules;
  List.iter (fun (m : meth) ->
      here := file_of m.mcls.cmod;
      ignore (params_of m.mloc m.mcls.cmod m.msig.params);
      body ~ret:(if lists m.msig.ret then [ place (Result_of m.mname) m.msig.ret ] else []) m.mbody) (program_meths p);
  List.iter (fun (c : cls) ->
      List.iter (fun (f : Hir.field) -> if lists f.fty then from_others [ field f ]) c.fields;
      List.iter value_of_meth c.methods) (handed_out ~given p);
  (* (what it gives by name: a variable may be set, a function called) *)
  List.iter (fun (v : Hir.var) -> if lists v.vty then from_others [ var v ]) (fst named);
  List.iter value_of_func (snd named);
  Hashtbl.iter (fun x () -> if Hashtbl.mem nested x then Hashtbl.replace theirs x ()) boxed;
  let changed = ref true in
  while !changed do
    changed := false;
    let add x = if not (Hashtbl.mem theirs x) then (Hashtbl.replace theirs x (); changed := true) in
    List.iter (fun (s, d) ->
        if Hashtbl.mem theirs s then add d;
        if Hashtbl.mem theirs d && Hashtbl.mem nested s && Hashtbl.mem nested d then add s) !edges
  done;
  let is = Hashtbl.mem theirs in
  fun ((path, _) as k) -> match Hashtbl.find_opt owners k with
    | None -> true
    | Some _ when Hashtbl.mem callables k -> false   (* (a function: with what its own hints say. drop_at, where they are gone) *)
    | Some (Attribute n) -> not (Hashtbl.mem places (Of_objects n)) || is (Of_objects n)
    | Some (Gives n) -> not (Hashtbl.mem places (Result_of n)) || is (Result_of n)
    | Some (Variable (n, None)) ->
      (match List.filter (fun (_, at) -> at = None) (Hashtbl.find_all variables (path, n)) with [] -> true | vs -> List.exists (fun (v, _) -> is (Var v)) vs)
    | Some (Variable (n, Some f)) ->
      let inside = List.filter (fun (_, at) -> match at with Some l -> holds l { A.desc = A.Constant A.None_; loc = f } | None -> false) (Hashtbl.find_all variables (path, n)) in
      inside = [] || List.exists (fun (v, _) -> is (Var v)) inside

(* The hints of a list that the name [o] has, in the module [path] or in any: they are back. Whether there was one *)
let back path o =
  let found = Hashtbl.fold (fun ((q, _) as k) owner l -> if owner = o && (path = None || path = Some q) && Hashtbl.mem dropped k then k :: l else l) owners [] in
  List.iter (fun k -> Hashtbl.replace kept k (); Hashtbl.remove dropped k; Hashtbl.remove in_place k) found;
  found <> []
(* ... of a variable at a place: of the functions around, the innermost that gives the name a hint *)
let variable path (l : A.loc) n =
  let l = A.written l in
  let around = Hashtbl.fold (fun (q, _) o acc -> match o with
      | Variable (x, Some f) when q = path && x = n && holds l { A.desc = A.Constant A.None_; loc = f } -> f :: acc
      | _ -> acc) owners [] in
  match List.sort (fun (a : A.loc) (b : A.loc) -> compare (b.line, b.col) (a.line, a.col)) around with
  | f :: _ -> back (Some path) (Variable (n, Some f))
  | [] -> back (Some path) (Variable (n, None))
(* A list of lists, or a dict of other types than dynamic code's, that an Any cannot hold: the hints of the names in the statement go, as a loaded module is to have
   that very list. [any]: so for another error, which the program has with all its names Anys *)
let unboxed_text = "where Any is expected: only a "
let drop_at ?(any = false) file (l : A.loc) msg =
  let n = String.length unboxed_text and len = String.length msg in
  let rec has i = i + n <= len && (String.sub msg i n = unboxed_text || has (i + 1)) in
  (* (a function that takes or gives lists, as a value: what its own hints say of them) *)
  let of_value = String.starts_with ~prefix:"a function of " msg in
  match if any || of_value || has 0 then tree file else None with
  | None -> false
  | Some (path, m) -> (
    match Anys.find path None [] m.body (A.written l) with
    | None -> false
    | Some (s, fns) ->
      let l = A.written l in
      let of_name o = Hashtbl.fold (fun ((q, _) as k) owner acc -> if owner = o && q = path && not (Hashtbl.mem dropped k || Hashtbl.mem kept k) then k :: acc else acc) owners [] in
      let drop_keys ks = List.iter (fun k -> lists_dropped := true; Option.iter (Hashtbl.replace in_place k) (Hashtbl.find_opt callables k); Hashtbl.replace dropped k ("a name given to a loaded module", "a list of that type would be a copy of the one that a module loaded while the program runs has")) ks; ks <> [] in
      let one (e : A.expr) = match e.desc with
        | (A.Name n | A.Attribute (_, n)) when of_value ->
          drop_keys (Hashtbl.fold (fun k f acc -> if f = n && Hashtbl.mem owners k && not (Hashtbl.mem dropped k || Hashtbl.mem kept k) then k :: acc else acc) of_function [])
        | A.Name n ->
          let around = Hashtbl.fold (fun (q, _) o acc -> match o with
              | Variable (x, Some f) when q = path && x = n && holds l { A.desc = A.Constant A.None_; loc = f } -> f :: acc
              | _ -> acc) owners [] in
          (match List.sort (fun (a : A.loc) (b : A.loc) -> compare (b.line, b.col) (a.line, a.col)) around with
           | f :: _ -> drop_keys (of_name (Variable (n, Some f)))
           | [] -> drop_keys (of_name (Variable (n, None)) @ if any then of_name (Gives n) else []))
        | A.Attribute (_, n) -> drop_keys (of_name (Attribute n) @ if any then of_name (Gives n) else [])
        | _ -> false in
      let found = ref false in
      let all es = List.iter (fun e -> ignore (W.exists_expr (fun e -> if one e then found := true; false) e)) es in
      all (W.own_exprs s);
      (match s.s, fns with
       | A.AnnAssign (t, _, _, _), _ -> if one t || (match t.desc with A.Name n -> drop_keys (of_name (Attribute n)) | _ -> false) then found := true
       | A.Return _, fn :: _ -> if drop_keys (of_name (Gives fn.f.fname)) then found := true
       | _ -> ());
      (* (what gives its value to a name without a hint: `for r in rows(2)`) *)
      if any && not !found then begin
        let names = ref [] in
        List.iter (fun e -> ignore (W.exists_expr (fun (e : A.expr) -> (match e.desc with A.Name n -> names := n :: !names | _ -> ()); false) e)) (W.own_exprs s);
        let binds (t : A.expr) = W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name n -> List.mem n !names | _ -> false) t in
        let rec look (s : A.stmt) =
          (match s.s with
           | A.Assign (ts, v) when List.exists binds ts -> all [ v ]
           | A.For (t, v, _, _) when binds t -> all [ v ]
           | _ -> ());
          List.iter (List.iter look) (W.blocks s) in
        List.iter look (match fns with fn :: _ -> fn.f.body | [] -> m.body)
      end;
      !found)

(* ... of the names in the statement of an error that no name is an Any for: with all of them Anys the program would be slower *)
let back_at file (l : A.loc) =
  match tree file with
  | None -> false
  | Some (path, m) -> (
    match Anys.find path None [] m.body (A.written l) with
    | None -> false
    | Some (s, _) ->
      let names = ref [] in
      List.iter (fun e -> ignore (W.exists_expr (fun (e : A.expr) -> (match e.desc with A.Name n -> names := n :: !names | _ -> ()); false) e)) (W.own_exprs s);
      List.fold_left (fun any n -> variable path l n || any) false !names)
let () = Anys.hint_back := (fun file l -> back_at file l || (!any_lists && not !keep_lists && drop_at ~any:true file l ""))

(* Typed code is given a list by a name whose hint was dropped (`typed.sort_it(xs)`, `Stack(xs)`): with its hint the name holds a list that typed code
   takes as it is, and a loaded module too, by reference; without it typed code would have a copy. So the hints of the names that such a list comes
   from are back. Not where it is only read. Whether there was one; [file_of]: a module's path *)
let given_to_typed ~(file_of : string -> string option) (p : Hir.program) =
  let open Hir in
  Given.run p;
  let found = ref false in
  let back path o = if back path o then found := true in
  let variable path l n = if variable path l n then found := true in
  let body md (b : stmt list) = match file_of md with
    | Some path when Hashtbl.fold (fun (q, _) _ any -> any || q = path) dropped false ->
      let from = Hashtbl.create 8 and seen = Hashtbl.create 8 in
      let rec statement (s : stmt) =
        (match s.s with
         | Assign (v, x) | ForList (v, x, _) | ForIter (v, x, _) -> Hashtbl.add from v.vid x
         | Unpack (vs, x) -> List.iter (fun (v : var) -> Hashtbl.add from v.vid x) vs
         | _ -> ());
        List.iter (List.iter statement) (sub_blocks s) in
      List.iter statement b;
      let rec source (x : expr) = match x.e with
        | Local v when not (Hashtbl.mem seen v.vid) ->
          Hashtbl.replace seen v.vid ();
          (match v.vglobal with
           | Some md -> back (file_of md) (Variable (v.vname, None))
           | None -> variable path x.loc v.vname);
          List.iter source (Hashtbl.find_all from v.vid)
        | Local _ -> ()
        | Field (o, _, f) -> back None (Attribute f.fname); source o
        | Call (Func f, _, _) -> back (file_of f.fmod) (Gives f.name)
        | Call (Method m, o :: _, _) -> back None (Gives m.mname); source o
        | Call (Builtin { bk = Dyn spec; _ }, xs, _) ->
          (match String.index_opt spec ':' with
           | Some i ->
             let n = String.sub spec (i + 1) (String.length spec - i - 1) in
             let n = match String.index_opt n '/' with Some i -> String.sub n 0 i | None -> n in
             (match String.sub spec 0 i with "getattr" -> back None (Attribute n) | "callmethod" -> back None (Gives n) | _ -> ())
           | None -> ());
          (match xs with y :: _ -> source y | [] -> ())
        | _ -> List.iter source (children x) in
      let converted (x : expr) = match x.e with
        | Call (Builtin { bk = DynTo (t, _); _ }, [ from ], _) when holds_list t && t <> TList TAny && not (A.in_loop_copy x.loc) -> Some from
        | _ -> None in
      let given (x : expr) = Option.iter source (converted x) in
      let rec look (x : expr) =
        (match x.e with
         | Call (callee, args, _) when (match callee with Builtin _ -> false | _ -> true) ->
           let lents = match callee with
             | Func f -> Given.func_lents f
             | Method m | Super m -> Given.meth_lents m
             | Ctor (c, _) -> (match init_source c with `Own m when not (is_dinit m) -> Given.meth_lents m | _ -> [])
             | _ -> [] in
           (* (a method's object may stand before its arguments) *)
           let args = let more = List.length args - List.length lents in if lents <> [] && more = 1 then List.tl args else args in
           List.iteri (fun i a -> match converted a with
               | Some _ when List.nth_opt lents i = Some LRead -> ()
               | _ -> given a) args;
           List.iter (fun a -> match converted a with Some from -> look from | None -> look a) args
         | _ -> given x; List.iter look (children x)) in
      let rec all (s : stmt) = List.iter look (stmt_exprs s); List.iter (List.iter all) (sub_blocks s) in
      List.iter all b
    | _ -> () in
  List.iter (fun (f : func) -> body f.fmod f.body) (program_funcs p);
  List.iter (fun (m : meth) -> body m.mcls.cmod m.mbody) (program_meths p);
  !found

(* The lines of `--report=types` *)
let lines ~file path =
  Hashtbl.fold (fun (p, (line, col)) (what, why) acc -> if p = path then ((line, col), what, why) :: acc else acc) dropped []
  |> List.sort compare
  |> List.map (fun ((line, col), what, why) -> Printf.sprintf "%s:%d:%d: hint dropped: of %s, because %s" file line (col + 1) what why)

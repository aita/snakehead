(* SPDX-License-Identifier: MIT *)
(* The hints of dynamic code that None comes to (docs/no-hints.md, "Hints that say nothing").

   CPython reads no hint as a program runs, so a None passes where a hint says `T`, and what is done with it there says what is wrong
   with it, if anything is. A place that the checker sees a `T | None` come to has its hint read as `T | None` in the next load of the
   program (Front.load_program): the whole hint of a parameter, a result, a variable or a field, or a part of it, the `T` of
   `Callable[[T], None]` or of `list[T]`. A program that does not pass so is taken with its hints as they are, and there the None is
   a TypeError where it comes to the hint. SNAKEHEAD_WIDER_HINTS=0 is without this. *)
open Syntax
module A = Ast

type hint = { md : string; at : int * int;  (** the module, and where the whole hint is *)
              path : int list;  (** the part of it: the last step first *)
              part : A.expr }

(* By the module and the hint's place. Lifetime: one program *)
let known : (string * (int * int), int list) Hashtbl.t = Hashtbl.create 8
let modules : (string, string) Hashtbl.t = Hashtbl.create 8   (* the name of each of the program's own that is looked at, by its path *)
let asked = ref false   (* whether this load added one *)
let off = Sys.getenv_opt "SNAKEHEAD_WIDER_HINTS" = Some "0"
(* Which hints are read so: those to which a None may come, also in a value of which nothing is known; those to which one is known to come; none *)
type level = All | Known | Off
let level = ref All
let added = ref 0
let written = ref false   (* whether a None is written where a hint says another type: the other defaults of the kind are looked for at once *)
let note_written () = if not (!written || off || !level = Off) then (written := true; asked := true)
let told = ref false   (* whether the program passed, and what is warned of is being told *)
(* The places of the hints that a module of python mode has in its source, by its name; none for a module of which that is not known (Front). A type that
   the inference found is read with its None too, but leaves no program as it is written *)
let places : (string, (int * int, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 8
let in_source md at = match Hashtbl.find_opt places md with Some t -> Hashtbl.mem t at | None -> true
let reset () = told := false; Hashtbl.reset known; Hashtbl.reset modules; Hashtbl.reset places; written := false; asked := false; added := 0
let any () = Hashtbl.length known > 0
let ever = ref false   (* whether one was added since the load at this level began, also if a later try of it forgot them: Front.load_program *)
let in_module md = Hashtbl.fold (fun (m, _) _ n -> if m = md then n + 1 else n) known 0

let place (e : A.expr) = let l = A.written e.loc in (l.line, l.col)
let is_known h = List.mem h.path (Hashtbl.find_all known (h.md, h.at))
let add h =
  if off || !level = Off || is_known h || not (Hashtbl.fold (fun _ md any -> any || md = h.md) modules false) then false
  else (Hashtbl.add known (h.md, h.at) h.path; asked := true; if in_source h.md h.at then ever := true; incr added; true)

(* (a hint in quotes is what it says) *)
let rec read (e : A.expr) = match e.desc with
  | A.Constant (A.Str s) -> (match Ast_walk.parse_string_annotation e.loc s with e -> read e | exception (Diag.Error _ | Failure _) -> e)
  (* (what [or_none] wrote) *)
  | A.BinOp (a, A.BitOr, { desc = A.Constant A.None_; loc }) when loc = e.loc && a.loc = e.loc -> read a
  | _ -> e

(* (one that is read with its None already) *)
let known_wrap (e : A.expr) = match e.desc with
  | A.BinOp (a, A.BitOr, { desc = A.Constant A.None_; loc }) -> loc = e.loc && a.loc = e.loc
  | _ -> false

let kids (e : A.expr) = match e.desc with
  | A.Subscript (_, { desc = A.Tuple xs; _ }) | A.List xs -> xs
  | A.Subscript (_, x) -> [ x ]
  | A.BinOp (a, A.BitOr, b) -> [ a; b ]
  | _ -> []
let with_kids (e : A.expr) ks = match e.desc, ks with
  | A.Subscript (b, ({ desc = A.Tuple _; _ } as t)), _ -> { e with desc = A.Subscript (b, { t with desc = A.Tuple ks }) }
  | A.List _, _ -> { e with desc = A.List ks }
  | A.Subscript (b, _), [ x ] -> { e with desc = A.Subscript (b, x) }
  | A.BinOp (_, op, _), [ a; b ] -> { e with desc = A.BinOp (a, op, b) }
  | _ -> e

let head (e : A.expr) = match e.desc with
  | A.Subscript ({ desc = A.Name n | A.Attribute (_, n); _ }, _) -> n
  | _ -> ""

let step h i = Option.map (fun k -> { h with path = i :: h.path; part = read k }) (List.nth_opt (kids h.part) i)

(* The hint [e] of a name of [md]: what it says of the value, without ClassVar and the like around it *)
let rec inside h = match head h.part with
  | "ClassVar" | "InitVar" | "Final" | "Annotated" | "ReadOnly" -> Option.bind (step h 0) inside
  | _ -> Some h
let of_hint md (e : A.expr) = inside { md; at = place e; path = []; part = read e }

(* The part of a hint for which [f] gives one, it or a member of the union that it is *)
let rec among f h =
  match f h with
  | Some _ as x -> x
  | None ->
    match h.part.desc, head h.part with
    | A.BinOp (_, A.BitOr, _), _ | _, ("Optional" | "Union") ->
      List.find_map (fun i -> Option.bind (step h i) (among f)) (List.init (List.length (kids h.part)) Fun.id)
    | _ -> None

let function_ k h = among (fun h -> if head h.part = "Callable" && List.length (kids h.part) = 2 then k h else None) h
let parameter i = function_ (fun h -> Option.bind (step h 0) (fun ps -> match ps.part.desc with A.List _ -> step ps i | _ -> None))
let result = function_ (fun h -> step h 1)
(* what a container of that hint holds, a dict its values *)
let item = among (fun h -> match head h.part with
    | "list" | "List" | "set" | "Set" | "deque" -> step h 0
    | "dict" | "Dict" -> step h 1
    | _ -> None)
(* of a tuple's *)
let component i = among (fun h -> match head h.part with "tuple" | "Tuple" -> step h i | _ -> None)
(* what a generator of that hint yields, and returns; what a coroutine gives *)
let yielded = among (fun h -> match head h.part with "Iterator" | "Iterable" | "Generator" -> step h 0 | _ -> None)
let returned h = match head h.part with "Generator" -> step h 2 | "Iterator" | "Iterable" -> None | _ -> Some h   (* (a coroutine's own) *)

(* Whether the whole hint takes None, as it is written *)
let rec says_none (e : A.expr) = match (read e).desc, head (read e) with
  | A.Constant A.None_, _ | (A.Name ("Any" | "object") | A.Attribute (_, "Any")), _ | _, "Optional" -> true
  | A.BinOp _, _ | _, ("Union" | "ClassVar" | "InitVar" | "Final" | "Annotated") -> known_wrap e || List.exists says_none (kids (read e))
  | _ -> known_wrap e

let or_none (e : A.expr) = { e with desc = A.BinOp (e, A.BitOr, { e with desc = A.Constant A.None_ }) }

(* The hints of the module that have a None for their default or their value: `def f(p: P = None)`, `self.p: P = None`. Those of plain types and of the
   module's own classes, which are as they look; any other is found where it is checked *)
let none_defaults md (m : A.module_) =
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some c.cname | _ -> None) m.body in
  let is_none = function Some { A.desc = A.Constant A.None_; _ } -> true | _ -> false in
  let plain h = match (read h).desc, head (read h) with
    | A.Name n, _ -> List.mem n [ "int"; "float"; "str"; "bool"; "bytes" ] || List.mem n classes
    | _, n -> List.mem n [ "list"; "dict"; "set"; "tuple"; "Callable" ] in
  let note h = Option.iter (fun h -> if plain h then Option.iter (fun h -> ignore (add h)) (of_hint md h)) h in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f ->
       let a = f.fargs in
       let ps = a.posonlyargs @ a.args in
       let first = List.length ps - List.length a.defaults in
       List.iteri (fun i (x : A.arg) -> if i >= first && is_none (Some (List.nth a.defaults (i - first))) then note x.annotation) ps;
       List.iter2 (fun (x : A.arg) d -> if is_none d then note x.annotation) a.kwonlyargs a.kw_defaults;
       List.iter stmt f.body
     | A.ClassDef c -> List.iter stmt c.cbody
     | A.AnnAssign (_, h, v, _) when is_none v -> note (Some h)
     | _ -> List.iter (List.iter stmt) (Ast_walk.blocks s)) in
  let before = !asked in
  List.iter stmt m.body;
  asked := before

(* Notes the places of the hints of [m], a module as its source has it *)
let note_source md (m : A.module_) =
  let t = Hashtbl.create 16 in
  let hint = Option.iter (fun h -> Hashtbl.replace t (place h) ()) in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f ->
       let a = f.fargs in
       List.iter (fun (x : A.arg) -> hint x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
       hint f.returns;
       List.iter stmt f.body
     | A.ClassDef c -> List.iter stmt c.cbody
     | A.AnnAssign (_, h, _, _) -> hint (Some h)
     | _ -> List.iter (List.iter stmt) (Ast_walk.blocks s)) in
  List.iter stmt m.body;
  Hashtbl.replace places md t

(* The module with the hints that are known. [whole]: every name of it is an Any, and such a hint too: a `T | None` is used there after a test of None alone *)
let module_ ~whole ~path md (m : A.module_) : A.module_ =
  Hashtbl.replace modules path md;
  if !written && not off && !level <> Off then none_defaults md m;
  if in_module md = 0 then m
  else begin
    let or_none (e : A.expr) = if whole then { e with desc = A.Name Decorate.any_name } else or_none e in
    let hint (e : A.expr) = match Hashtbl.find_all known (md, place e) with
      | [] -> e
      | paths ->
        let rec go path e =
          if not (List.exists (fun p -> List.length p >= List.length path && List.filteri (fun i _ -> i >= List.length p - List.length path) p = path) paths) then e
          else
            let e = read e in
            let e = with_kids e (List.mapi (fun i k -> go (i :: path) k) (kids e)) in
            if List.mem path paths then or_none e else e in
        go [] e in
    let arg (a : A.arg) = { a with annotation = Option.map hint a.annotation } in
    let rec stmt (s : A.stmt) : A.stmt = match s.s with
      (* (a helper that the compiler wrote, whose hints are its own: Module_values) *)
      | A.FunctionDef f when String.starts_with ~prefix:"_snk_" f.fname -> s
      | A.FunctionDef f ->
        let a = f.fargs in
        let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                             kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
        { s with s = A.FunctionDef { f with fargs; returns = Option.map hint f.returns; body = List.map stmt f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
      | A.AnnAssign (t, h, v, simple) -> { s with s = A.AnnAssign (t, hint h, v, simple) }
      | _ -> Ast_walk.map_blocks (List.map stmt) s in
    { A.body = List.map stmt m.body }
  end

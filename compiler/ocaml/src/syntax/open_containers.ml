(* SPDX-License-Identifier: MIT *)
(* The option open in [exports]: the containers of a module that a module loaded while the program runs may put anything in, as in CPython:
   `registry = {}` at its top or in a class's body, `self.items = []` in a method, with a hint or without.

   Without the option typed code gives one without a hint the types of what the program puts in it, and a value of another type is a
   TypeError. With it the module is dynamic code (Driver.Exports.first_opened), whose names without a hint hold any type. *)
module A = Ast

let made = [ "list"; "dict"; "set"; "defaultdict"; "OrderedDict"; "Counter"; "deque"; "ChainMap" ]

let container (e : A.expr) = match e.desc with
  | A.List _ | A.Dict _ | A.Set _ | A.ListComp _ | A.DictComp _ | A.SetComp _ -> true
  | A.Call ({ desc = A.Name n | A.Attribute (_, n); _ }, _, _) -> List.mem n made
  | _ -> false

let shown n = not (String.starts_with ~prefix:"_" n)

(* Each name, as `registry`, `Store.kinds` or `Store.items`, with its place *)
let of_module (m : A.module_) =
  let found = ref [] and hinted = Hashtbl.create 8 in
  let add n loc = if not (List.mem_assoc n !found) then found := (n, loc) :: !found in
  let rec walk ~cls ~self (s : A.stmt) =
    let at = match cls with Some c -> c ^ "." | None -> "" in
    match s.s with
    | A.Assign (targets, v) when container v ->
      List.iter (fun (t : A.expr) -> match t.desc, self with
          | A.Name n, None when shown n -> add (at ^ n) t.loc
          | A.Attribute ({ desc = A.Name o; _ }, n), Some me when o = me && shown n -> add (at ^ n) t.loc
          | _ -> ()) targets
    | A.AnnAssign (t, _, _, _) -> (
      match t.desc with
      | A.Name n when self = None -> Hashtbl.replace hinted (at ^ n) ()
      | A.Attribute (_, n) -> Hashtbl.replace hinted (at ^ n) ()
      | _ -> ())
    | A.ClassDef c when cls = None && self = None && shown c.cname -> List.iter (walk ~cls:(Some c.cname) ~self:None) c.cbody
    | A.FunctionDef f when cls <> None && self = None -> (
      match f.fargs.posonlyargs @ f.fargs.args with
      | me :: _ -> List.iter (walk ~cls ~self:(Some me.name)) f.body
      | [] -> ())
    | A.FunctionDef _ | A.ClassDef _ -> ()
    | _ -> List.iter (List.iter (walk ~cls ~self)) (Ast_walk.blocks s) in
  List.iter (walk ~cls:None ~self:None) m.body;
  List.filter (fun (n, _) -> not (Hashtbl.mem hinted n)) (List.rev !found)

(* -- those with a hint ----------------------------------------------------------------- *)

let types = [ "list"; "dict"; "set"; "List"; "Dict"; "Set"; "defaultdict"; "DefaultDict"; "OrderedDict"; "Counter"; "deque"; "Deque"; "ChainMap"; "MutableMapping"; "MutableSequence"; "MutableSet" ]

(* The hint [h] with an Any for a container's type; None: it is of none *)
let rec opened (h : A.expr) : A.expr option =
  let last (e : A.expr) = match e.desc with A.Name n | A.Attribute (_, n) -> n | _ -> "" in
  match h.desc with
  | A.Subscript (w, t) when List.mem (last w) [ "ClassVar"; "Final" ] -> Option.map (fun t -> { h with desc = A.Subscript (w, t) }) (opened t)
  | A.Subscript (w, _) when last w = "Optional" -> (match h.desc with A.Subscript (_, t) when opened t <> None -> Some { h with desc = A.Name "Any" } | _ -> None)
  | A.BinOp (a, A.BitOr, b) when opened a <> None || opened b <> None -> Some { h with desc = A.Name "Any" }
  | A.Subscript (t, _) when List.mem (last t) types -> Some { h with desc = A.Name "Any" }
  | A.Name n | A.Attribute (_, n) when List.mem n types -> Some { h with desc = A.Name "Any" }
  | _ -> None

(* The module with the hints of such containers as an Any's: of the names of its top, of a class's body (a dataclass's fields too) and of what
   methods give self. The hints of parameters and results stay, and those of names that begin with _ *)
let without_hints (m : A.module_) : A.module_ =
  let used = ref false in
  let rec walk ~cls ~self (s : A.stmt) : A.stmt =
    match s.s with
    | A.AnnAssign (t, h, v, simple) ->
      let seen = match t.desc, self with
        | A.Name n, None -> shown n
        | A.Attribute ({ desc = A.Name o; _ }, n), Some me -> o = me && shown n
        | _ -> false in
      (match if seen then opened h else None with
       | Some h -> used := true; { s with s = A.AnnAssign (t, h, v, simple) }
       | None -> s)
    | A.ClassDef c when cls = None && self = None && shown c.cname -> { s with s = A.ClassDef { c with cbody = List.map (walk ~cls:(Some c.cname) ~self:None) c.cbody } }
    | A.FunctionDef f when cls <> None && self = None -> (
      match f.fargs.posonlyargs @ f.fargs.args with
      | me :: _ -> { s with s = A.FunctionDef { f with body = List.map (walk ~cls ~self:(Some me.name)) f.body } }
      | [] -> s)
    | A.FunctionDef _ | A.ClassDef _ -> s
    | _ -> Ast_walk.map_blocks (List.map (walk ~cls ~self)) s in
  let body = List.map (walk ~cls:None ~self:None) m.body in
  if !used then { A.body = Implicit_import.add ~m:"typing" "Any" body } else m

(* The files that it is of. Set for one program (Driver.Exports.first_opened) *)
let files : string list ref = ref []

let has_some m = without_hints m != m || of_module m <> []

(* SPDX-License-Identifier: MIT *)
(* A typed module's Enum in dynamic code (docs/design/microcontroller.md, 9.12).
   In typed code its member is a value of the compiler's own, a position; in dynamic code a member is an
   object, one for each, of a class like any other. So a typed module that dynamic code imports has a
   twin beside it, a module of dynamic code made here with a class for each of its Enums:

       class Color(Enum):                 # snakehead: mode=python
           RED = 1                        class Color(Enum):
           def shout(self) -> str: ...        RED = 1
                                              def shout(self): return _own_Color(self).shout()
                                          from shapes import Color as _t_Color
                                          def _own_Color(m) -> _t_Color: return m
                                          <enum_twin>("shapes", "Color", [Color.RED])

   In dynamic code the name shapes.Color is the twin's class (Front rewrites the imports), and where a
   typed value becomes an Any, or an Any a typed value, the runtimes turn a position into the member and
   back, by what <enum_twin> gave them. *)

module A = Syntax.Ast

let twin_call = "<enum_twin>"

(* the twin of module [m]: beside it in its package *)
let prefix = "_dyn_enums_"
let twin_name m = match String.rindex_opt m '.' with
  | Some k -> String.sub m 0 (k + 1) ^ prefix ^ String.sub m (k + 1) (String.length m - k - 1)
  | None -> prefix ^ m

(* and the module a twin is of, as the program sees it: <enum 'Color'> of shapes *)
let python_name m =
  let dir, last = match String.rindex_opt m '.' with
    | Some k -> (String.sub m 0 (k + 1), String.sub m (k + 1) (String.length m - k - 1))
    | None -> ("", m) in
  let n = String.length prefix in
  if String.starts_with ~prefix last then dir ^ String.sub last n (String.length last - n) else m
let is_twin m = python_name m <> m
(* the same of a module's C++ name (Front_find.cpp_module_name keeps no two underscores together) *)
let twin_cname md =
  let s = twin_name md in
  let b = Buffer.create (String.length s) in
  String.iteri (fun i c -> if not (c = '_' && i > 0 && s.[i - 1] = '_') then Buffer.add_char b c) s;
  Buffer.contents b

let kinds = [ "Enum"; "IntEnum"; "StrEnum" ]

(* What the values of an Enum's members are where each is written as a constant of one type (auto() gives an int, but in a
   StrEnum), by the class's body; none where something of the class may give a member another *)
let value_kind (c : A.classdef) : [ `Int | `Float | `Str ] option =
  let str_enum = List.exists (fun (b : A.expr) -> match b.desc with A.Name n | A.Attribute (_, n) -> n = "StrEnum" | _ -> false) c.bases in
  let rec kind (v : A.expr) = match v.desc with
    | A.Constant (A.Int _) -> Some `Int | A.Constant (A.Float _) -> Some `Float | A.Constant (A.Str _) -> Some `Str
    | A.UnaryOp (A.USub, ({ desc = A.Constant (A.Int _ | A.Float _); _ } as x)) -> kind x
    | A.Call ({ desc = A.Name "auto" | A.Attribute ({ desc = A.Name "enum"; _ }, "auto"); _ }, [], []) when not str_enum -> Some `Int
    | _ -> None in
  let sunder n = String.starts_with ~prefix:"_" n && String.ends_with ~suffix:"_" n in
  let special = List.exists (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f -> List.mem f.fname [ "__new__"; "_missing_"; "_generate_next_value_"; "value"; "_value_" ]
      | A.AnnAssign _ -> true
      | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> match t.desc with A.Name n -> sunder n && n <> "_order_" | _ -> true) ts
      | _ -> false) c.cbody
                || Syntax.Ast_walk.exists_attribute "_value_" c.cbody in
  let kinds = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Assign (ts, v) when not (List.exists (fun (t : A.expr) -> match t.desc with A.Name n -> sunder n | _ -> false) ts) -> [ kind v ]
      | _ -> []) c.cbody in
  match kinds with
  | Some k :: rest when not special && List.for_all (( = ) (Some k)) rest -> Some k
  | _ -> None

(* The Enums of a module's top, each with its kind. A Flag's values combine: it has none. *)
let enums_of (m : A.module_) : (A.stmt * A.classdef * string) list =
  let names = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "enum", aliases, 0) -> List.map (fun (a : A.alias) -> (Option.value a.asname ~default:a.aname, a.aname)) aliases
      | _ -> []) m.body in
  let modules = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Import aliases -> List.filter_map (fun (a : A.alias) -> if a.aname = "enum" then Some (Option.value a.asname ~default:"enum") else None) aliases
      | _ -> []) m.body in
  List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef ({ bases = [ b ]; _ } as c) -> (
        let kind = match b.desc with
          | A.Name n -> List.assoc_opt n names
          | A.Attribute ({ desc = A.Name m; _ }, k) when List.mem m modules -> Some k
          | _ -> None in
        let member (b : A.stmt) = match b.s with A.Assign ([ { desc = A.Name _; _ } ], _) -> true | _ -> false in
        match kind with
        | Some k when List.mem k kinds && List.exists member c.cbody -> Some (s, c, k)
        | _ -> None)
      | _ -> None) m.body

(* The twins made for the program, by name: the path they have for the loader, the source and the tree;
   and which Enums have one (by their module's C++ name). Lifetime: one program. *)
let made : (string, string * (string * A.module_)) Hashtbl.t = Hashtbl.create 4
let has : (string * string, unit) Hashtbl.t = Hashtbl.create 8
let mods : (string, string) Hashtbl.t = Hashtbl.create 4   (* the twins' C++ names, each with its module's *)
let reset () = Hashtbl.reset made; Hashtbl.reset has; Hashtbl.reset mods

(* What a program read as HIR has (its modules are all there is of it) *)
let read (p : Hir.module_ list) =
  reset ();
  List.iter (fun (m : Hir.module_) ->
      if List.exists (fun (t : Hir.module_) -> t.mod_name = twin_cname m.mod_name) p then begin
        Hashtbl.replace mods (twin_cname m.mod_name) m.mod_name;
        List.iter (function
            | Hir.IEnum ({ ekind = EPlain | EIntEnum | EStrEnum; _ } as en) -> Hashtbl.replace has (en.emod, en.ename) ()
            | _ -> ()) m.items
      end) p

let has_twin (en : Hir.enum_) = Hashtbl.length has > 0 && Hashtbl.mem has (en.emod, en.ename)

let make name ~cname (m : A.module_) : A.module_ =
  let enums = enums_of m in
  (* the statements added are at places of their own, after the module's last line (a place tells two
     definitions apart) *)
  let next = ref (List.fold_left (fun n (s : A.stmt) -> max n s.sloc.end_line) 0 m.body + 1) in
  let lines fmt = Printf.ksprintf (fun s ->
      let at = String.make !next '\n' in
      next := !next + 4;
      (Syntax.Parse.module_ (at ^ s)).body) fmt in
  let one ((s : A.stmt), (c : A.classdef), kind) =
    let l = s.sloc in
    let mk d = A.mk d l in
    let name_ n = mk (A.Name n) in
    let own = mk (A.Call (name_ ("_own_" ^ c.cname), [ name_ "self" ], [])) in
    let members = List.filter_map (fun (b : A.stmt) -> match b.s with A.Assign ([ { desc = A.Name n; _ } ], _) when n.[0] <> '_' -> Some n | _ -> None) c.cbody in
    let body = List.concat_map (fun (b : A.stmt) ->
        match b.s with
        | A.Assign ([ { desc = A.Name n; _ } ], v) when n.[0] <> '_' ->
          let v = match v.desc with
            | A.Call ({ desc = A.Name _ | A.Attribute ({ desc = A.Name _; _ }, "auto"); _ }, [], []) -> mk (A.Call (name_ "auto", [], []))
            | _ -> v in
          [ { b with s = A.Assign ([ name_ n ], v) } ]
        | A.FunctionDef f ->
          let is d = List.exists (fun (e : A.expr) -> e.desc = A.Name d) f.decorators in
          let a = f.fargs in
          let plain (x : A.arg) = { x with annotation = None } in
          let bare = { a with posonlyargs = List.map plain a.posonlyargs; args = List.map plain a.args; kwonlyargs = List.map plain a.kwonlyargs;
                              vararg = Option.map plain a.vararg; kwarg = Option.map plain a.kwarg } in
          let given = a.posonlyargs @ a.args in
          let arg (x : A.arg) = name_ x.name in
          let call callee args =
            mk (A.Call (callee, args @ (match a.vararg with Some v -> [ mk (A.Starred (arg v)) ] | None -> []),
                        List.map (fun (x : A.arg) -> { A.arg = Some x.name; value = arg x; kloc = l }) a.kwonlyargs
                        @ (match a.kwarg with Some v -> [ { A.arg = None; value = arg v; kloc = l } ] | None -> []))) in
          let value =
            if is "staticmethod" then call (mk (A.Attribute (name_ ("_t_" ^ c.cname), f.fname))) (List.map arg given)
            else match f.fname with
              | "__str__" -> mk (A.Call (name_ "str", [ own ], []))
              | "__repr__" -> mk (A.Call (name_ "repr", [ own ], []))
              | n when is "property" -> mk (A.Attribute (own, n))
              | n -> call (mk (A.Attribute (own, n))) (match given with _ :: rest -> List.map arg rest | [] -> []) in
          (* (a function that gives nothing: the call a statement) *)
          let none = match f.returns with Some { desc = A.Constant A.None_; _ } -> true | _ -> false in
          [ { b with s = A.FunctionDef { f with fargs = bare; returns = None; type_params = [];
                                                body = [ { A.s = (if none then A.Expr value else A.Return (Some value)); sloc = l } ] } } ]
        | A.Expr { desc = A.Constant (A.Str _); _ } -> [ b ]
        | _ -> []) c.cbody in
    ({ s with s = A.ClassDef { c with bases = [ name_ kind ]; cdecorators = []; cbody = body } },
     lines "from %s import %s as _t_%s\n" name c.cname c.cname
     @ lines "def _own_%s(m) -> _t_%s:\n    return m\n" c.cname c.cname
     @ [ { A.s = A.Expr (mk (A.Call (name_ twin_call,
                                    [ mk (A.Constant (A.Str cname)); mk (A.Constant (A.Str c.cname));
                                      mk (A.List (List.map (fun n -> mk (A.Attribute (name_ c.cname, n))) members)) ], []))); sloc = (incr next; { l with line = !next; end_line = !next }) } ]) in
  let classes, rest = List.split (List.map one enums) in
  { A.body = (Syntax.Parse.module_ "from enum import Enum, IntEnum, StrEnum, auto\n").body @ classes @ List.concat rest }

(* SPDX-License-Identifier: MIT *)
(* Type inference (COMPILER.md, "Inference"; the design is, revision 2). It
   fills the hints a program leaves out (parameters, results, locals and fields bound to [],
   {}, set() or None, PEP 695 type parameters of functions called with several types) in the
   syntax tree, and the checker then checks the filled program as if they were written; it stays
   the judge. Written hints are fixed; an error names the slot and the hint that settles it.
   Inference never writes Any, but in a dynamic module (Anys).

   The engine is the checker itself (Implicit): in an inference run an unannotated function is
   an implicit template, checked once per tuple of argument types from the roots. This module
   runs those runs to their end, turns each function's instances into one signature (joins:
   T | None and a nominal base; then a bare type parameter where the body never inspects the
   values; a union where it narrows them; constraints last, checked once per constraint), and
   writes the result into the tree, into `snakehead check --report=types`'s lines, into the source
   text (`-X emit-annotated`, until `snakehead fmt` prints the filled tree) and into the record of
   written hints (D6: a recorded hint unchanged in the source is inferred again). *)

module A = H1.Tree
module W = H1.Walk
module B = H1.Bodies
module S = Syntax.Ast
module SW = Syntax.Ast_walk
open Hir

type unit_in = {
  py : string;  (** its Python name *)
  cname : string;  (** its C++ module name *)
  display : string;  (** its file, as errors name it *)
  path : string;
  ast : A.module_;
  reachable : string list;
  imports : (string * (string * string)) list;  (** a name its imports bind -> (module, name) *)
  root : bool;  (** the program's first module *)
  registered : string list;  (** its functions and classes a host finds by name (modules in [exports]) *)
}

(* One way to write a function's hints. *)
type form = {
  params : (A.loc * string) list;  (** by the parameter's place *)
  ret : string option;
  locals : (A.loc * string) list;  (** by the statement's place *)
  tparams : (string * string option) list;  (** type parameters, with their bounds *)
  label : string;  (** what kind of form, for messages *)
}

type fn_fill = {
  fkey : string;
  fu : unit_in;
  fstmt : A.stmt;
  fdef : A.funcdef;
  qual : string;  (** Class.name, outer.name or name *)
  mutable forms : form list;  (** the one written first; the others, tried in turn where the checker rejects it *)
}

type var_fill = { vu : unit_in; vloc : A.loc; vtarget : string; vhint : string; vqual : string }

type result = {
  mutable fns : fn_fill list;
  vars : var_fill list;
  units : unit_in list;
  dropped : (string * A.loc) list;  (** unannotated functions never called (D7), each by its module: not compiled *)
}

let last : result option ref = ref None

(* The record of hints written (D6), read before inference (snakehead check --record FILE). *)
let record_file : string option ref = ref None

(* The record a program's hints are read from and written to (D6): an explicit one, else
   snakehead.hints beside the project file, else beside the program. Set by the loader. *)
let record_used : string option ref = ref None

(* Where the record is written: [record_used]. *)
let record_written : string option ref = ref None

let record_name = "snakehead.hints"

(* snakehead.hints beside the project file, else beside the program. *)
let default_record ~(pfile : string option) ~(root_dir : string) =
  let dir = match pfile with Some p -> Filename.dirname p | None -> root_dir in
  Filename.concat dir record_name

(* The record written when [read] is the one read: that same file. *)
let written_record (read : string) = read

let absolute p = if Filename.is_relative p then Filename.concat (Sys.getcwd ()) p else p

let slashes p =
  let p = String.map (fun c -> if c = '\\' then '/' else c) p in
  String.concat "/" (List.filter (fun x -> x <> ".") (String.split_on_char '/' p))

(* A module's file as the record names it: from the record's directory. *)
let record_path (u_path : string) =
  let f = slashes (absolute u_path) in
  match !record_used with
  | Some r ->
    let d = slashes (absolute (Filename.dirname r)) ^ "/" in
    let n = String.length d in
    if String.length f > n && String.lowercase_ascii (String.sub f 0 n) = String.lowercase_ascii d then String.sub f n (String.length f - n) else f
  | None -> f

let empty units = { fns = []; vars = []; units; dropped = [] }

let error (u : unit_in) loc fmt = Syntax.Diag.file := u.display; Syntax.Diag.error loc fmt

(* -- whether a program leaves hints out -------------------------------------------------- *)

let decorator_names (ds : A.expr list) =
  List.filter_map (fun (d : A.expr) -> match d.desc with
      | A.Name (n, _) -> Some n
      | A.Attribute ({ desc = A.Name (p, _); _ }, a) -> Some (p ^ "." ^ a)
      | A.Call ({ desc = A.Name (n, _); _ }, _, _) -> Some n
      | _ -> None) ds

let own_params ~is_method (f : A.funcdef) =
  let ps = f.fargs.posonlyargs @ f.fargs.args in
  let ps = if is_method && not (List.mem "staticmethod" (decorator_names f.decorators)) then (match ps with _ :: r -> r | [] -> []) else ps in
  ps @ f.fargs.kwonlyargs @ Option.to_list f.fargs.vararg @ Option.to_list f.fargs.kwarg

(* A class with a constrained type parameter (class Box[T: (int, float)]) whose __init__ sets a
   field without a hint: such a field's type may name the parameter, a hint mypy needs written
   (`self.x: T = x * 2`; Check.generic_field_sites). *)
let constrained_fields (c : A.classdef) =
  List.exists (fun (t : A.type_param) -> match t.tbound with Some { desc = S.Tuple _; _ } -> true | _ -> false) c.ctype_params
  && List.exists (fun (m : A.stmt) ->
      match m.s with
      | A.FunctionDef ({ fname = "__init__"; _ } as f) ->
        let rec sets (b : A.stmt list) =
          List.exists (fun (s : A.stmt) ->
              match s.s with
              | A.Assign ([ { desc = A.Attribute ({ desc = A.Name ("self", _); _ }, _); _ } ], _) -> true
              | A.FunctionDef _ | A.ClassDef _ -> false
              | _ -> List.exists sets (W.blocks s)) b in
        sets f.body
      | _ -> false) c.cbody

(* An object of a generic class of the program's, made with nothing: `s = Stack()` *)
let makes_empty (program : A.module_ list) =
  let generic = List.concat_map (fun (m : A.module_) -> List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c when c.ctype_params <> [] -> Some c.cname | _ -> None) m.body) program in
  fun (v : A.expr) -> match v.desc with
    | A.Call (f, [], []) -> (match W.dotted_name f with Some n -> List.mem (List.hd (List.rev (String.split_on_char '.' n))) generic | None -> false)
    | _ -> false

(* Whether any module leaves out a hint the checker needs: a parameter or a result, or an
   empty container bound to a name or a field. Where none does, no inference run happens and
   the program is checked exactly as written. *)
let gaps (program : A.module_ list) =
  let makes_empty = makes_empty program in
  let rec fn ~is_method (f : A.funcdef) =
    f.returns = None || List.exists (fun (x : A.arg) -> x.annotation = None) (own_params ~is_method f) || body f.body
  and body (b : A.stmt list) =
    List.exists (fun (s : A.stmt) ->
        match s.s with
        | A.FunctionDef f -> fn ~is_method:false f
        | A.ClassDef c ->
          List.exists (fun (m : A.stmt) -> match m.s with A.FunctionDef f -> fn ~is_method:true f | _ -> false) c.cbody
          || List.exists (fun (m : A.stmt) -> match m.s with A.AnnAssign (_, ann, None, _) -> Late_attributes.is_mark ann | _ -> false) c.cbody
          || constrained_fields c
        | A.Assign ([ { desc = A.Name _ | A.Attribute _; _ } ], v) when B.empty_holder v || makes_empty v -> true
        | A.Assign ([ { desc = A.Name _; _ } ], { desc = A.Lambda _; _ }) -> true
        | A.Assign ([ { desc = A.Name _ | A.Attribute _; _ } ], v) when W.displays_lambda v -> true
        | _ -> List.exists body (W.blocks s)) b in
  (fn, body)
let has_gaps (units : unit_in list) =
  let _, body = gaps (List.map (fun (u : unit_in) -> u.ast) units) in
  List.exists (fun (u : unit_in) -> body u.ast.body) units

(* Whether the name [n], as the loader writes it, has one of [names] in it: another module's is "m.x", or "m.x#2" *)
let named names =
  let known = Hashtbl.create 16 in
  List.iter (fun n -> Hashtbl.replace known n ()) names;
  fun n -> Hashtbl.mem known n || ((String.contains n '.' || String.contains n '#')
                                   && List.exists (Hashtbl.mem known) (List.concat_map (String.split_on_char '#') (String.split_on_char '.' n)))

(* Every expression and statement of the module, its functions' and classes' too: [look] and [see], given whether it is in a function *)
let rec each_of ?(inside = false) look see (s : A.stmt) =
  see inside s;
  List.iter look (W.own_exprs s); List.iter (List.iter (each_of ~inside look see)) (W.blocks s);
  match s.s with
  | A.FunctionDef f -> List.iter (each_of ~inside:true look see) f.body
  | A.ClassDef c -> List.iter (each_of ~inside look see) c.cbody
  | _ -> ()

(* Whether a body may come to what waits for a record, by [is], without naming it: a function of them is a value somewhere, or a variable of a
   module's top or an attribute is given one or what is made with one. (A local given one is of the body that names it; a result has its
   function's hint, or that function waits too.) *)
let goes_on functions is (m : A.module_) =
  let is_function = named (List.of_seq (Hashtbl.to_seq_keys functions)) in
  let all = ref 0 and called = ref 0 and other = ref false in
  let name (e : A.expr) = match e.desc with A.Name (n, _) | A.Attribute (_, n) -> Some n | _ -> None in
  let is_named is e = Option.fold ~none:false ~some:is (name e) in
  let look e = ignore (W.exists_expr (fun (e : A.expr) ->
      if is_named is_function e then incr all;
      (match e.desc with A.Call (func, _, _) when is_named is_function func -> incr called | _ -> ());
      false) e) in
  let see inside (s : A.stmt) = match s.s with
    | A.Assign (ts, v) ->
      List.iter (fun t -> if is_named is_function t then decr all) ts;
      let local (t : A.expr) = inside && (match t.desc with A.Name _ -> true | _ -> false) in
      if not (List.for_all local ts) && W.exists_expr (is_named is) v then other := true
    | _ -> () in
  List.iter (each_of look see) m.body;
  !other || !all <> !called

(* The names of the functions and variables of the modules' tops that wait for a record (Unchanged). None: a class has such a field or method,
   which a body may come to without naming it. [imported]: the names that the modules' imports give, each with the name it has in its own module. *)
let waiting ~(imported : (string * string) list) (program : A.module_ list) : string list option =
  let functions = Hashtbl.create 16 in
  let makes_empty = makes_empty program in
  let empty v = B.empty_or_none v || W.displays_lambda v || makes_empty v || (match v.A.desc with A.Lambda _ -> true | _ -> false) in
  let gap (s : A.stmt) = Unchanged.declares_gaps ~constrained:constrained_fields ~empty { A.body = [ s ] } in
  let contains_locals n = match String.index_opt n '<' with Some i -> String.starts_with ~prefix:"<locals>." (String.sub n i (String.length n - i)) | None -> false in
  let one (m : A.module_) =
    let rec names acc (b : A.stmt list) = List.fold_left (fun acc (s : A.stmt) -> match s.s with
        | A.FunctionDef f ->
          if f.returns = None || List.exists (fun (x : A.arg) -> x.annotation = None) (own_params ~is_method:false f) then (Hashtbl.replace functions f.fname (); f.fname :: acc) else acc
        | A.Assign (ts, v) when empty v ->
          if W.displays_lambda v || (match v.desc with A.Lambda _ -> true | _ -> false) then
            List.iter (fun (t : A.expr) -> match t.desc with A.Name (n, _) -> Hashtbl.replace functions n () | _ -> ()) ts;
          List.fold_left (fun acc (t : A.expr) -> match t.desc with A.Name (n, _) -> n :: acc | _ -> raise Exit) acc ts
        | A.ClassDef c when gap s ->
          (* (one made in a function, whose objects are of its base's type outside it: that function names it) *)
          let rest = List.filter (fun (d : A.stmt) -> match d.s with A.FunctionDef f -> f.fname <> "__init__" | _ -> true) c.cbody in
          if contains_locals c.cname && not (gap { s with s = A.ClassDef { c with cbody = rest } }) then c.cname :: acc else raise Exit
        | A.AnnAssign (_, ann, None, _) when Late_attributes.is_mark ann -> raise Exit
        | _ -> List.fold_left names acc (W.blocks s)) acc b in
    names [] m.body in
  match List.concat_map one program with
  | exception Exit -> None
  | [] -> Some []
  | found ->
    (* ... and by the names that an import gives them, or an import of such a name *)
    let rec given found =
      let more = List.filter_map (fun (local, n) -> if List.mem n found && not (List.mem local found) then Some local else None) imported in
      if more = [] then found else given (List.sort_uniq compare (more @ found)) in
    let found = given (List.sort_uniq compare found) in
    if List.exists (goes_on functions (named found)) program then None else Some found

(* The places of the functions of the module's top and of its classes' methods in which there is no gap, and none of the names [waiting] (Unchanged) *)
let complete (program : A.module_ list) (m : A.module_) waiting =
  let fn, _ = gaps program in
  let is = named waiting in
  let waits = W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name (n, _) | A.Attribute (_, n) -> is n | _ -> false) in
  let rec names (s : A.stmt) = List.exists waits (W.stmt_exprs s) || List.exists (List.exists names) (W.blocks s) || (match s.s with
      | A.FunctionDef f -> List.exists names f.body
      | A.ClassDef c -> List.exists names c.cbody
      | _ -> false) in
  let defs ~is_method = List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f when not (fn ~is_method f) && not (waiting <> [] && List.exists names (s :: f.body)) -> Some s.sloc
      | _ -> None) in
  defs ~is_method:false m.body
  @ List.concat_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> defs ~is_method:true c.cbody | _ -> []) m.body

(* Whether what the module [m] of the [program] declares waits for no record (Unchanged) *)
let is_settled (program : A.module_ list) (m : A.module_) =
  let makes_empty = makes_empty program in
  not (Unchanged.declares_gaps ~constrained:constrained_fields
         ~empty:(fun v -> B.empty_or_none v || W.displays_lambda v || makes_empty v || (match v.desc with A.Lambda _ -> true | _ -> false)) m)

(* -- the functions of the program ---------------------------------------------------------- *)

type fn_info = { ikey : string; iu : unit_in; istmt : A.stmt; idef : A.funcdef; iqual : string; imethod : bool; icls : string option }

let place (u : unit_in) (l : A.loc) = Printf.sprintf "%s:%d:%d" u.cname l.line l.col

let functions (units : unit_in list) : fn_info list =
  List.concat_map (fun (u : unit_in) ->
      let rec nested qual (b : A.stmt list) =
        List.concat_map (fun (s : A.stmt) ->
            match s.s with
            | A.FunctionDef f ->
              { ikey = "def@" ^ place u s.sloc; iu = u; istmt = s; idef = f; iqual = qual ^ "." ^ f.fname; imethod = false; icls = None }
              :: nested (qual ^ "." ^ f.fname) f.body
            | _ -> List.concat_map (nested qual) (W.blocks s)) b in
      List.concat_map (fun (s : A.stmt) ->
          match s.s with
          | A.FunctionDef f ->
            { ikey = u.cname ^ "." ^ f.fname; iu = u; istmt = s; idef = f; iqual = f.fname; imethod = false; icls = None } :: nested f.fname f.body
          | A.ClassDef c ->
            List.concat_map (fun (m : A.stmt) -> match m.s with
                | A.FunctionDef f ->
                  { ikey = u.cname ^ "." ^ c.cname ^ "." ^ f.fname; iu = u; istmt = m; idef = f; iqual = c.cname ^ "." ^ f.fname;
                    imethod = true; icls = Some c.cname }
                  :: nested (c.cname ^ "." ^ f.fname) f.body
                | _ -> []) c.cbody
          | _ -> []) u.ast.body) units

(* -- hints that need no inference: object's methods, overrides of written methods ----------- *)

let object_dunders = [ ("__eq__", ([ "object" ], "bool")); ("__ne__", ([ "object" ], "bool")); ("__hash__", ([], "int"));
                       ("__str__", ([], "str")); ("__repr__", ([], "str")); ("__format__", ([ "str" ], "str"));
                       ("__init__", ([], "None")); ("__bool__", ([], "bool"));
                       ("__len__", ([], "int")) ]

let rec expr_text (e : S.expr) =
  match e.desc with
  | S.Name n -> n
  | S.Attribute (b, x) -> expr_text b ^ "." ^ x
  | S.Subscript (b, i) -> expr_text b ^ "[" ^ (match i.desc with S.Tuple xs -> String.concat ", " (List.map expr_text xs) | _ -> expr_text i) ^ "]"
  | S.Tuple [] -> "()"
  | S.Tuple xs -> "(" ^ String.concat ", " (List.map expr_text xs) ^ ")"
  | S.List xs -> "[" ^ String.concat ", " (List.map expr_text xs) ^ "]"
  | S.Constant S.None_ -> "None"
  | S.Constant S.Ellipsis -> "..."
  | S.Constant (S.Str s) -> "\"" ^ String.escaped s ^ "\""
  | S.Constant (S.Int s) -> s
  | S.Constant (S.Bool b) -> if b then "True" else "False"
  | S.BinOp (a, S.BitOr, b) -> expr_text a ^ " | " ^ expr_text b
  | _ -> "..."

(* The base class's definition a method of [c] overrides: a written one in the program or in a
   host API's stub. *)
let stub_classes : (string, A.classdef) Hashtbl.t = Hashtbl.create 8

let class_def (units : unit_in list) (u : unit_in) name : (unit_in * A.classdef) option =
  let local = List.find_map (fun (s : A.stmt) -> match s.s with A.ClassDef c when c.cname = name -> Some (u, c) | _ -> None) u.ast.body in
  match local with
  | Some x -> Some x
  | None -> (
    match List.assoc_opt name u.imports with
    | Some (m, x) -> (
      match List.find_opt (fun (v : unit_in) -> v.py = m) units with
      | Some v -> List.find_map (fun (s : A.stmt) -> match s.s with A.ClassDef c when c.cname = x -> Some (v, c) | _ -> None) v.ast.body
      | None -> None)
    | None -> Option.map (fun c -> (u, c)) (Hashtbl.find_opt stub_classes name))

(* ... its hints with what the class gives the base's type parameters: class Numbers(Queue[int]) *)
let rec base_method units (u : unit_in) (c : A.classdef) name : A.funcdef option =
  let named (b : A.hint) = match b.desc with
    | S.Subscript (g, i) -> (g, match i.desc with S.Tuple xs -> xs | _ -> [ i ])
    | _ -> (b, []) in
  match c.bases with
  | b :: _ -> (
    let b, args = named b in
    let found n = match class_def units u n, String.rindex_opt n '.' with
      | None, Some i ->
        let md = String.sub n 0 i and x = String.sub n (i + 1) (String.length n - i - 1) in
        List.find_map (fun (v : unit_in) -> if v.py = md then class_def units v x else None) units
      | r, _ -> r in
    match Option.bind (SW.dotted_name b) found with
    | Some (v, bc) ->
      (* (one with the mark of the program's own names overrides what CPython's class has by the name as written: Decl) *)
      let plain = Syntax.Own_member.unmarked name in
      let same n = n = name || (n = plain && not (!Syntax.Own_member.is_ours v.py bc.cname plain)) in
      let f = match List.find_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when same f.fname -> Some f | _ -> None) bc.cbody with
        | Some f -> Some f
        | None -> base_method units v bc name in
      (match f with
       | Some f when args <> [] && List.length args = List.length bc.ctype_params ->
         let given = List.map2 (fun (p : A.type_param) a -> (p.tname, a)) bc.ctype_params args in
         let hint = Option.map (SW.replace_names (fun n _ -> List.assoc_opt n given)) in
         let arg (x : A.arg) = { x with annotation = hint x.annotation } in
         let fa = f.fargs in
         Some { f with returns = hint f.returns;
                       fargs = { fa with posonlyargs = List.map arg fa.posonlyargs; args = List.map arg fa.args; kwonlyargs = List.map arg fa.kwonlyargs;
                                         vararg = Option.map arg fa.vararg; kwarg = Option.map arg fa.kwarg } }
       (* (a generic class's own names say nothing in the class below) *)
       | Some _ when bc.ctype_params <> [] -> None
       | f -> f)
    | None -> None)
  | [] -> None

let imports_copy units =
  List.exists (fun (u : unit_in) ->
      u.py = "copy" || List.exists (fun (_, (m, _)) -> m = "copy") u.imports
      || List.exists (fun (s : A.stmt) -> match s.s with A.Import als -> List.exists (fun (a : A.alias) -> a.aname = "copy") als | _ -> false) u.ast.body) units

(* The hints a method's slots must have whatever its calls: object's (__eq__ takes an object,
   __str__ gives a str) and those of the written method it overrides, with its parameters in
   the same places. *)
let forced_hints units (u : unit_in) (c : A.classdef) (f : A.funcdef) : form option =
  let ps = own_params ~is_method:true f in
  let params = ref [] and ret = ref None in
  (match base_method units u c f.fname with
   | Some b when f.fname <> "__init__" ->
     let bps = own_params ~is_method:true b in
     List.iteri (fun i (x : A.arg) ->
         match (x.annotation, List.nth_opt bps i) with
         | None, Some { annotation = Some a; _ } -> params := (x.aloc, expr_text a) :: !params
         | _ -> ()) ps;
     (* (one that gives a value where the base's gives None keeps it: dynamic code's callers take it) *)
     (match (f.returns, b.returns) with
      | None, Some r when not (S.is_none_type r && B.returns_value f.body) -> ret := Some (expr_text r)
      | _ -> ())
   | _ -> ());
  (* what the written method it overrides does not give (it may be unannotated too, as a chain of
     overrides without hints is): object's *)
  (match List.assoc_opt f.fname object_dunders with
   | Some (pts, r) ->
     List.iteri (fun i (x : A.arg) ->
         match (x.annotation, List.nth_opt pts i) with
         | None, Some t when not (List.mem_assoc x.aloc !params) -> params := (x.aloc, t) :: !params
         | _ -> ()) ps;
     if f.returns = None && !ret = None then ret := Some r
   | None -> ());
  (* copy.deepcopy() calls it by its name, with a memo of its own (stdlib/copy.py) *)
  (match (f.fname, ps) with
   | "__deepcopy__", [ { annotation = None; aloc; _ } ] when !params = [] && imports_copy units -> params := [ (aloc, "object") ]
   | _ -> ());
  if !params = [] && !ret = None then None
  else Some { params = List.rev !params; ret = !ret; locals = []; tparams = []; label = "forced" }

(* -- writing the hints into the tree ------------------------------------------------------ *)

let relocate = SW.relocate

let ann_expr (l : S.loc) text = relocate l (SW.expr_of_text ~made:true text)
(* ... written into the tree of the module [u] *)
let written (u : unit_in) (l : S.loc) text = Hashtbl.replace Types.inferred_anns (u.cname, l) (); ann_expr l text

(* The names hints use, by the module they are imported from *)
let hint_names = [ ("collections.abc", [ "Callable"; "Iterator"; "Generator" ]); ("typing", [ "Annotated"; "Any" ]); ("types", [ "TracebackType" ]) ]

let mentions text n =
  let k = String.length n and m = String.length text in
  let word c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' in
  let rec go i = i + k <= m && ((String.sub text i k = n && (i = 0 || not (word text.[i - 1])) && (i + k = m || not (word text.[i + k]))) || go (i + 1)) in
  go 0

let texts_of (r : result) (u : unit_in) =
  List.concat_map (fun ff ->
      if ff.fu.py <> u.py then [] else
        match ff.forms with
        | f :: _ -> List.map snd f.params @ Option.to_list f.ret @ List.map snd f.locals @ List.filter_map snd f.tparams
        | [] -> []) r.fns
  @ List.filter_map (fun v -> if v.vu.py = u.py then Some v.vhint else None) r.vars

(* Whether the module's imports [froms] (of ImportFrom) bind the name [n] of typing *)
let imported (froms : (string option * S.alias list * int) list) n =
  List.exists (function
      | Some ("collections.abc" | "typing" | "types"), als, 0 -> List.exists (fun (a : S.alias) -> a.aname = n && a.asname = None) als
      | _ -> false) froms
let from_imports (body : A.stmt list) = List.filter_map (fun (s : A.stmt) -> match s.s with A.ImportFrom (m, als, k) -> Some (m, als, k) | _ -> None) body
let from_imports_written (body : S.stmt list) = List.filter_map (fun (s : S.stmt) -> match s.s with S.ImportFrom (m, als, k) -> Some (m, als, k) | _ -> None) body

(* What the hints written into [u] need imported beside [froms]: the module, the names *)
let missing_names (r : result) (u : unit_in) froms =
  let texts = texts_of r u in
  List.filter_map (fun (md, ns) ->
      match List.filter (fun n -> List.exists (fun t -> mentions t n) texts && not (imported froms n)) ns with
      | [] -> None
      | ns -> Some (md, List.map (fun n -> { S.aname = n; asname = None; alias_loc = S.no_loc }) ns)) hint_names
(* ... as statements of a source's tree *)
let missing_imports (r : result) (u : unit_in) (body : S.stmt list) =
  List.map (fun (md, als) -> { S.s = S.ImportFrom (Some md, als, 0); sloc = S.no_loc }) (missing_names r u (from_imports_written body))

(* Whether a hint written into [u] is a forward reference: a parameter's, a result's or a type
   parameter bound's hint naming a class of the module's top [body] before that class
   statement ends (a method of the class itself included). CPython 3.14 evaluates annotations
   lazily, but older ones run them with the def, so the writers then add
   `from __future__ import annotations` (PEP 563) after the docstring, unless [body] has it,
   rather than quote the name. A local's hint is never evaluated, so it does not count. *)
let needs_future (r : result) (u : unit_in) (body : S.stmt list) =
  let has = List.exists (fun (s : S.stmt) -> match s.s with
      | S.ImportFrom (Some "__future__", als, 0) -> List.exists (fun (a : S.alias) -> a.aname = "annotations") als
      | _ -> false) body in
  let classes = List.filter_map (fun (s : S.stmt) -> match s.s with S.ClassDef c -> Some (c.cname, s.sloc.end_line) | _ -> None) body in
  let fwd line t = List.exists (fun (n, last) -> line <= last && mentions t n) classes in
  (not has) && (Hashtbl.mem Anys.type_imports u.path || List.exists (fun ff ->
      ff.fu.py = u.py
      && match ff.forms with
      | f :: _ ->
        let at = ff.fstmt.sloc.line in
        List.exists (fun ((l : S.loc), t) -> fwd l.line t) f.params
        || (match f.ret with Some t -> fwd at t | None -> false)
        || List.exists (fun (_, b) -> match b with Some t -> fwd at t | None -> false) f.tparams
      | [] -> false) r.fns)

(* Classes imported for their types alone (Anys.type_imports), as hints that are shown or written name them:
   by their own names, where the module has no other use of those *)
let own_type_names (u : unit_in) =
  let taken = Hashtbl.create 16 in
  List.iter (fun (n, _) -> Hashtbl.replace taken n ()) u.imports;
  List.iter (W.names_in_stmt taken) u.ast.body;
  List.iter (fun s -> Option.iter (fun n -> Hashtbl.replace taken n ()) (W.def_name s)) u.ast.body;
  let wanted = Hashtbl.find_all Anys.type_imports u.path in
  List.for_all (fun (_, c) -> not (Hashtbl.mem taken c) && List.length (List.filter (fun (_, x) -> x = c) wanted) = 1) wanted
let with_own_names (r : result) =
  let own = List.filter own_type_names r.units in
  let text (u : unit_in) t = if List.memq u own || List.exists (fun (v : unit_in) -> v.path = u.path) own then Anys.own_names u.path t else t in
  { r with
    fns = List.map (fun ff ->
        let t = text ff.fu in
        { ff with forms = List.map (fun fm ->
              { fm with params = List.map (fun (l, h) -> (l, t h)) fm.params; ret = Option.map t fm.ret;
                        locals = List.map (fun (l, h) -> (l, t h)) fm.locals;
                        tparams = List.map (fun (n, b) -> (n, Option.map t b)) fm.tparams }) ff.forms }) r.fns;
    vars = List.map (fun v -> { v with vhint = text v.vu v.vhint }) r.vars }
(* ... and the lines that import them, with the line they go after: the module's first imports, or the comment
   at its top (the marker of dynamic code is among the first ten lines) *)
let type_import_lines (u : unit_in) (body : S.stmt list) (source : string list) =
  let rec imports line = function
    | { S.s = S.Import _ | S.ImportFrom _ | S.Expr { desc = S.Constant (S.Str _); _ }; sloc } :: rest -> imports sloc.end_line rest
    | _ -> line in
  let rec comment n = function l :: rest when String.starts_with ~prefix:"#" l -> comment (n + 1) rest | _ -> n in
  let line = match imports 0 body with 0 -> comment 0 source | n -> n in
  let next_blank = match List.nth_opt source line with Some l -> String.trim l = "" | None -> true in
  line,
  match List.sort compare (Hashtbl.find_all Anys.type_imports u.path) with
  | [] -> []
  | wanted ->
    let own = own_type_names u in
    (if imported (from_imports_written body) "TYPE_CHECKING" then [] else [ "from typing import TYPE_CHECKING" ])
    @ [ ""; "if TYPE_CHECKING:" ]
    @ List.map (fun (m, c) -> Printf.sprintf "    from %s import %s%s" m c (if own then "" else " as " ^ Anys.type_name (m, c))) wanted
    @ (if next_blank then [] else [ ""; "" ])

(* The line after the module's docstring (0 without one), and the line after its docstring
   and __future__ imports: where the writers put the __future__ import and the
   collections.abc one. *)
let import_lines (body : S.stmt list) =
  let doc = match body with { S.s = S.Expr { desc = S.Constant (S.Str _); _ }; sloc } :: _ -> sloc.end_line | _ -> 0 in
  let rec after (b : S.stmt list) line =
    match b with
    | { S.s = S.Expr { desc = S.Constant (S.Str _); _ }; sloc } :: rest when line = 0 -> after rest sloc.end_line
    | { S.s = S.ImportFrom (Some "__future__", _, _); sloc } :: rest -> after rest sloc.end_line
    | _ -> line in
  (doc, after body 0)

let future_import = "from __future__ import annotations"

(* [items] by [key], for what looks one up for each function of the program: the first of a key, and all of it in order *)
let first_by key items =
  let t = Hashtbl.create 64 in
  List.iter (fun x -> let k = key x in if not (Hashtbl.mem t k) then Hashtbl.replace t k x) items;
  Hashtbl.find_opt t
let all_by key items =
  let t = Hashtbl.create 64 in
  List.iter (fun x -> let k = key x in Hashtbl.replace t k (x :: Option.value (Hashtbl.find_opt t k) ~default:[])) (List.rev items);
  fun k -> Option.value (Hashtbl.find_opt t k) ~default:[]

(* The module [u]'s tree with the hints written, and the unannotated functions never called
   left out. *)
let apply (r : result) (u : unit_in) : A.module_ =
  if r.fns = [] && r.vars = [] && r.dropped = [] then u.ast
  else begin
    let own = List.filter_map (fun ff -> if ff.fu.py = u.py then (match ff.forms with f :: _ -> Some (ff.fstmt.sloc, f) | [] -> None) else None) r.fns in
    let form = first_by fst own in
    let form_of (s : A.stmt) = Option.map snd (form s.sloc) in
    let locals = first_by fst (List.concat_map (fun (_, f) -> f.locals) own
                               @ List.filter_map (fun v -> if v.vu.py = u.py then Some (v.vloc, v.vhint) else None) r.vars) in
    let local_hint (l : A.loc) = Option.map snd (locals l) in
    let late = Hashtbl.create 4 in   (* (the assignments whose hint the class's body takes) *)
    let rec stmts (b : A.stmt list) = List.filter_map stmt b
    and stmt (s : A.stmt) : A.stmt option =
      let blocks d = Some { s with s = d } in
      match s.s with
      | A.FunctionDef _ when List.mem (u.cname, s.sloc) r.dropped -> None
      | A.FunctionDef f -> (
        match form_of s with
        | Some fm ->
          let arg (x : A.arg) = match List.assoc_opt x.aloc fm.params with
            | Some t when x.annotation = None -> { x with annotation = Some (written u x.aloc t) }
            | _ -> x in
          let a = f.fargs in
          let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                               kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
          (* (a default that no call takes: Anys.unused_defaults. Those before it go too, or it stays) *)
          let unused (x : A.arg) = Hashtbl.mem Anys.unused_defaults (u.cname, x.aloc) && List.mem_assoc x.aloc fm.params && x.annotation = None in
          let fargs =
            let ps = a.posonlyargs @ a.args in
            let skip = List.length ps - List.length a.defaults in
            let rec left ps ds = match ps, ds with p :: ps, _ :: ds when unused p -> left ps ds | _ -> ds in
            { fargs with defaults = left (List.filteri (fun i _ -> i >= skip) ps) a.defaults;
                         kw_defaults = List.map2 (fun p d -> if unused p then None else d) a.kwonlyargs a.kw_defaults } in
          let returns = match (f.returns, fm.ret) with None, Some t -> Some (written u s.sloc t) | r, _ -> r in
          if fm.tparams <> [] then Hashtbl.replace Type_args.inferred (u.cname, s.sloc) ();
          let tps = List.map (fun (n, b) -> { A.tname = n; tbound = Option.map (ann_expr s.sloc) b; tloc = s.sloc }) fm.tparams in
          (* (dynamic code's that gives None on a path past its end: there it says so) *)
          let ends = match f.returns, fm.ret, List.rev f.body with
            | None, Some t, last :: _ when String.ends_with ~suffix:"| None" t && (Hashtbl.mem Types.marked_mods u.cname || Hashtbl.mem Types.mixed_mods u.cname)
                                         && not (B.yields f.body) && B.falls f.body -> [ B.returns_none last ]
            (* (a generator's too, in any code) *)
            | None, Some t, last :: _ when String.starts_with ~prefix:"Generator[" t && String.ends_with ~suffix:"| None]" t && B.falls f.body -> [ B.returns_none last ]
            | _ -> [] in
          blocks (A.FunctionDef { f with fargs; returns; type_params = f.type_params @ tps; body = stmts f.body @ ends })
        | None -> blocks (A.FunctionDef { f with body = stmts f.body }))
      | A.ClassDef c -> blocks (A.ClassDef { c with cbody = stmts c.cbody })
      (* (an attribute that a method gives a value first: Late_attributes) *)
      | A.AnnAssign (t, ann, None, b) when Late_attributes.is_mark ann -> (
        match local_hint s.sloc with
        | Some ty -> Hashtbl.replace late s.sloc (); blocks (A.AnnAssign (t, written u ann.loc ty, None, b))
        | None -> Some s)
      | A.Assign _ when Hashtbl.mem late s.sloc -> Some s
      (* (an attribute of a class whose objects have one too: the hint of the variable that holds the class's, which is this statement's) *)
      | A.AnnAssign (t, ({ desc = S.Subscript (mark, own); _ } as ann), Some v, b) when Class_consts.mark_of ann <> None && SW.empty_or_none own -> (
        match local_hint s.sloc with
        | Some ty -> blocks (A.AnnAssign (t, { ann with desc = S.Subscript (mark, written u own.loc ty) }, Some v, b))
        | None -> Some s)
      | A.Assign ([ t ], v) -> (
        match local_hint s.sloc with
        | Some ty -> blocks (A.AnnAssign (t, written u t.loc ty, Some v, (match t.desc with A.Name _ -> true | _ -> false)))
        | None -> Some s)
      | A.If (c, b, o) -> blocks (A.If (c, stmts b, stmts o))
      | A.While (c, b, o) -> blocks (A.While (c, stmts b, stmts o))
      | A.For (t, it, b, o) -> blocks (A.For (t, it, stmts b, stmts o))
      | A.With (items, b) -> blocks (A.With (items, stmts b))
      | A.Try (b, hs, o, f) -> blocks (A.Try (stmts b, List.map (fun (h : A.handler) -> { h with hbody = stmts h.hbody }) hs, stmts o, stmts f))
      | A.Match (x, cases) -> blocks (A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = stmts c.mbody }) cases))
      | _ -> Some s in
    let body = stmts u.ast.body in
    let imports = List.map (fun (md, als) -> { A.s = A.ImportFrom (Some md, als, 0); sloc = A.no_loc }) (missing_names r u (from_imports u.ast.body)) in
    let rec split acc (b : A.stmt list) =
      match b with
      | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest when acc = [] -> split [ d ] rest
      | ({ s = A.ImportFrom (Some "__future__", _, _); _ } as d) :: rest -> split (acc @ [ d ]) rest
      | rest -> (acc, rest) in
    let head, tail = split [] body in
    { body = head @ imports @ tail }
  end

(* -- the type of a hint ------------------------------------------------------------------- *)

exception Unwritable of string
let writing : string list ref = ref []   (* the function values whose types are being written, by key *)

(* The names of the type aliases of the last module body aliases_in read (type_alias reads the
   whole body, and hint is called many times per module). *)
let alias_names : (A.stmt list * string list) option ref = ref None

(* The type aliases of [u] the checker declared (the ones the program reaches), in source order
   (`Vec = tuple[float, float]`, `Score: TypeAlias = int`), with the types they stand for. *)
let aliases_in (u : unit_in) : (string * ty) list =
  match Hashtbl.find_opt Context.pctx.module_globals u.cname with
  | None -> []
  | Some g ->
    let names = match !alias_names with
      | Some (b, ns) when b == u.ast.body -> ns
      | _ ->
        let ns = List.filter_map (fun (s : A.stmt) -> Option.map fst (W.type_alias u.ast.body s)) u.ast.body in
        alias_names := Some (u.ast.body, ns);
        ns in
    List.filter_map (fun n -> match Hashtbl.find_opt g n with Some (Context.GAlias t) -> Some (n, t) | _ -> None) names

(* Whether [t] is spelled with brackets or `|` (list[...], tuple[...], A | None, Box[int]): the
   types a hint writes as an alias of the module that stands for exactly it. A type
   named by one word (int, str, a class, an Enum) is written as that word even where an alias
   stands for it (`Score: TypeAlias = int`, `Target = Ship`): such an alias would otherwise
   rename every hint of that type in the module, those that mean the type itself too. *)
let spelled_compound (t : ty) =
  match t with
  | TList _ | TArray _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TDict _ | TSet _ | TFrozenSet _ | TUnion _ | TMaybe _ | TFunc _ -> true
  | TClass { origin = Some _; targs = _ :: _; _ } -> true
  | _ -> false

(* The modules of the program, by their C++ names (run) *)
let modules_of : (string, unit_in) Hashtbl.t = Hashtbl.create 8
(* The name in [u] of a class that it does not import: in a marked module it is imported for the types alone *)
let not_imported (u : unit_in) md name =
  let marked = Hashtbl.mem Types.mixed_mods u.cname || Hashtbl.mem Types.marked_mods u.cname in
  let top (m : unit_in) = List.exists (fun (s : A.stmt) -> match s.s with A.ClassDef d -> d.cname = name | _ -> false) m.ast.body in
  match Hashtbl.find_opt modules_of md with
  | Some (m : unit_in) when marked && not m.root && top m ->
    Anys.ask_import u.path (m.py, name);
    Anys.type_name (m.py, name)
  | _ -> raise (Unwritable (Printf.sprintf "it names %s, which %s does not import (import it there, or write the hint)" name u.display))

(* The hint text for [t] in module [u]: a class by the name the module knows it by, and a
   type with brackets by the name of the module's first alias that stands for exactly it
   (spelled_compound, aliases_in), at every level (`list[Vec]`). *)
let rec hint (u : unit_in) (t : ty) : string =
  match (if spelled_compound t then List.find_opt (fun (_, a) -> !Implicit.equal_hook a t) (aliases_in u) else None) with
  | Some (n, _) -> n
  | None -> hint_spelled u t

(* A cdata's, by the name of an `ffi` of the module's that knows its C type *)
and cdata_hint (u : unit_in) (c : cls) : string =
  if c.cname = "ffi_buffer" then raise (Unwritable "it is an ffi.buffer, which no hint can say yet (pass the cdata, or bytes(buffer))");
  let ffis = match Hashtbl.find_opt Context.pctx.module_globals u.cname with
    | None -> []
    | Some g -> Hashtbl.fold (fun n x acc -> match x with Context.GModule (Context.MCffi (cm, false)) -> (n, cm) :: acc | _ -> acc) g [] in
  match List.find_opt (fun (_, cm) -> !Types.is_library_of cm c) (List.sort compare ffis) with
  | Some (n, _) -> Printf.sprintf "Annotated[Any, %s.dlopen]" n
  | None ->
  match List.find_map (fun (n, cm) -> Option.map (fun t -> (n, t)) (!Types.cdata_c_type cm c)) (List.sort compare ffis) with
  | Some (n, t) -> Printf.sprintf "Annotated[%s.CData, \"%s\"]" n t
  | None -> raise (Unwritable (Printf.sprintf "it is a cdata of a C type that no ffi %s imports declares (import the generated module's ffi there, or write the hint)" u.display))

and hint_spelled (u : unit_in) (t : ty) : string =
  let h = hint u in
  let rec cls_name (c : cls) =
    match given_name c with
    | Some (g, a) -> cls_name { c with cname = g } ^ "[" ^ a ^ "]"
    | None ->
    let c = generic_of c in
    if (match c.chost with Some h -> String.starts_with ~prefix:"snakehead::ffi::" h | None -> false) then cdata_hint u c
    else if c.cmod = u.cname || c.cbuiltin || c.chost <> None && List.mem_assoc c.cname u.imports = false && true then begin
      if c.cmod = u.cname || c.cbuiltin then c.cname
      else
        match List.find_opt (fun (n, (_, x)) -> x = c.cname && not (String.contains n '.')) u.imports with
        | Some (n, _) -> n
        | None -> c.cname
    end else
      match List.find_opt (fun (_, (_, x)) -> x = c.cname) u.imports with
      | Some (n, _) -> n
      | None when c.cname = "complex" && c.cmod = Syntax.Complex_forms.module_name -> c.cname
      | None -> not_imported u c.cmod c.cname in
  match t with
  | TClass { cself = true; _ } when List.exists (fun (n, (_, x)) -> n = "Self" && x = "Self") u.imports -> "Self"
  | TClass ({ origin = Some _; targs = _ :: _ as targs; _ } as c) -> cls_name c ^ "[" ^ String.concat ", " (List.map h targs) ^ "]"
  | TClass c -> cls_name c
  | TEnum en when en.emod = u.cname -> en.ename
  | TEnum en ->
    (match List.find_opt (fun (_, (_, x)) -> x = en.ename) u.imports with
     | Some (n, _) -> n
     | None -> not_imported u en.emod en.ename)
  | TList t -> "list[" ^ h t ^ "]"
  | TArray t ->
    (* by the name the module has for array.array *)
    let names = match Hashtbl.find_opt Context.pctx.module_globals u.cname with
      | None -> []
      | Some g -> Hashtbl.fold (fun n x acc -> match x with
          | Context.GTyping "array" -> n :: acc
          | Context.GModule Context.MArray -> (n ^ ".array") :: acc
          | _ -> acc) g [] in
    (match List.sort compare names with
     | n :: _ -> n ^ "[" ^ h t ^ "]"
     | [] -> raise (Unwritable (Printf.sprintf "it is an array.array, which %s does not import (from array import array there, or write the hint)" u.display)))
  | TTuple [] -> "tuple[()]"
  | TTuple ts -> "tuple[" ^ String.concat ", " (List.map h ts) ^ "]"
  | TTupleOf t -> "tuple[" ^ h t ^ ", ...]"
  | TOptional t -> h t ^ " | None"
  | TMaybe t -> h t ^ " | Any"
  | TIter t -> "Iterator[" ^ h t ^ "]"
  | TGen (y, s, r) -> "Generator[" ^ h y ^ ", " ^ h s ^ ", " ^ h r ^ "]"
  | TDict (k, v) -> "dict[" ^ h k ^ ", " ^ h v ^ "]"
  | TSet t -> "set[" ^ h t ^ "]"
  | TFrozenSet t -> "frozenset[" ^ h t ^ "]"
  | TUnion ts -> String.concat " | " (List.map h ts)
  | TType t -> "type[" ^ h t ^ "]"
  | TFunc (ps, r) -> "Callable[[" ^ String.concat ", " (List.map h ps) ^ "], " ^ h r ^ "]"
  | TAny when Hashtbl.mem Types.mixed_mods u.cname -> "Any"
  | TAny -> raise (Unwritable "it would be Any, which inference never writes")
  | TDictView (w, _, _) -> raise (Unwritable (Printf.sprintf "it would be %s, which typing has no name for (write list(...) for a list, or the hint)" (dview_name w)))
  | TVar n when String.length n > 4 && String.sub n 0 4 = "?fn:" ->
    let key = String.sub n 4 (String.length n - 4) in
    if List.mem key !writing then raise (Unwritable "it is a function that takes or gives itself");
    writing := key :: !writing;
    Fun.protect ~finally:(fun () -> writing := List.tl !writing) (fun () -> h (function_type key))
  | TVar n when String.length n > 0 && n.[0] = '?' -> raise (Unwritable "nothing decided it")
  | t -> ty_name t

(* A function value's type: its one signature over its instances. *)
and function_type key : ty =
  let key = Implicit.group key in
  let insts = List.filter (fun (i : Implicit.inst) -> Implicit.group i.fkey = key && i.done_) !Implicit.order in
  let sigs = List.sort_uniq compare (List.map (fun (i : Implicit.inst) ->
      ty_name (TFunc (List.map snd i.args, Option.value i.ret ~default:TNone))) insts) in
  match (insts, sigs) with
  | [], _ -> raise (Unwritable "the function stored there is never called")
  | i :: _, [ _ ] -> TFunc (List.map snd i.args, Option.value i.ret ~default:TNone)
  | _ -> raise (Unwritable (Printf.sprintf "the function stored there is called with several types (%s): a function stored as a value needs one signature" (String.concat "; " sigs)))

(* -- the body's use of its parameters ----------------------------------------------------- *)

let builtins_inspecting = [ "print"; "str"; "repr"; "len"; "int"; "float"; "bool"; "abs"; "min"; "max"; "sum"; "sorted"; "hash";
                            "isinstance"; "format"; "round"; "ord"; "chr"; "hex"; "bin"; "oct"; "divmod"; "pow"; "any"; "all"; "set";
                            "frozenset"; "dict"; "tuple"; "list"; "reversed"; "enumerate"; "zip"; "map"; "filter"; "iter"; "next" ]

(* Whether the body never inspects the values of [opaque] names (nor, for [elem] ones, their
   elements): only stores, passes, returns them and compares them with `is`. Then a bare type
   parameter fits (parametricity). *)
let parametric (f : A.funcdef) ~(opaque : string list) ~(elem : string list) =
  let opaque = ref opaque in
  let ok = ref true in
  let is_opaque (e : A.expr) =
    match e.desc with
    | A.Name (n, _) -> List.mem n !opaque
    | A.Subscript ({ desc = A.Name (n, _); _ }, i) -> List.mem n elem && (match i.desc with A.Slice _ -> false | _ -> true)
    | _ -> false in
  let rec ex ~free (e : A.expr) =
    if is_opaque e then (if not free then ok := false)
    else
      match e.desc with
      | A.Call ({ desc = A.Name (n, _); _ }, args, kws) ->
        let free = not (List.mem n builtins_inspecting) in
        List.iter (ex ~free) args; List.iter (fun (k : A.keyword) -> ex ~free k.value) kws
      | A.Call ({ desc = A.Attribute (b, ("append" | "insert" | "add" | "extend" | "setdefault" | "get" | "pop" | "remove" | "index" | "count")); _ }, args, kws) ->
        ex ~free:false b; List.iter (ex ~free:true) args; List.iter (fun (k : A.keyword) -> ex ~free:true k.value) kws
      | A.List xs | A.Tuple xs | A.Set xs -> List.iter (ex ~free:true) xs
      | A.Dict (ks, vs) -> List.iter (Option.iter (ex ~free:true)) ks; List.iter (ex ~free:true) vs
      | A.Compare (a, ops, cs) when List.for_all (fun o -> o = A.Is || o = A.IsNot) ops -> List.iter (ex ~free:true) (a :: cs)
      | A.IfExp (c, a, b) -> ex ~free:false c; ex ~free a; ex ~free b
      | A.Starred x -> ex ~free x
      | A.Lambda _ -> ()
      | _ -> List.iter (ex ~free:false) (W.children e) in
  let rec st (s : A.stmt) =
    (match s.s with
     | A.Return (Some v) -> ex ~free:true v
     | A.Assign ([ { desc = A.Name (n, _); _ } ], v) when is_opaque v -> opaque := n :: !opaque
     | A.Assign (ts, v) -> ex ~free:true v; List.iter (fun t -> match t.A.desc with A.Name _ -> () | _ -> ex ~free:false t) ts
     | A.AnnAssign (_, _, Some v, _) -> ex ~free:true v
     | A.For ({ desc = A.Name (n, _); _ }, ({ desc = A.Name (it, _); _ } as itx), _, _) when List.mem it elem -> ignore itx; opaque := n :: !opaque
     | A.Expr e -> ex ~free:true e
     | A.FunctionDef _ | A.ClassDef _ -> ()
     | _ -> List.iter (ex ~free:false) (match s.s with
         | A.If (c, _, _) | A.While (c, _, _) -> [ c ]
         | A.For (_, it, _, _) -> [ it ]
         | A.AugAssign (t, _, v) -> [ t; v ]
         | A.Assert (x, _) -> [ x ]
         | A.Raise (Some x, _) -> [ x ]
         | _ -> []));
    List.iter (List.iter st) (W.blocks s) in
  (* twice: names bound later from opaque values *)
  List.iter st f.body;
  let first = !ok in
  ok := true;
  List.iter st f.body;
  first && !ok

(* Whether two parameters meet in the body: in an operator or a comparison, one assigned to
   the other, both in one container. Only then do they share a type parameter. *)
let linked (f : A.funcdef) a b =
  let found = ref false in
  let rec names e = W.target_names e @ (match e.A.desc with
      | A.Name (n, _) -> [ n ]
      | A.Call ({ desc = A.Name (("min" | "max"), _); _ }, (_ :: _ :: _ as xs), []) -> List.concat_map names xs   (* (one of them) *)
      | _ -> []) in
  let both xs = List.mem a xs && List.mem b xs in
  let rec ex (e : A.expr) =
    (match e.desc with
     | A.BinOp (x, _, y) -> if both (names x @ names y) then found := true
     | A.Compare (x, _, ys) -> if both (List.concat_map names (x :: ys)) then found := true
     | A.List xs | A.Tuple xs | A.Set xs -> if both (List.concat_map names xs) then found := true
     | A.Call ({ desc = A.Attribute ({ desc = A.Name (r, _); _ }, ("append" | "add" | "insert")); _ }, args, _) ->
       if both (r :: List.concat_map names args) then found := true
     | A.NamedExpr (x, y) -> if both (names x @ names y) then found := true
     | A.Call ({ desc = A.Name (("min" | "max"), _); _ }, (_ :: _ :: _), []) -> if both (names e) then found := true
     | _ -> ());
    List.iter ex (W.children e) in
  let rec st (s : A.stmt) =
    (match s.s with
     | A.Assign ([ { desc = A.Name (x, _); _ } ], { desc = A.Name (y, _); _ }) | A.AugAssign ({ desc = A.Name (x, _); _ }, _, { desc = A.Name (y, _); _ }) ->
       if (x = a && y = b) || (x = b && y = a) then found := true
     | _ -> ());
    List.iter ex (W.stmt_exprs s |> List.filter (fun _ -> true));
    () in
  let rec all (b : A.stmt list) = List.iter (fun s -> st s; List.iter all (W.blocks s)) b in
  all f.body;
  (* both flow into one place: the result *)
  let returned = ref [] in
  let rec rets (b : A.stmt list) = List.iter (fun (s : A.stmt) ->
      (match s.s with A.Return (Some { desc = A.Name (n, _); _ }) -> returned := n :: !returned | _ -> ());
      List.iter rets (W.blocks s)) b in
  rets f.body;
  !found || (List.mem a !returned && List.mem b !returned)

let narrows (f : A.funcdef) p =
  let found = ref false in
  let rec ex (e : A.expr) =
    (match e.desc with A.Call ({ desc = A.Name ("isinstance", _); _ }, { desc = A.Name (n, _); _ } :: _, _) when n = p -> found := true | _ -> ());
    List.iter ex (W.children e) in
  List.iter (fun s -> List.iter ex (W.stmt_exprs s)) f.body;
  !found

let returned_names (f : A.funcdef) =
  let out = ref [] in
  let rec st (s : A.stmt) =
    (match s.s with A.Return (Some v) -> out := v :: !out | _ -> ());
    List.iter (List.iter st) (W.blocks s) in
  List.iter st f.body;
  !out

(* -- generalisation ----------------------------------------------------------------------- *)

let tparam_names = [ "T"; "U"; "V"; "W"; "X"; "Y"; "Z" ]

(* The names that a function's definition reads or binds, in what is nested in it too, the type parameters of what it is in, and
   the names of its module: none of them may be the name of a type parameter written for it. And the type parameters with
   constraints of what it is in *)
let names_met (info : fn_info) =
  let met = Hashtbl.create 16 in
  let add n = Hashtbl.replace met n () in
  let args (a : A.arguments) =
    List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.Name (n, _) -> add n
     | A.Lambda (a, _) -> args a
     | A.Comp (_, _, gs) -> List.iter (fun (g : A.comprehension) -> expr g.target) gs
     | _ -> ());
    List.iter expr (W.children e) in
  let rec stmt (s : A.stmt) =
    List.iter expr (W.own_exprs s);
    (match s.s with
     | A.FunctionDef f -> add f.fname; args f.fargs; List.iter (fun (t : A.type_param) -> add t.tname) f.type_params; List.iter stmt f.body
     | A.ClassDef c -> add c.cname; List.iter (fun (t : A.type_param) -> add t.tname) c.ctype_params; List.iter stmt c.cbody
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter add (W.pattern_names c.pattern)) cases
     | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter add h.hname; Option.iter expr h.htype) hs
     | A.Import _ | A.ImportFrom _ -> List.iter add (W.import_names s)
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  W.names_in_stmt met info.istmt;   (* (its hints and defaults) *)
  stmt info.istmt;
  (* (not one with constraints: what is in it is checked for each of its types, and a function there that takes them has that one) *)
  let constrained (t : A.type_param) = match t.tbound with Some { desc = S.Tuple _; _ } -> true | _ -> false in
  let shared = ref [] in
  let rec around (outer : A.type_param list) (s : A.stmt) =
    if s == info.istmt then List.iter (fun (t : A.type_param) -> if constrained t then shared := t.tname :: !shared else add t.tname) outer
    else match s.s with
      | A.FunctionDef f -> List.iter (around (f.type_params @ outer)) f.body
      | A.ClassDef c -> List.iter (around (c.ctype_params @ outer)) c.cbody
      | _ -> List.iter (List.iter (around outer)) (W.blocks s) in
  List.iter (around []) info.iu.ast.body;
  (* (and the module's own, which the C++ would have to write another way: a class T) *)
  Hashtbl.iter (fun n () -> add n) (W.assigned_names info.iu.ast.body);
  List.iter (fun (s : A.stmt) -> match s.s with A.ClassDef c -> add c.cname | _ -> List.iter add (W.import_names s)) info.iu.ast.body;
  (met, !shared)

type slot = SParam of A.arg | SRet | SLocal of A.loc * string

let equal a b = !Implicit.equal_hook a b

let join_all (ts : ty list) =
  match ts with
  | [] -> None
  | t :: rest -> List.fold_left (fun acc x -> Option.bind acc (fun a -> Implicit.join a x)) (Some t) rest

(* The forms of a function's hints from its distinct instances (each a vector over [slots]),
   in the order they are tried: the join, a bare type parameter, a union where the body
   narrows, constraints. *)
let forms_of (info : fn_info) ~(family : bool) (slots : slot list) (vectors : ty list list) : form list =
  let u = info.iu in
  let f = info.idef in
  let cols = List.mapi (fun k _ -> List.map (fun v -> List.nth v k) vectors) slots in
  let write texts locals tparams label =
    let params = List.filter_map (fun (s, t) -> match s with SParam x -> Some (x.aloc, t) | _ -> None) (List.combine slots texts) in
    let ret = List.find_map (fun (s, t) -> match s with SRet -> Some t | _ -> None) (List.combine slots texts) in
    let locals = locals @ List.filter_map (fun (s, t) -> match s with SLocal (l, _) -> Some (l, t) | _ -> None) (List.combine slots texts) in
    { params; ret; locals; tparams; label } in
  let concrete tys = try Some (List.map (hint u) tys) with Unwritable _ -> None in
  (* (dynamic code's functions of one shape whose results differ: a Callable that gives an Any) *)
  let of_any (c : ty list) = match c with
    | TFunc (ps, _) :: _ when Hashtbl.mem Types.mixed_mods u.cname
                           && List.for_all (function TFunc (qs, r) -> r <> TNone && List.compare_lengths ps qs = 0 && List.for_all2 equal ps qs | _ -> false) c -> Some (TFunc (ps, TAny))
    | _ -> None in
  let joined = List.map (fun c -> match join_all c with None -> of_any c | t -> t) cols in
  let join_form =
    if List.for_all Option.is_some joined then
      match concrete (List.map Option.get joined) with Some texts -> [ write texts [] [] "joined" ] | None -> []
    else [] in
  if List.length vectors <= 1 || family then begin
    if join_form = [] && List.for_all Option.is_some joined then
      List.iteri (fun k t ->
          let s = List.nth slots k in
          let what = match s with SParam x -> "parameter " ^ x.name ^ " of " ^ info.iqual | SRet -> "the result of " ^ info.iqual | SLocal (_, n) -> n in
          let loc = match s with SParam x -> x.aloc | SRet -> info.istmt.sloc | SLocal (l, _) -> l in
          try ignore (hint u (Option.get t)) with Unwritable why -> error u loc "cannot write the type of %s: %s; add a hint" what why) joined;
    if join_form = [] then begin
      let k = Option.value (List.find_index Option.is_none joined) ~default:0 in
      let s = List.nth slots k in
      let seen = String.concat ", " (List.sort_uniq compare (List.map ty_name (List.nth cols k))) in
      let what = match s with SParam x -> "parameter " ^ x.name ^ " of " ^ info.iqual | SRet -> "the result of " ^ info.iqual | SLocal (_, n) -> n in
      let loc = match s with SParam x -> x.aloc | SRet -> info.istmt.sloc | SLocal (l, _) -> l in
      if family then
        error u loc "cannot infer one type for %s: %s, where a method's overrides (or a class's __init__) need one (generic classes are not inferred yet); add a hint"
          what seen
      else error u loc "cannot infer one type for %s (seen: %s); add a hint" what seen
    end;
    join_form
  end else begin
    (* type parameters: the differing parameters, grouped where the body links them and their
       types agree *)
    let differs k = match List.nth joined k with Some _ -> false | None -> true in
    let pslots = List.filter_map (fun (k, s) -> match s with SParam x when differs k -> Some (k, x) | _ -> None) (List.mapi (fun k s -> (k, s)) slots) in
    let col k = List.nth cols k in
    (* a parameter differs as a whole, or only in a container's elements *)
    let shape k =
      let c = col k in
      if List.for_all (function TList _ -> true | _ -> false) c then `Elem (List.map (function TList t -> t | t -> t) c, fun v -> TList v)
      else if List.for_all (function TSet _ -> true | _ -> false) c then `Elem (List.map (function TSet t -> t | t -> t) c, fun v -> TSet v)
      else `Whole c in
    let is_func k = List.for_all (function TFunc _ -> true | _ -> false) (col k) in
    let groups = ref [] in
    (* (and what the hints of the other parameters name: a class T) *)
    let met = lazy (
      let met, shared = names_met info in
      let words t = String.iter (fun c -> if not (c = '_' || c >= '0' && c <= '9' || c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z') then Buffer.add_char t ' ' else Buffer.add_char t c) in
      List.iter (List.iter (fun t -> match hint u t with
          | text -> let b = Buffer.create 32 in words b text; List.iter (fun n -> if not (List.mem n shared) then Hashtbl.replace met n ()) (String.split_on_char ' ' (Buffer.contents b))
          | exception Unwritable _ -> ())) cols;
      met) in
    List.iter (fun (k, (x : A.arg)) ->
        if is_func k then () else
        let c = match shape k with `Elem (c, _) -> c | `Whole c -> c in
        match List.find_opt (fun (_, members, gc) -> List.for_all2 equal gc c && List.exists (fun (y : A.arg) -> linked f x.name y.name) members) !groups with
        | Some (n, members, gc) -> groups := List.map (fun (n', m, g) -> if n' = n then (n, x :: members, gc) else (n', m, g)) !groups; ignore members; ignore gc
        | None ->
          let n =
            let free n = not (Hashtbl.mem (Lazy.force met) n || List.exists (fun (m, _, _) -> m = n) !groups) in
            let rec numbered i = let n = "T" ^ string_of_int i in if free n then n else numbered (i + 1) in
            match List.find_opt free tparam_names with Some n -> n | None -> numbered (List.length tparam_names) in
          groups := !groups @ [ (n, [ x ], c) ]) pslots;
    let groups = !groups in
    let var_of (x : A.arg) = List.find_map (fun (n, ms, _) -> if List.memq x ms then Some n else None) groups in
    (* a column as a type parameter (one whose values it equals), or as itself where it agrees *)
    let as_var (c : ty list) =
      match c with
      | t :: rest when List.for_all (equal t) rest -> Some t
      | _ -> Option.map (fun (n, _, _) -> TVar n) (List.find_opt (fun (_, _, gc) -> List.length gc = List.length c && List.for_all2 equal gc c) groups) in
    (* each slot's type with the type parameters *)
    let express k s =
      match s with
      | SParam _ when differs k && is_func k -> (
        (* a function parameter: its parameters and result in the others' type parameters *)
        let c = col k in
        let arity = match List.hd c with TFunc (ps, _) -> List.length ps | _ -> 0 in
        if not (List.for_all (function TFunc (ps, _) -> List.length ps = arity | _ -> false) c) then None
        else
          let pcols = List.init arity (fun i -> List.map (function TFunc (ps, _) -> List.nth ps i | t -> t) c) in
          let rcol = List.map (function TFunc (_, r) -> r | t -> t) c in
          let ps = List.map as_var pcols and r = as_var rcol in
          if List.for_all Option.is_some ps && r <> None then Some (TFunc (List.map Option.get ps, Option.get r)) else None)
      | SParam x when differs k -> (
        match (var_of x, shape k) with
        | Some n, `Elem (_, wrap) -> Some (wrap (TVar n))
        | Some n, `Whole _ -> Some (TVar n)
        | None, _ -> None)
      | _ when not (differs k) -> Option.map Fun.id (List.nth joined k)
      | _ ->
        (* the result or a local: a type parameter's column, or a list of one *)
        let c = col k in
        let rets = returned_names f in
        let named = List.filter_map (fun (e : A.expr) -> match e.desc with A.Name (n, _) -> List.find_opt (fun (_, ms, _) -> List.exists (fun (y : A.arg) -> y.name = n) ms) groups | _ -> None) rets in
        let candidates = named @ groups in
        match List.find_opt (fun (_, _, gc) -> List.for_all2 equal gc c) candidates with
        | Some (n, _, _) -> Some (TVar n)
        | None ->
          if List.for_all (function TList _ -> true | _ -> false) c then
            let ec = List.map (function TList t -> t | t -> t) c in
            Option.map (fun (n, _, _) -> TList (TVar n)) (List.find_opt (fun (_, _, gc) -> List.for_all2 equal gc ec) candidates)
          else None in
    let tys = List.mapi express slots in
    let generic = if List.for_all Option.is_some tys then concrete (List.map Option.get tys) else None in
    let constraint_text (_, _, gc) =
      try Some ("(" ^ String.concat ", " (List.sort_uniq compare (List.map (hint u) gc) |> fun l ->
          (* in the order first seen *)
          List.filter (fun t -> List.mem t l) (List.fold_left (fun acc x -> let h = hint u x in if List.mem h acc then acc else acc @ [ h ]) [] gc)) ^ ")")
      with Unwritable _ -> None in
    let bare =
      match generic with
      | Some texts when List.for_all (fun (_, ms, _) ->
          let whole = List.filter_map (fun (y : A.arg) -> match shape (Option.get (List.find_index (function SParam z -> z == y | _ -> false) slots)) with `Whole _ -> Some y.name | `Elem _ -> None) ms in
          let elems = List.filter_map (fun (y : A.arg) -> match shape (Option.get (List.find_index (function SParam z -> z == y | _ -> false) slots)) with `Elem _ -> Some y.name | `Whole _ -> None) ms in
          parametric f ~opaque:whole ~elem:elems) groups ->
        [ write texts [] (List.map (fun (n, _, _) -> (n, None)) groups) "generic" ]
      | _ -> [] in
    let union =
      match pslots with
      | [ (k, x) ] when narrows f x.name && List.for_all (fun (k', _) -> k' = k || not (differs k')) (List.mapi (fun i s -> (i, s)) slots) ->
        (try
           let members = List.fold_left (fun acc t -> let h = hint u t in if List.mem h acc then acc else acc @ [ h ]) [] (col k) in
           let texts = List.mapi (fun i s -> if i = k then String.concat " | " members else match List.nth joined i with Some t -> hint u t | None -> ignore s; raise (Unwritable "")) slots in
           [ write texts [] [] "union" ]
         with Unwritable _ -> [])
      | _ -> [] in
    let constrained =
      match generic with
      | Some texts ->
        let bounds = List.map (fun g -> let (n, _, _) = g in (n, constraint_text g)) groups in
        if List.for_all (fun (_, b) -> b <> None) bounds then [ write texts [] bounds "constrained" ] else []
      | None -> [] in
    let forms = join_form @ bare @ union @ constrained in
    if forms = [] then begin
      let seen = String.concat "; " (List.map (fun v -> "(" ^ String.concat ", " (List.map ty_name v) ^ ")") vectors) in
      error u info.istmt.sloc "cannot infer one signature for %s: it is called with %s, and no type parameters express them; add hints" info.iqual seen
    end;
    forms
  end

(* -- the pass ----------------------------------------------------------------------------- *)

(* A function value's placeholder as its type. *)
let rec resolve (t : ty) = match t with
  | TVar n when String.length n > 4 && String.sub n 0 4 = "?fn:" ->
    (try function_type (String.sub n 4 (String.length n - 4)) with Unwritable _ -> t)
  | t when Implicit.mentions_placeholder t -> Types.map_ty resolve t
  | t -> t

let rec all_stmts (b : A.stmt list) = List.concat_map (fun (s : A.stmt) -> s :: List.concat_map all_stmts (W.blocks s)) b

let target_at (body : A.stmt list) (l : A.loc) =
  List.find_map (fun (s : A.stmt) -> if s.sloc = l then (match s.s with A.Assign ([ t ], _) -> Some (expr_text (A.to_syntax t)) | _ -> None) else None) (all_stmts body)

(* The record of hints `snakehead fmt` wrote (D6): slot -> hint text. A hint in it and unchanged in
   the source is inferred again; one the user wrote or edited is fixed. *)
module Record = struct
  type t = (string * string) list

  let slot_param path qual (x : S.arg) = Printf.sprintf "%s::%s(%s)" (record_path path) qual x.name
  let slot_ret path qual = Printf.sprintf "%s::%s->" (record_path path) qual
  let slot_tparams path qual = Printf.sprintf "%s::%s[]" (record_path path) qual
  let slot_local path qual target = Printf.sprintf "%s::%s::%s" (record_path path) qual target

  (* Whether the record entry [k] is of module [u]. *)
  let of_unit (u : unit_in) k =
    let p = record_path u.path ^ "::" in
    String.length k > String.length p && String.sub k 0 (String.length p) = p

  let read path : t =
    if not (Syntax.Seen.file_exists path) then []
    else
      List.filter_map (fun l ->
          match String.index_opt l '\t' with
          | Some i -> Some (String.sub l 0 i, String.sub l (i + 1) (String.length l - i - 1))
          | None -> None) (String.split_on_char '\n' (Syntax.Parse.read_file path))

  let write path (r : t) =
    let oc = open_out_bin path in
    List.iter (fun (k, v) -> output_string oc (k ^ "\t" ^ v ^ "\n")) (List.sort compare r);
    close_out oc

  (* The source's tree with the recorded hints that are unchanged taken out again: before H1 is made of it. *)
  let strip (record : t) path (m : S.module_) : S.module_ =
    if record = [] then m
    else
      let recorded k text = List.assoc_opt k record = Some text in
      let rec stmts qual (b : S.stmt list) = List.map (stmt qual) b
      and stmt qual (s : S.stmt) : S.stmt =
        match s.s with
        | S.FunctionDef f ->
          let q = if qual = "" then f.fname else qual ^ "." ^ f.fname in
          let arg (x : S.arg) = match x.annotation with
            | Some a when recorded (slot_param path q x) (expr_text a) -> { x with annotation = None }
            | _ -> x in
          let a = f.fargs in
          let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                               kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
          let returns = match f.returns with Some r when recorded (slot_ret path q) (expr_text r) -> None | r -> r in
          let tptext = String.concat ", " (List.map (fun (t : S.type_param) -> t.tname ^ (match t.tbound with Some b -> ": " ^ expr_text b | None -> "")) f.type_params) in
          let type_params = if f.type_params <> [] && recorded (slot_tparams path q) tptext then [] else f.type_params in
          { s with s = S.FunctionDef { f with fargs; returns; type_params; body = List.map (local q) f.body } }
        | S.ClassDef c -> { s with s = S.ClassDef { c with cbody = stmts c.cname c.cbody } }
        | _ -> s
      and local q (s : S.stmt) : S.stmt =
        let s = match s.s with
          | S.AnnAssign (t, ann, Some v, _) when recorded (slot_local path q (expr_text t)) (expr_text ann) -> { s with s = S.Assign ([ t ], v) }
          | S.FunctionDef _ -> stmt q s
          | _ -> s in
        match s.s with
        | S.If (c, b, o) -> { s with s = S.If (c, List.map (local q) b, List.map (local q) o) }
        | S.While (c, b, o) -> { s with s = S.While (c, List.map (local q) b, List.map (local q) o) }
        | S.For (t, it, b, o) -> { s with s = S.For (t, it, List.map (local q) b, List.map (local q) o) }
        | S.With (it, b) -> { s with s = S.With (it, List.map (local q) b) }
        | S.Try (b, hs, o, f) ->
          { s with s = S.Try (List.map (local q) b, List.map (fun (h : S.handler) -> { h with hbody = List.map (local q) h.hbody }) hs,
                              List.map (local q) o, List.map (local q) f) }
        | _ -> s in
      { S.body = stmts "" m.body }
end

(* The parameters' hints written: those filled, and `*exc: object` of an __exit__ that takes its
   arguments so (Syntax.Exit_args) *)
let written_params (ff : fn_fill) (fm : form) =
  fm.params @ (match (B.original ff.fdef.fargs).vararg with
      | Some x when Hashtbl.mem Syntax.Exit_args.unhinted (ff.fu.display, x.aloc) -> [ (x.aloc, "object") ]
      | _ -> [])

(* (the generator that a class's __next__ gives, Syntax.Iterclass, is none of the program's functions) *)
let written_ones (r : result) = { r with fns = List.filter (fun ff -> ff.fdef.fname <> Syntax.Iterclass.iterate_name) r.fns }

(* The record of what [r] wrote. *)
let record_of (r : result) : Record.t =
  let r = written_ones r in
  List.concat_map (fun ff ->
      match ff.forms with
      | [] -> []
      | fm :: _ ->
        let a = B.original ff.fdef.fargs in
        List.filter_map (fun (x : A.arg) -> Option.map (fun t -> (Record.slot_param ff.fu.path ff.qual x, t)) (List.assoc_opt x.aloc (written_params ff fm)))
          (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg)
        @ (match fm.ret with Some t -> [ (Record.slot_ret ff.fu.path ff.qual, t) ] | None -> [])
        @ (if fm.tparams = [] then [] else
             [ (Record.slot_tparams ff.fu.path ff.qual, String.concat ", " (List.map (fun (n, b) -> n ^ (match b with Some b -> ": " ^ b | None -> "")) fm.tparams)) ])) r.fns
  @ List.map (fun v -> (Record.slot_local v.vu.path v.vqual v.vtarget, v.vhint)) r.vars
  @ List.concat_map (fun ff ->
      match ff.forms with
      | fm :: _ -> List.filter_map (fun (l, t) ->
          Option.map (fun tg -> (Record.slot_local ff.fu.path ff.qual tg, t)) (target_at ff.fdef.body l)) fm.locals
      | [] -> []) r.fns

(* The warnings of a run, printed once the program is loaded: a module taken again with its names as Anys
   starts them over (Front.load_program). *)
let notes : (string * A.loc * string) list ref = ref []
(* ... and of dynamic modules, which `untyped` has (Untyped) *)
let dynamic_notes : (string * A.loc * string) list ref = ref []

(* Runs inference over [units] with [check] (the checker over the given trees, its state
   reset). Of their trees Record.strip has taken the hints that are inferred again. *)
let run ~(stubs : Project.stubspec list) ?(flow = fun () -> ([], [])) ~(check : A.module_ list -> unit)
    (units : unit_in list) : result * unit_in list =
  (* (a program with every hint a signature has may still have a local whose type only the flow of types finds) *)
  let flow = lazy (flow ()) in
  if not (has_gaps units) && Lazy.force flow = ([], []) then (empty units, units)
  else begin
    Hashtbl.reset modules_of;
    List.iter (fun (u : unit_in) -> Hashtbl.replace modules_of u.cname u) units;
    Hashtbl.reset stub_classes;
    Hashtbl.reset Implicit.based_on;
    let rec bases (s : A.stmt) = match s.s with
      | A.ClassDef c ->
        List.iter (fun b -> Option.iter (fun n ->
            let n = List.hd (List.rev (String.split_on_char '.' n)) in
            Hashtbl.replace Implicit.based_on n (1 + Option.value (Hashtbl.find_opt Implicit.based_on n) ~default:0)) (SW.dotted_name b)) c.bases;
        List.iter bases c.cbody
      | _ -> List.iter (List.iter bases) (W.blocks s) in
    List.iter (fun (u : unit_in) -> List.iter bases u.ast.body) units;
    List.iter (fun (sp : Project.stubspec) ->
        if Syntax.Seen.file_exists sp.output then
          List.iter (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Hashtbl.replace stub_classes c.cname c | _ -> ())
            (H1.Lower.module_ (Syntax.Parse.module_ (Syntax.Parse.read_file sp.output))).body) stubs;
    let fns = functions units in
    (* hints decided before the run: object's methods, overrides of written methods *)
    let forced = List.filter_map (fun fi ->
        match fi.icls with
        | Some cn -> (
          match class_def units fi.iu cn with
          | Some (_, c) -> Option.map (fun fm -> (fi, fm)) (forced_hints units fi.iu c fi.idef)
          | None -> None)
        | None -> None) fns in
    (* ... and the hints that the flow of types gives (Flow; docs/design/flow-types.md): written before the runs as
       these are, where the slot has none of them *)
    let flow_fns, flow_vars = Lazy.force flow in
    let qual_at (u : unit_in) (l : A.loc) =
      match List.filter (fun fi -> fi.iu.cname = u.cname && l.line >= fi.istmt.sloc.line && l.line <= fi.istmt.sloc.end_line) fns with
      | [] -> ""
      | cands -> (List.fold_left (fun a b -> if b.istmt.sloc.line > a.istmt.sloc.line then b else a) (List.hd cands) cands).iqual in
    let pre = { (empty units) with vars = List.filter_map (fun (m, (l : A.loc), target, hint) ->
        Option.map (fun (u : unit_in) -> { vu = u; vloc = l; vtarget = target; vhint = hint; vqual = qual_at u l }) (List.find_opt (fun (u : unit_in) -> u.cname = m) units)) flow_vars } in
    let forced_at = all_by (fun (fi, _) -> fi.ikey) forced and flow_at = first_by (fun (m, (l : A.loc), _, _) -> (m, l)) flow_fns in
    let forced_of fi = List.find_map (fun (fj, fm) -> if fj == fi then Some fm else None) (forced_at fi.ikey) in
    pre.fns <- List.filter_map (fun fi ->
        let given = Option.map (fun (_, _, params, ret) -> (params, ret)) (flow_at (fi.iu.cname, fi.istmt.sloc)) in
        let fm = match forced_of fi, given with
          | None, None -> None
          | Some fm, None -> Some fm
          | fm, Some (params, ret) ->
            let fm = Option.value fm ~default:{ params = []; ret = None; locals = []; tparams = []; label = "flow" } in
            Some { fm with params = fm.params @ List.filter (fun (l, _) -> not (List.mem_assoc l fm.params)) params;
                           ret = (match fm.ret with Some r -> Some r | None -> ret) } in
        Option.map (fun fm -> { fkey = fi.ikey; fu = fi.iu; fstmt = fi.istmt; fdef = fi.idef; qual = fi.iqual; forms = [ fm ] }) fm) fns;
    let units = List.map (fun u -> { u with ast = apply pre u }) units in
    let fns = functions units in
    (* the runs *)
    Implicit.reset_all ~keep:!Anys.trial ();
    let runs = ref 0 and t0 = Sys.time () in
    (* Each run checks the program, reusing (when [reuse]) the instances of the run before that
       read no record it wrote (Implicit, "instances reused across runs"). A run that reused
       any and ends, or stops at an error, is run again reusing none: the result, and the
       error, are those of a run that checked everything. So is one that settled records on its way
       (Implicit, "records settled within a run"). *)
    let rec loop n reuse =
      incr runs;
      Implicit.start_run ~reuse;
      Implicit.active := true;
      Unchanged.order_left_out := false; Unchanged.complete_left_out := false;
      let again () = !Implicit.again > 0 || (!Implicit.reused > 0 && not !Anys.trial) in
      (* (an error of the order of a module's top comes before one of a later module: the run is done with it) *)
      let order_too () =
        let order = !Unchanged.order_left_out and complete = !Unchanged.complete_left_out in
        if order then Unchanged.order_too := true;
        if complete then Unchanged.complete_too := true;
        order || complete in
      let settled n = if n > 500 then (incr Syntax.Check_counts.unsettled; failwith "type inference did not settle") in
      match (try check (List.map (fun (u : unit_in) -> u.ast) units)
             with Implicit.Unfilled (l, msg, file) -> Syntax.Diag.file := file; raise (Syntax.Diag.Error (l, msg))) with
      (* (functions found to be of one group, which no record says that an instance read) *)
      | () when !Implicit.settled_some -> Implicit.active := false; loop (n + 1) (reuse && Hashtbl.length Types.mixed_mods > 0)
      | () ->
        Implicit.active := false;
        if again () then (settled n; loop (n + 1) false)
        else (
          match !Implicit.swallowed with
          | Some _ when Implicit.assume_appended () -> loop (n + 1) reuse
          (* with a dynamic module: Any, and what waited for it is looked at in another run *)
          | Some _ when Hashtbl.length Types.mixed_mods > 0 && Implicit.unsettled () <> None ->
            List.iter (fun k -> Implicit.set_partial k "Any") (Implicit.unsettled_each ());
            loop (n + 1) reuse
          | Some (l, msg, file) -> Syntax.Diag.file := file; raise (Syntax.Diag.Error (l, Implicit.reword msg))
          | None -> ())
      | exception (Implicit.Restart | Implicit.Settled) ->
        Implicit.active := false;
        settled n;
        loop (n + 1) (if !Implicit.local then Implicit.reuse_enabled () else reuse)
      | exception Syntax.Diag.Error (l, msg) when not (again ()) -> Implicit.active := false; raise (Syntax.Diag.Error (l, Implicit.reword msg))
      (* (no function of that name was under way: what checked it stopped before its end) *)
      | exception Implicit.Pending k when not (again ()) ->
        Implicit.active := false;
        let name = match String.index_opt k '(' with Some i -> String.sub k 0 i | None -> k in
        raise (Syntax.Diag.Error (A.no_loc, "cannot infer the result of " ^ Implicit.short name ^ ": add a hint"))
      | exception ((Class_consts.Load_again | Syntax.Make_forms.Load_again | Class_consts.Together | Anys.Widened | Implicit.Endless) as e) -> Implicit.active := false; raise e   (* (the program is loaded anew) *)
      | exception e -> Implicit.active := false; if again () then (settled n; loop (n + 1) false) else raise e in
    Implicit.starts_over := false; Implicit.runs_checked := 0;
    Unchanged.order_too := false; Unchanged.complete_too := false;
    (try loop 0 (Implicit.reuse_enabled ())
     with Implicit.Endless ->
       Implicit.active := false;
       Implicit.starts_over := true; Implicit.runs_checked := 0;
       Implicit.reset_all ~keep:!Anys.trial ();
       loop 0 (Implicit.reuse_enabled ()));
    (* SNAKEHEAD_INFER_STATS=1: how many runs the records took, and the instances they reused *)
    if Sys.getenv_opt "SNAKEHEAD_INFER_STATS" <> None then
      prerr_endline (Printf.sprintf "inference: %d runs, %d instances, %d reused, %.3f s of CPU, %d records settled within a run" !runs (List.length !Implicit.order)
                       !Implicit.reused_total (Sys.time () -. t0) !Implicit.again_total);
    (* the functions of a group give the join of their results *)
    if Hashtbl.length Implicit.grouped_with > 0 then begin
      let of_group = List.filter (fun (i : Implicit.inst) -> i.done_ && (Hashtbl.mem Implicit.grouped_with i.fkey || Implicit.group i.fkey <> i.fkey
                                                                         || Hashtbl.fold (fun _ g any -> any || g = i.fkey) Implicit.grouped_with false)) !Implicit.order in
      List.iter (fun (i : Implicit.inst) ->
          let family = List.filter (fun (j : Implicit.inst) -> Implicit.group j.fkey = Implicit.group i.fkey) of_group in
          match join_all (List.map (fun (j : Implicit.inst) -> Option.value j.ret ~default:TNone) family) with
          | Some t -> List.iter (fun (j : Implicit.inst) -> j.ret <- Some t) family
          | None -> ()) of_group
    end;
    (* the unannotated functions never called (D7): a warning, and not compiled *)
    let unannotated fi = List.exists (fun (x : A.arg) -> x.annotation = None) (own_params ~is_method:fi.imethod fi.idef) in
    (* every one in the program's modules; a nested one only where the function it is in ran *)
    let reached fi =
      if String.contains fi.ikey '@' then
        List.exists (fun fj -> fj != fi && Hashtbl.mem Implicit.called fj.ikey && fj.iu.py = fi.iu.py
                               && fi.istmt.sloc.line > fj.istmt.sloc.line && fi.istmt.sloc.end_line <= fj.istmt.sloc.end_line) fns
      else true in
    let uncalled = List.filter (fun fi -> unannotated fi && reached fi && not (Hashtbl.mem Implicit.called fi.ikey)) fns in
    (* in a dynamic module something the compiler does not see may call it, with anything (not a function
       of the module's top that nothing names: it is not compiled) *)
    let named fi = fi.icls <> None || String.contains fi.ikey '@' || List.mem fi.idef.fname fi.iu.reachable in
    List.iter (fun fi -> if Hashtbl.mem Types.mixed_mods fi.iu.cname && named fi then Anys.fail fi.iu.display fi.istmt.sloc "is never called") uncalled;
    (* ... nor a method of a module whose types all are known, whose name dynamic code of another module calls on what it is
       given (logging, a stream's write): the module is checked again as one that may have Anys. Of a standard module, where an object of
       the class may come to it *)
    if Hashtbl.length Types.marked_mods > 0 && Hashtbl.length Types.dynamic_mods > 0 then begin
      let names = Hashtbl.create 64 and of_unit = ref "" in
      let rec expr (e : A.expr) = (match e.desc with A.Attribute (_, n) -> if not (List.mem !of_unit (Hashtbl.find_all names n)) then Hashtbl.add names n !of_unit | _ -> ()); List.iter expr (W.children e) in
      let rec stmt (s : A.stmt) = List.iter expr (W.stmt_exprs s); List.iter (List.iter stmt) (W.blocks s);
        match s.s with A.FunctionDef f -> List.iter stmt f.body | A.ClassDef c -> List.iter stmt c.cbody | _ -> () in
      List.iter (fun (u : unit_in) -> if Hashtbl.mem Types.dynamic_mods u.cname then begin
          of_unit := (if Stdmods.in_dir u.path then u.cname else ""); List.iter stmt u.ast.body end) units;
      List.iter (fun fi -> if Hashtbl.mem Types.marked_mods fi.iu.cname && fi.icls <> None
                                   && List.exists (fun o -> o = "" || !Anys.reaches ~origin:o ~computed:None fi.iu.path (Option.get fi.icls)) (Hashtbl.find_all names fi.idef.fname) then
                    error fi.iu fi.istmt.sloc "is never called but by its name, by dynamic code") uncalled
    end;
    Anys.finish_run ();
    let listed fi =
      let public n = List.mem n fi.iu.registered in
      not (String.contains fi.ikey '@')
      && (match fi.icls with None -> public fi.idef.fname | Some c -> public c && (fi.idef.fname = "__init__" || not (W.is_private fi.idef.fname))) in
    (* (in a build for tests all of them at once: one is met after another else) *)
    (match if !Context.test_names = None then [] else List.filter listed uncalled with
     | [] -> ()
     | [ fi ] -> error fi.iu fi.istmt.sloc "%s is never called in the program, and a test may call it: its types cannot be inferred, so it needs written hints" fi.iqual
     | first :: _ as all ->
       error first.iu first.istmt.sloc "these are never called in the program, and a test may call them: their types cannot be inferred, so they need written hints: %s"
         (String.concat ", " (List.map (fun fi -> Printf.sprintf "%s (%s:%d)" fi.iqual fi.iu.display fi.istmt.sloc.line) all)));
    List.iter (fun fi ->
        (* a module a host drives: its callers are not in the program (R1) *)
        if listed fi then
          error fi.iu fi.istmt.sloc "%s is never called in the program, and modules in [exports] of snakehead.toml lists it for a host: its callers are not here, so it needs written hints"
            fi.iqual;
        if fi.iu.root && W.main_guard fi.iu.ast.body = None && fi.icls = None && not (String.contains fi.ikey '@')
           && List.mem fi.idef.fname fi.iu.reachable then
          error fi.iu fi.istmt.sloc "%s is never called in the program, which a host or another program may call: its callers are not here, so it needs written hints"
            fi.iqual;
        (* one that overrides a method the program calls: an object of its class may be the one
           called, in a module checked before its own *)
        (match Option.bind fi.icls (fun c -> class_def units fi.iu c) with
         | Some (v, c) when fi.idef.fname <> "__init__" ->
           let rec called_above (u : unit_in) (c : A.classdef) =
             match Option.bind (match c.bases with b :: _ -> SW.dotted_name b | [] -> None) (fun n -> class_def units u n) with
             | Some (v, b) ->
               List.exists (fun fj -> fj.iu == v && fj.icls = Some b.cname && fj.idef.fname = fi.idef.fname && Hashtbl.mem Implicit.called fj.ikey) fns
               || called_above v b
             | None -> false in
           if called_above v c then
             error fi.iu fi.istmt.sloc "%s overrides a method called in a module checked before this one, which does not see it: its types cannot be inferred there yet, so it needs written hints"
               fi.iqual
         | _ -> ());
        (* (dynamic code runs without its types: nothing to tell unless its types are asked for) *)
        let notes = if Hashtbl.mem Types.marked_mods fi.iu.cname || Hashtbl.mem Types.mixed_mods fi.iu.cname then dynamic_notes else notes in
        notes := !notes @ [ (fi.iu.display, fi.istmt.sloc, fi.iqual) ]) uncalled;
    (* each function's hints *)
    let insts = all_by (fun (i : Implicit.inst) -> i.fkey) (List.rev (List.filter (fun (i : Implicit.inst) -> i.done_) !Implicit.order)) in
    let hints_of = all_by (fun (_, _, _, _, k) -> k) !Implicit.hints in
    let methods_named = all_by (fun fi -> fi.idef.fname) (List.filter (fun fi -> fi.imethod) fns) in
    (* in a dynamic module, what has no one type is an Any in the next run: the others are looked at too *)
    let settled (u : unit_in) f =
      if not (Hashtbl.mem Types.mixed_mods u.cname) then f ()
      else try f () with Syntax.Diag.Error (l, m) -> Anys.fail u.display l m; None in
    let fills = List.filter_map (fun fi ->
        if List.memq fi uncalled then None
        else settled fi.iu begin fun () ->
          let ps = List.filter (fun (x : A.arg) -> x.annotation = None) (own_params ~is_method:fi.imethod fi.idef) in
          let slots = List.map (fun x -> SParam x) ps @ (if fi.idef.returns = None then [ SRet ] else []) in
          let is = insts fi.ikey in
          (* the locals settled in its instances *)
          let local_hints = List.filter (fun (m, (l : A.loc), _, _, _) ->
              m = fi.iu.cname && l.line >= fi.istmt.sloc.line && l.line <= fi.istmt.sloc.end_line && A.constant_copy l = A.constant_copy fi.istmt.sloc)
              (List.concat_map hints_of (List.sort_uniq compare (List.map (fun (i : Implicit.inst) -> i.key) is))) in
          let local_slots = List.sort_uniq compare (List.map (fun (_, (l : A.loc), t, _, _) -> (l.line, l.col, l, t)) local_hints)
                            |> List.map (fun (_, _, l, t) -> SLocal (l, t)) in
          let slots = slots @ local_slots in
          if slots = [] || is = [] then None
          else begin
            let vector (i : Implicit.inst) = List.map resolve @@
              List.map (function
                  (* (the hint of *args and **kwargs is that of an item) *)
                  | SParam x -> (match List.assoc_opt x.name i.args with
                      | Some (TTupleOf t) when (match fi.idef.fargs.vararg with Some v -> v == x | None -> false) -> t
                      | Some (TDict (_, t)) when (match fi.idef.fargs.kwarg with Some v -> v == x | None -> false) -> t
                      | Some t -> t | None -> TNone)
                  | SRet -> Option.value i.ret ~default:TNone
                  | SLocal (l, t) ->
                    (match List.find_opt (fun (_, l', t', _, k) -> l' = l && t' = t && k = i.key) local_hints with
                     | Some (_, _, _, ty, _) -> ty
                     | None -> TNone)) slots in
            List.iter (fun (i : Implicit.inst) ->
                List.iter2 (fun slot t -> match slot with
                    | SParam x -> Bare_hints.compare_ (Anys.Local (fi.iu.path, Anys.at fi.istmt.sloc, x.name)) t
                    | SRet -> Bare_hints.compare_ (Anys.Result (fi.iu.path, Anys.at fi.istmt.sloc)) t
                    | SLocal _ -> ()) slots (vector i)) is;
            let vs = List.fold_left (fun acc v -> if List.exists (fun w -> List.for_all2 equal v w) acc then acc else acc @ [ v ]) [] (List.map vector is) in
            let family = fi.imethod && (fi.idef.fname = "__init__" ||
                                        (match fi.icls with
                                         | Some cn -> (match class_def units fi.iu cn with
                                             | Some (_, c) -> base_method units fi.iu c fi.idef.fname <> None
                                                              || List.exists (fun fj -> fj.icls <> fi.icls
                                                                                         && (match fj.icls with Some cj -> (match class_def units fj.iu cj with Some (_, cc) -> base_method units fj.iu cc fi.idef.fname <> None | None -> false) | None -> false)) (methods_named fi.idef.fname)
                                             | None -> false)
                                         | None -> false)) in
            let forms = forms_of fi ~family slots vs in
            Some { fkey = fi.ikey; fu = fi.iu; fstmt = fi.istmt; fdef = fi.idef; qual = fi.iqual; forms }
          end
        end) fns in
    (* the forced hints join the inferred ones *)
    let place_of (ff : fn_fill) = (ff.fu.py, ff.fstmt.sloc) in
    let pre_at = first_by place_of pre.fns and filled = first_by place_of fills in
    let fills = List.map (fun (ff : fn_fill) ->
        match pre_at (place_of ff) with
        | Some p -> let pf = List.hd p.forms in
          { ff with forms = List.map (fun fm -> { fm with params = pf.params @ fm.params; ret = (match fm.ret with Some r -> Some r | None -> pf.ret) }) ff.forms }
        | None -> ff) fills
                @ List.filter (fun (p : fn_fill) -> filled (place_of p) = None) pre.fns in
    (* the locals settled outside the functions filled (in written functions, fields of a
       class made once): one type each *)
    let in_fill = first_by Fun.id (List.concat_map (fun ff -> List.concat_map (fun fm -> List.map (fun (l, _) -> (ff.fu.cname, l)) fm.locals) ff.forms) fills) in
    let free = List.filter (fun (m, l, _, _, _) -> in_fill (m, l) = None) (List.rev !Implicit.hints) in
    let at (m, (l : A.loc), t, _, _) = (m, l, t) in
    let types_at = all_by at free and seen = Hashtbl.create 64 in
    let grouped = List.filter_map (fun h ->
        let (m, l, t) as k = at h in
        if Hashtbl.mem seen k then None
        else (Hashtbl.replace seen k (); Some (m, l, t, List.rev_map (fun (_, _, _, ty, _) -> ty) (types_at k)))) free in
    let fns_of = all_by (fun fi -> fi.iu.cname) fns in
    let vars = List.filter_map (fun (m, (l : A.loc), t, tys) ->
        let u = List.find (fun (u : unit_in) -> u.cname = m) units in
        settled u @@ fun () ->
        let qual = match List.filter (fun fi -> l.line >= fi.istmt.sloc.line && l.line <= fi.istmt.sloc.end_line && A.constant_copy l = A.constant_copy fi.istmt.sloc) (fns_of m) with
          | [] -> ""
          | cands -> (List.fold_left (fun a b -> if b.istmt.sloc.line > a.istmt.sloc.line then b else a) (List.hd cands) cands).iqual in
        match join_all (List.map resolve tys) with
        | Some ty -> (
          try Some { vu = u; vloc = l; vtarget = t; vhint = hint u ty; vqual = qual }
          with Unwritable why -> error u l "cannot write the type of %s: %s; add a hint" t why)
        | None ->
          let seen = String.concat " and " (List.sort_uniq compare (List.map ty_name tys)) in
          if String.length t > 5 && String.sub t 0 5 = "self." then
            error u l "cannot infer one type for field %s: it gets %s (generic classes are not inferred yet); add a hint" t seen
          else error u l "cannot infer one type for %s: %s; add a hint" t seen) grouped in
    Anys.finish_run ();
    ({ fns = fills; vars = vars @ pre.vars; units; dropped = List.map (fun fi -> (fi.iu.cname, fi.istmt.sloc)) uncalled }, units)
  end

(* After the checker rejected [r]'s current form of a function at [loc] inside it: the next
   form. False when it has none left, or no function with forms left holds [loc]. *)
let retry_at (r : result) ~file (loc : A.loc) =
  match List.find_opt (fun ff ->
      let l = ff.fstmt.sloc in
      ff.fu.display = file && List.length ff.forms > 1 && loc.line >= l.line && loc.line <= l.end_line && A.constant_copy loc = A.constant_copy l) r.fns with
  | Some ff -> ff.forms <- List.tl ff.forms; true
  | None -> false

(* The same in a run of the checker that goes on (Anys): once for a function in a run, [moved] being those taken
   already; true for one of them too *)
let retry_later (r : result) moved ~file (loc : A.loc) =
  let holds ff = ff.fu.display = file && loc.line >= ff.fstmt.sloc.line && loc.line <= ff.fstmt.sloc.end_line && A.constant_copy loc = A.constant_copy ff.fstmt.sloc in
  List.exists holds !moved
  || match List.find_opt (fun ff -> holds ff && List.length ff.forms > 1) r.fns with
  | Some ff -> ff.forms <- List.tl ff.forms; moved := ff :: !moved; true
  | None -> false

(* -- --report=types ---------------------------------------------------------------------- *)

(* A line's text with the program's own names *)
let as_written s = Syntax.Made.written_name (Syntax.Own_member.written s)

let signature_text (ff : fn_fill) (fm : form) =
  let f = ff.fdef in
  let a = B.original f.fargs in
  let ann (x : A.arg) =
    match List.assoc_opt x.aloc fm.params with
    | Some t -> ": " ^ t
    | None -> (match x.annotation with Some e -> ": " ^ expr_text e | None -> "") in
  let ndef = List.length a.defaults and pos = a.posonlyargs @ a.args in
  let p i (x : A.arg) = x.name ^ ann x ^ (if i >= List.length pos - ndef then " = ..." else "") in
  let ps = List.mapi p pos in
  let star = match a.vararg with Some x -> [ "*" ^ x.name ^ ann x ] | None -> if a.kwonlyargs <> [] then [ "*" ] else [] in
  let kw = List.map2 (fun x d -> x.A.name ^ ann x ^ (if d <> None then " = ..." else "")) a.kwonlyargs a.kw_defaults in
  let tps = List.map (fun (t : A.type_param) -> t.tname ^ (match t.tbound with Some b -> ": " ^ expr_text b | None -> "")) f.type_params
            @ List.map (fun (n, b) -> n ^ (match b with Some b -> ": " ^ b | None -> "")) fm.tparams in
  let ret = match (fm.ret, f.returns) with Some t, _ -> " -> " ^ t | None, Some e -> " -> " ^ expr_text e | None, None -> "" in
  let qual = String.concat "." (List.map (fun n -> Syntax.Redefined.written_name (Option.value (Const_params.written n) ~default:n)) (String.split_on_char '.' ff.qual)) in
  as_written @@ Printf.sprintf "def %s%s(%s)%s" qual (if tps = [] then "" else "[" ^ String.concat ", " tps ^ "]") (String.concat ", " (ps @ star @ kw @ (match a.kwarg with Some x -> [ "**" ^ x.name ^ ann x ] | None -> []))) ret

(* The types found for the cached functions that were asked for (Syntax.Memo), whether there were any *)
let keep_cached (r : result) =
  let kept = ref false in
  List.iter (fun ff -> match ff.forms with
      | [ fm ] when Hashtbl.mem Syntax.Memo.asked (ff.fu.display, ff.fstmt.sloc) && fm.tparams = [] ->
        let key = (ff.fu.display, ff.fstmt.sloc) in
        let name_at (l : A.loc) = Option.map (fun (x : A.arg) -> x.A.name) (List.find_opt (fun (x : A.arg) -> x.aloc = l) (B.all_params ff.fdef)) in
        let params = List.filter_map (fun (l, t) -> Option.map (fun n -> (n, t)) (name_at l)) fm.params in
        let ret = match fm.ret, ff.fdef.returns with Some t, _ -> Some t | None, Some e -> Some (expr_text e) | None, None -> None in
        Option.iter (fun ret ->
            Hashtbl.replace Syntax.Memo.found key { Syntax.Memo.params; ret; line = signature_text ff fm };
            Hashtbl.remove Syntax.Memo.asked key; kept := true) ret
      | _ -> ()) r.fns;
  !kept

(* The functions of the source, without those that Syntax.Complex_forms.both wrote beside them *)
let shown (r : result) = List.filter (fun ff -> not (Syntax.Complex_forms.is_real ff.fdef.fname)) r.fns
let shown_vars (r : result) = List.filter (fun v -> not (Syntax.Complex_forms.in_copy v.vloc)) r.vars

(* Each filled signature and annotation, with its file and line, in source order. *)
(* (a class's attribute, which a variable of the module holds: Class_consts) *)
let shown_target t = Option.value (Hashtbl.find_opt Syntax.Diag.shown_names t) ~default:t

let report (r : result) =
  let r = written_ones r in
  let lines = List.concat_map (fun ff ->
      match ff.forms with
      | [] -> []
      | fm :: _ ->
        let own = if fm.params <> [] || fm.ret <> None || fm.tparams <> [] then [ (ff.fu.display, ff.fstmt.sloc.line, signature_text ff fm) ] else [] in
        own @ List.filter_map (fun (l, t) -> Option.map (fun tg -> (ff.fu.display, l.A.line, as_written (tg ^ ": " ^ t))) (target_at ff.fdef.body l)) fm.locals) (shown r)
              @ List.map (fun v -> (v.vu.display, v.vloc.line, as_written (shown_target v.vtarget ^ ": " ^ v.vhint))) (shown_vars r)
              @ Hashtbl.fold (fun (file, (at : A.loc)) (t : Syntax.Memo.types) acc -> (file, at.line, t.line) :: acc) Syntax.Memo.found [] in
  let order d = match List.find_index (fun (u : unit_in) -> u.display = d) r.units with Some i -> i | None -> 0 in
  let lines = List.stable_sort (fun (d, l, _) (d', l', _) -> compare (order d, l) (order d', l')) lines in
  List.map (fun (d, l, s) -> Printf.sprintf "%s:%d: %s" d l s) lines

(* -- -X emit-annotated: the source with the hints written in ------------------------------- *)

(* The source of [u] with the hints inserted as text (a stand-in for `snakehead fmt`, which will
   print the filled tree): parameters, results, type parameters, `name: T = value`, and the
   collections.abc imports they need. *)
let annotated_source (r : result) (u : unit_in) =
  let r = written_ones r in
  let src = Syntax.Parse.read_file u.path in
  let lines = Array.of_list (String.split_on_char '\n' src) in
  let starts = Array.make (Array.length lines + 1) 0 in
  Array.iteri (fun i l -> starts.(i + 1) <- starts.(i) + String.length l + 1) lines;
  let off line col = starts.(line - 1) + (col mod Syntax.Ast.copy_columns) in
  let edits = ref [] in
  let insert at text = edits := (at, Syntax.Made.written_name text) :: !edits in
  let n = String.length src in
  let skip_string i =
    let q = src.[i] in
    let triple = i + 2 < n && src.[i + 1] = q && src.[i + 2] = q in
    let rec go j =
      if j >= n then j
      else if src.[j] = '\\' then go (j + 2)
      else if triple && j + 2 < n && src.[j] = q && src.[j + 1] = q && src.[j + 2] = q then j + 3
      else if (not triple) && src.[j] = q then j + 1
      else go (j + 1) in
    go (if triple then i + 3 else i + 1) in
  let rec skip_balanced i opn cls depth =
    if i >= n then i
    else match src.[i] with
      | '\'' | '"' -> skip_balanced (skip_string i) opn cls depth
      | '#' -> let j = ref i in while !j < n && src.[!j] <> '\n' do incr j done; skip_balanced !j opn cls depth
      | c when c = opn -> skip_balanced (i + 1) opn cls (depth + 1)
      | c when c = cls -> if depth = 1 then i + 1 else skip_balanced (i + 1) opn cls (depth - 1)
      | _ -> skip_balanced (i + 1) opn cls depth in
  let target_end (l : S.loc) =
    let i = ref (off l.line l.col) in
    while !i < n && (match src.[!i] with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '.' -> true | _ -> false) do incr i done;
    !i in
  (* a name's hint: after the name, or for one in a tuple of targets (Syntax.Split_empties) on a line before the statement *)
  let name_hint (l : S.loc) t =
    let from = off l.line l.col and til = target_end l in
    let next = ref til in
    while !next < n && src.[!next] = ' ' do incr next done;
    let start = starts.(l.line - 1) in
    let first = String.trim (String.sub src start (from - start)) in
    if (!next < n && (src.[!next] = ',' || src.[!next] = ')')) || String.ends_with ~suffix:"," first then begin
      let indent = ref 0 in
      while src.[start + !indent] = ' ' || src.[start + !indent] = '\t' do incr indent done;
      insert start (String.sub src start !indent ^ String.sub src from (til - from) ^ ": " ^ t ^ "\n")
    end
    else insert til (": " ^ t) in
  List.iter (fun ff ->
      match ff.forms with
      | fm :: _ when ff.fu.py = u.py ->
        let f = ff.fdef in
        List.iter (fun ((l : S.loc), t) ->
            let at = off l.end_line l.end_col in
            if at < n && src.[at] = '=' then (insert at (": " ^ t ^ " "); insert (at + 1) " ") else insert at (": " ^ t))
          (written_params ff fm);
        let i = ref (off ff.fstmt.sloc.line ff.fstmt.sloc.col) in
        let word w = String.length src >= !i + String.length w && String.sub src !i (String.length w) = w in
        if word "async" then (i := !i + 5; while src.[!i] = ' ' do incr i done);
        if word "def" then i := !i + 3;
        while src.[!i] = ' ' || src.[!i] = '\t' do incr i done;
        i := !i + String.length f.fname;
        if fm.tparams <> [] then begin
          let tps = List.map (fun (nm, b) -> nm ^ (match b with Some b -> ": " ^ b | None -> "")) fm.tparams in
          if src.[!i] = '[' then insert (skip_balanced !i '[' ']' 0 - 1) (", " ^ String.concat ", " tps)
          else insert !i ("[" ^ String.concat ", " tps ^ "]")
        end;
        if src.[!i] = '[' then i := skip_balanced !i '[' ']' 0;
        while src.[!i] <> '(' do incr i done;
        let close = skip_balanced !i '(' ')' 0 in
        (match fm.ret with Some t -> insert close (" -> " ^ t) | None -> ());
        List.iter (fun (l, t) -> name_hint l t) fm.locals
      | _ -> ()) (shown r);
  List.iter (fun v -> if v.vu.py = u.py then name_hint v.vloc v.vhint) (shown_vars r);
  let orig = Syntax.Parse.module_ src in
  let doc, after = import_lines orig.body in
  let future = if needs_future r u orig.body then future_import ^ "\n" else "" in
  let abc = String.concat "" (List.filter_map (fun (s : S.stmt) -> match s.s with
      | S.ImportFrom (Some md, ns, _) -> Some ("from " ^ md ^ " import " ^ String.concat ", " (List.map (fun (a : S.alias) -> a.aname) ns) ^ "\n")
      | _ -> None) (missing_imports r u orig.body)) in
  let at, types = type_import_lines u orig.body (String.split_on_char '\n' src) in
  if types <> [] then insert starts.(at) (String.concat "" (List.map (fun l -> l ^ "\n") types));
  (* one insertion where both go on one line's place, the __future__ import first *)
  if doc = after then (if future ^ abc <> "" then insert starts.(doc) (future ^ abc))
  else begin
    if future <> "" then insert starts.(doc) future;
    if abc <> "" then insert starts.(after) abc
  end;
  let edits = List.stable_sort (fun (a, _) (b, _) -> compare b a) (List.rev !edits) in
  List.fold_left (fun s (at, text) -> String.sub s 0 at ^ text ^ String.sub s at (String.length s - at)) src edits

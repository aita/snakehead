(* SPDX-License-Identifier: MIT *)
(* A module that a program loads while it runs, `importlib.import_module` (docs/design/loading.md, 3): what
   `snakehead vm --module` compiles alone, without the program. Its tree is rewritten before anything reads it:

   - its hints are taken off: CPython reads none when it calls the function either, and what the program passes
     is not known here, so every name is dynamic code's Any (Semantic.Dynamic). The fields that a decorator or a base
     reads from the class body (a dataclass's, a NamedTuple's) keep their names;
   - an import of a module that is not in its own image is one that the VM makes when the module runs, by
     CPython's order (sys.modules, the program's modules, sys.path):

       import json                    -->    json = _snk_import("json")
       import a.b as c                -->    c = _snk_import_as("a.b")
       from json import dumps         -->    dumps = _snk_import_from("json", "dumps")

   - an except clause that names something of such a module catches what the name holds then:

       except json.JSONDecodeError as e: ...    -->    except BaseException as x:
                                                          if isinstance(x, json.JSONDecodeError): (e is x) ...
                                                          else: raise

   - type parameters are left out: they mean nothing while the code runs.

   [own]: whether a module is compiled into the image: the package's own, and the standard modules whose names
   the compiler itself knows or whose code dynamic code has a form of its own of ([compiled]). *)

module A = Ast

let compiled = [ "typing"; "typing_extensions"; "__future__"; "dataclasses"; "enum"; "abc"; "collections"; "collections.abc"; "functools"; "itertools";
                 "operator"; "bisect"; "heapq"; "importlib"; "math"; "time"; "sys"; "string"; "textwrap"; "pprint"; "graphlib"; "colorsys"; "snakehead"; "snakehead_sys" ]

(* The decorators of contextlib that the compiler knows: the module has these of its own, and the rest of contextlib from the program *)
let decorators = [ "contextmanager"; "asynccontextmanager" ]
let decorator n = "_snk_" ^ n

(* [body] with an import of its own for those, whichever way it names them *)
let with_decorators (body : A.stmt list) =
  let used = Hashtbl.create 2 and modules = Hashtbl.create 2 in
  let own at n as_ = { A.s = A.ImportFrom (Some "contextlib", [ { A.aname = n; asname = Some as_; alias_loc = at } ], 0); sloc = at } in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.Import als -> List.iter (fun (a : A.alias) -> if a.aname = "contextlib" then Hashtbl.replace modules (Option.value a.asname ~default:a.aname) ()) als
     | A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.iter find body
     | _ -> ());
    List.iter (List.iter find) (Ast_walk.blocks s) in
  List.iter find body;
  let known (e : A.expr) = match e.desc with
    | A.Attribute ({ desc = A.Name m; _ }, n) when Hashtbl.mem modules m && List.mem n decorators ->
      Hashtbl.replace used n ();
      { e with desc = A.Name (decorator n) }
    | _ -> e in
  let rec stmt (s : A.stmt) : A.stmt list = match s.s with
    | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with decorators = List.map known f.decorators; body = List.concat_map stmt f.body } } ]
    | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map stmt c.cbody } } ]
    | A.ImportFrom (Some "contextlib", als, 0) when List.exists (fun (a : A.alias) -> List.mem a.aname decorators) als && List.exists (fun (a : A.alias) -> not (List.mem a.aname decorators)) als ->
      let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname decorators) als in
      [ { s with s = A.ImportFrom (Some "contextlib", ours, 0) }; { s with s = A.ImportFrom (Some "contextlib", rest, 0) } ]
    | _ -> [ Ast_walk.map_blocks (List.concat_map stmt) s ] in
  let body = List.concat_map stmt body in
  let at = match body with s :: _ -> { s.A.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
  let imports = Hashtbl.fold (fun n () out -> own at n (decorator n) :: out) used [] in
  let rec place = function
    | (({ A.s = A.ImportFrom (Some "__future__", _, _) | A.Expr { desc = A.Constant (A.Str _); _ }; _ }) as s) :: rest -> s :: place rest
    | rest -> imports @ rest in
  if imports = [] then body else place body

let helper = "_snakehead_load"
let import_ = "_snk_import" and import_as = "_snk_import_as" and import_from = "_snk_import_from"

let name n loc = A.mk (A.Name n) loc
let text s loc = A.mk (A.Constant (A.Str s)) loc
let call f args loc = A.mk (A.Call (name f loc, args, [])) loc

(* The decorators and the bases that read a class body's hints *)
let reads_hints (c : A.classdef) =
  let rec last (e : A.expr) = match e.desc with
    | A.Name n | A.Attribute (_, n) -> n
    | A.Call (f, _, _) | A.Subscript (f, _) -> last f
    | _ -> "" in
  List.exists (fun d -> last d = "dataclass") c.cdecorators || List.exists (fun b -> List.mem (last b) [ "NamedTuple"; "TypedDict"; "Protocol" ]) c.bases

(* The names that the module binds by an import made when it runs, anywhere in it *)
let imported ~own ~absolute (body : A.stmt list) =
  let names = Hashtbl.create 16 in
  let rec go (s : A.stmt) =
    (match s.s with
     | A.Import aliases ->
       List.iter (fun (a : A.alias) ->
           if not (own a.aname) then Hashtbl.replace names (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) ()) aliases
     | A.ImportFrom (from, aliases, level) when not (own (absolute s from level)) ->
       List.iter (fun (a : A.alias) -> Hashtbl.replace names (Option.value a.asname ~default:a.aname) ()) aliases
     | A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.iter go body
     | _ -> ());
    List.iter (List.iter go) (Ast_walk.blocks s) in
  List.iter go body;
  names

let rec names_one names (e : A.expr) =
  match e.desc with
  | A.Name n -> Hashtbl.mem names n
  | _ -> List.exists (names_one names) (Ast_walk.children e)

let tries = ref 0

(* [body] with the name [n] of an except clause called [c]. An error where something in it binds [n] in another way *)
let renamed n c (body : A.stmt list) =
  let other at = Diag.error at "%s is the exception of an except clause here, and something else too: in a module that is loaded while the program runs, give them two names" n in
  let args at (a : A.arguments) =
    if List.exists (fun (x : A.arg) -> x.name = n) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) then other at in
  let rec names (s : A.stmt) =
    match (Ast_walk.map_blocks (List.map names) s).s with
    | A.Try (b, hs, o, f) -> { s with s = A.Try (b, List.map (fun (h : A.handler) -> if h.hname = Some n then { h with hname = Some c } else h) hs, o, f) }
    | A.FunctionDef f -> args s.sloc f.fargs; { s with s = A.FunctionDef { f with body = List.map names f.body } }
    | A.ClassDef k -> { s with s = A.ClassDef { k with cbody = List.map names k.cbody } }
    | A.Global ns | A.Nonlocal ns when List.mem n ns -> other s.sloc
    | d -> { s with s = d } in
  List.map (fun s ->
      Ctxmgr.map_stmt (fun (e : A.expr) ->
          match e.desc with
          | A.Name x when x = n -> { e with desc = A.Name c }
          | A.Lambda (a, _) -> args e.loc a; e
          | _ -> e) (names s)) body

(* The handlers of a try statement from the first on that names one of [names]: one, which tests what they name *)
let handlers ~scope names (hs : A.handler list) =
  let rec split = function
    | (h : A.handler) :: _ as rest when Option.fold ~none:false ~some:(names_one names) h.htype -> ([], rest)
    | h :: rest -> let known, later = split rest in (h :: known, later)
    | [] -> ([], []) in
  match split hs with
  | _, [] -> hs
  | known, ((first :: _) as later) ->
    incr tries;
    let caught = Printf.sprintf "_snk_caught%d" !tries in
    let at = first.hloc in
    let st s = { A.s; sloc = at } in
    let rec tests = function
      | [] -> [ st (A.Raise (None, None)) ]
      | (h : A.handler) :: rest ->
        let body = match h.hname with
          | None -> h.hbody
          | Some n ->
            (* (CPython unbinds the name after the clause: a variable of the function by that name would be another) *)
            if Implicit_import.binds n scope then
              Diag.error h.hloc "%s is the exception of this except clause, and a variable of the same function too: in a module that is loaded while the program runs, give them two names" n;
            renamed n caught h.hbody in
        match h.htype with
        | None -> body
        | Some t -> [ { A.s = A.If (call "isinstance" [ name caught h.hloc; t ] h.hloc, body, tests rest); sloc = h.hloc } ] in
    known @ [ { A.htype = Some (name "BaseException" at); hname = Some caught; hbody = tests later; hloc = at } ]

(* [standard]: whether a name is a module of the standard library that Snakehead has; [given]: one that the program gives (Given_std) *)
let module_ ~(own : string -> bool) ~(standard : string -> bool) ~(given : string -> bool) ~(absolute : A.stmt -> string option -> int -> string) (m : A.module_) : A.module_ =
  let m : A.module_ = { A.body = with_decorators m.body } in
  let used = ref false in
  let names = imported ~own ~absolute m.body in
  let scope = ref m.body in
  let within body f = let outer = !scope in scope := body; Fun.protect ~finally:(fun () -> scope := outer) f in
  let outside at m =
    if standard m && not (given m) then
      Diag.error at "import of %s: a module that is loaded while the program runs cannot have it yet; the program can give it functions in a module of its own (build(register=...))" m in
  let bare (a : A.arg) = { a with A.annotation = None } in
  let arguments (a : A.arguments) =
    { a with posonlyargs = List.map bare a.posonlyargs; args = List.map bare a.args; vararg = Option.map bare a.vararg;
             kwonlyargs = List.map bare a.kwonlyargs; kwarg = Option.map bare a.kwarg } in
  (* [fields]: in the body of a class that something reads the hints of *)
  let rec block ~fields body = match List.concat_map (stmt ~fields) body, body with
    | [], s :: _ -> [ { s with A.s = A.Pass } ]
    | ss, _ -> ss
  and stmt ~fields (s : A.stmt) : A.stmt list =
    let at = s.sloc in
    let assign n v = used := true; { s with A.s = A.Assign ([ name n at ], v) } in
    match s.s with
    | A.FunctionDef f ->
      [ { s with s = A.FunctionDef { f with type_params = []; fargs = arguments f.fargs; returns = None; body = within f.body (fun () -> block ~fields:false f.body) } } ]
    | A.ClassDef c ->
      List.iter (fun (b : A.expr) ->
          if names_one names b then
            Diag.error b.loc "class %s: its base is of a module that is imported while the program runs, and a class of a loaded module derives only from its own and the built-in exceptions" c.cname) c.bases;
      [ { s with s = A.ClassDef { c with ctype_params = []; cbody = block ~fields:(reads_hints c) c.cbody } } ]
    | A.AnnAssign (t, a, v, simple) when fields ->
      let class_var = (match a.desc with
          | A.Subscript ({ desc = A.Name "ClassVar" | A.Attribute (_, "ClassVar"); _ }, _) | A.Name "ClassVar" -> true
          | _ -> false) in
      (match v with
       | Some v when class_var -> [ { s with s = A.Assign ([ t ], v) } ]
       | _ -> [ { s with s = A.AnnAssign (t, name "Any" a.loc, v, simple) } ])
    | A.AnnAssign (t, _, Some v, _) -> [ { s with s = A.Assign ([ t ], v) } ]
    | A.AnnAssign (_, _, None, _) -> []
    | A.If ({ desc = A.Name "TYPE_CHECKING" | A.Attribute (_, "TYPE_CHECKING"); _ }, _, orelse) -> List.concat_map (stmt ~fields) orelse
    | A.Import aliases ->
      let ours, others = List.partition (fun (a : A.alias) -> own a.aname) aliases in
      (if ours = [] then [] else [ { s with s = A.Import ours } ])
      @ List.map (fun (a : A.alias) ->
          outside a.alias_loc a.aname;
          match a.asname with
          | Some n -> assign n (call import_as [ text a.aname a.alias_loc ] at)
          | None -> assign (List.hd (String.split_on_char '.' a.aname)) (call import_ [ text a.aname a.alias_loc ] at)) others
    | A.ImportFrom (Some "contextlib", names, 0) when List.for_all (fun (a : A.alias) -> List.mem a.aname decorators) names -> [ s ]
    | A.ImportFrom (Some from, names, 0) when own from -> [ s ]
    | A.ImportFrom (from, names, level) when not (own (absolute s from level)) ->
      let from = absolute s from level in
      outside s.sloc from;
      List.map (fun (a : A.alias) ->
          if a.aname = "*" then
            Diag.error a.alias_loc "from %s import *: what %s defines is known when it is imported, while the program runs: name what this module uses" from from;
          assign (Option.value a.asname ~default:a.aname) (call import_from [ text from a.alias_loc; text a.aname a.alias_loc ] at)) names
    | A.Try (b, hs, orelse, finally) when Hashtbl.length names > 0 ->
      [ Ast_walk.map_blocks (block ~fields:false) { s with s = A.Try (b, handlers ~scope:!scope names hs, orelse, finally) } ]
    | _ -> [ Ast_walk.map_blocks (block ~fields:false) s ] in
  let body = List.concat_map (stmt ~fields:false) m.body in
  if not !used then { A.body }
  else { A.body = List.fold_left (fun body n -> Implicit_import.add ~m:helper n body) body [ import_from; import_as; import_ ] }

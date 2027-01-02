(* SPDX-License-Identifier: MIT *)
(* The files of the standard modules (Semantic.Library_store): what a module's loading told, and how the files are found and read. Their bytes
   are Tree_bytes'. *)
open Semantic
open Library_store
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* -- what a module's loading tells --------------------------------------------------------------------------- *)

(* The names that a module's tree has; [defs]: those of its defs go there *)
let names_of ~defs (m : A.module_) =
  let t = Hashtbl.create 256 in
  let add n = Hashtbl.replace t n () in
  let expr (e : A.expr) = (match e.desc with
      | A.Name n | A.Attribute (_, n) -> add n
      | A.Call (_, _, ks) -> List.iter (fun (k : A.keyword) -> Option.iter add k.arg) ks
      | _ -> ()); e in
  let arguments (a : A.arguments) =
    List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let rec stmt (s : A.stmt) =
    ignore (Syntax.Ctxmgr.map_stmt expr s);
    match s.s with
    | A.FunctionDef f -> add f.fname; Hashtbl.replace defs f.fname (); arguments f.fargs; List.iter stmt f.body
    | A.ClassDef c -> add c.cname; List.iter stmt c.cbody
    | A.Import l | A.ImportFrom (_, l, _) -> List.iter (fun (a : A.alias) -> add a.aname; Option.iter add a.asname) l
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body;
  t

let has_walrus (m : A.module_) =
  let found = ref false in
  List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.NamedExpr _ -> found := true | _ -> ()); e) s)) m.body;
  !found

(* The entries of a table whose keys are [mine] *)
let some mine t = Hashtbl.fold (fun k v l -> if mine k then (k, v) :: l else l) t []
let keys mine t = Hashtbl.fold (fun k () l -> if mine k then k :: l else l) t []

(* The tables that a load fills as it rewrites a module, and that no pass fills again from the tree that it left. Those that Front_load.take_kept
   fills are not here, nor what only the pass that is running reads. One that is missing is found by tests/library_store_test.py, which compares all that the
   compiler holds.

   An entry is the module's by its file, by its C++ name, or by the names that its trees have. *)
let told ~file ~cname ~unordered (trees : A.module_ list) : told =
  let names = Hashtbl.create 256 and defs = Hashtbl.create 64 in
  List.iter (fun t -> Hashtbl.iter (fun n () -> Hashtbl.replace names n ()) (names_of ~defs t)) trees;
  let by_file (f, _) = f = file and by_module (m, _) = m = cname and by_name n = Hashtbl.mem names n in
  Syntax.{ entries = {
      ignores = some (fun f -> f = file) Diag.ignores; own = some (fun f -> f = file) Diag.own; words = some (fun f -> f = file) Options.modules;
      (* (one that the module only asks for, or has for objects of a class without it, is of the program's classes: stdlib/_dyn_attributes.py, _dyn_descriptors.py) *)
      shown_names = some (fun n -> by_name n && not (String.starts_with ~prefix:"_snk_" n && (not (Hashtbl.mem defs n) || List.exists (fun (_, h) -> h = n) (Attribute_hooks.late :: Attribute_hooks.methods)))) Diag.shown_names; constant_of = some by_name Class_consts.constant_of;
      of_methods = some by_module Overloads.of_methods; none_params = keys by_file Overloads.none_params; of_def = some by_module Read_params.of_def;
      unhinted = keys by_file Exit_args.unhinted; generated = keys by_file Ctxmgr.generated; passes_on = keys by_file Ctxmgr.passes_on;
      source_names = some (fun (f, _, _) -> f = file) Ctxmgr.source_names; alone = keys by_name Made.alone;
      attr_places = some (fun (f, _, _) -> f = file) Dynamic.attr_places; attr_values = some (fun (f, _, _) -> f = file) Dynamic.attr_values;
      loops_made = keys (fun (f, _, _) -> f = file) Typed_loops.made; own_enums = some by_file Dynamic.own_enums; flag_enums = keys by_file Dynamic.flag_enums;
      enum_values = some by_file Dynamic.enum_values; protocol_names = keys by_module Syntax.Dyn_protocols.names };
    unordered;
    walrus = List.exists has_walrus trees }

let tell (t : told) =
  let e = t.entries in
  List.iter (fun (k, v) -> Hashtbl.replace Syntax.Diag.ignores k v) e.ignores;
  List.iter (fun (k, v) -> Hashtbl.replace Syntax.Diag.own k v) e.own;
  List.iter (fun (k, v) -> Hashtbl.replace Syntax.Options.modules k v) e.words;
  List.iter (fun (k, v) -> Hashtbl.replace Syntax.Diag.shown_names k v) e.shown_names;
  List.iter (fun (k, v) -> Hashtbl.replace Class_consts.constant_of k v) e.constant_of;
  List.iter (fun (k, v) -> Hashtbl.replace Syntax.Overloads.of_methods k v) e.of_methods;
  List.iter (fun k -> Hashtbl.replace Syntax.Overloads.none_params k ()) e.none_params;
  List.iter (fun (k, v) -> Hashtbl.replace Syntax.Read_params.of_def k v) e.of_def;
  List.iter (fun k -> Hashtbl.replace Syntax.Exit_args.unhinted k ()) e.unhinted;
  List.iter (fun k -> Hashtbl.replace Syntax.Ctxmgr.generated k ()) e.generated;
  List.iter (fun k -> Hashtbl.replace Syntax.Ctxmgr.passes_on k ()) e.passes_on;
  List.iter (fun (k, v) -> Hashtbl.replace Syntax.Ctxmgr.source_names k v) e.source_names;
  List.iter (fun k -> Hashtbl.replace Syntax.Made.alone k ()) e.alone;
  List.iter (fun (k, v) -> Hashtbl.replace Dynamic.attr_places k v) e.attr_places;
  List.iter (fun (k, v) -> Hashtbl.replace Dynamic.attr_values k v) e.attr_values;
  List.iter (fun k -> Hashtbl.replace Typed_loops.made k ()) e.loops_made;
  List.iter (fun (k, v) -> Hashtbl.replace Dynamic.own_enums k v) e.own_enums;
  List.iter (fun k -> Hashtbl.replace Dynamic.flag_enums k ()) e.flag_enums;
  List.iter (fun (k, v) -> Hashtbl.replace Dynamic.enum_values k v) e.enum_values;
  List.iter (fun k -> Hashtbl.replace Syntax.Dyn_protocols.names k ()) e.protocol_names;
  List.iter (fun (n, xs) -> Dynamic.not_in_order n xs) t.unordered;
  if t.walrus then W.any_walrus := true

(* -- the files ------------------------------------------------------------------------------------------------ *)

type unit_file = (Front_units.stored, Unchanged.stored) Library_store.file

let stdlib () = Option.value (Lazy.force Stdmods.dir) ~default:""

(* (a digest of the rest comes first) *)
let write ~path (f : unit_file) =
  let body = Tree_bytes.to_bytes ~at:(stdlib ()) f in
  let tmp = Printf.sprintf "%s.%d.new" path (Host_unix.getpid ()) in
  let oc = open_out_bin tmp in
  output_string oc (Digest.string body); output_string oc body;
  close_out oc;
  Sys.rename tmp path

let read path : unit_file option =
  match In_channel.with_open_bin path In_channel.input_all with   (* (not through Syntax.Seen: what a check rests on is the module, not its file) *)
  | exception Sys_error _ -> None
  | s ->
    if String.length s > 16 && String.sub s 0 16 = Digest.string (String.sub s 16 (String.length s - 16)) then (Tree_bytes.of_bytes ~at:(stdlib ()) s 16 : unit_file option) else None

(* ... but where one of the same source is there: another process may have made it, the same *)
let put ~path (f : unit_file) =
  match read path with
  | Some there when there.source = f.source -> ()
  | _ -> write ~path f

(* The files read, and those looked for in vain, by their name in the directory: a program may be loaded several times. Lifetime: the process *)
let known : (string * string, unit_file option) Hashtbl.t = Hashtbl.create 16

(* The file of the standard module [u], read or made; None: there is none *)
let find (u : Front_find.unit_) : unit_file option =
  match !current with
  | None -> None
  | Some (o, name) ->
    let name = Lazy.force name in
    let key = (name, u.cname) in
    match Hashtbl.find_opt known key with
    | Some f -> f
    | None ->
      let source = Digest.string (Syntax.Seen.read_file u.path) in
      let look () = List.find_map (fun r -> match read (path_in r name u.cname) with Some f when f.source = source -> !used (Filename.concat r name); Some f | _ -> None) !roots in
      let f = match look () with
        | Some f -> Some f
        | None -> if !make o u.pyname then look () else None in
      (* (what of a variant has paths in stdlib/: a file beside the compiler was made where Snakehead was packaged) *)
      let dir = stdlib () in
      Option.iter (fun (f : unit_file) ->
          if f.dir <> dir then List.iter (fun (s : Front_units.stored) -> Tree_bytes.moved ~from:f.dir ~dir s.unit_.key; Tree_bytes.moved ~from:f.dir ~dir s.said) f.variants) f;
      Hashtbl.replace known key f;
      f

let on () =
  reads := true;
  Front_units.file_of := find;
  Front_units.stamp := (fun source (key : Front_units.kept_key) on -> Tree_bytes.digest ~at:(stdlib ()) (source, key, on));
  Front_units.said := (fun ~file ~cname ~unordered trees -> told ~file ~cname ~unordered trees);
  Front_units.say := tell

(* SPDX-License-Identifier: MIT *)
(* What a program compiled to C++ gives the modules that it loads while it runs (docs/design/vm-in-programs.md, 3).

   The VM that it holds has to find `api.note` by name in a module of the program's. So the program has one more module,
   of dynamic code, written here: a function for each module that build(register=...) names, which gives a name's value as
   dynamic code reads it, and a call that hands it to the VM (importlib._provide). The program's first module imports it
   before all others, as one of them may load a module at its top. So it imports none of the program's modules itself: the
   function does, when a loaded module imports one (then with no name, ""), and that runs it where the program has not yet.

   Its text needs the program's names, so the program is loaded twice. *)
module A = Syntax.Ast
module Front = Semantic.Front
open Hir

let name = "_snakehead_exports"
let path = "<exports>.py"

(* What a name of an exported module is to a loaded one: 'v' a variable, read each time, 's' one that it may set too; 'f' a function, a class or a
   constant, read once; 'm' a module, and its name; 'x' what dynamic code cannot take, and why *)
let kind (t : Front.export_target) =
  match t with
  | Module m -> ('m', m)
  | Unnamed -> ('x', "it is private, and no test file has its name")
  | Unseen -> ('x', "")
  | Defined (m, x) ->
    (* (by both: the checker boxes what the made module reads, and the lowering writes it) *)
    let boxed t = Lowering.Dyn_conv.box_text t "x" <> None && Semantic.Types.boxed_in_dynamic t in
    match Option.bind (Hashtbl.find_opt Semantic.Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x) with
    | Some (GVar v) -> if boxed v.vty then ('v', "") else ('x', "it is of type " ^ ty_name v.vty)
    | Some (GConst c) -> if boxed c.kty then ('f', "") else ('x', "it is of type " ^ ty_name c.kty)
    | Some (GFunc f) ->
      if f.fast.type_params <> [] || f.mono <> [] then ('x', "it is generic")
      else if f.extern <> None then ('x', "it is a C++ function")
      else if f.fast.is_async then ('x', "it is a coroutine function")
      else (match Lowering.Dyn_tables.why_not f.fsig.params f.fsig.ret with Some why -> ('x', why) | None -> ('f', ""))
    | Some (GClass c) ->
      if c.tparams <> [] then ('x', "it is generic")
      else if c.chost <> None then ('x', "it is a class of the host's")
      else if c.ckind <> CKPlain && c.ckind <> CKNamedTuple then ('x', "it is no class of objects")
      else if c.value && not (Lowering.Cnames.value_boxes c) then ('x', "it is a value class with a field that dynamic code cannot take")
      else ('f', "")
    | Some (GEnum en) when Semantic.Enum_twins.has_twin en -> ('f', "")
    | _ -> ('x', "")

let text (chosen : Settable.chosen list) =
  (* (asked for the made module, as if it were there) *)
  let fresh = not (Hashtbl.mem Semantic.Types.dynamic_mods name) in
  if fresh then Hashtbl.replace Semantic.Types.dynamic_mods name ();
  Fun.protect ~finally:(fun () -> if fresh then Hashtbl.remove Semantic.Types.dynamic_mods name) @@ fun () ->
  let b = Buffer.create 1024 in
  let line fmt = Printf.ksprintf (fun s -> Buffer.add_string b s; Buffer.add_char b '\n') fmt in
  line "# snakehead: dynamic";
  line "from importlib import _provide";
  let shown = List.mapi (fun i (e : Front.export) -> (i, e)) (List.filter (fun (e : Front.export) -> e.of_module <> "__main__" && not (Semantic.Enum_twins.is_twin e.of_module)) !Front.exports) in
  List.iter (fun (i, (e : Front.export)) ->
      if e.shown then begin
        let plain = String.map (fun c -> if c = ';' then ',' else c) in
        let settable = match List.find_opt (fun (c : Settable.chosen) -> c.python = e.of_module) chosen with Some c -> List.map fst c.settable | None -> [] in
        let names = List.map (fun (n, t, l) -> let k, about = kind t in (n, (if k <> 'x' && List.mem n settable then 's' else k), l, plain about)) e.binds in
        let sets = List.filter (fun (_, k, _, _) -> k = 's') names in
        line "";
        line "";
        line "def _get%d(n):" i;
        line "    import %s as _m" e.of_module;
        List.iter (fun (n, k, _, _) -> if k = 'v' || k = 's' || k = 'f' then (line "    if n == %S:" n; line "        return _m.%s" n)) names;
        line "    return None";
        if sets <> [] then begin
          line "";
          line "";
          line "def _set%d(n, v):" i;
          line "    import %s as _m" e.of_module;
          List.iter (fun (n, _, _, _) -> line "    if n == %S:" n; line "        _m.%s%s(v)" Settable.prefix n) sets
        end;
        line "";
        line "";
        line "_provide(%S, %S, _get%d, %s)" e.of_module (String.concat "" (List.map (fun (n, k, l, m) -> Printf.sprintf "%c %d %s %s;" k l n m) names)) i
          (if sets = [] then "None" else Printf.sprintf "_set%d" i)
      end) shown;
  List.iter (fun (_, (e : Front.export)) -> if not e.shown then line "_provide(%S, \"\", None, None)" e.of_module) shown;
  Buffer.contents b

(* The names of the standard modules that a program gives from their image, and those that it refuses, as the runtime takes them *)
let beside (project : Semantic.Project.t) = (Semantic.Given_std.alone, project.refuse)
let check_refused (project : Semantic.Project.t) =
  List.iter (fun m ->
      if not (Semantic.Given_std.has m) || List.mem m Syntax.Loaded.compiled then
        failwith (Printf.sprintf "snakehead.build: refuse= names %s, which is %s" m
                    (if List.mem m Syntax.Loaded.compiled then "compiled into each module that uses it: it is not the program's to refuse"
                     else "no standard module that a program gives to the modules that it loads"))) project.refuse

(* [tree], a program's first module, with the import: before those that it starts with *)
let with_import (tree : A.module_) =
  let import (s : A.stmt) = match s.s with
    | A.ImportFrom (Some "__future__", _, _) -> true
    | _ -> false in
  let doc (s : A.stmt) = match s.s with A.Expr { desc = A.Constant (A.Str _); _ } -> true | _ -> false in
  let rec split = function
    | s :: rest when import s || doc s -> let a, b = split rest in (s :: a, b)
    | rest -> ([], rest) in
  let first, rest = split tree.body in
  let loc = match rest with s :: _ -> s.sloc | [] -> A.no_loc in
  let own = List.map (fun (s : A.stmt) -> { s with sloc = loc }) (Syntax.Parse.module_ ("import " ^ name ^ "\n")).body in
  ({ body = first @ own @ rest } : A.module_)

(* Classes of the standard library that a loaded module may derive from, beside the exceptions: those that programs derive from. (Each more makes
   every call of its methods one that asks, and the image longer to compile.) *)
let derived_from = [
  ("argparse", [ "Action"; "ArgumentParser"; "HelpFormatter"; "RawDescriptionHelpFormatter"; "RawTextHelpFormatter"; "ArgumentDefaultsHelpFormatter"; "Namespace" ]);
  ("calendar", [ "Calendar"; "TextCalendar"; "HTMLCalendar" ]); ("configparser", [ "RawConfigParser"; "ConfigParser"; "Interpolation"; "BasicInterpolation" ]);
  ("contextlib", [ "ContextDecorator" ]); ("csv", [ "Dialect"; "excel"; "DictReader"; "DictWriter" ]); ("datetime", [ "date"; "datetime"; "time"; "timedelta"; "tzinfo" ]);
  ("html.parser", [ "HTMLParser" ]); ("io", [ "StringIO"; "BytesIO"; "IOBase"; "RawIOBase"; "TextIOBase" ]);
  ("json.encoder", [ "JSONEncoder" ]); ("json.decoder", [ "JSONDecoder" ]);
  ("logging", [ "Handler"; "StreamHandler"; "FileHandler"; "Formatter"; "Filter"; "Logger"; "LoggerAdapter" ]);
  ("random", [ "Random" ]); ("shlex", [ "shlex" ]); ("struct", [ "Struct" ]); ("xml.etree.ElementTree", [ "Element"; "TreeBuilder" ]) ]

(* The classes that a loaded module may ask for, each with the module that defines it: of the standard modules [library], and of the program's *)
let classes library =
  let found = ref [] and library = List.filter (fun m -> not (List.mem m Syntax.Loaded.compiled || m = "http")) library in   (* (a loaded module has those itself) *)
  (* (one of a package's may define what the package has: csv._core) *)
  let within python m = python = m || String.starts_with ~prefix:(m ^ "._") python in
  let add python (c : cls) = found := (python, c) :: !found in
  let taken python (c : cls) = Hir.subclass c Semantic.Exceptions.base_exc || List.mem c.cname (List.concat_map (fun (m, cs) -> if within python m then cs else []) derived_from) in
  Hashtbl.iter (fun cmod python ->
      if List.exists (within python) library then
        Option.iter (Hashtbl.iter (fun n g -> match g with
            | Semantic.Context.GClass c when c.cmod = cmod && c.cname = n && not (String.starts_with ~prefix:"_" n) && taken python c -> add python c
            | _ -> ())) (Hashtbl.find_opt Semantic.Context.pctx.module_globals cmod)) mod_pynames;
  List.iter (fun (e : Front.export) ->
      if e.shown && not (Semantic.Enum_twins.is_twin e.of_module) then
        List.iter (fun (_, (t : Front.export_target), _) -> match t with
            | Defined (m, x) -> (
              match Option.bind (Hashtbl.find_opt Semantic.Context.pctx.module_globals m) (fun g -> Hashtbl.find_opt g x), Hashtbl.find_opt mod_pynames m with
              | Some (Semantic.Context.GClass c), Some python when c.cmod = m && not (Semantic.Stdmods.is_std_module m) -> add python c
              | _ -> ())
            | _ -> ()) e.binds) !Front.exports;
  List.sort_uniq (fun (p, (a : cls)) (q, (b : cls)) -> compare (p, a.cname) (q, b.cname)) !found

(* [load] with the classes below those of [cs] (Adapters), whose modules it is given and what says of them (importlib._derivable). What the
   compiler does not take of one is left out, and the program is loaded again *)
let with_adapters cs load =
  Hashtbl.reset Semantic.Class_consts.adapted;
  let rec go again ms =
    List.iter (fun (python, (c : cls)) ->
        if List.exists (fun (m : Adapters.made) -> m.python = python && List.mem c.cname m.classes) ms then Hashtbl.replace Semantic.Class_consts.adapted (c.cmod, c.cname) ()) cs;
    if Sys.getenv_opt "SNAKEHEAD_SHOW_ADAPTERS" = Some "all" then List.iter (fun (m : Adapters.made) -> Printf.eprintf "-- %s\n%s-- facts\n%s%!" m.path m.text m.facts) ms;
    match load ms with
    | p -> p
    | exception (Syntax.Diag.Error (l, why) as e) -> (
      match if again > 0 then Adapters.without ms !Syntax.Diag.file l.line why else None with
      | Some ms -> go (again - 1) ms
      | None -> raise e) in
  (* (worked out while the program that they are of is there) *)
  go 200 (Adapters.modules cs)

(* The program of [file] with the module [name] of the text that [own] gives, which its first module imports before all others *)
let with_made ~project ~view file own =
  let root, _, _, _, _, _ = Front.root_of file in
  let source, tree = match !Front.given root with   (* (a runner of tests is in no file) *)
    | Some made -> made
    | None -> let source = Syntax.Parse.read_file root in (source, Syntax.Parse.module_ source) in
  let tree = with_import tree in
  fun (adapters : Adapters.made list) ->
    let made = (name, path, own adapters) :: List.map (fun (m : Adapters.made) -> (m.name, m.path, m.text)) adapters in
    let trees = List.map (fun (_, path, text) -> Syntax.Diag.file := path; (path, (text, Syntax.Parse.module_ text))) made in
    let before = !Front.given in
    Fun.protect ~finally:(fun () -> Front.given := before) @@ fun () ->
    Front.given := (fun f -> if f = root then Some (source, tree) else match List.assoc_opt f trees with Some m -> Some m | None -> before f);
    Front.made_modules := List.map (fun (name, path, _) -> (name, path)) made;
    Syntax.Diag.warning_view := (fun w -> if List.exists (fun (n, p, _) -> w.wfile = p || Filename.basename w.wfile = n ^ ".py") made then None else view w);
    Fun.protect ~finally:(fun () -> Front.made_modules := []; Syntax.Diag.warning_view := view) @@ fun () ->
    Front.load_program ~project file

(* The program of [file] as it is, to see whether it loads modules and what it would give them; one that is loaded again warns then *)
let first_load ~project ~view file =
  check_refused project;
  Hashtbl.reset Semantic.Class_consts.adapted;
  Fun.protect ~finally:(fun () -> Syntax.Diag.warning_view := view) @@ fun () ->
  Syntax.Diag.warning_view := (fun w -> if !Front.loads then None else view w);
  Front.load_program ~project file

let derivable = function
  | [] -> ""
  | adapters -> "\n\nfrom importlib import _derivable\n" ^ Adapters.given adapters

(* The program of [file]; one that loads modules, with that module *)
let load ~project file =
  let view = !Syntax.Diag.warning_view in
  let p = first_load ~project ~view file in
  Lowering.Dyn_conv.callables := !Front.loads;
  if not !Front.loads then p
  else begin
    Semantic.Loading.check_compiled p;
    let shares = !Front.shares in
    Settable.loading @@ fun chosen ->
    let names, refused = beside project in
    let own = text chosen ^ Semantic.Given_std.text shares
              ^ Printf.sprintf "\n\nfrom importlib import _standard\n_standard(%S, %S)\n" (String.concat " " names) (String.concat " " refused) in
    let cs = classes shares in
    let load = with_made ~project ~view file (fun adapters -> own ^ derivable adapters) in
    fun () -> with_adapters cs load
  end

(* The program of [file] for the register VM, which finds the names of its own modules itself, and the image and the names of the
   standard ones beside it (Vmgen.beside): [settable module name] says which variables a loaded module may set *)
let load_vm ~project file =
  let view = !Syntax.Diag.warning_view in
  let p = first_load ~project ~view file in
  if not !Front.loads then (p, fun _ _ -> false)
  else
    let shares = !Front.shares in
    Settable.loading @@ fun chosen ->
    let cs = classes shares in
    let again = if shares = [] && cs = [] then (fun () -> Front.load_program ~project file)
      else
        let own = "# snakehead: dynamic\nfrom importlib import _provide\n" ^ Semantic.Given_std.text shares in
        let load = with_made ~project ~view file (fun adapters -> own ^ derivable adapters) in
        fun () -> with_adapters cs load in
    fun () ->
    let p = again () in
    (p, fun python n -> List.exists (fun (c : Settable.chosen) -> c.python = python && List.mem_assoc n c.settable) chosen)

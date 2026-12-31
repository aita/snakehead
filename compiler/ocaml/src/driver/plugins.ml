(* SPDX-License-Identifier: MIT *)
(* The checks of a project's own, written in Python (docs/design/plugins.md): build(checks=["tools/rules.py"]) or --plugin
   names their files. A program that passed the checker is given to them module by module (Plugin_tree), in a process
   beside this one, and what they report is a warning, or an error, as the compiler's own (Diag). They change nothing. *)

module J = Yojson.Safe.Util
module D = Syntax.Diag

(* --no-plugins=TAG,...: these are not made of any module *)
let off : string list ref = ref []

(* The files that the reports depend on besides the program's: the plugins, what they import and what they read. Lifetime:
   the process (Build notes them with what a build read) *)
let used : (string, unit) Hashtbl.t = Hashtbl.create 8
let files () = Hashtbl.fold (fun f () acc -> f :: acc) used []

let absolute f = if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f
(* (a file by one name, whether the project file or --plugin names it) *)
let real f = try Unix.realpath f with Unix.Unix_error _ -> absolute f
let digest_file f = match In_channel.with_open_bin f In_channel.input_all with
  | text -> Digest.to_hex (Digest.string text)
  | exception Sys_error _ -> "none"

(* -- who is asked ---------------------------------------------------------------------- *)

(* The files that --plugin named: who gave the command asked for them. Those of a project file are run only once the user
   has said so for that project, as the project may be someone else's. *)
let from_command : string list ref = ref []

(* --trust-plugins: they may run, in this command; nothing is kept of it *)
let trusted = ref false

(* The project files that the user said yes for, one a line (as OCaml writes a str), by their real paths: in the user's
   state directory, where the REPL's history is, and in no project's *)
let trusted_file () =
  let set n = match Sys.getenv_opt n with Some "" | None -> None | some -> some in
  let under d = Filename.concat (Filename.concat d "snakehead") "trusted_projects" in
  if Sys.win32 then Option.map under (set "LOCALAPPDATA")
  else match set "XDG_STATE_HOME" with
    | Some d when not (Filename.is_relative d) -> Some (under d)
    | _ -> Option.map (fun h -> under (Filename.concat (Filename.concat h ".local") "state")) (set "HOME")

let ask_trust (project : Semantic.Project.t) =
  let theirs = List.filter (fun f -> not (List.mem (real f) (List.map real !from_command))) project.checks in
  match project.pfile with
  | Some pfile when theirs <> [] && not !trusted ->
    let line = String.escaped (real pfile) in
    let file = trusted_file () in
    let known = match Option.map Syntax.Parse.read_file file with
      | Some text -> List.mem line (String.split_on_char '\n' text)
      | None | exception Sys_error _ -> false in
    if not known then begin
      let what = Printf.sprintf "%s names checks written in Python, which run with your rights when it is compiled: %s" (String.escaped pfile)
          (String.concat ", " (List.map String.escaped theirs)) in
      if not (Unix.isatty Unix.stdin && Unix.isatty Unix.stderr) then
        failwith (what ^ ". Nobody has said yet that they may run: give --trust-plugins if you trust them, or --no-plugins to compile without them");
      flush stdout;
      prerr_string (what ^ "\nRun them, now and from now on in this project? [y/N] ");
      flush stderr;
      (match String.lowercase_ascii (String.trim (input_line stdin)) with
       | "y" | "yes" -> ()
       | _ | exception End_of_file -> failwith "the project's checks were not run: --no-plugins compiles without them");
      Option.iter (fun f ->
          try
            Toolchain.mkdir_p (Filename.dirname f);
            Out_channel.with_open_gen [ Open_append; Open_creat; Open_binary ] 0o600 f (fun oc -> output_string oc (line ^ "\n"))
          with Sys_error why | Unix.Unix_error (_, _, why) -> prerr_endline ("note: the answer could not be kept, and will be asked for again: " ^ why)) file
    end;
    trusted := true
  | _ -> ()

(* -- the process ----------------------------------------------------------------------- *)

(* Where it runs: under the CPython on the path, or, where there is none, on the register VM; SNAKEHEAD_PLUGINS_ON says
   which otherwise. *)
type host = Python of string | Vm

let host =
  lazy
    (let python () =
       match Sys.getenv_opt "PYTHON" with
       | Some p when p <> "" -> Some p
       | _ -> Toolchain.find_on_path (Option.value (Sys.getenv_opt "PATH") ~default:"") (if Sys.win32 then "python.exe" else "python3") in
     match Option.value (Sys.getenv_opt "SNAKEHEAD_PLUGINS_ON") ~default:"" with
     | "" -> (match python () with Some p -> Python p | None -> Vm)
     | "vm" -> Vm
     | "python" -> (match python () with Some p -> Python p | None -> failwith "SNAKEHEAD_PLUGINS_ON=python: there is no python3 on the PATH")
     | s -> failwith (Printf.sprintf "SNAKEHEAD_PLUGINS_ON takes python or vm, not %s" s))

let host_name () = match Lazy.force host with Python p -> "python " ^ p | Vm -> "vm"

(* The support package's directory, and its plugin.py *)
let compat () = match Semantic.Stdmods.support () with
  | Some d when Sys.file_exists (Filename.concat d "snakehead/plugin.py") -> absolute d
  | _ -> failwith "the project's checks need Snakehead's directory cpython-compat, which was not found"
let library () = Filename.concat (compat ()) "snakehead/plugin.py"

let module_name f = Filename.remove_extension (Filename.basename f)

(* What CPython runs: [request; response; loaded; the package's directory; the plugins...]. The project's directory is not on
   the path: a random.py of the project's is none of the plugin's. [loaded]: the files of the modules that the plugins
   import, but the standard library's. *)
let python_code = {|import sys
request, response, loaded, compat, *files = sys.argv[1:]
import os
sys.path[:] = list(dict.fromkeys(os.path.dirname(f) for f in files)) + [compat] + [p for p in sys.path if p != ""]
sys.setrecursionlimit(max(sys.getrecursionlimit(), 10000))
import importlib, sysconfig
from snakehead import plugin
for f in files:
    importlib.import_module(os.path.splitext(os.path.basename(f))[0])
plugin.serve(request, response)
std = tuple(os.path.join(sysconfig.get_path(k), "") for k in ("stdlib", "platstdlib"))
site = tuple(os.path.join(sysconfig.get_path(k), "") for k in ("purelib", "platlib"))
with open(loaded, "w", encoding="utf-8") as out:
    for m in list(sys.modules.values()):
        f = getattr(m, "__file__", None)
        if f and os.path.isfile(f) and (f.startswith(site) or not f.startswith(std)):
            out.write(os.path.abspath(f) + "\n")
|}

(* The files that a plugin's imports name beside the plugins, for the VM's, which has no table of modules *)
let imports_of plugins =
  let dirs = List.sort_uniq compare (List.map Filename.dirname plugins) in
  let seen = Hashtbl.create 8 in
  let rec visit f =
    if not (Hashtbl.mem seen f) && Sys.file_exists f then begin
      Hashtbl.replace seen f ();
      let rec names (b : Syntax.Ast.stmt list) = List.concat_map (fun (s : Syntax.Ast.stmt) ->
          match s.s with
          | Import als -> List.map (fun (a : Syntax.Ast.alias) -> a.aname) als
          | ImportFrom (Some m, als, _) -> m :: List.map (fun (a : Syntax.Ast.alias) -> m ^ "." ^ a.aname) als
          | ImportFrom (None, als, _) -> List.map (fun (a : Syntax.Ast.alias) -> a.aname) als
          | _ -> List.concat_map names (Syntax.Ast_walk.blocks s)) b in
      let found = try names (Syntax.Parse.module_ (Syntax.Parse.read_file f)).body with D.Error _ -> [] in
      List.iter (fun m ->
          let parts = String.split_on_char '.' m in
          List.iter (fun d ->
              ignore (List.fold_left (fun at part ->
                  let at = Filename.concat at part in
                  visit (at ^ ".py"); visit (Filename.concat at "__init__.py"); at) d parts)) (Filename.dirname f :: dirs)) found
    end in
  List.iter visit plugins;
  Hashtbl.fold (fun f () acc -> f :: acc) seen []

(* Runs the plugins on a request: the answer, and the files they are made of *)
let run_host ~plugins ~dir (request : Yojson.Safe.t) =
  let tmp = Filename.temp_dir "snakehead" ".plugins" in
  let file n = Filename.concat tmp n in
  let names = [ "request.json"; "response.json"; "loaded"; "snakehead.build"; "_run_checks.py" ] in
  let finally () = List.iter (fun n -> try Sys.remove (file n) with Sys_error _ -> ()) names; try Unix.rmdir tmp with Unix.Unix_error _ -> () in
  Fun.protect ~finally @@ fun () ->
  Toolchain.write_file (file "request.json") (Yojson.Safe.to_string request);
  let program, args = match Lazy.force host with
    | Python p -> (p, [ "-c"; python_code; file "request.json"; file "response.json"; file "loaded"; compat () ] @ plugins)
    | Vm ->
      let quote s = Yojson.Safe.to_string (`String s) in
      (* (the names are the plugins' own: they are imported as they would be under CPython) *)
      Toolchain.write_file (file "_run_checks.py")
        ("# snakehead: dynamic\nimport sys\n" ^ String.concat "" (List.map (fun f -> "import " ^ module_name f ^ "\n") plugins)
         ^ "from snakehead import plugin\n\nplugin.serve(sys.argv[1], sys.argv[2])\n");
      Toolchain.write_file (file "snakehead.build")
        (Printf.sprintf "build(dynamic=True, paths=[%s])\nwarnings(%s)\n"
           (String.concat ", " (List.map quote (List.sort_uniq compare (List.map Filename.dirname plugins))))
           (String.concat ", " (List.map (fun n -> String.map (fun c -> if c = '-' then '_' else c) n ^ "=\"off\"") D.tag_names)));
      (absolute Sys.executable_name, [ "vm"; file "_run_checks.py"; "--run"; "-o"; file "image"; "--"; file "request.json"; file "response.json" ]) in
  (* in the project's directory, which the paths that plugin.read takes are from *)
  let was = Sys.getcwd () in
  let program = if String.contains program '/' then absolute program else program in
  flush stdout; flush stderr;
  let code = Fun.protect ~finally:(fun () -> Sys.chdir was; try Sys.remove (file "image") with Sys_error _ -> ()) (fun () ->
      Sys.chdir dir;
      Toolchain.run ~stdout:Unix.stderr program args) in
  if code <> 0 || not (Sys.file_exists (file "response.json")) then
    failwith (Printf.sprintf "the project's checks could not be made: %s failed (exit status %d)" (String.concat ", " (List.map Filename.basename plugins)) code);
  let answer = Yojson.Safe.from_file (file "response.json") in
  let read = List.map (fun f -> let f = J.to_string f in if Filename.is_relative f then Filename.concat dir f else f) (J.to_list (J.member "read" answer)) in
  let own = match Lazy.force host with
    | Python _ -> List.filter (( <> ) "") (String.split_on_char '\n' (Syntax.Parse.read_file (file "loaded")))
    | Vm -> imports_of plugins in
  (answer, List.sort_uniq compare (plugins @ [ library () ] @ own @ read))

(* -- kept results ---------------------------------------------------------------------- *)

(* What the checks gave for a module: the tags that there are, the reports, and the files with their digests that both came from *)
type kept = { tags : string list; reports : Yojson.Safe.t; from : (string * string) list }

let kept_in_process : (string, kept) Hashtbl.t = Hashtbl.create 8

let current k = List.for_all (fun (f, d) -> digest_file f = d) k.from

let entry key = Option.map (fun root -> Filename.concat (Filename.concat (Filename.concat root "checks") key) "reports.json") (Cache.root ())

let of_json j =
  { tags = List.map J.to_string (J.to_list (J.member "tags" j)); reports = J.member "reports" j;
    from = List.map (fun (f, d) -> (f, J.to_string d)) (J.to_assoc (J.member "from" j)) }
let to_json k : Yojson.Safe.t =
  `Assoc [ ("tags", `List (List.map (fun t -> `String t) k.tags)); ("reports", k.reports); ("from", `Assoc (List.map (fun (f, d) -> (f, `String d)) k.from)) ]

let find key =
  let k = match Hashtbl.find_opt kept_in_process key with
    | Some k -> Some k
    | None -> Option.bind (entry key) (fun f ->
        match of_json (Yojson.Safe.from_file f) with
        | k -> Cache.mark_used (Filename.dirname f); Some k
        | exception (Sys_error _ | Yojson.Json_error _ | J.Type_error _) -> None) in
  match k with Some k when current k -> Some k | _ -> None

let keep key k =
  Hashtbl.replace kept_in_process key k;
  Option.iter (fun f ->
      try Toolchain.mkdir_p (Filename.dirname f); Toolchain.write_file_atomic f (Yojson.Safe.to_string (to_json k)) with Sys_error _ | Unix.Unix_error _ -> ()) (entry key)

(* -- the checks ------------------------------------------------------------------------- *)

(* What the comment at a module's top leaves out: `# snakehead: no-plugins`, all of them; `no-plugins=TAG, TAG`, those *)
type left_out = All | These of (string * Syntax.Ast.loc) list

let left_out file =
  List.fold_left (fun found (w : Syntax.Options.word) ->
      if w.option.name <> "no-plugins" then found
      else match found, w.value with
        | All, _ | _, None -> All
        | These ts, Some v -> These (ts @ List.map (fun t -> (t, w.loc)) (String.split_on_char ',' v)))
    (These []) (Option.value (Hashtbl.find_opt Syntax.Options.modules file) ~default:[])

let report file j =
  let at = List.map J.to_int (J.to_list (J.member "at" j)) in
  let loc = match at with
    | [ line; col; end_line; end_col ] when line > 0 -> { Syntax.Ast.line; col; end_line; end_col }
    | _ -> Syntax.Ast.no_loc in
  let mode = if J.to_bool (J.member "error" j) then D.As_error else D.Warn in
  { D.wfile = file; wloc = loc; wtag = Own (J.to_string (J.member "tag" j), mode); what = J.to_string (J.member "text" j); hint = J.to_string (J.member "hint" j); once = None }

let check (project : Semantic.Project.t) (p : Hir.program) =
  let plugins = List.sort_uniq compare (List.map real project.checks) in
  (match List.find_opt (fun f -> List.exists (fun g -> g <> f && module_name g = module_name f) plugins) plugins with
   | Some f -> failwith (Printf.sprintf "two files of the project's checks have the name %s: each is imported by its name" (Filename.basename f))
   | None -> ());
  let dir = match project.pfile with Some f -> absolute (Filename.dirname f) | None -> Sys.getcwd () in
  let python (m : Hir.module_) = if m == p.root then "__main__" else Option.value (Hashtbl.find_opt Hir.mod_pynames m.mod_name) ~default:m.mod_name in
  let modules = List.filter_map (fun (m : Hir.module_) ->
      match Hashtbl.find_opt Semantic.Log_calls.places m.mod_name, Hashtbl.find_opt Hir.mod_files m.mod_name with
      (* (not one that is made here, and is in no file; nor what a plugin that is checked itself imports) *)
      | Some (_, _, path), Some file when m.mod_name <> Semantic.Stdmods.plugin_module && Semantic.Project.own_module path && Sys.file_exists path && not (Hashtbl.mem Semantic.Enum_twins.made m.mod_name) -> Some (m, file)
      | _ -> None) p.modules in
  let own = List.map (fun (m, _) -> python m) modules in
  let asked = List.filter_map (fun ((m : Hir.module_), file) ->
      match left_out file with
      | All -> None
      | These ts ->
        let json = Plugin_tree.module_ p ~own ~file ~name:(python m) ~off:(!off @ List.map fst ts) m in
        let key = Digest.to_hex (Digest.string (String.concat "\n" ([ string_of_int Plugin_tree.version; host_name (); dir ] @ plugins @ [ Yojson.Safe.to_string json ]))) in
        Some (file, ts, json, key)) modules in
  if asked <> [] then ask_trust project;
  let missing = List.filter (fun (_, _, _, key) -> find key = None) asked in
  if missing <> [] then begin
    let answer, from = run_host ~plugins ~dir (`Assoc [ ("version", `Int Plugin_tree.version); ("modules", `List (List.map (fun (_, _, json, _) -> json) missing)) ]) in
    let from = List.map (fun f -> (f, digest_file f)) from in
    let tags = List.map J.to_string (J.to_list (J.member "tags" answer)) in
    List.iter2 (fun (_, _, _, key) reports -> keep key { tags; reports; from }) missing (J.to_list (J.member "results" answer))
  end;
  let saved = !D.file in
  (* (what was just kept, or was before: the files may have changed since, which the next compile sees) *)
  let results = List.map (fun (file, ts, _, key) -> (file, ts, match Hashtbl.find_opt kept_in_process key with Some k -> k | None -> Option.get (find key))) asked in
  List.iter (fun (file, ts, k) ->
      List.iter (fun (f, _) -> Hashtbl.replace used f ()) k.from;
      D.file := file;
      let known what loc tag =
        if not (List.mem tag k.tags) then
          D.error loc "there is no check %s to %s: the project's own are %s" tag what (if k.tags = [] then "none" else String.concat ", " k.tags) in
      List.iter (fun (tag, loc) -> known "leave out" loc tag) ts;
      List.iter (fun (i : D.ignore_) -> match i.itag with Own (tag, _) -> known "ignore" i.at tag | _ -> ())
        (Option.value (Hashtbl.find_opt D.ignores file) ~default:[])) results;
  (match results with
   | (_, _, k) :: _ -> List.iter (fun t -> if not (List.mem t k.tags) then
                                     failwith (Printf.sprintf "--no-plugins=%s: the project's own checks are %s" t (String.concat ", " k.tags))) !off
   | [] -> ());
  D.file := saved;
  D.own_check_made := (fun file tag -> List.exists (fun (f, ts, k) -> f = file && List.mem tag k.tags && not (List.mem_assoc tag ts) && not (List.mem tag !off)) results);
  D.warnings := List.rev_append (List.concat_map (fun (file, _, k) -> List.map (report file) (J.to_list k.reports)) results) !D.warnings

let () = Semantic.Front.own_checks := check

(* snakehead cpp / build: the generated files, the runtime module (built once per
   toolchain and reused while the runtime is unchanged), the program. *)

type generated = {
  program : string;  (** the executable's, the entry point's and the source map's name *)
  cppms : (string * string) list;  (** each module's C++ name and module text, each after the ones it imports *)
  main_cpp : string option;  (** none when snakehead.build names a hand-written main *)
  smap : string;
  header_dirs : string list;  (** directories of the host headers the modules include *)
  summaries : (string * string) list;  (** each module's interface summary (Summary) *)
  imports : (string * string list) list;  (** each module's imports among the program's modules *)
  root_name : string;  (** the first module's C++ name *)
}

let generate ?(project = Semantic.Project.empty) file : generated =
  let p = Semantic.Front.load_program ~project file in
  let outs = List.map (fun (m : Hir.module_) ->
      let root = m == p.root in
      if root && project.main = None then Semantic.Restrictions.entry_point ~has_entry:(project.entry <> None) m;
      let out = Lowering.Decls.lower_module ?entry:(if root then project.entry else None)
          ~hand_written_main:((not root) || project.main <> None) m in
      let text, records = Cppgen.Emit.file out.cppm in
      (m, text, records, out)) p.modules in
  let main_text = List.find_map (fun (_, _, _, (o : Lowering.Decls.output)) -> Option.map (fun f -> fst (Cppgen.Emit.file f)) o.main_cpp) outs in
  (* one source map: a `file` section per module *)
  let smap = String.concat "" (List.mapi (fun i ((m : Hir.module_), _, records, _) ->
      let s = Lowering.Decls.source_map m ~cpp_name:(m.mod_name ^ ".cppm") records in
      if i = 0 then s else (match String.index_opt s '
' with Some k -> String.sub s (k + 1) (String.length s - k - 1) | None -> s)) outs) in
  let header_dirs = List.concat_map (fun (m : Hir.module_) ->
      List.filter_map (function Hir.HostHeader h -> Some (Filename.dirname h) | Hir.HostModule _ -> None) m.host_imports) p.modules in
  let names = List.map (fun (m : Hir.module_) -> m.mod_name) p.modules in
  { program = p.name; cppms = List.map (fun ((m : Hir.module_), text, _, _) -> (m.mod_name, text)) outs; main_cpp = main_text; smap;
    header_dirs = List.sort_uniq compare header_dirs;
    summaries = List.map (fun ((m : Hir.module_), text, _, (o : Lowering.Decls.output)) -> (m.mod_name, Summary.make m o.cppm text)) outs;
    imports = List.map (fun ((m : Hir.module_), _, _, (o : Lowering.Decls.output)) ->
        (m.mod_name, List.filter (fun i -> List.mem i names && i <> m.mod_name) o.cppm.imports)) outs;
    root_name = p.root.mod_name }

(* Write [text] to [path] unless it holds it already (its time then stays). *)
let write_if_changed path text =
  if not (Sys.file_exists path && Syntax.Parse.read_file path = text) then Toolchain.write_file path text

(* The files: each module's .cppm, <program>_main.cpp, <program>.snkmap, and for a program of
   several modules each module's interface summary (<module>.spi). *)
let write_generated ?(summaries = false) dir (g : generated) =
  Toolchain.mkdir_p dir;
  let p name = Filename.concat dir name in
  let cppms = List.map (fun (name, text) -> let f = p (name ^ ".cppm") in write_if_changed f text; (name, f)) g.cppms in
  let main_cpp = Option.map (fun text -> let f = p (g.program ^ "_main.cpp") in write_if_changed f text; f) g.main_cpp in
  write_if_changed (p (g.program ^ ".snkmap")) g.smap;
  let spis =
    if summaries || List.length g.cppms > 1 then
      List.map (fun (name, text) -> let f = p (name ^ ".spi") in write_if_changed f text; f) g.summaries
    else [] in
  (cppms, main_cpp, p (g.program ^ ".snkmap"), spis)

(* The runtime directory: --runtime, or found upward from the executable or the
   current directory. *)
let find_runtime ?runtime () =
  match runtime with
  | Some r -> r
  | None ->
    let rec up d =
      let cand = Filename.concat d "runtime" in
      if Sys.file_exists (Filename.concat cand "modules/snakehead.cppm") then Some cand
      else
        let parent = Filename.dirname d in
        if parent = d then None else up parent
    in
    let starts = [ Sys.getcwd (); Filename.dirname Sys.executable_name ] in
    match List.find_map up starts with
    | Some r -> r
    | None -> failwith "the snakehead runtime was not found: pass --runtime DIR"

let rec newest_mtime dir =
  Array.fold_left (fun acc name ->
      let p = Filename.concat dir name in
      if Sys.is_directory p then max acc (newest_mtime p) else max acc (Unix.stat p).Unix.st_mtime) 0.0 (Sys.readdir dir)

let build_runtime (t : Toolchain.t) ~runtime ~dir =
  let include_dir = Filename.concat runtime "include" in
  let newest = newest_mtime runtime in
  List.map (fun (src, interface) ->
      let src = Filename.concat runtime src in
      let obj = Filename.concat dir (Filename.remove_extension (Filename.basename src) ^ Toolchain.obj_ext t) in
      if not (Sys.file_exists obj) || (Unix.stat obj).Unix.st_mtime < newest then
        Toolchain.compile t ~include_dir ~bmi:dir ~interface src obj;
      obj) [ ("modules/snakehead.cppm", true); ("modules/snakehead_impl.cpp", false) ]

(* snakehead stubgen: each .snkstub's stub, generated with clang (module interfaces
   importing `snakehead` read the runtime module built for that clang). *)
let stubgen (t : Toolchain.t) ?runtime ~build_dir ~check (specs : Semantic.Project.stubspec list) =
  let clang = match t.kind with Toolchain.Clang c -> c | Toolchain.Msvc _ | Toolchain.Emscripten _ -> failwith "stubgen needs clang (--cc clang)" in
  let runtime = find_runtime ?runtime () in
  let dir = Filename.concat build_dir t.name in
  Toolchain.mkdir_p dir;
  ignore (build_runtime t ~runtime ~dir);
  let extra = [ "-fprebuilt-module-path=" ^ dir; "-I" ^ Filename.concat runtime "include" ] in
  (* line endings are not compared: a checkout may turn the stub's LF into CRLF *)
  let lf s = String.concat "" (String.split_on_char (Char.chr 13) s) in
  let one ~check file text stale =
    let old = if Sys.file_exists file then Some (lf (Syntax.Parse.read_file file)) else None in
    if check then begin
      if old <> Some text then (prerr_endline (file ^ ": out of date (run snakehead stubgen)"); stale + 1) else stale
    end else begin
      if old <> Some text then Toolchain.write_file file text;
      print_endline file;
      stale
    end in
  List.fold_left (fun stale (spec : Semantic.Project.stubspec) ->
      let text, trace = Stubgen.generate spec ~clang ~extra_args:extra in
      let stale = one ~check spec.output text stale in
      match (spec.trace_output, trace) with
      | Some f, Some t -> one ~check f t stale
      | _ -> stale) 0 specs

(* A stub older than the C++ it was generated from. *)
let stale_stubs (project : Semantic.Project.t) =
  List.filter (fun (sp : Semantic.Project.stubspec) ->
      let src = match (sp.header, sp.module_interface) with Some h, _ -> h | _, Some m -> m | _ -> sp.spfile in
      let mtime f = (Unix.stat f).Unix.st_mtime in
      List.exists (fun out -> (not (Sys.file_exists out)) || mtime src > mtime out || mtime sp.spfile > mtime out)
        (sp.output :: Option.to_list sp.trace_output)) project.stubs

let is_module_interface f = Filename.check_suffix f ".cppm" || Filename.check_suffix f ".ixx"

(* -- the build cache (specification 7.6) ------------------------------------------- *)

let file_digest f = if Sys.file_exists f && not (Sys.is_directory f) then Digest.to_hex (Digest.file f) else "-"

(* A directory's entries, and the contents of the C++ files in it that a source may include. *)
let dir_digest d =
  if not (Sys.file_exists d && Sys.is_directory d) then "-"
  else
    let names = List.sort compare (Array.to_list (Sys.readdir d)) in
    let cxx n = List.exists (fun e -> Filename.check_suffix n e) [ ".h"; ".hpp"; ".hh"; ".inl"; ".cppm"; ".ixx"; ".cpp" ] in
    Summary.digest (String.concat "\n" (List.map (fun n -> if cxx n then n ^ " " ^ file_digest (Filename.concat d n) else n) names))

(* An object is rebuilt when its key differs from the one it was built with (kept beside it
   in <object>.key, written only after the compiler succeeded). *)
let up_to_date obj key =
  let kf = obj ^ ".key" in
  Sys.file_exists obj && Sys.file_exists kf && Syntax.Parse.read_file kf = key

let mark_built obj key = Toolchain.write_file (obj ^ ".key") key

(* What a build of the program read: its modules' files, the project's files and the
   listings of the directories modules are found in (a new file there may shadow one), with
   the build's options. A build whose inputs are all as the last one recorded them skips the
   front end too. *)
let inputs_text ~files ~dirs ~opts =
  String.concat "\n"
    (List.map (fun o -> "opt " ^ o) opts
     @ List.map (fun f -> "file " ^ f ^ " " ^ file_digest f) files
     @ List.map (fun d -> "dir " ^ d ^ " " ^ dir_digest d) dirs)
  ^ "\n"

let previous_inputs path =
  if not (Sys.file_exists path) then None
  else
    let text = Syntax.Parse.read_file path in
    let lines = String.split_on_char '\n' text in
    let field k l =
      if String.starts_with ~prefix:(k ^ " ") l then Some (String.sub l (String.length k + 1) (String.length l - String.length k - 1))
      else None in
    (* "file PATH DIGEST": the path is everything before the last space *)
    let path_of l = match String.rindex_opt l ' ' with Some k -> String.sub l 0 k | None -> l in
    Some (List.map path_of (List.filter_map (field "file") lines), List.map path_of (List.filter_map (field "dir") lines),
          List.filter_map (field "opt") lines, text)

(* Build FILE into DIR/<toolchain>/<program>.exe, with the source map beside it:
   the runtime module, the host's module interfaces, the program's modules (each after the
   ones it imports), the other host sources, then main. Only what changed is compiled again:
   a module's object is keyed by its C++ text and the interface summaries of the modules it
   imports, directly or not (their C++ interface and their facts); with [explain], each
   compile and the link are printed. *)
let build (t : Toolchain.t) ?(project = Semantic.Project.empty) ?runtime ?(explain = false) ~build_dir file =
  (match stale_stubs project with
   | [] -> ()
   | sps ->
     (* file times say only "maybe" (a fresh checkout sets them arbitrarily); snakehead stubgen --check is exact *)
     List.iter (fun (sp : Semantic.Project.stubspec) ->
         prerr_endline ("note: " ^ sp.output ^ " may be older than what it describes (snakehead stubgen --check)")) sps);
  let runtime = find_runtime ?runtime () in
  let dir = Filename.concat build_dir t.name in
  Toolchain.mkdir_p dir;
  let _, _, _, _, prog_name, _ = Semantic.Front.root_of file in
  let exe = Filename.concat dir (prog_name ^ Toolchain.exe_ext t) in
  let inputs_file = Filename.concat dir (prog_name ^ ".inputs") in
  let compiler = match t.kind with Toolchain.Clang c -> c | Toolchain.Emscripten e -> e | Toolchain.Msvc { cl; _ } -> cl in
  let opts = [ "toolchain " ^ t.name ^ " " ^ compiler; "debug " ^ string_of_bool t.debug;
               "flags " ^ String.concat " " (Toolchain.extra_clang_flags ());
               "snakeheadpath " ^ Option.value (Sys.getenv_opt "SNAKEHEADPATH") ~default:"";
               "snakehead " ^ file_digest Sys.executable_name;
               "runtime " ^ Printf.sprintf "%.0f" (newest_mtime runtime);
               "source " ^ file ] in
  let unchanged = match previous_inputs inputs_file with
    | Some (files, dirs, old_opts, text) -> old_opts = opts && Sys.file_exists exe && inputs_text ~files ~dirs ~opts = text
    | None -> false in
  if unchanged then exe
  else begin
    if Sys.file_exists inputs_file then Sys.remove inputs_file;
    let g = generate ~project file in
    let cppms, main_cpp, _, _ = write_generated ~summaries:true dir g in
    let runtime_objs = build_runtime t ~runtime ~dir in
    let include_dir = Filename.concat runtime "include" in
    let extra_includes = List.sort_uniq compare (g.header_dirs @ List.map Filename.dirname project.sources
                                                 @ List.filter_map (fun (sp : Semantic.Project.stubspec) ->
                                                     Option.map Filename.dirname sp.trace_output) project.stubs) in
    let o name = Filename.concat dir (name ^ Toolchain.obj_ext t) in
    let obj_of src = o (g.program ^ "_" ^ Filename.remove_extension (Filename.basename src)) in
    let compiled = ref false in
    let compile ~key ?interface src obj =
      if not (up_to_date obj key) then begin
        if explain then print_endline ("compile " ^ Filename.basename src);
        Toolchain.compile t ~include_dir ~extra_includes ~bmi:dir ?interface src obj;
        mark_built obj key;
        compiled := true
      end;
      obj in
    (* what every object depends on: the toolchain, the runtime and the host's C++ (its
       sources, the headers beside them and the hand-written main) *)
    let env_key = String.concat "\n" (List.filteri (fun i _ -> i < 3) opts @ List.map (fun r -> r ^ " " ^ Printf.sprintf "%.0f" (Unix.stat r).Unix.st_mtime) runtime_objs) in
    let traces = List.filter_map (fun (sp : Semantic.Project.stubspec) -> sp.trace_output) project.stubs in
    let host_key = Summary.digest (String.concat "\n"
        (List.map file_digest (project.sources @ traces @ Option.to_list project.main) @ List.map dir_digest extra_includes)) in
    let key parts = Summary.digest (String.concat "\n" (env_key :: host_key :: parts)) in
    (* the modules a module depends on: what it imports, directly or not *)
    let rec closure acc n =
      List.fold_left (fun acc d -> if List.mem d acc then acc else closure (d :: acc) d) acc
        (Option.value (List.assoc_opt n g.imports) ~default:[]) in
    let summaries_of names = List.map (fun d -> d ^ " " ^ Summary.digest (List.assoc d g.summaries)) (List.sort compare names) in
    (* the trace functions stubgen generated for host classes (SPEC.md 5.2 B3): module
       implementation units or ordinary sources, after the interfaces *)
    let interfaces, others = List.partition is_module_interface project.sources in
    let others = others @ traces in
    let host_interfaces = List.map (fun src -> compile ~key:(key [ src ]) ~interface:true src (obj_of src)) interfaces in
    (* the program's modules, each after the ones it imports *)
    let scripts = List.map (fun (name, cppm) ->
        let text = List.assoc name g.cppms in
        compile ~key:(key (Summary.digest text :: summaries_of (closure [] name))) ~interface:true cppm (o name)) cppms in
    let host_others = List.map (fun src -> compile ~key:(key [ src ]) src (obj_of src)) others in
    let root_deps = summaries_of (g.root_name :: closure [] g.root_name) in
    let main_obj = match (main_cpp, project.main) with
      | Some m, _ -> compile ~key:(key (Summary.digest (Option.get g.main_cpp) :: root_deps)) m (o (g.program ^ "_main"))
      | None, Some m -> compile ~key:(key (m :: root_deps)) m (obj_of m)
      | None, None -> failwith "no main"
    in
    let objs = scripts @ (main_obj :: host_interfaces) @ host_others @ runtime_objs in
    let link_key = Summary.digest (String.concat "\n" (List.map (fun ob -> ob ^ " " ^ file_digest (ob ^ ".key")) objs)) in
    if !compiled || not (up_to_date exe link_key) then begin
      if explain then print_endline ("link " ^ Filename.basename exe);
      Toolchain.link t objs exe;
      mark_built exe link_key
    end;
    (* what this build read, for the next one *)
    let module_files = Hashtbl.fold (fun _ f acc -> f :: acc) Hir.mod_files [] in
    let files = List.sort_uniq compare
        (module_files @ Option.to_list project.pfile @ project.sources @ traces @ Option.to_list project.main
         @ List.concat_map (fun (sp : Semantic.Project.stubspec) -> [ sp.output; sp.spfile ]) project.stubs) in
    let dirs = List.sort_uniq compare (Semantic.Front.search_dirs ~project file @ List.map Filename.dirname module_files) in
    Toolchain.write_file inputs_file (inputs_text ~files ~dirs ~opts);
    exe
  end

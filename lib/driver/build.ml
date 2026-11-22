(* snakehead cpp / build: the generated files, the runtime module (built once per
   toolchain and reused while the runtime is unchanged), the program. *)

type generated = {
  module_name : string;
  cppm : string;
  main_cpp : string option;  (** none when snakehead.build names a hand-written main *)
  smap : string;
  header_dirs : string list;  (** directories of the host headers the module includes *)
}

let generate ?(project = Semantic.Project.empty) file : generated =
  let m = Semantic.Front.load ~project file in
  let out = Lowering.Decls.lower_module ?entry:project.entry ~hand_written_main:(project.main <> None) m in
  let text, records = Cppgen.Emit.file out.cppm in
  let main_text = Option.map (fun f -> fst (Cppgen.Emit.file f)) out.main_cpp in
  let smap = Lowering.Decls.source_map m ~cpp_name:(m.mod_name ^ ".cppm") records in
  let header_dirs = List.filter_map (function Hir.HostHeader h -> Some (Filename.dirname h) | Hir.HostModule _ -> None) m.host_imports in
  { module_name = m.mod_name; cppm = text; main_cpp = main_text; smap; header_dirs }

let write_generated dir (g : generated) =
  Toolchain.mkdir_p dir;
  let p ext = Filename.concat dir (g.module_name ^ ext) in
  Toolchain.write_file (p ".cppm") g.cppm;
  Option.iter (Toolchain.write_file (p "_main.cpp")) g.main_cpp;
  Toolchain.write_file (p ".snkmap") g.smap;
  (p ".cppm", Option.map (fun _ -> p "_main.cpp") g.main_cpp, p ".snkmap")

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
  List.fold_left (fun stale (spec : Semantic.Project.stubspec) ->
      let text = Stubgen.generate spec ~clang ~extra_args:extra in
      (* line endings are not compared: a checkout may turn the stub's LF into CRLF *)
      let lf s = String.concat "" (String.split_on_char (Char.chr 13) s) in
      let old = if Sys.file_exists spec.output then Some (lf (Syntax.Parse.read_file spec.output)) else None in
      if check then begin
        if old <> Some text then (prerr_endline (spec.output ^ ": out of date (run snakehead stubgen)"); stale + 1) else stale
      end else begin
        if old <> Some text then Toolchain.write_file spec.output text;
        print_endline spec.output;
        stale
      end) 0 specs

(* A stub older than the C++ it was generated from. *)
let stale_stubs (project : Semantic.Project.t) =
  List.filter (fun (sp : Semantic.Project.stubspec) ->
      let src = match (sp.header, sp.module_interface) with Some h, _ -> h | _, Some m -> m | _ -> sp.spfile in
      let mtime f = (Unix.stat f).Unix.st_mtime in
      (not (Sys.file_exists sp.output)) || mtime src > mtime sp.output || mtime sp.spfile > mtime sp.output) project.stubs

let is_module_interface f = Filename.check_suffix f ".cppm" || Filename.check_suffix f ".ixx"

(* Build FILE into DIR/<toolchain>/<program>.exe, with the source map beside it:
   the runtime module, the host's module interfaces, the script module, the
   other host sources, then main. *)
let build (t : Toolchain.t) ?(project = Semantic.Project.empty) ?runtime ~build_dir file =
  (match stale_stubs project with
   | [] -> ()
   | sps ->
     (* file times say only "maybe" (a fresh checkout sets them arbitrarily); snakehead stubgen --check is exact *)
     List.iter (fun (sp : Semantic.Project.stubspec) ->
         prerr_endline ("note: " ^ sp.output ^ " may be older than what it describes (snakehead stubgen --check)")) sps);
  let runtime = find_runtime ?runtime () in
  let dir = Filename.concat build_dir t.name in
  Toolchain.mkdir_p dir;
  let g = generate ~project file in
  let cppm, main_cpp, _ = write_generated dir g in
  let runtime_objs = build_runtime t ~runtime ~dir in
  let include_dir = Filename.concat runtime "include" in
  let extra_includes = List.sort_uniq compare (g.header_dirs @ List.map Filename.dirname project.sources) in
  let o name = Filename.concat dir (name ^ Toolchain.obj_ext t) in
  let obj_of src = o (g.module_name ^ "_" ^ Filename.remove_extension (Filename.basename src)) in
  let compile ?interface src obj = Toolchain.compile t ~include_dir ~extra_includes ~bmi:dir ?interface src obj; obj in
  let interfaces, others = List.partition is_module_interface project.sources in
  let host_interfaces = List.map (fun src -> compile ~interface:true src (obj_of src)) interfaces in
  let script = compile ~interface:true cppm (o g.module_name) in
  let host_others = List.map (fun src -> compile src (obj_of src)) others in
  let main_obj = match (main_cpp, project.main) with
    | Some m, _ -> compile m (o (g.module_name ^ "_main"))
    | None, Some m -> compile m (obj_of m)
    | None, None -> failwith "no main"
  in
  let exe = Filename.concat dir (g.module_name ^ Toolchain.exe_ext t) in
  Toolchain.link t ((script :: main_obj :: host_interfaces) @ host_others @ runtime_objs) exe;
  exe

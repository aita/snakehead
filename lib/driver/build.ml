(* snakehead cpp / build: the generated files, the runtime module (built once per
   toolchain and reused while the runtime is unchanged), the program. *)

type generated = {
  program : string;  (** the executable's, the entry point's and the source map's name *)
  cppms : (string * string) list;  (** each module's C++ name and module text, each after the ones it imports *)
  main_cpp : string option;  (** none when snakehead.build names a hand-written main *)
  smap : string;
  header_dirs : string list;  (** directories of the host headers the modules include *)
}

let generate ?(project = Semantic.Project.empty) file : generated =
  let p = Semantic.Front.load_program ~project file in
  let outs = List.map (fun (m : Hir.module_) ->
      let root = m == p.root in
      let out = Lowering.Decls.lower_module ?entry:(if root then project.entry else None)
          ~hand_written_main:((not root) || project.main <> None) m in
      let text, records = Cppgen.Emit.file out.cppm in
      (m, text, records, out.main_cpp)) p.modules in
  let main_text = List.find_map (fun (_, _, _, mc) -> Option.map (fun f -> fst (Cppgen.Emit.file f)) mc) outs in
  (* one source map: a `file` section per module *)
  let smap = String.concat "" (List.mapi (fun i ((m : Hir.module_), _, records, _) ->
      let s = Lowering.Decls.source_map m ~cpp_name:(m.mod_name ^ ".cppm") records in
      if i = 0 then s else (match String.index_opt s '\n' with Some k -> String.sub s (k + 1) (String.length s - k - 1) | None -> s)) outs) in
  let header_dirs = List.concat_map (fun (m : Hir.module_) ->
      List.filter_map (function Hir.HostHeader h -> Some (Filename.dirname h) | Hir.HostModule _ -> None) m.host_imports) p.modules in
  { program = p.name; cppms = List.map (fun ((m : Hir.module_), text, _, _) -> (m.mod_name, text)) outs; main_cpp = main_text; smap;
    header_dirs = List.sort_uniq compare header_dirs }

(* The files: each module's .cppm, <program>_main.cpp, <program>.snkmap. *)
let write_generated dir (g : generated) =
  Toolchain.mkdir_p dir;
  let p name = Filename.concat dir name in
  let cppms = List.map (fun (name, text) -> let f = p (name ^ ".cppm") in Toolchain.write_file f text; (name, f)) g.cppms in
  let main_cpp = Option.map (fun text -> let f = p (g.program ^ "_main.cpp") in Toolchain.write_file f text; f) g.main_cpp in
  Toolchain.write_file (p (g.program ^ ".snkmap")) g.smap;
  (cppms, main_cpp, p (g.program ^ ".snkmap"))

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
  let cppms, main_cpp, _ = write_generated dir g in
  let runtime_objs = build_runtime t ~runtime ~dir in
  let include_dir = Filename.concat runtime "include" in
  let extra_includes = List.sort_uniq compare (g.header_dirs @ List.map Filename.dirname project.sources
                                               @ List.filter_map (fun (sp : Semantic.Project.stubspec) ->
                                                   Option.map Filename.dirname sp.trace_output) project.stubs) in
  let o name = Filename.concat dir (name ^ Toolchain.obj_ext t) in
  let obj_of src = o (g.program ^ "_" ^ Filename.remove_extension (Filename.basename src)) in
  let compile ?interface src obj = Toolchain.compile t ~include_dir ~extra_includes ~bmi:dir ?interface src obj; obj in
  (* the trace functions stubgen generated for host classes (SPEC.md 5.2 B3): module
     implementation units or ordinary sources, after the interfaces *)
  let traces = List.filter_map (fun (sp : Semantic.Project.stubspec) -> sp.trace_output) project.stubs in
  let interfaces, others = List.partition is_module_interface project.sources in
  let others = others @ traces in
  let host_interfaces = List.map (fun src -> compile ~interface:true src (obj_of src)) interfaces in
  (* the program's modules, each after the ones it imports *)
  let scripts = List.map (fun (name, cppm) -> compile ~interface:true cppm (o name)) cppms in
  let host_others = List.map (fun src -> compile src (obj_of src)) others in
  let main_obj = match (main_cpp, project.main) with
    | Some m, _ -> compile m (o (g.program ^ "_main"))
    | None, Some m -> compile m (obj_of m)
    | None, None -> failwith "no main"
  in
  let exe = Filename.concat dir (g.program ^ Toolchain.exe_ext t) in
  Toolchain.link t (scripts @ (main_obj :: host_interfaces) @ host_others @ runtime_objs) exe;
  exe

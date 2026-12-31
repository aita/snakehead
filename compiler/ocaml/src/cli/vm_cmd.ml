(* SPDX-License-Identifier: MIT *)
(* snakehead vm and snakehead repl: the register VM's commands (docs/design/microcontroller.md
   sections 3 to 8). `vm FILE` writes the program's image (FILE.shbc, -o PATH); `vm FILE --run`
   runs it with shvm. `repl` is the tethered REPL (repl.ml): each chunk typed is compiled here and
   runs on the device, which keeps the definitions and the globals: shvm --repl by default, or any
   command that speaks the same protocol on its stdin and stdout (--device CMD: a QEMU board, a
   serial port bridge). *)

let runtime_root ?runtime () = Filename.dirname (Driver.Build.find_runtime ?runtime ())

(* The VM's options the project file asks for (build(vm_profile=..., vm_options=[...])), as
   runtime/vm/build.py takes them. *)
let vm_option_args (project : Semantic.Project.t) =
  (match project.vm_profile with Some p -> [ "--profile"; p ] | None -> [])
  @ List.concat_map (fun o ->
      match String.index_opt o '=' with
      | Some _ when o = "gc=default" -> []
      | Some k -> [ "--" ^ String.map (fun c -> if c = '_' then '-' else c) (String.sub o 0 k);
                    String.sub o (k + 1) (String.length o - k - 1) ]
      | None -> []) project.vm_options

(* The collector that shvm has where nobody names one: runtime/vm/profiles.py says it, for build.py too *)
let default_gc ?runtime () =
  let file = Filename.concat (runtime_root ?runtime ()) "runtime/vm/profiles.py" in
  let prefix = "DEFAULT_GC = \"" in
  match List.find_opt (String.starts_with ~prefix) (String.split_on_char '\n' (Syntax.Parse.read_file file)) with
  | Some l -> let n = String.length prefix in String.sub l n (String.index_from l n '"' - n)
  | None -> failwith (file ^ " does not say DEFAULT_GC")

(* [project] with the collector that --gc names ([gc]) or its own vm_options do; the default one is no option, so that
   its shvm is the one that is built already. A shvm that is given (SNAKEHEAD_SHVM, --shvm) has the one it was built with. *)
let with_gc ?runtime ?given ~gc (project : Semantic.Project.t) =
  let is_gc = String.starts_with ~prefix:"gc=" in
  let asked = match gc with Some g -> Some g | None -> Option.map (fun o -> String.sub o 3 (String.length o - 3)) (List.find_opt is_gc (List.rev project.vm_options)) in
  let others = List.filter (fun o -> not (is_gc o)) project.vm_options in
  match asked with
  | None -> project
  | Some "default" -> { project with vm_options = others }
  | Some g ->
    (match (match given with Some _ -> given | None -> Sys.getenv_opt "SNAKEHEAD_SHVM"), gc with
     | Some p, Some _ -> failwith (Printf.sprintf "--gc %s: the VM is given, %s, and has the collector that it was built with (runtime/vm/build.py --gc %s builds one)" g p g)
     | _ -> ());
    (match project.vm_profile with
     | Some (("mcu" | "mcu-fast") as p) when g = "incremental" ->
       failwith (Printf.sprintf "--gc incremental: the VM's profile is %s, a board's, which has the mini collector: the incremental one needs more memory than a board has" p)
     | _ -> ());
    { project with vm_options = (if g = (match project.vm_profile with Some ("mcu" | "mcu-fast") -> "mini" | _ -> default_gc ?runtime ()) then others else others @ [ "gc=" ^ g ]) }

(* The C libraries of the standard modules the program just loaded imports (Driver.Native): the
   arguments of runtime/vm/build.py that build shvm with them, in the directory [dir]. *)
let native_args ~runtime ~libs ~dir =
  match Driver.Native.needed () with
  | [] -> []
  | needed ->
    Driver.Toolchain.mkdir_p dir;
    let t = Driver.Toolchain.clang ?exe:(Sys.getenv_opt "CXX") ~debug:false () in
    let found = List.map (Driver.Native.find t ~runtime ~mode:libs ~cache:(Driver.Build.cache_root ()) ~dir) needed in
    Driver.Jobs.run ~explain:false (List.concat_map (fun (f : Driver.Native.found) -> f.jobs) found);
    List.concat_map (fun (f : Driver.Native.found) ->
        [ "--native"; f.lib.name ]
        @ List.map (fun c -> "--native-cflag=" ^ c) (f.cflags @ if f.inside then [ "-DSNAKEHEAD_NATIVE_INSIDE" ] else [])
        @ List.map (fun l -> "--native-link=" ^ l) (f.objects @ f.libs)) found

(* Whether [out] has a shvm that runtime/vm/build.py made with these arguments (it notes them) from the
   sources as they are: the script need not run to find that out, which takes longer than all else at
   the start of a REPL. *)
let built root out args =
  let exe = Filename.concat out (if Sys.win32 then "shvm.exe" else "shvm") in
  let env n = Option.value (Sys.getenv_opt n) ~default:"" in
  let made = String.concat "\n" (args @ [ env "CXX"; env "SNAKEHEAD_SHVM_JIT" ]) ^ "\n" in
  let mtime f = (Unix.stat f).Unix.st_mtime in
  let rec older than d =
    Array.for_all (fun f ->
        let f = Filename.concat d f in
        if Sys.is_directory f then Filename.basename f = "__pycache__" || older than f else mtime f <= than) (Sys.readdir d) in
  try
    if In_channel.with_open_bin (Filename.concat out "shvm.made") In_channel.input_all = made
    && List.for_all (fun d -> older (mtime exe) (Filename.concat root d)) [ "runtime/include"; "runtime/src"; "runtime/vm"; "runtime/native"; "runtime/modules" ] then Some exe
    else None
  with Sys_error _ | Unix.Unix_error _ -> None

let absolute f = if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f

(* The shvm runtime/vm/build.py makes in [out] with the options [opts] *)
let make_shvm ~building root out opts =
    let script = Filename.concat root "runtime/vm/build.py" in
    match built root out ([ "-o"; out ] @ opts) with
    | Some exe -> exe
    | None ->
    building ();
    let python = match Sys.getenv_opt "PYTHON" with Some p -> p | None -> if Sys.win32 then "python" else "python3" in
    let cmd = Filename.quote_command python ([ script; "-o"; out ] @ opts) in
    let ic = Unix.open_process_in cmd in
    let path = try String.trim (input_line ic) with End_of_file -> "" in
    (match Unix.close_process_in ic with
     | Unix.WEXITED 0 when path <> "" -> ()
     | _ -> failwith "building shvm failed (runtime/vm/build.py)");
    path

(* A shvm for a program that loads modules takes those compiled to C++ too, where they are supported and the project does not refuse them: the argument
   of runtime/vm/build.py for it, whose unit with the key is written into [dir] *)
let native_key_args ?runtime ~(project : Semantic.Project.t) dir =
  let mini = List.mem "gc=mini" project.vm_options || (match project.vm_profile with Some ("mcu" | "mcu-fast") -> true | _ -> false) in
  if project.load_native = Some false || mini || Sys.win32 then []
  else
    (* (the compiler that runtime/vm/build.py takes) *)
    let exe = Sys.getenv_opt "CXX" in
    let gcc = match exe with
      | None -> false
      | Some e -> let v = try Driver.Toolchain.capture e [ "--version" ] with Failure _ | Sys_error _ | Unix.Unix_error _ -> "clang" in not (Driver.Build.contains v "clang") in
    match if gcc then Driver.Toolchain.gcc ?exe ~debug:false () else Driver.Toolchain.clang ?exe ~debug:false () with
    | exception Failure _ -> []
    | t when not (Driver.Loadable.supported t ~modules:false) -> []
    | t ->
      let text = Driver.Loadable.program_key (Driver.Loadable.key t ~checks:false ~runtime:(Filename.concat (runtime_root ?runtime ()) "runtime")) in
      let file = Filename.concat dir ("native_key_" ^ String.sub (Digest.to_hex (Digest.string text)) 0 12 ^ ".cpp") in
      Driver.Toolchain.mkdir_p dir;
      if not (Sys.file_exists file) then Driver.Toolchain.write_file_atomic file text;
      [ "--native-key"; file ]

(* shvm: SNAKEHEAD_SHVM, or built from the runtime (runtime/vm/build.py) into build/vm (with
   the project's VM options, build/vm-PROFILE...; for a program that needs C libraries, with those:
   build/vm-native-zlib). *)
let shvm ?runtime ?(project = Semantic.Project.empty) ?(libs = Driver.Native.Auto) ?(building = fun () -> ()) ?(loading = false) () =
  match Sys.getenv_opt "SNAKEHEAD_SHVM" with
  | Some p -> p
  | None ->
    let root = runtime_root ?runtime () in
    let opts = vm_option_args project in
    let out = Filename.concat root (match opts with
        | [] -> "build/vm"
        | _ ->
          (* build/vm-PROFILE-NAME-VALUE... *)
          "build/vm-" ^ String.concat "-" ((match project.vm_profile with Some p -> p | None -> "desktop")
                                           :: List.map (String.map (fun c -> if c = '=' || c = '_' then '-' else c)) project.vm_options)) in
    let out = match Driver.Native.needed () with
      | [] -> out
      | needed -> String.concat "-" ((out ^ "-native") :: List.map (fun (l : Driver.Native.t) -> l.name) needed
                                     @ (if libs = Driver.Native.Auto then [] else [ Driver.Native.mode_name libs ])) in
    let out, opts = if not loading then (out, opts) else
        match native_key_args ?runtime ~project (out ^ "-loading") with
        | [] -> (out ^ "-loading-bytecode", "--loading" :: opts)
        | key -> (out ^ "-loading", "--loading" :: key @ opts) in
    make_shvm ~building root out (opts @ native_args ~runtime:(Filename.concat root "runtime") ~libs ~dir:out)

(* The shvm a bundle is made of: --shvm, SNAKEHEAD_SHVM, or one built to be shipped (build.py --ship) and
   kept in the user's cache, for each runtime, the project's VM options and the C libraries that the
   program just loaded needs. *)
let shvm_to_ship ?runtime ?given ?(loading = false) ~libs ~project () =
  match given, Sys.getenv_opt "SNAKEHEAD_SHVM" with
  | Some p, _ | None, Some p -> p
  | None, None ->
    let root = runtime_root ?runtime () in
    let opts = "--ship" :: (if loading then [ "--loading" ] else []) @ vm_option_args project in
    let out = match Driver.Build.cache_root () with
      | Some cache ->
        let key = Digest.to_hex (Digest.string (String.concat "\n" (absolute root :: Driver.Native.mode_name libs :: opts @ List.map (fun (l : Driver.Native.t) -> l.name) (Driver.Native.needed ())))) in
        Filename.concat (Filename.concat cache "shvm") (String.sub key 0 16)
      | None -> Filename.concat root "build/vm-ship" in
    Driver.Toolchain.mkdir_p out;
    Driver.Toolchain.with_lock out @@ fun () ->
    make_shvm ~building:(fun () -> prerr_endline "note: building the register VM with runtime/vm/build.py, once") root out
      (opts @ native_args ~runtime:(Filename.concat root "runtime") ~libs ~dir:out)

(* What a program that loads modules has for them beside its own (Vmgen.beside) *)
let give_beside project =
  if !Semantic.Front.loads then begin
    let names, refused = Driver.Exports.beside project in
    Vmgen.beside := { image = Driver.Standard.image (); names; refused }
  end

(* The program's image, and the C++ glue of the host functions it calls with whether the glue
   imports the runtime as a C++ module (none where it calls none: the plain shvm runs it).
   [program]: [file]'s program, read back from its HIR's JSON. *)
let compile_file ?program ~(project : Semantic.Project.t) file =
  let p = match program with Some p -> p | None -> let p, settable = Driver.Exports.load_vm ~project file in Vmgen.settable := settable; Vmgen.offer := Driver.Exports.offer; p in
  ignore (Opt.run ~vm:true p);
  give_beside project;
  let image = Vmgen.compile ~shared:(!Semantic.Front.loads && project.main = None && project.runner = None) p in
  let glue = match !Vmgen.host_calls with
    | [] when project.main = None && project.runner = None -> None
    | calls ->
      (* build(runner=...): the host's function runs the image (with the first module's source
         file where build(source_path=True) asks for it, as the C++ path's main gives it) *)
      let runner = Option.map (fun r ->
          (r, if project.source_path then Some (String.map (fun c -> if c = '\\' then '/' else c) (absolute file)) else None))
          project.runner in
      let text, modules = Vmgen.Host_glue.text ~force_modules:(project.main <> None) ?runner ~abs:absolute p calls in
      (* a host's own driver (build(main=...)): the image linked in, and the program's first
         module as the C++ module the driver imports *)
      if project.main = None then Some ((text, modules), p)
      else Some ((text ^ Vmgen.Host_glue.program_text image, modules), p) in
  (image, glue)

(* shvm with a program's host glue and its hosts' sources (runtime/vm/build.py --host-glue), built
   into DIR. *)
let shvm_with_host ?runtime ?entry ?(loading = false) ~libs ~(project : Semantic.Project.t) ~(program : Hir.program) ~glue ~modules dir =
  let root = runtime_root ?runtime () in
  let script = Filename.concat root "runtime/vm/build.py" in
  let python = match Sys.getenv_opt "PYTHON" with Some p -> p | None -> if Sys.win32 then "python" else "python3" in
  let header_dirs = List.concat_map (fun (m : Hir.module_) ->
      List.filter_map (function Hir.HostHeader h -> Some (Filename.dirname (absolute h)) | Hir.HostModule _ -> None) m.host_imports)
      program.modules in
  (* the hosts' sources: the project's, and the trace functions and descriptors stubgen writes *)
  let traces = List.filter_map (fun (sp : Semantic.Project.stubspec) -> sp.trace_output) project.stubs in
  let dirs = List.sort_uniq compare (header_dirs @ List.map (fun t -> Filename.dirname (absolute t)) traces
                                     @ List.map absolute project.include_dirs) in
  let args = [ script; "-o"; dir; "--host-glue"; glue ]
             @ List.concat_map (fun s -> [ "--host-source"; absolute s ]) (project.sources @ traces)
             @ List.concat_map (fun d -> [ "--include"; d ]) dirs
             @ List.concat_map (fun d -> [ "--define"; d ]) project.defines
             @ (match entry with Some e -> [ "--host-source"; e ] | None -> [])
             @ (match project.main with Some m -> [ "--host-main"; absolute m ] | None -> [])
             @ (if modules then [ "--modules" ] else [])
             @ (if loading then [ "--loading" ] else [])
             @ vm_option_args project @ native_args ~runtime:(Filename.concat (runtime_root ?runtime ()) "runtime") ~libs ~dir in
  let ic = Unix.open_process_in (Filename.quote_command python args) in
  let path = try String.trim (input_line ic) with End_of_file -> "" in
  (match Unix.close_process_in ic with
   | Unix.WEXITED 0 when path <> "" -> ()
   | _ -> failwith "building shvm with the host glue failed (runtime/vm/build.py)");
  path

let report_unsupported file (l : Syntax.Ast.loc) msg =
  prerr_endline (Syntax.Diag.format ~file l ("not supported by the VM yet: " ^ msg))

(* The path of a module's file as the loader makes it (Front.find_in), with "/" on Windows too: what is compiled
   alone is known by it (Front.loaded, Dynamic.forced). *)
let within dir f = dir ^ "/" ^ f

(* The files of the package in the directory [dir], each with its module's name, a package's __init__.py first *)
let rec package_files name dir =
  let entries = List.sort compare (Array.to_list (Sys.readdir dir)) in
  let python f = Filename.check_suffix f ".py" && f <> "__init__.py" && f <> "__main__.py" in
  (name, within dir "__init__.py")
  :: List.filter_map (fun f -> if python f then Some (name ^ "." ^ Filename.chop_suffix f ".py", within dir f) else None) entries
  @ List.concat_map (fun f ->
      let d = within dir f in
      if Sys.is_directory d && Sys.file_exists (Filename.concat d "__init__.py") then package_files (name ^ "." ^ f) d else []) entries

(* A module that is compiled alone: its name, its directory, its file, or its package's directory, and the modules in it with their files *)
let module_files file =
  let rec strip d = if String.length d > 1 && (Filename.check_suffix d "/" || Filename.check_suffix d Filename.dir_sep) then strip (String.sub d 0 (String.length d - 1)) else d in
  let file = strip file in
  let package = Sys.file_exists file && Sys.is_directory file in
  if package && not (Sys.file_exists (Filename.concat file "__init__.py")) then failwith (file ^ " is a directory without __init__.py");
  let name = if package then Filename.basename file else Filename.remove_extension (Filename.basename file) in
  let ident = name <> "" && not (name.[0] >= '0' && name.[0] <= '9') && String.for_all (fun c -> c = '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || Char.code c >= 128) name in
  if not ident then failwith (Printf.sprintf "%s: %S is not a module's name" file name);
  let dir = Filename.dirname file in
  let file = within dir (Filename.basename file) in
  (name, dir, file, if package then package_files name file else [ (name, file) ])

(* The program that imports [files], which is in no file: [root]. [rewrite]: a module's tree, where it is another than its file's *)
let import_all ~name ~root ?(rewrite = fun _ -> None) files =
  let text = String.concat "" (List.map (fun (m, _) -> "import " ^ m ^ "\n") files) in
  Semantic.Front.loaded := Some (name, List.map snd files);
  Semantic.Front.given := (fun path -> if path = root then Some (text, Syntax.Parse.module_ text) else rewrite path);
  Semantic.Dynamic.forced := List.map snd files

(* `snakehead vm --module FILE`: the image of a module, or of the package in a directory, alone, which a program
   loads while it runs (importlib.import_module; docs/design/loading.md, 3). It is compiled as the import of a
   program that has no other statement, and that program is left out. *)
let vm_module ~(project : Semantic.Project.t) ~for_tests ~out file =
  let name, dir, file, files = module_files file in
  let root = Filename.concat dir "<load>.py" in
  import_all ~name ~root files ~rewrite:(fun path ->
      if for_tests && path = file then let source = Syntax.Parse.read_file path in Some (source, Driver.Tests.rewrite (Syntax.Parse.module_ source))
      else None);
  (* (build(register=...) is the program's: what it exports is known when it runs) *)
  (* (a class whose second form does not compile has none; and an error anywhere else may be of what they change there) *)
  let compile () = let p = Semantic.Front.load_program ~project:{ project with register = Semantic.Project.Reg_none } root in
    ignore (Opt.run ~vm:true p);
    Vmgen.compile_loaded ~name p in
  let rec go () =
    let again (l : Syntax.Ast.loc) e =
      let at = !Syntax.Diag.file in
      let same f = f = at || within dir (Filename.basename f) = at || Filename.basename f = Filename.basename at in
      match List.filter (fun (f, _, first, last) -> same f && Syntax.Ast.in_second_form l && first <= l.line && l.line <= last) !Syntax.Loaded.twins with
      | (f, c, _, _) :: _ -> Hashtbl.replace Syntax.Loaded.without (f, c) (); go ()
      | [] when !Syntax.Loaded.twins <> [] ->
        List.iter (fun (f, _, _, _) -> Hashtbl.replace Syntax.Loaded.without (f, "") ()) !Syntax.Loaded.twins;
        Syntax.Loaded.twins := [];
        go ()
      | [] -> raise e in
    match compile () with
    | exception (Syntax.Diag.Error (l, _) as e) -> again l e
    | exception (Vmgen.Unsupported (l, _) as e) -> again l e
    | image -> image in
  match go () with
  | exception Vmgen.Unsupported (l, msg) -> report_unsupported file l msg; exit 1
  | image ->
       let out = match out with Some o -> o | None -> Filename.concat dir (name ^ ".shbc") in
       Out_channel.with_open_bin out (fun oc -> output_string oc image);
       print_endline out

(* `snakehead build --lib FILE`: the same module or package as a shared library, for a program that loads modules (Driver.Loadable):
   libNAME.so beside it. [build ~loadable root] compiles it *)
let build_module file build =
  let name, dir, _, files = module_files file in
  let root = within dir "_snk_load.py" in
  import_all ~name ~root files;
  Driver.Loadable.check_place ~dir name;
  Syntax.Loaded.native := true;
  let made = build ~loadable:name root in
  let out = Filename.concat dir (Driver.Loadable.file_name name) in
  (* (under another name first: a program that runs may have the one that is there open) *)
  if not (Sys.file_exists out && Digest.file out = Digest.file made) then begin
    Driver.Build.copy_file_atomic made out;
    if not (Sys.file_exists out && Digest.file out = Digest.file made) then failwith (out ^ " cannot be written")
  end;
  print_endline out

(* `snakehead vm --standard`: the image of the standard modules that a program gives those that it loads (Semantic.Given_std).
   Driver.Standard runs this, once for each version. *)
let vm_standard ~out =
  let root = "<standard>.py" in
  let text steps = "# snakehead: dynamic\nfrom __future__ import annotations\nfrom importlib import _provide\n" ^ steps ^ Semantic.Given_std.(text (alone ())) in
  Syntax.Diag.warning_view := (fun _ -> None);
  (* (loaded once for what its classes have: Driver.Adapters, and for the iterators that it takes) *)
  let load steps adapters =
    let text = text steps in
    let own = if adapters = [] then text else text ^ Driver.Exports.derivable adapters in
    let made = (root, own) :: List.map (fun (m : Driver.Adapters.made) -> (m.path, m.text)) adapters in
    let trees = List.map (fun (path, text) -> Syntax.Diag.file := path; (path, (text, Syntax.Parse.module_ text))) made in
    Semantic.Front.given := (fun path -> List.assoc_opt path trees);
    Semantic.Front.made_modules := List.map (fun (m : Driver.Adapters.made) -> (m.name, m.path)) adapters;
    Semantic.Front.load_program ~project:Semantic.Project.empty root in
  ignore (load "" []);
  let steps = Driver.Exports.steps (Semantic.Given_std.alone ()) in
  let p = Driver.Exports.with_adapters (Driver.Exports.classes (Semantic.Given_std.alone ())) (load steps) in
  ignore (Opt.run ~vm:true p);
  match Vmgen.compile_standard p with
  | exception Vmgen.Unsupported (l, msg) -> report_unsupported root l msg; exit 1
  | image -> Out_channel.with_open_bin out (fun oc -> output_string oc image)

let vm ?program ~project ?runtime ~libs ~out ~uses ~run ~args file =
  Vmgen.for_board := uses <> None;
  match compile_file ?program ~project file with
  | exception Vmgen.Unsupported (l, msg) -> report_unsupported file l msg; exit 1
  | _ when project.Semantic.Project.register <> Semantic.Project.Reg_none && not (Vmgen.loads_modules ()) ->
    failwith "not supported by the VM yet: register= in snakehead.build, for a host (on the VM it names what the modules that a program loads with importlib.import_module may import, and this one loads none)"
  | _ when program <> None && Vmgen.loads_modules () ->
    failwith "a program that loads modules (importlib.import_module) is compiled from its source: its HIR does not say what its modules export"
  | image, glue ->
    let out = match out with Some o -> o | None -> Filename.remove_extension file ^ ".shbc" in
    Out_channel.with_open_bin out (fun oc -> output_string oc image);
    Option.iter (fun path -> Out_channel.with_open_bin path (fun oc -> output_string oc (Vmgen.uses ()))) uses;
    (* the host glue beside the image (IMAGE.host.cpp), which shvm is built with *)
    let glue_file = Filename.remove_extension out ^ ".host.cpp" in
    (match glue with
     | Some ((text, _), _) -> Out_channel.with_open_bin glue_file (fun oc -> output_string oc text)
     | None -> ());
    (* with a host's own driver, the module it imports (IMAGE.entry.cppm) *)
    let entry_file = Filename.remove_extension out ^ ".entry.cppm" in
    let entry = match glue, project.main with
      | Some (_, program), Some _ ->
        Out_channel.with_open_bin entry_file (fun oc -> output_string oc (Vmgen.Host_glue.entry_module ~abs:absolute program program.root));
        Some (absolute entry_file)
      | _ -> None in
    if not run then begin
      print_endline out;
      if glue <> None then print_endline glue_file;
      if entry <> None then print_endline entry_file;
      exit 0
    end
    else begin
      let exe = match glue with
        | None -> shvm ?runtime ~project ~libs ~loading:(Vmgen.loads_modules ()) ()
        | Some ((_, modules), program) ->
          shvm_with_host ?runtime ?entry ~loading:(Vmgen.loads_modules ()) ~libs ~project ~program ~glue:(absolute glue_file) ~modules (Filename.remove_extension out ^ ".shvm") in
      (* (the host's driver runs the image linked into it: no image argument) *)
      let argv = if project.main <> None then exe :: args else exe :: out :: args in
      let pid = Unix.create_process exe (Array.of_list argv) Unix.stdin Unix.stdout Unix.stderr in
      match Unix.waitpid [] pid with
      | _, Unix.WEXITED n -> exit n
      | _ -> exit 1
    end

(* The REPL (Repl), after the program [program] (a file and its arguments, or []), on shvm, or on another device: a command that speaks its protocol. *)
let repl ~project ?runtime ~device ~dynamic ~program () =
  let building () = prerr_endline "repl: building the register VM with runtime/vm/build.py, once" in
  let device = match device with
    | Some d -> "exec " ^ d
    (* (exec: no shell between, which Ctrl-C would end) *)
    | None -> (if Sys.win32 then "" else "exec ") ^ Filename.quote_command (shvm ?runtime ~project ~building ()) ("--repl" :: program) in
  Repl.run ~project ~device ~dynamic ~program ()

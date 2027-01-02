(* SPDX-License-Identifier: MIT *)
(* The register VM's side of the commands (docs/design/microcontroller.md, sections 3 to 8): shvm itself, a program's
   image and its run, `build --lib --vm` and `repl`, the tethered REPL (repl.ml): each chunk typed is compiled here and
   runs on the device, which keeps the definitions and the globals: shvm --repl by default, or any
   command that speaks the same protocol on its stdin and stdout (--device CMD: a QEMU board, a
   serial port bridge). *)

module Unix = Host_unix

let runtime_root ?runtime () = Filename.dirname (Driver.Build.find_runtime ?runtime ())

(* Where the shvm of the runtime in [root] are built: build/ of the source tree. An unpacked release is not written to, as it may be the system's: there it is a directory of the
   user's cache, for each release *)
let released = Semantic.Place_of_compiler.released
let built_in root =
  match if released root then Driver.Build.cache_root () else None with
  | Some cache ->
    let absolute = if Filename.is_relative root then Filename.concat (Sys.getcwd ()) root else root in
    let what = absolute ^ "\n" ^ Syntax.Parse.read_file (Filename.concat root "snakehead-release.txt") in
    Filename.concat (Filename.concat cache "release") (String.sub (Digest.to_hex (Digest.string what)) 0 16)
  | None -> Filename.concat root "build"
(* (runtime/vm/build.py keeps what it shares between them in build/vm of the source tree by itself) *)
let python_args root script = if released root then [ "-B"; script ] else [ script ]   (* (-B: nor does Python write __pycache__ there) *)
let shared root = if released root then [ "--shared"; Filename.concat (built_in root) "vm" ] else []

(* The VM's options the project file asks for (preset in [vm]), as
   runtime/vm/build.py takes them. *)
let vm_option_args (project : Semantic.Project.t) =
  (match project.vm_profile with Some p -> [ "--profile"; p ] | None -> [])
  @ List.concat_map (fun o ->
      match String.index_opt o '=' with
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

(* [project] with the collector that the comment or --config names ([gc]) or the project file, among its vm_options; the default one is no option, so that
   its shvm is the one that is built already. A shvm that is given (SNAKEHEAD_SHVM, path in [vm]) has the one it was built with. *)
let with_gc ?runtime ~gc (project : Semantic.Project.t) =
  match (match gc with Some _ -> gc | None -> project.gc) with
  | None | Some "default" -> project
  | Some "generational" -> failwith "gc = \"generational\" is of a program compiled to C++: the VM has the collectors mini and incremental"
  | Some g ->
    (match Sys.getenv_opt "SNAKEHEAD_SHVM", gc with
     | Some p, Some _ -> failwith (Printf.sprintf "gc = %S: the VM is given, %s, and has the collector that it was built with (runtime/vm/build.py --gc %s builds one)" g p g)
     | _ -> ());
    (match project.vm_profile with
     | Some (("mcu" | "mcu-fast") as p) when g = "incremental" ->
       failwith (Printf.sprintf "gc = \"incremental\": the VM's profile is %s, a board's, which has the mini collector: the incremental one needs more memory than a board has" p)
     | _ -> ());
    { project with vm_options = (if g = (match project.vm_profile with Some ("mcu" | "mcu-fast") -> "mini" | _ -> default_gc ?runtime ()) then project.vm_options else project.vm_options @ [ "gc=" ^ g ]) }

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
let built ?after root out args =
  let exe = Filename.concat out (if Sys.win32 then "shvm.exe" else "shvm") in
  let env n = Option.value (Sys.getenv_opt n) ~default:"" in
  let made = String.concat "\n" (args @ [ env "CXX"; env "SNAKEHEAD_SHVM_JIT" ]) ^ "\n" in
  let mtime f = (Unix.stat f).Unix.st_mtime in
  let rec older than d =
    Array.for_all (fun f ->
        let f = Filename.concat d f in
        if Sys.is_directory f then Filename.basename f = "__pycache__" || older than f else mtime f <= than) (Sys.readdir d) in
  try
    if (match after with Some f -> mtime f <= mtime exe | None -> true)
    && In_channel.with_open_bin (Filename.concat out "shvm.made") In_channel.input_all = made
    && List.for_all (fun d -> older (mtime exe) (Filename.concat root d)) [ "runtime/include"; "runtime/src"; "runtime/vm"; "runtime/native"; "runtime/modules" ] then Some exe
    else None
  with Sys_error _ | Unix.Unix_error _ -> None

let absolute f = if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f

(* The shvm runtime/vm/build.py makes in [out] with the options [opts] *)
let make_shvm ?after ~building root out opts =   (* [after]: a file that the build reads beside its sources *)
    let script = Filename.concat root "runtime/vm/build.py" in
    let args = [ "-o"; out ] @ shared root @ opts in
    match built ?after root out args with
    | Some exe -> exe
    | None ->
    building ();
    let python = match Sys.getenv_opt "PYTHON" with Some p -> p | None -> if Sys.win32 then "python" else "python3" in
    (match Driver.Toolchain.first_line python (python_args root script @ args) with
     | Some path when path <> "" -> path
     | _ -> failwith "building shvm failed (runtime/vm/build.py)")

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

(* The shvm that a release has beside the compiler (bin/shvm, or lib/shvm where the compiler has
   the VM in itself and this one is for the bundles), built to be shipped and with what programs that load modules
   need: for a program that asks for no other options and needs no C library that this one lacks. None in the source tree. *)
let shvm_of_release root ~opts ~libs =
  let exe = Filename.concat root (if Host_unix.vm_inside () then "lib/shvm" else "bin/shvm") ^ (if Sys.win32 then ".exe" else "") in
  let has () =
    match Driver.Native.needed () with
    | [] -> true
    | needed ->
      let there = Driver.Bundle.libraries exe in
      (* (it has them linked in: not what c-libs = "system" asks for, but for one that is kept in the repository) *)
      List.for_all (fun (l : Driver.Native.t) -> List.mem l.name there && (libs <> Driver.Native.System || Driver.Native.in_repository l)) needed in
  if opts = [] && released root && Sys.file_exists exe && has () then Some exe else None

(* This executable, where it has the VM in itself and that is the one asked for: no other options, and no C library but the one it has *)
let own_vm ~opts ~libs =
  if Host_unix.vm_inside () && opts = [] && libs <> Driver.Native.System
     && List.for_all (fun (l : Driver.Native.t) -> l.name = "hashlib") (Driver.Native.needed ()) then Some Sys.executable_name
  else None

(* The arguments of the VM [exe] (what [shvm] gives) *)
let vm_args exe args = if Host_unix.vm_inside () && exe = Sys.executable_name then "--as-vm" :: args else args

(* The standard modules compiled to C++ (Driver.Std_library): the toolchain that makes their library, where shvm is one that this compiler builds and that can
   open it: Linux's, with the incremental collector *)
let std_toolchain ~(project : Semantic.Project.t) =
  if Sys.getenv_opt "SNAKEHEAD_SHVM" <> None || Sys.win32 || project.vm_profile <> None || project.vm_options <> []
  || not (Lazy.force Driver.Toolchain.elf) || Sys.getenv_opt "CXX" <> None then None
  else match Driver.Toolchain.clang ~profile:Release ~debug:false () with
    | t -> Some t
    | exception Failure _ -> None

(* The file with the key of that library, in the directory of the shvm that has it; written when shvm is built *)
let std_key_file out = Filename.concat out "std_key.cpp"
let std_key ?runtime t = Driver.Std_library.key t ~runtime:(Filename.concat (runtime_root ?runtime ()) "runtime")

(* `snakehead build --lib '<vm-library>'`, which Driver.Std_library runs: the library, in the file [out] *)
let vm_library ?runtime ?jobs ~build_dir ~out (t : Driver.Toolchain.t) =
  let text, entries = Driver.Std_library.text () in
  let root = Driver.Std_library.root in
  Semantic.Front_units.given := (fun path -> if path = root then Some (text, Syntax.Parse.module_ text) else None);
  Syntax.Diag.warning_view := (fun _ -> None);
  Driver.Build.vm_library := Some (fun name -> Driver.Std_library.unit ~key:(std_key ?runtime t) ~root:name entries);
  let made = Driver.Build.build t ~loadable:Driver.Std_library.module_name ~project:{ Semantic.Project.empty with register = Reg_all } ?runtime ?jobs ~build_dir root in
  Driver.Build.copy_file_atomic made out;
  (* (and the unit with the key for a VM that is to take it: tools that package both) *)
  Driver.Toolchain.write_file_atomic (std_key_file (Filename.dirname out)) (Driver.Std_library.vm_unit (std_key ?runtime t));
  out

(* shvm: SNAKEHEAD_SHVM, the compiler itself (own_vm), a release's own, or built from the runtime (runtime/vm/build.py) into build/vm (with
   the project's VM options, build/vm-PROFILE...; for a program that needs C libraries, with those:
   build/vm-native-zlib). *)
let shvm ?runtime ?(project = Semantic.Project.empty) ?(libs = Driver.Native.Auto) ?(building = fun () -> ()) ?(loading = false) () =
  match Sys.getenv_opt "SNAKEHEAD_SHVM" with
  | Some p -> p
  | None ->
    let root = runtime_root ?runtime () in
    let opts = vm_option_args project in
    (* (a release's takes no modules compiled to C++, whose key names the compiler that made both: a program that says native = true in [load] has one built here) *)
    let native = loading && project.load_native = Some true in
    let at_hand = if native then None else match own_vm ~opts ~libs with
        | Some exe -> Some exe
        | None -> shvm_of_release root ~opts ~libs in
    match at_hand with
    | Some exe -> exe
    | None ->
    let out = Filename.concat (built_in root) (match opts with
        | [] -> "vm"
        | _ ->
          (* build/vm-PROFILE-NAME-VALUE... *)
          "vm-" ^ String.concat "-" ((match project.vm_profile with Some p -> p | None -> "desktop")
                                           :: List.map (String.map (fun c -> if c = '=' || c = '_' then '-' else c)) project.vm_options)) in
    let out = match Driver.Native.needed () with
      | [] -> out
      | needed -> String.concat "-" ((out ^ "-native") :: List.map (fun (l : Driver.Native.t) -> l.name) needed
                                     @ (if libs = Driver.Native.Auto then [] else [ Driver.Native.mode_name libs ])) in
    let out, opts = if not loading then (out, opts) else
        match native_key_args ?runtime ~project (out ^ "-loading") with
        | [] when native -> failwith "native = true in [load] of snakehead.toml: a VM that loads modules compiled to C++ is built on Linux, by clang++ or the compiler that CXX names, and not with gc = \"mini\""
        | [] -> (out ^ "-loading-bytecode", "--loading" :: opts)
        | key -> (out ^ "-loading", "--loading" :: key @ opts) in
    let opts = opts @ native_args ~runtime:(Filename.concat root "runtime") ~libs ~dir:out in
    let after = if loading then None else Option.map (fun t ->
        let file = std_key_file out in
        (* (the key takes a while to make: only where shvm is built) *)
        if not (Sys.file_exists file) || built ~after:file root out ([ "-o"; out ] @ opts) = None then begin
          Driver.Toolchain.mkdir_p out;
          let text = Driver.Std_library.vm_unit (std_key ?runtime t) in
          if not (Sys.file_exists file && Syntax.Parse.read_file file = text) then Driver.Toolchain.write_file_atomic file text
        end;
        file) (std_toolchain ~project) in
    make_shvm ?after ~building root out opts

(* The shvm a bundle is made of: SNAKEHEAD_SHVM (path in [vm]), or one built to be shipped (build.py --ship) and
   kept in the user's cache, for each runtime, the project's VM options and the C libraries that the
   program just loaded needs. *)
let shvm_to_ship ?runtime ?(loading = false) ~libs ~project () =
  match Sys.getenv_opt "SNAKEHEAD_SHVM" with
  | Some p -> p
  | None ->
    let root = runtime_root ?runtime () in
    match shvm_of_release root ~opts:(vm_option_args project) ~libs with
    | Some exe -> exe
    | None ->
    let opts = "--ship" :: (if loading then [ "--loading" ] else []) @ vm_option_args project in
    let out = match Driver.Build.cache_root () with
      | Some cache ->
        let key = Digest.to_hex (Digest.string (String.concat "\n" (absolute root :: Driver.Native.mode_name libs :: opts @ List.map (fun (l : Driver.Native.t) -> l.name) (Driver.Native.needed ())))) in
        Filename.concat (Filename.concat cache "shvm") (String.sub key 0 16)
      | None -> Filename.concat (built_in root) "vm-ship" in
    Driver.Toolchain.mkdir_p out;
    Driver.Toolchain.with_lock out @@ fun () ->
    make_shvm ~building:(fun () -> Syntax.Diag.notice "note: building the register VM with runtime/vm/build.py, once") root out
      (opts @ native_args ~runtime:(Filename.concat root "runtime") ~libs ~dir:out)

(* What a program that loads modules has for them beside its own (Vmgen.beside) *)
let give_beside project =
  if !Semantic.Front_units.loads then begin
    let names, refused = Driver.Exports.beside project in
    Vmgen.beside := { image = Driver.Standard.image (); names; refused }
  end

let building_vm () = Syntax.Diag.notice "note: building the register VM with runtime/vm/build.py, once"

(* The library of standard modules compiled to C++ that the image just made calls *)
let std_file : string option ref = ref None

(* That library for the program just loaded, where it has one of those modules, and there is one made of the same sources for the VM that will run it.
   SNAKEHEAD_VM_STD=0: their bytecode, as everywhere else. =image (the tests): an image that `build --vm` writes calls the library too, which is
   then put beside that VM, where it looks for one that it is not given *)
let images_have_std () = Sys.getenv_opt "SNAKEHEAD_VM_STD" = Some "image"
let std_library ?runtime ~(project : Semantic.Project.t) ~libs () =
  (* (the VM in this executable has a runtime under another name, which no library is linked against) *)
  if Host_unix.vm_inside () || Sys.getenv_opt "SNAKEHEAD_VM_STD" = Some "0" || Vmgen.loads_modules () || Semantic.Project.has_host project || Driver.Std_library.sources () = [] then None
  else match std_toolchain ~project with
    | None -> Driver.Std_library.beside (shvm ?runtime ~project ~libs ~building:building_vm ())
    | Some t ->
      let exe = shvm ?runtime ~project ~libs ~building:building_vm () in
      let key = std_key_file (Filename.dirname exe) in
      let found = if Sys.file_exists key then Driver.Std_library.find t ~key:(Syntax.Parse.read_file key) else None in
      if images_have_std () then Option.iter (fun file ->
          let beside = Filename.concat (Filename.dirname exe) (Filename.basename file) in
          if (try Unix.realpath beside <> Unix.realpath file with Unix.Unix_error _ -> true) then begin
            let made = Driver.Toolchain.unique_tmp beside in
            Unix.symlink file made;
            Sys.rename made beside
          end) found;
      found

(* The program's image, and the C++ glue of the host functions it calls with whether the glue
   imports the runtime as a C++ module (none where it calls none: the plain shvm runs it).
   [program]: [file]'s program, read back from its HIR's JSON. [loaded]: called when the program is read, before it is
   compiled. *)
let compile_file ?program ?(loaded = ignore) ?(std = false) ?runtime ?(libs = Driver.Native.Auto) ~(project : Semantic.Project.t) file =
  let p = match program with Some p -> p | None -> let p, settable = Driver.Exports.load_vm ~project file in Vmgen.settable := settable; Vmgen.offer := Driver.Exports.offer; p in
  loaded ();
  ignore (Opt.run ~vm:true p);
  give_beside project;
  std_file := if std then std_library ?runtime ~project ~libs () else None;
  Vmgen.Std_so.active := !std_file <> None;
  let compile () = Vmgen.compile ~shared:(!Semantic.Front_units.loads && project.main = None && project.runner = None) p in
  (* (a program that uses of these modules, which are the library's own, what the VM cannot reach in them) *)
  let as_bytecode () = Vmgen.Std_so.unmark (); std_file := None; compile () in
  let image = match compile () with
    | _ when !Vmgen.Std_so.active && Driver.Std_library.lacks (Vmgen.natives_used ()) -> as_bytecode ()
    | image -> image
    | exception Vmgen.Unsupported _ when !Vmgen.Std_so.active -> as_bytecode () in
  let glue = match !Vmgen.host_calls with
    | [] when project.main = None && project.runner = None -> None
    | calls ->
      (* runner in [host]: the host's function runs the image (with the first module's source
         file where source-path = true in [host] asks for it, as the C++ path's main gives it) *)
      let runner = Option.map (fun r ->
          (r, if project.source_path then Some (String.map (fun c -> if c = '\\' then '/' else c) (absolute file)) else None))
          project.runner in
      let text, modules = Vmgen.Host_glue.text ~force_modules:(project.main <> None) ?runner ~abs:absolute p calls in
      (* a host's own driver (main in [host]): the image linked in, and the program's first
         module as the C++ module the driver imports *)
      if project.main = None then Some ((text, modules), p)
      else Some ((text ^ Vmgen.Host_glue.program_text image, modules), p) in
  (image, glue)

(* shvm with a program's host glue and its hosts' sources (runtime/vm/build.py --host-glue), built
   into DIR. *)
let shvm_with_host ?runtime ?entry ?(loading = false) ?(ship = false) ~libs ~(project : Semantic.Project.t) ~(program : Hir.program) ~glue ~modules dir =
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
  let args = python_args root script @ [ "-o"; dir ] @ shared root @ [ "--host-glue"; glue ]
             @ List.concat_map (fun s -> [ "--host-source"; absolute s ]) (project.sources @ traces)
             @ List.concat_map (fun d -> [ "--include"; d ]) dirs
             @ List.concat_map (fun d -> [ "--define"; d ]) project.defines
             @ (match entry with Some e -> [ "--host-source"; e ] | None -> [])
             @ (match project.main with Some m -> [ "--host-main"; absolute m ] | None -> [])
             @ (if modules then [ "--modules" ] else [])
             @ (if loading then [ "--loading" ] else [])
             @ (if ship then [ "--ship" ] else [])
             @ vm_option_args project @ native_args ~runtime:(Filename.concat (runtime_root ?runtime ()) "runtime") ~libs ~dir in
  match Driver.Toolchain.first_line python args with
  | Some path when path <> "" -> path
  | _ -> failwith "building shvm with the host glue failed (runtime/vm/build.py)"

let report_unsupported file (l : Syntax.Ast.loc) msg =
  prerr_endline (Syntax.Diag.format ~file l ("not supported by the VM yet: " ^ msg))

(* The path of a module's file as the loader makes it (Front_find.find_in), with "/" on Windows too: what is compiled
   alone is known by it (Front_units.loaded, Dynamic.forced). *)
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

(* The table of places of the image [out], beside it (docs/design/bytecode-aot.md, 5.1) *)
let places_file out = out ^ ".places"
let write_places out =
  if !Vmgen.Places.wanted then Out_channel.with_open_bin (places_file out) (fun oc -> output_string oc !Vmgen.places)

(* A module that is compiled alone: its name, its directory, its file, or its package's directory, and the modules in it with their files.
   [image]: where the image of a test file goes, whose name its module has: the conftest.py files have one each (snakehead test) *)
let module_files ?image file =
  let rec strip d = if String.length d > 1 && (Filename.check_suffix d "/" || Filename.check_suffix d Filename.dir_sep) then strip (String.sub d 0 (String.length d - 1)) else d in
  let file = strip file in
  let package = Sys.file_exists file && Sys.is_directory file in
  if package && not (Sys.file_exists (Filename.concat file "__init__.py")) then failwith (file ^ " is a directory without __init__.py");
  let name = if package then Filename.basename file else Filename.remove_extension (Filename.basename file) in
  let own = name in
  let name = match image with Some o when not package -> Filename.remove_extension (Filename.basename o) | _ -> name in
  let ident = name <> "" && not (name.[0] >= '0' && name.[0] <= '9') && String.for_all (fun c -> c = '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || Char.code c >= 128) name in
  if not ident then failwith (Printf.sprintf "%s: %S is not a module's name" file name);
  let dir = Filename.dirname file in
  let file = within dir (Filename.basename file) in
  if name <> own then Semantic.Front_find.made_modules := [ (name, file) ];
  (name, dir, file, if package then package_files name file else [ (name, file) ])

(* The program that imports [files], which is in no file: [root]. [rewrite]: a module's tree, where it is another than its file's *)
let import_all ~name ~root ?(rewrite = fun _ -> None) files =
  (* (a loaded module is dynamic code whatever it says: docs/design/loading.md, 3) *)
  List.iter (fun (_, f) -> match Syntax.Options.dialect_at (Syntax.Parse.read_file f) with
      | Some (at, Syntax.Dialect.Snakehead) ->
        Syntax.Diag.remark ~file:f at "mode=snakehead says nothing yet in a module that a program loads while it runs: it runs in python mode, its hints comments"
      | _ -> ()) files;
  let text = String.concat "" (List.map (fun (m, _) -> "import " ^ m ^ "\n") files) in
  Semantic.Front_units.loaded := Some (name, List.map snd files);
  Syntax.Loaded.source := Digest.to_hex (Digest.string (String.concat "\000" (List.concat_map (fun (m, f) -> [ m; Syntax.Parse.read_file f ]) (List.sort compare files))));
  Semantic.Front_units.given := (fun path -> if path = root then Some (text, Syntax.Parse.module_ text) else rewrite path);
  Semantic.Dynamic.forced := List.map snd files

(* `snakehead build --lib --vm FILE`: the image of a module, or of the package in a directory, alone, which a program
   loads while it runs (importlib.import_module; docs/design/loading.md, 3). It is compiled as the import of a
   program that has no other statement, and that program is left out. *)
let vm_module ~(project : Semantic.Project.t) ~for_tests ?against ~out file =
  let name, dir, file, files = module_files ?image:(if for_tests then out else None) file in
  (* (before it is compiled, by its source alone: the image does not depend on what the file says) *)
  Option.iter (fun path ->
      let given = Driver.Given_out.read path in
      List.iter (fun (_, f) -> Syntax.Diag.file := f; Driver.Given_out.check given (Syntax.Parse.module_ (Syntax.Parse.read_file f))) files) (Option.join against);
  let root = Filename.concat dir "<load>.py" in
  import_all ~name ~root files ~rewrite:(fun path ->
      if for_tests && path = file then let source = Syntax.Parse.read_file path in Some (source, Driver.Tests.rewrite (Syntax.Parse.module_ source))
      else None);
  (* (modules in [exports] is the program's: what it exports is known when it runs) *)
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
       let out = match out with
         | Some o when Sys.file_exists o && Sys.is_directory o -> Filename.concat o (name ^ ".shbc")
         | Some o -> o
         | None -> Filename.concat dir (name ^ ".shbc") in
       Out_channel.with_open_bin out (fun oc -> output_string oc image);
       write_places out;
       print_endline out

(* `snakehead build --lib FILE`: the same module or package as a shared library, for a program that loads modules (Driver.Loadable):
   libNAME.so beside it, or where [out] says. [build ~loadable root] compiles it *)
let build_module ?out file build =
  let name, dir, _, files = module_files file in
  let made_name = Driver.Loadable.file_name name in
  (* (-o: a directory, or the file, whose name programs look for) *)
  let place = match out with
    | None -> dir
    | Some o when String.ends_with ~suffix:"/" o || (Sys.file_exists o && Sys.is_directory o) -> Driver.Toolchain.mkdir_p o; o
    | Some o when Filename.basename o = made_name -> Driver.Toolchain.mkdir_p (Filename.dirname o); Filename.dirname o
    | Some o -> failwith (Printf.sprintf "-o %s: a program that imports %s looks for the file %s: name that, or a directory (%s/)" o name made_name o) in
  let root = within dir "_snk_load.py" in
  import_all ~name ~root files;
  Driver.Loadable.check_place ~dir:place name;
  Syntax.Loaded.native := true;
  let made = build ~loadable:name root in
  let out = Filename.concat place made_name in
  (* (under another name first: a program that runs may have the one that is there open) *)
  if not (Sys.file_exists out && Digest.file out = Digest.file made) then begin
    if Driver.Loadable.key_of out <> Driver.Loadable.key_of made && Driver.Loadable.key_of out <> None then
      Syntax.Diag.notice (Printf.sprintf "note: %s was for programs of another Snakehead, compiler or options, and is replaced" out);
    Driver.Build.copy_file_atomic made out;
    if not (Sys.file_exists out && Digest.file out = Digest.file made) then failwith (out ^ " cannot be written")
  end;
  print_endline out

(* The image of the standard modules that a program gives those that it loads (Semantic.Given_std).
   Driver.Standard runs this, once for each version. *)
let vm_standard ~out =
  let root = "<standard>.py" in
  let text steps = "# snakehead: mode=python\nfrom __future__ import annotations\nfrom importlib import _provide\n" ^ steps ^ Semantic.Given_std.(text (alone ())) in
  Syntax.Diag.warning_view := (fun _ -> None);
  (* (loaded once for what its classes have: Driver.Adapters, and for the iterators that it takes) *)
  let load steps adapters =
    let text = text steps in
    let own = if adapters = [] then text else text ^ Driver.Exports.derivable adapters in
    let made = (root, own) :: List.map (fun (m : Driver.Adapters.made) -> (m.path, m.text)) adapters in
    let trees = List.map (fun (path, text) -> Syntax.Diag.file := path; (path, (text, Syntax.Parse.module_ text))) made in
    Semantic.Front_units.given := (fun path -> List.assoc_opt path trees);
    Semantic.Front_find.made_modules := List.map (fun (m : Driver.Adapters.made) -> (m.name, m.path)) adapters;
    Semantic.Front.load_program ~project:Semantic.Project.empty root in
  ignore (load "" []);
  let steps = Driver.Exports.steps (Semantic.Given_std.alone ()) in
  let p = Driver.Exports.with_adapters (Driver.Exports.classes (Semantic.Given_std.alone ())) (load steps) in
  ignore (Opt.run ~vm:true p);
  match Vmgen.compile_standard p with
  | exception Vmgen.Unsupported (l, msg) -> report_unsupported root l msg; exit 1
  | image -> Out_channel.with_open_bin out (fun oc -> output_string oc image)

(* The host glue beside the image [out] (IMAGE.host.cpp), which shvm is built with, and with a host's own driver the
   module that it imports (IMAGE.entry.cppm): the files *)
let write_glue ~(project : Semantic.Project.t) ~out glue =
  match glue with
  | None -> []
  | Some ((text, _), (program : Hir.program)) ->
    let write ext text = let f = Filename.remove_extension out ^ ext in Out_channel.with_open_bin f (fun oc -> output_string oc text); f in
    let host = write ".host.cpp" text in
    host :: (if project.main = None then [] else [ write ".entry.cppm" (Vmgen.Host_glue.entry_module ~abs:absolute program program.root) ])

(* `snakehead merge-pgo FILE... -o PATH`: one file of PGO data, of raw records, tables of places and other such files.
   What is in it so far is the types that came (docs/design/bytecode-aot.md, 5.2) *)
let merge_pgo ~out files =
  let types, figures = Vmgen.Types_seen.of_files (List.map (fun f -> (f, Syntax.Parse.read_file f)) files) in
  List.iter (fun d -> Syntax.Diag.notice ("note: an image ran whose table of places is not among the files (its digest is " ^ d ^ "): what came to it is left out"))
    (List.sort_uniq compare figures.unknown);
  let text = Vmgen.Types_seen.to_text types in
  match out with
  | Some o -> Out_channel.with_open_bin o (fun oc -> output_string oc text)
  | None -> print_string text

(* What runs with [go env] writes its PGO data to [path]: each process a raw record, which are then joined *)
let recording ~path ~out go =
  Driver.Toolchain.mkdir_p (Filename.dirname path);
  let raw = absolute (Filename.temp_file "snakehead-pgo" ".raw") in
  let dir = Filename.dirname raw in
  let code = go (Array.append (Unix.environment ()) [| "SNAKEHEAD_PGO_GENERATE=" ^ raw |]) in
  let written = List.filter_map (fun f -> if String.starts_with ~prefix:(Filename.basename raw ^ ".") f then Some (Filename.concat dir f) else None)
      (List.sort compare (Array.to_list (Sys.readdir dir))) in
  if written <> [] then merge_pgo ~out:(Some path) (places_file out :: written)
  else Syntax.Diag.notice ("note: " ^ path ^ " is not written: the program did not end by itself, or its VM records nothing");
  List.iter Sys.remove (raw :: written);
  code

(* The program's image [out] run on shvm, or on one with its host's glue: the exit status. [pgo]: where its PGO data goes *)
let run ?runtime ?pgo ~libs ~(project : Semantic.Project.t) ~out ~args glue =
  let loading = Vmgen.loads_modules () in
  let building = building_vm in
  let exe = match glue, write_glue ~project ~out glue with
    | Some ((_, modules), program), host :: entry ->
      let entry = match entry with e :: _ -> Some (absolute e) | [] -> None in
      shvm_with_host ?runtime ?entry ~loading ~libs ~project ~program ~glue:(absolute host) ~modules (Filename.remove_extension out ^ ".shvm")
    | _ -> shvm ?runtime ~project ~libs ~loading ~building () in
  (* (the host's driver runs the image linked into it: no image argument) *)
  let std = match !std_file with Some f when Vmgen.uses_std () -> [ "--std"; f ] | _ -> [] in
  let args = vm_args exe (if project.main <> None then args else std @ out :: args) in
  match pgo with
  | None -> Driver.Toolchain.run ~program:true exe args
  | Some path -> recording ~path ~out (fun env -> Driver.Toolchain.run ~env ~program:true exe args)

(* The REPL (Repl), after the program [program] (a file and its arguments, or []), on shvm, or on another device: a command that speaks its protocol. *)
let repl ~project ?runtime ~device ~dynamic ~program () =
  let building () = prerr_endline "repl: building the register VM with runtime/vm/build.py, once" in
  let device = match device with
    | Some d -> "exec " ^ d
    (* (exec: no shell between, which Ctrl-C would end) *)
    | None ->
      let exe = shvm ?runtime ~project ~building () in
      (if Sys.win32 then "" else "exec ") ^ Filename.quote_command exe (vm_args exe ("--repl" :: program)) in
  Repl.run ~project ~device ~dynamic ~program ()

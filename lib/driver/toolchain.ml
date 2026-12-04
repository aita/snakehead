(* C++ toolchains (specification 7.6): clang++, MSVC, GCC (the header form only) and Emscripten
   (WebAssembly, run by node). The runtime is built once per toolchain as the C++ module `snakehead` (in the header form,
   its sources as ordinary translation units) and reused;
   MSVC's environment (vcvars64.bat) is taken once and cached, as the step-0 tool did. *)

let clang_flags = [ "-std=c++20"; "-ffp-contract=off"; "-fno-exceptions"; "-fno-rtti" ]

let msvc_flags =
  [ "/nologo"; "/std:c++20"; "/fp:precise"; "/EHs-c-"; "/GR-"; "/D_HAS_EXCEPTIONS=0"; "/utf-8"; "/W3" ]

(* The build profiles (COMPILER.md, "Build profiles"): [Dev], the default, compiles without
   optimisation (-O0, /Od) and links with lld where it is found (not with clang on Windows:
   link.exe, incremental); [Release] (--release) is -O2
   (/O2) with link-time optimisation: ThinLTO with clang (which needs lld), /GL and /LTCG with
   MSVC. Debug information (-g, SNAKEHEAD_DEBUG) is --no-debug's choice in both. *)
type profile = Dev | Release

let profile_name = function Dev -> "dev" | Release -> "release"

(* Emscripten: em++, with WebAssembly's own setjmp/longjmp (the fault recovery)
   builds; the program is a .js beside its .wasm, run by node (the runtime writes its output
   with node's fs.writeSync: Emscripten's stdout would end a line at a NUL byte). *)
let emscripten_flags = [ "-sSUPPORT_LONGJMP=wasm" ]

(* With debug information a fault is reported at the line of its call: clang's tail merging
   would make the fault calls of several lines in one function share one call instruction
   (the fault calls are cold and [[noreturn]]), and so one return address and one line. *)
let no_tail_merge = [ "-mllvm"; "-enable-tail-merge=false" ]

(* GCC with debug information: its tail merging (of GIMPLE, then cross-jumping of RTL), as
   clang's, would merge the fault calls of several lines into one. *)
let gcc_no_tail_merge = [ "-fno-tree-tail-merge"; "-fno-crossjumping" ]

let emscripten_link =
  [ "-sSUPPORT_LONGJMP=wasm"; "-sALLOW_MEMORY_GROWTH=1"; "-sENVIRONMENT=node"; "-sEXIT_RUNTIME=1" ]

type kind = Clang of string | Gcc of string | Msvc of { cl : string; env : string array } | Emscripten of string

(* [lld]: the lld that clang or GCC links with through -fuse-ld=lld (ld.lld, or lld-link with
   clang on Windows); None: the platform's linker. Always None for MSVC (link.exe) and
   Emscripten (whose wasm-ld is lld already). *)
type t = { kind : kind; name : string; debug : bool; profile : profile; lld : string option }

(* The build directory of this toolchain and profile (under -o): the two profiles keep separate
   caches, so switching between them throws neither away. *)
let dir_name t = t.name ^ "-" ^ profile_name t.profile

(* Link-time optimisation: release builds with MSVC, and with clang when it links with lld (the
   platform's linkers do not read LLVM bitcode). GCC and Emscripten are optimised without it. *)
let lto t =
  t.profile = Release && (match t.kind with Msvc _ -> true | Clang _ -> t.lld <> None | Gcc _ | Emscripten _ -> false)

(* Whether the link asks for lld: clang and GCC do, except clang's dev builds on Windows, which
   link.exe links incrementally (lld-link writing a PDB was slower): there
   lld-link links release builds only, for ThinLTO. *)
let wants_lld t =
  match t.kind with
  | Clang _ -> not Sys.win32 || t.profile = Release
  | Gcc _ -> true
  | Msvc _ | Emscripten _ -> false

let opt_flags t =
  match (t.kind, t.profile) with
  (* /Ob1: /Od alone ignores __forceinline, and the runtime's checks a fault is located by
     (SNAKEHEAD_INLINE) must be inlined into the caller for the fault to be reported at its line *)
  | Msvc _, Dev -> [ "/Od"; "/Ob1" ]
  | Msvc _, Release -> [ "/O2"; "/GL" ]
  | (Clang _ | Gcc _ | Emscripten _), Dev -> [ "-O0" ]
  | (Clang _ | Gcc _ | Emscripten _), Release -> "-O2" :: (if lto t then [ "-flto=thin" ] else [])

let obj_ext t = match t.kind with Clang _ | Gcc _ | Emscripten _ -> ".o" | Msvc _ -> ".obj"

let exe_ext t = match t.kind with Emscripten _ -> ".js" | Clang _ | Gcc _ | Msvc _ -> ".exe"

(* GCC builds the header form only: Snakehead's module build is written for clang's and MSVC's
   module flags (and GCC 13 crashed on the runtime module). *)
let modules_supported t = match t.kind with Gcc _ -> false | Clang _ | Msvc _ | Emscripten _ -> true

(* -- processes -------------------------------------------------------------------- *)

let run ?env ?(quiet = false) prog args =
  let argv = Array.of_list (prog :: args) in
  let env = match env with Some e -> e | None -> Unix.environment () in
  let out_fd, err_fd =
    if quiet then
      let tmp = Filename.temp_file "snakehead" ".log" in
      let fd = Unix.openfile tmp [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o644 in
      (fd, Some (fd, tmp))
    else (Unix.stdout, None)
  in
  let pid = Unix.create_process_env prog argv env Unix.stdin out_fd (if quiet then out_fd else Unix.stderr) in
  let _, status = Unix.waitpid [] pid in
  let code = match status with Unix.WEXITED c -> c | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 255 in
  (match err_fd with
   | Some (fd, tmp) ->
     Unix.close fd;
     if code <> 0 then prerr_string (Syntax.Parse.read_file tmp);
     Sys.remove tmp
   | None -> ());
  code

let run_exn ?env ?quiet prog args =
  let code = run ?env ?quiet prog args in
  if code <> 0 then failwith (Printf.sprintf "%s failed (exit status %d)" (Filename.basename prog) code)

let capture prog args =
  let ic = Unix.open_process_args_in prog (Array.of_list (prog :: args)) in
  let b = Buffer.create 256 in
  (try
     while true do
       Buffer.add_channel b ic 1
     done
   with End_of_file -> ());
  ignore (Unix.close_process_in ic);
  Buffer.contents b

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

(* Written beside and renamed, so that a reader (or a build that crashed halfway) sees the old
   file or the new one, never a part of it. *)
let write_file_atomic path text =
  let tmp = Printf.sprintf "%s.%d.tmp" path (Unix.getpid ()) in
  write_file tmp text;
  Sys.rename tmp path

(* [f] with the build directory [dir] locked (dir/snakehead.lock): two builds into the same directory
   (say, with and without --no-debug, which share it) run one after the other, so that neither
   compiles an object the other is writing or keys it. The lock goes with the process. A file
   system without locks builds unlocked. *)
let with_lock dir f =
  let fd = Unix.openfile (Filename.concat dir "snakehead.lock") [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_CLOEXEC ] 0o644 in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      (try Unix.lockf fd Unix.F_TLOCK 0 with
       | Unix.Unix_error ((Unix.EAGAIN | Unix.EACCES | Unix.EWOULDBLOCK), _, _) ->
         prerr_endline ("note: waiting for another build in " ^ dir);
         Unix.lockf fd Unix.F_LOCK 0
       | Unix.Unix_error ((Unix.ENOLCK | Unix.EINVAL | Unix.EOPNOTSUPP | Unix.ENOSYS), _, _) -> ());
      f ())

let rec mkdir_p d =
  if d <> "" && d <> "." && not (Sys.file_exists d) then begin
    mkdir_p (Filename.dirname d);
    try Sys.mkdir d 0o755 with Sys_error _ -> ()
  end

(* A program on a PATH-like list of directories. *)
let find_on_path path_value exe =
  let sep = if Sys.win32 then ';' else ':' in
  List.find_map (fun dir ->
      let p = Filename.concat dir exe in
      if dir <> "" && Sys.file_exists p then Some p else None) (String.split_on_char sep path_value)

(* lld where `-fuse-ld=lld` makes the compiler driver [driver] look for it: beside the driver
   (an LLVM install has its own; /usr/bin/clang++ is a link into /usr/lib/llvm-N/bin, so beside
   its real path too), then on PATH. clang on Windows links with lld-link, clang and GCC
   elsewhere with ld.lld. *)
let find_lld ~windows_clang driver =
  let exe = if Sys.win32 then (if windows_clang then "lld-link.exe" else "ld.lld.exe") else "ld.lld" in
  let real = try Unix.realpath driver with Unix.Unix_error _ -> driver in
  let beside = List.map (fun d -> Filename.concat (Filename.dirname d) exe) [ driver; real ] in
  match List.find_opt Sys.file_exists beside with
  | Some p -> Some p
  | None -> find_on_path (try Sys.getenv "PATH" with Not_found -> "") exe

(* -- finding the toolchains ------------------------------------------------------- *)

let clang ?(exe = "clang++") ?(profile = Dev) ~debug () =
  let exe =
    if Filename.is_implicit exe then
      match find_on_path (try Sys.getenv "PATH" with Not_found -> "") (if Sys.win32 then exe ^ ".exe" else exe) with
      | Some p -> p
      | None -> failwith (exe ^ " not found on PATH")
    else exe
  in
  let first = match String.split_on_char '\n' (capture exe [ "--version" ]) with l :: _ -> l | [] -> "" in
  let major =
    try
      let k = Str.search_forward (Str.regexp "version \\([0-9]+\\)") first 0 in
      ignore k;
      Str.matched_group 1 first
    with Not_found -> "x"
  in
  (* the build directory's name: Windows and Linux (WSL) may share a checkout, and the runtime
     module built by one clang 18 is no use to the other *)
  { kind = Clang exe; name = "clang-" ^ major ^ (if Sys.win32 then "" else "-linux"); debug; profile;
    lld = find_lld ~windows_clang:true exe }

(* g++ on PATH, or another (--cc gcc=PATH). Its version is the last word of the first line of
   `g++ --version` ("g++ (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0"). *)
let gcc ?(exe = "g++") ?(profile = Dev) ~debug () =
  let exe =
    if Filename.is_implicit exe then
      match find_on_path (try Sys.getenv "PATH" with Not_found -> "") (if Sys.win32 then exe ^ ".exe" else exe) with
      | Some p -> p
      | None -> failwith (exe ^ " not found on PATH")
    else exe
  in
  let first = match String.split_on_char '\n' (capture exe [ "--version" ]) with l :: _ -> String.trim l | [] -> "" in
  let last = match List.rev (String.split_on_char ' ' first) with w :: _ -> w | [] -> "" in
  let major = match String.split_on_char '.' last with m :: _ when m <> "" && String.for_all (fun c -> c >= '0' && c <= '9') m -> m | _ -> "x" in
  { kind = Gcc exe; name = "gcc-" ^ major ^ (if Sys.win32 then "" else "-linux"); debug; profile;
    lld = find_lld ~windows_clang:false exe }

(* em++ on PATH (after emsdk_env.sh), or in $EMSDK *)
let emscripten ?(profile = Dev) ~debug () =
  let path = try Sys.getenv "PATH" with Not_found -> "" in
  let exe = match find_on_path path "em++" with
    | Some p -> p
    | None -> (
      match Sys.getenv_opt "EMSDK" with
      | Some d when Sys.file_exists (Filename.concat d "upstream/emscripten/em++") -> Filename.concat d "upstream/emscripten/em++"
      | _ -> failwith "em++ not found: source emsdk_env.sh first") in
  { kind = Emscripten exe; name = "wasm"; debug; profile; lld = None }

let vcvars () =
  let pf = try Sys.getenv "ProgramFiles(x86)" with Not_found -> "C:\\Program Files (x86)" in
  let vswhere = Filename.concat pf "Microsoft Visual Studio\\Installer\\vswhere.exe" in
  if not (Sys.file_exists vswhere) then None
  else
    let path = String.trim (capture vswhere [ "-latest"; "-property"; "installationPath" ]) in
    let bat = Filename.concat path "VC\\Auxiliary\\Build\\vcvars64.bat" in
    if Sys.file_exists bat then Some bat else None

let msvc ~build_dir ?(profile = Dev) ~debug () =
  let cache = Filename.concat build_dir "msvc_env.txt" in
  let has_path lines =
    List.exists (fun l -> String.length l > 5 && String.uppercase_ascii (String.sub l 0 5) = "PATH=") lines in
  let cached =
    if Sys.file_exists cache then Some (String.split_on_char '\n' (Syntax.Parse.read_file cache)) else None in
  let env_lines =
    match cached with
    | Some lines when has_path lines -> lines
    | _ ->
      (* none yet, or a cache without a PATH (cut short when the disk was full): take it again *)
      let bat = match vcvars () with Some b -> b | None -> failwith "MSVC not found (vswhere / vcvars64.bat)" in
      mkdir_p build_dir;
      let script = Filename.concat build_dir "msvc_env.bat" in
      write_file script (Printf.sprintf "@call \"%s\" >nul 2>nul\r\n@set\r\n" bat);
      (* cmd reads a forward slash as the start of an option: give it a Windows path *)
      let abs = if Filename.is_relative script then Filename.concat (Sys.getcwd ()) script else script in
      let win = String.map (fun c -> if c = '/' then '\\' else c) abs in
      let out = capture "cmd" [ "/c"; win ] in
      let lines = List.filter (fun l -> String.contains l '=')
          (List.map (fun l -> String.trim l) (String.split_on_char '\n' out)) in
      (* cache only an environment with a PATH: a failed capture is not kept; written beside
         and renamed, so a write that fails halfway leaves no cache *)
      if has_path lines then begin
        let tmp = cache ^ ".tmp" in
        (try write_file tmp (String.concat "\n" lines); Sys.rename tmp cache
         with Sys_error _ -> (try Sys.remove tmp with Sys_error _ -> ()))
      end;
      lines
  in
  let env = Array.of_list (List.filter (fun l -> l <> "") env_lines) in
  let path = Array.fold_left (fun acc l ->
      match String.index_opt l '=' with
      | Some k when String.uppercase_ascii (String.sub l 0 k) = "PATH" -> String.sub l (k + 1) (String.length l - k - 1)
      | _ -> acc) "" env in
  match find_on_path path "cl.exe" with
  | Some cl -> { kind = Msvc { cl; env }; name = "msvc"; debug; profile; lld = None }
  | None -> failwith "cl.exe not found after vcvars64.bat"

(* -- compiling and linking -------------------------------------------------------- *)

(* Compile one translation unit. [interface]: a module interface unit, whose
   BMI goes to [bmi]. *)
(* SNAKEHEAD_CLANG_FLAGS: more clang flags for compiling and linking, for testing (the escape
   analysis's AddressSanitizer run: SNAKEHEAD_CLANG_FLAGS="-fsanitize=address"). *)
let extra_clang_flags () =
  match Syntax.Compat.getenv "SNAKEHEAD_CLANG_FLAGS" with
  | Some s -> List.filter (fun x -> x <> "") (String.split_on_char ' ' s)
  | None -> []

(* One process of a compile: what Jobs runs. [quiet]: its output is printed only when it fails
   (cl names each file it compiles). *)
type step = { prog : string; args : string list; env : string array option; quiet : bool }

(* The BMI clang writes for the module interface [src] (in [bmi], named after the file); None
   for MSVC, whose IFC is named after the module. *)
let bmi_file t ~bmi src =
  match t.kind with
  | Clang _ | Emscripten _ -> Some (Filename.concat bmi (Filename.remove_extension (Filename.basename src) ^ ".pcm"))
  | Gcc _ | Msvc _ -> None

(* Whether a module interface is compiled in two steps (clang): `--precompile` writes its BMI,
   then `-c` generates its object from the BMI, so that its importers start as soon as the BMI
   is written (COMPILER.md "Build speed", S3). MSVC writes the IFC and the object in one
   compile; Emscripten keeps one too. *)
let two_phase t ~interface ~modules = interface && modules && (match t.kind with Clang _ -> true | Gcc _ | Msvc _ | Emscripten _ -> false)

(* Compile one translation unit: the steps to run, one after another. [interface]: a module
   interface unit, whose BMI goes to [bmi]. [modules]: false in the header form (snakehead build
   --no-modules), which reads no BMI and defines SNAKEHEAD_NO_MODULES, so that a hand-written main
   can include the generated headers instead of importing the modules. *)
let compile_steps t ~include_dir ?(extra_includes = []) ?(defines = []) ?deps ~bmi ?(interface = false) ?(modules = true) src obj =
  let step ?env ?(quiet = false) prog args = { prog; args; env; quiet } in
  let clang_modules () =
    if not modules then [ "-DSNAKEHEAD_NO_MODULES" ]
    else ("-fprebuilt-module-path=" ^ bmi)
         :: (if interface && not (two_phase t ~interface ~modules) then [ "-fmodule-output=" ^ Option.get (bmi_file t ~bmi src) ] else []) in
  let includes = List.map (fun d -> "-I" ^ d) (include_dir :: extra_includes) @ List.map (fun d -> "-D" ^ d) defines in
  (* the headers the unit read, written beside the object: clang's, gcc's and em++'s make rules
     (without the system headers), MSVC's JSON *)
  let dep_args = match (deps, t.kind) with
    | None, _ -> []
    | Some f, (Clang _ | Gcc _ | Emscripten _) -> [ "-MMD"; "-MF"; f ]
    | Some f, Msvc _ -> [ "/sourceDependencies"; f ] in
  match t.kind with
  | Clang exe ->
    (* -gcodeview: the PDB-style debug information DbgHelp reads on Windows; on Linux it would
       replace DWARF with nothing, and the fault report would lose its line *)
    let debug = if t.debug then ("-g" :: "-DSNAKEHEAD_DEBUG" :: (if Sys.win32 then [ "-gcodeview" ] else [])) @ no_tail_merge else [] in
    let flags = clang_flags @ opt_flags t @ extra_clang_flags () @ debug @ clang_modules () in
    if two_phase t ~interface ~modules then
      let pcm = Option.get (bmi_file t ~bmi src) in
      (* the object from the BMI: no include directories (clang would warn they are unused) *)
      [ step exe (flags @ includes @ dep_args @ [ "--precompile"; src; "-o"; pcm ]);
        step exe (flags @ [ "-c"; pcm; "-o"; obj ]) ]
    else [ step exe (flags @ includes @ dep_args @ [ "-c"; src; "-o"; obj ]) ]
  | Gcc exe ->
    if modules then failwith "GCC builds only the header form (--no-modules)";
    let debug = if t.debug then "-g" :: "-DSNAKEHEAD_DEBUG" :: gcc_no_tail_merge else [] in
    [ step exe (clang_flags @ opt_flags t @ extra_clang_flags () @ debug @ clang_modules () @ includes @ dep_args @ [ "-c"; src; "-o"; obj ]) ]
  | Emscripten exe ->
    (* -g: DWARF, which emsymbolizer reads to turn a fault's wasm offset into a line *)
    let debug = if t.debug then "-g" :: "-DSNAKEHEAD_DEBUG" :: no_tail_merge else [] in
    [ step exe (clang_flags @ opt_flags t @ emscripten_flags @ debug @ clang_modules () @ includes @ dep_args @ [ "-c"; src; "-o"; obj ]) ]
  | Msvc { cl; env } ->
    let debug = if t.debug then [ "/Zi"; "/DSNAKEHEAD_DEBUG"; "/Fd" ^ Filename.remove_extension obj ^ ".pdb" ] else [] in
    let modules =
      if not modules then [ "/DSNAKEHEAD_NO_MODULES" ]
      else ("/ifcSearchDir" ^ bmi) :: (if interface then [ "/interface"; "/TP"; "/ifcOutput" ^ bmi ^ "\\" ] else []) in
    [ step ~env ~quiet:true cl (msvc_flags @ opt_flags t @ debug @ modules @ List.map (fun d -> "/I" ^ d) (include_dir :: extra_includes)
                                @ List.map (fun d -> "/D" ^ d) defines
                                @ dep_args @ [ "/c"; src; "/Fo" ^ obj ]) ]

(* What decides how [compile] compiles a unit, besides the unit and the include paths: an
   object built with other flags (another profile, link-time optimisation or not, debug
   information or not, SNAKEHEAD_CLANG_FLAGS) is not reused. *)
let flags_key t =
  let compiler = match t.kind with Clang c | Gcc c | Emscripten c -> c | Msvc { cl; _ } -> cl in
  String.concat " " ([ t.name; compiler; "debug=" ^ string_of_bool t.debug; profile_name t.profile;
                       "lto=" ^ string_of_bool (lto t) ] @ opt_flags t @ extra_clang_flags ())

(* The files a dependency file written by [compile ~deps] names (not the system headers: MSVC's
   lists them, those under its INCLUDE are left out). *)
let read_deps t path =
  if not (Sys.file_exists path) then []
  else
    let text = Syntax.Parse.read_file path in
    let bs = Char.chr 92 in
    let norm p = String.lowercase_ascii (String.map (fun c -> if c = bs then '/' else c) p) in
    match t.kind with
    | Msvc { env; _ } ->
      let sys_dirs = Array.fold_left (fun acc l ->
          match String.index_opt l '=' with
          | Some k when String.uppercase_ascii (String.sub l 0 k) = "INCLUDE" ->
            List.filter (fun d -> d <> "") (String.split_on_char ';' (String.sub l (k + 1) (String.length l - k - 1)))
          | _ -> acc) [] env in
      let sys_dirs = List.map (fun d -> let d = norm d in if String.ends_with ~suffix:"/" d then d else d ^ "/") sys_dirs in
      (* the strings of "Includes": [ ... ], with JSON's escapes *)
      (match Str.search_forward (Str.regexp "\"Includes\"") text 0 with
       | exception Not_found -> []
       | start ->
         let n = String.length text in
         let i = ref (String.index_from text start '[' + 1) in
         let out = ref [] in
         while !i < n && text.[!i] <> ']' do
           if text.[!i] = '"' then begin
             let b = Buffer.create 64 in
             incr i;
             while !i < n && text.[!i] <> '"' do
               if text.[!i] = bs && !i + 1 < n then incr i;
               Buffer.add_char b text.[!i];
               incr i
             done;
             out := Buffer.contents b :: !out
           end;
           incr i
         done;
         List.filter (fun f -> not (List.exists (fun d -> String.starts_with ~prefix:d (norm f)) sys_dirs)) (List.rev !out))
    | Clang _ | Gcc _ | Emscripten _ ->
      (* "obj.o: a.cpp b.hpp <backslash><newline> c.hpp": the target dropped, the words split on
         white space, a space escaped by a backslash kept, a line continuation a space *)
      let after = match Str.search_forward (Str.regexp ": ") text 0 with
        | k -> String.sub text (k + 2) (String.length text - k - 2)
        | exception Not_found -> "" in
      let toks = ref [] and b = Buffer.create 64 in
      let flush () = if Buffer.length b > 0 then (toks := Buffer.contents b :: !toks; Buffer.clear b) in
      let n = String.length after in
      let i = ref 0 in
      while !i < n do
        let c = after.[!i] in
        if c = bs && !i + 1 < n && after.[!i + 1] = ' ' then (Buffer.add_char b ' '; incr i)
        else if c = bs && !i + 1 < n && (after.[!i + 1] = '\n' || after.[!i + 1] = '\r') then flush ()
        else if c = ' ' || c = '\n' || c = '\r' || c = '\t' then flush ()
        else Buffer.add_char b c;
        incr i
      done;
      flush ();
      List.rev !toks

(* The main thread's stack reserve of a Windows executable: 8 MiB, Linux's default (ulimit -s),
   instead of the linker's 1 MiB. SPEC.md 4.3: the runtime has native stack for the depth
   limit (1000 activations), and one activation of an MSVC dev build (/Od /Ob1) through a
   runtime call such as sorted(key=f) takes more than 1 KiB. The reserve is address
   space: pages are committed as the stack grows into them. Elsewhere the system's stack is
   kept. *)
let stack_reserve = 8 * 1024 * 1024

let stack_link_flags t =
  if not Sys.win32 then []
  else
    match t.kind with
    | Msvc _ -> [ Printf.sprintf "/STACK:%d" stack_reserve ]
    | Clang _ -> [ Printf.sprintf "-Wl,/STACK:%d" stack_reserve ]
    | Gcc _ -> [ Printf.sprintf "-Wl,--stack,%d" stack_reserve ]
    | Emscripten _ -> []

(* What decides how [link] links, besides the objects and the libraries: an executable an older
   Snakehead linked without the stack reserve is linked again. *)
let link_flags_key t = String.concat " " ("link" :: stack_link_flags t)

(* [libraries]: the project's (snakehead.build libraries=), after the objects: files, or names for the
   linker (a name of a system library is passed as written: -lm, ws2_32.lib). *)
(* The link of the [lld] found (-fuse-ld=lld), or a one-line note and the platform's linker. With
   ThinLTO the code is generated in the link: it gets the optimisation level and, with debug
   information, no_tail_merge, given to lld itself (clang's driver does not pass -mllvm on to
   lld-link). *)
let link t ?(libraries = []) objs exe =
  let debug = if t.debug then [ "-g" ] else [] in
  match t.kind with
  | Clang c | Gcc c ->
    let linker = match t.lld with
      | _ when not (wants_lld t) -> [ "-Wl,/INCREMENTAL" ]
      | Some _ -> [ "-fuse-ld=lld" ]
      | None ->
        let lld = if Sys.win32 && (match t.kind with Clang _ -> true | _ -> false) then "lld-link" else "ld.lld" in
        prerr_endline ("note: " ^ lld ^ " not found: linking with the platform's linker"
                       ^ (if t.profile = Release && (match t.kind with Clang _ -> true | _ -> false)
                          then ", without link-time optimisation" else ""));
        [] in
    let no_tail_merge_lld = if Sys.win32 then "-Wl,/mllvm:-enable-tail-merge=false" else "-Wl,-mllvm,-enable-tail-merge=false" in
    (* ThinLTO's cache, beside the executable: a link after an edit generates code again only for
       the modules whose summaries changed, not for the runtime *)
    let cache = Filename.concat (Filename.dirname exe) "thinlto-cache" in
    let lto_cache = if Sys.win32 then "-Wl,/lldltocache:" ^ cache else "-Wl,--thinlto-cache-dir=" ^ cache in
    let lto_args = if lto t then [ "-flto=thin"; "-O2"; lto_cache ] @ (if t.debug then [ no_tail_merge_lld ] else []) else [] in
    run_exn c (extra_clang_flags () @ debug @ linker @ stack_link_flags t @ lto_args @ objs @ libraries @ [ "-o"; exe ])
  | Emscripten e ->
    (* release: emcc's link optimises the WebAssembly too (wasm-opt) *)
    run_exn e (emscripten_link @ debug @ (if t.profile = Release then [ "-O2" ] else []) @ objs @ libraries @ [ "-o"; exe ])
  | Msvc { cl; env } ->
    (* link.exe: incremental in dev, link-time code generation of the /GL objects in release *)
    let link_opts = (match t.profile with Dev -> [ "/INCREMENTAL" ] | Release -> [ "/LTCG" ]) @ (if t.debug then [ "/DEBUG" ] else [])
                    @ stack_link_flags t in
    run_exn ~env ~quiet:true cl ([ "/nologo" ] @ objs @ libraries @ [ "/Fe" ^ exe; "/link" ] @ link_opts)

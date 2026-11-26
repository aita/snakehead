(* C++ toolchains (specification 7.6): clang++, MSVC, GCC (the header form only) and Emscripten
   (WebAssembly, run by node). The runtime is built once per toolchain as the C++ module `snakehead` (in the header form,
   its sources as ordinary translation units) and reused;
   MSVC's environment (vcvars64.bat) is taken once and cached. *)

let clang_flags = [ "-std=c++20"; "-O2"; "-ffp-contract=off"; "-fno-exceptions"; "-fno-rtti" ]

let msvc_flags =
  [ "/nologo"; "/std:c++20"; "/O2"; "/fp:precise"; "/EHs-c-"; "/GR-"; "/D_HAS_EXCEPTIONS=0"; "/utf-8"; "/W3" ]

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

type t = { kind : kind; name : string; debug : bool }

let obj_ext t = match t.kind with Clang _ | Gcc _ | Emscripten _ -> ".o" | Msvc _ -> ".obj"

let exe_ext t = match t.kind with Emscripten _ -> ".js" | Clang _ | Gcc _ | Msvc _ -> ".exe"

(* GCC builds the header form only: snakehead's module build is written for clang's and MSVC's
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

(* -- finding the toolchains ------------------------------------------------------- *)

let clang ?(exe = "clang++") ~debug () =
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
  { kind = Clang exe; name = "clang-" ^ major ^ (if Sys.win32 then "" else "-linux"); debug }

(* g++ on PATH, or another (--cc gcc=PATH). Its version is the last word of the first line of
   `g++ --version` ("g++ (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0"). *)
let gcc ?(exe = "g++") ~debug () =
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
  { kind = Gcc exe; name = "gcc-" ^ major ^ (if Sys.win32 then "" else "-linux"); debug }

(* em++ on PATH (after emsdk_env.sh), or in $EMSDK *)
let emscripten ~debug () =
  let path = try Sys.getenv "PATH" with Not_found -> "" in
  let exe = match find_on_path path "em++" with
    | Some p -> p
    | None -> (
      match Sys.getenv_opt "EMSDK" with
      | Some d when Sys.file_exists (Filename.concat d "upstream/emscripten/em++") -> Filename.concat d "upstream/emscripten/em++"
      | _ -> failwith "em++ not found: source emsdk_env.sh first") in
  { kind = Emscripten exe; name = "wasm"; debug }

let vcvars () =
  let pf = try Sys.getenv "ProgramFiles(x86)" with Not_found -> "C:\\Program Files (x86)" in
  let vswhere = Filename.concat pf "Microsoft Visual Studio\\Installer\\vswhere.exe" in
  if not (Sys.file_exists vswhere) then None
  else
    let path = String.trim (capture vswhere [ "-latest"; "-property"; "installationPath" ]) in
    let bat = Filename.concat path "VC\\Auxiliary\\Build\\vcvars64.bat" in
    if Sys.file_exists bat then Some bat else None

let msvc ~build_dir ~debug () =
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
  | Some cl -> { kind = Msvc { cl; env }; name = "msvc"; debug }
  | None -> failwith "cl.exe not found after vcvars64.bat"

(* -- compiling and linking -------------------------------------------------------- *)

(* Compile one translation unit. [interface]: a module interface unit, whose
   BMI goes to [bmi]. *)
(* SNAKEHEAD_CLANG_FLAGS: more clang flags for compiling and linking, for testing (the escape
   analysis's AddressSanitizer run: SNAKEHEAD_CLANG_FLAGS="-fsanitize=address"). *)
let extra_clang_flags () =
  match Sys.getenv_opt "SNAKEHEAD_CLANG_FLAGS" with
  | Some s -> List.filter (fun x -> x <> "") (String.split_on_char ' ' s)
  | None -> []

(* [modules]: false in the header form (snakehead build --no-modules), which reads no BMI and
   defines SNAKEHEAD_NO_MODULES, so that a hand-written main can include the generated headers
   instead of importing the modules. *)
let compile t ~include_dir ?(extra_includes = []) ~bmi ?(interface = false) ?(modules = true) src obj =
  let clang_modules () =
    if not modules then [ "-DSNAKEHEAD_NO_MODULES" ]
    else ("-fprebuilt-module-path=" ^ bmi)
         :: (if interface then [ "-fmodule-output=" ^ Filename.concat bmi (Filename.remove_extension (Filename.basename src) ^ ".pcm") ] else []) in
  match t.kind with
  | Clang exe ->
    (* -gcodeview: the PDB-style debug information DbgHelp reads on Windows; on Linux it would
       replace DWARF with nothing, and the fault report would lose its line *)
    let debug = if t.debug then ("-g" :: "-DSNAKEHEAD_DEBUG" :: (if Sys.win32 then [ "-gcodeview" ] else [])) @ no_tail_merge else [] in
    run_exn exe (clang_flags @ extra_clang_flags () @ debug @ clang_modules () @ List.map (fun d -> "-I" ^ d) (include_dir :: extra_includes)
                 @ [ "-c"; src; "-o"; obj ])
  | Gcc exe ->
    if modules then failwith "GCC builds only the header form (--no-modules)";
    let debug = if t.debug then "-g" :: "-DSNAKEHEAD_DEBUG" :: gcc_no_tail_merge else [] in
    run_exn exe (clang_flags @ extra_clang_flags () @ debug @ clang_modules () @ List.map (fun d -> "-I" ^ d) (include_dir :: extra_includes)
                 @ [ "-c"; src; "-o"; obj ])
  | Emscripten exe ->
    (* -g: DWARF, which emsymbolizer reads to turn a fault's wasm offset into a line *)
    let debug = if t.debug then "-g" :: "-DSNAKEHEAD_DEBUG" :: no_tail_merge else [] in
    run_exn exe (clang_flags @ emscripten_flags @ debug @ clang_modules () @ List.map (fun d -> "-I" ^ d) (include_dir :: extra_includes)
                 @ [ "-c"; src; "-o"; obj ])
  | Msvc { cl; env } ->
    let debug = if t.debug then [ "/Zi"; "/DSNAKEHEAD_DEBUG"; "/Fd" ^ Filename.remove_extension obj ^ ".pdb" ] else [] in
    let modules =
      if not modules then [ "/DSNAKEHEAD_NO_MODULES" ]
      else ("/ifcSearchDir" ^ bmi) :: (if interface then [ "/interface"; "/TP"; "/ifcOutput" ^ bmi ^ "\\" ] else []) in
    run_exn ~env ~quiet:true cl (msvc_flags @ debug @ modules @ List.map (fun d -> "/I" ^ d) (include_dir :: extra_includes)
                                 @ [ "/c"; src; "/Fo" ^ obj ])

let link t objs exe =
  match t.kind with
  | Clang c | Gcc c -> run_exn c (extra_clang_flags () @ (if t.debug then [ "-g" ] else []) @ objs @ [ "-o"; exe ])
  | Emscripten e -> run_exn e (emscripten_link @ (if t.debug then [ "-g" ] else []) @ objs @ [ "-o"; exe ])
  | Msvc { cl; env } ->
    run_exn ~env ~quiet:true cl ([ "/nologo" ] @ objs @ [ "/Fe" ^ exe ] @ (if t.debug then [ "/link"; "/DEBUG" ] else []))

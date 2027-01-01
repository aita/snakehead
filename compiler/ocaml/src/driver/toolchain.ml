(* SPDX-License-Identifier: MIT *)
(* C++ toolchains (specification 7.6): clang++, MSVC, GCC (the header form only) and Emscripten
   (WebAssembly, run by node). The runtime is built once per toolchain as the C++ module `snakehead` (in the header form,
   its sources as ordinary translation units) and reused;
   MSVC's environment (vcvars64.bat) is taken once and cached, as the step-0 tool did. *)

module Unix = Host_unix

(* -Wno-reserved-module-identifier: a module named std and digits (std2.py) keeps its name, which
   clang reserves for the standard library's modules; the escaped module names (Front.escaped:
   main.py is snk_u_main) are not reserved *)
(* _CRT_SECURE_NO_WARNINGS: the C library's headers on Windows call getenv and strerror deprecated
   (runtime/vm/build.py gives it too) *)
let clang_flags =
  [ "-std=c++20"; "-ffp-contract=off"; "-fno-exceptions"; "-fno-rtti"; "-Wno-reserved-module-identifier" ]
  @ (if Sys.win32 then [ "-D_CRT_SECURE_NO_WARNINGS" ] else [])

let msvc_flags =
  [ "/nologo"; "/std:c++20"; "/fp:precise"; "/EHs-c-"; "/GR-"; "/D_HAS_EXCEPTIONS=0"; "/utf-8"; "/W3";
    (* the standard preprocessor: __VA_OPT__, which the words of generated code use (roots.hpp) *)
    "/Zc:preprocessor" ]

(* The build profiles (COMPILER.md, "Build profiles"): [Dev], the default, compiles without
   optimisation (-O0, /Od) and links with lld where it is found (not with clang on Windows:
   link.exe, incremental); [Release] (--release) is -O3
   (-O2 with Emscripten, whose programs are downloaded; /O2) with link-time optimisation: ThinLTO with clang (which needs lld), /GL and /LTCG with
   MSVC. Debug information (-g, /Zi), which gives a fatal error's report its lines, is --debug=none's choice in
   both; the runtime's debug checks (SNAKEHEAD_DEBUG) are [Dev]'s, with it, and [Release]'s only
   with --debug-checks. *)
type profile = Dev | Release

let profile_name = function Dev -> "dev" | Release -> "release"

(* Emscripten: em++, with WebAssembly's own setjmp/longjmp (the error recovery)
   builds; the program is a .js beside its .wasm, run by node (the runtime writes its output
   with node's fs.writeSync: Emscripten's stdout would end a line at a NUL byte). *)
let emscripten_flags = [ "-sSUPPORT_LONGJMP=wasm" ]

(* With debug information an error is reported at the line of its call: clang's tail merging
   would make the error calls of several lines in one function share one call instruction
   (the error calls are cold and [[noreturn]]), and so one return address and one line. *)
let no_tail_merge = [ "-mllvm"; "-enable-tail-merge=false" ]

(* GCC with debug information: its tail merging (of GIMPLE, then cross-jumping of RTL), as
   clang's, would merge the error calls of several lines into one. *)
let gcc_no_tail_merge = [ "-fno-tree-tail-merge"; "-fno-crossjumping" ]

(* -sSTACK_SIZE: Emscripten's default stack is 64 KB, which deep recursion overruns ("Stack
   overflow detected", not a RecursionError); 5 MB holds 1000 activations, more than the limit
   on WebAssembly (200, SPEC.md 4.3), which V8's own stack sets. *)
let emscripten_link =
  [ "-sSUPPORT_LONGJMP=wasm"; "-sALLOW_MEMORY_GROWTH=1"; "-sENVIRONMENT=node"; "-sEXIT_RUNTIME=1";
    "-sSTACK_SIZE=5MB" ]

type kind = Clang of string | Gcc of string | Msvc of { cl : string; env : string array } | Emscripten of string

(* [lld]: the lld that clang or GCC links with through -fuse-ld=lld (ld.lld, or lld-link with
   clang on Windows); None: the platform's linker. Always None for MSVC (link.exe) and
   Emscripten (whose wasm-ld is lld already).
   [static_cxx]: the C++ standard library is linked into the program (--static-cxx).
   [small]: a release build is optimised for size before speed (--size=small). [separate_methods]: [methods_apart].
   [cpu]: the processor a release build may take every instruction of (--cpu); None: the toolchain's
   baseline, which every machine of the target runs.
   [pgo]: a release build with a profile (--pgo; Build.with_profile): one that counts what it does as it runs, or the one
   that is optimised by the counts, whose file it names; [relocs]: its link keeps the relocations and the symbols, for
   llvm-bolt to lay the code out (--bolt; [lay_out]).
   [debug_lines]: whether the debug information is of the lines alone (--debug=lines), or all of it (--debug=full); None:
   what the profile has (debug_info). *)
type pgo = No_profile | Counting | Profile of { counts : string; relocs : bool }
type t = { kind : kind; name : string; debug : bool; checks : bool; profile : profile; lld : string option; static_cxx : bool; small : bool; separate_methods : bool; cpu : string option; pgo : pgo; debug_lines : bool option }

(* [checks]: whether SNAKEHEAD_DEBUG is defined, the runtime's and the collector's debug checks.
   Unless it is asked for ([checks], --debug-checks), a dev build with debug information has them. *)
let checks_of ~checks ~debug profile = checks || (debug && profile = Dev)

let check_define prefix t = if t.checks then [ prefix ^ "SNAKEHEAD_DEBUG" ] else []

(* SNAKEHEAD_LTO=0: a release build without link-time optimisation, for a program whose link would need more memory than
   there is (the compiler itself, compiled from Python) *)
let no_lto = lazy (Sys.getenv_opt "SNAKEHEAD_LTO" = Some "0")

(* Link-time optimisation: release builds with MSVC, and with clang when it links with lld (the
   platform's linkers do not read LLVM bitcode). GCC and Emscripten are optimised without it. *)
let lto t =
  t.profile = Release && not (Lazy.force no_lto) && (match t.kind with Msvc _ -> true | Clang _ -> t.lld <> None | Gcc _ | Emscripten _ -> false)

(* Whether methods are compiled in their module alone, and not inline in its header: always but in a release
   build without link-time optimisation, where only an inline one is inlined into another module, unless it is
   asked for ([separate_methods]: --separate-methods) *)
let methods_apart t = t.profile = Dev || lto t || t.separate_methods

(* The build directory of this toolchain and profile (under -o): the two profiles keep separate
   caches, so switching between them throws neither away; so does a release build for size, and one with
   its methods apart. *)
let dir_name t = t.name ^ "-" ^ profile_name t.profile ^ (if t.small && t.profile = Release then "-small" else "") ^ (if t.separate_methods && t.profile = Release && not (lto t) then "-separate" else "")
  ^ (match t.cpu with Some c when t.profile = Release -> "-" ^ c | _ -> "")
  ^ (match t.pgo with No_profile -> "" | Counting -> "-pgo-train" | Profile _ -> "-pgo")

(* Whether the link asks for lld: clang and GCC do, except clang's dev builds on Windows, which
   link.exe links incrementally (lld-link writing a PDB was slower): there
   lld-link links release builds only, for ThinLTO. *)
let wants_lld t =
  match t.kind with
  | Clang _ -> not Sys.win32 || t.profile = Release
  | Gcc _ -> true
  | Msvc _ | Emscripten _ -> false

(* A release build's optimisation, compiling and linking (GCC's -Oz is new in 12 and no smaller here) *)
let optimise t =
  if not t.small then (match t.kind with Clang _ | Gcc _ -> "-O3" | Emscripten _ | Msvc _ -> "-O2") else match t.kind with Gcc _ -> "-Os" | Clang _ | Emscripten _ | Msvc _ -> "-Oz"

(* The options for the processor [cpu], a name of the compiler's own (x86-64-v3, native, znver4). MSVC knows
   levels of x86-64 only. Floats give the same results: -ffp-contract=off keeps a * b + c two operations. *)
let cpu_flags t =
  match (t.cpu, t.kind, t.profile) with
  | None, _, _ | _, _, Dev -> []
  | Some c, (Clang _ | Gcc _), Release -> [ "-march=" ^ c ]
  | Some "x86-64-v2", Msvc _, Release -> []
  | Some "x86-64-v3", Msvc _, Release -> [ "/arch:AVX2" ]
  | Some "x86-64-v4", Msvc _, Release -> [ "/arch:AVX512" ]
  | Some _, Msvc _, Release -> failwith "--cpu with MSVC takes x86-64-v2, x86-64-v3 or x86-64-v4 (or baseline)"
  | Some _, Emscripten _, Release -> failwith "--cpu is of machine code: WebAssembly has no processors to choose from"

(* --pgo (clang): the counts are of its LLVM IR, before link-time optimisation. A part of the program that the training
   run did not reach has none, which is no mistake to warn of *)
let pgo_flags t =
  match t.pgo with
  | No_profile -> []
  | Counting -> "-fprofile-generate" :: (if !Syntax.Threads.on then [ "-fprofile-update=atomic" ] else [])
  | Profile { counts; _ } -> [ "-fprofile-use=" ^ counts; "-Wno-profile-instr-unprofiled"; "-Wno-profile-instr-out-of-date"; "-Wno-backend-plugin" ]

(* ([engine]: a standard module that is one, Semantic.Stdmods.engines) *)
let opt_flags ?(engine = false) t =
  (* /MT: every object names the C runtime it is linked with, C's too *)
  (match t.kind with Msvc _ when t.static_cxx -> [ "/MT" ] | _ -> [])
  @ match (t.kind, t.profile) with
  | (Clang _ | Gcc _ | Emscripten _), Dev when engine -> [ "-O1" ]
  (* /Ob1: /Od alone ignores __forceinline, and the runtime's checks an error is located by
     (SNAKEHEAD_INLINE) must be inlined into the caller for the error to be reported at its line *)
  | Msvc _, Dev -> [ "/Od"; "/Ob1" ]
  | Msvc _, Release -> [ (if t.small then "/O1" else "/O2"); "/GL" ] @ cpu_flags t
  | (Clang _ | Gcc _ | Emscripten _), Dev -> [ "-O0" ]
  | (Clang _ | Gcc _ | Emscripten _), Release -> (optimise t :: cpu_flags t)
    (* (what the linker leaves out, or makes one, it does by the section) *)
    @ (if lto t then [ "-flto=thin" ] else match t.kind with (Clang _ | Gcc _) when not Sys.win32 -> [ "-ffunction-sections" ] | _ -> []) @ pgo_flags t

let obj_ext t = match t.kind with Clang _ | Gcc _ | Emscripten _ -> ".o" | Msvc _ -> ".obj"

let exe_ext t = match t.kind with Emscripten _ -> ".js" | Clang _ | Gcc _ | Msvc _ -> ".exe"

(* GCC builds the header form only: Snakehead's module build is written for clang's and MSVC's
   module flags (and GCC 13 crashed on the runtime module). *)
let modules_supported t = match t.kind with Gcc _ -> false | Clang _ | Msvc _ | Emscripten _ -> true

(* -- processes -------------------------------------------------------------------- *)

(* A signal that ends this process while it runs others: SIGTERM, SIGHUP and SIGINT, on POSIX.
   Sent to this process alone (kill, timeout), its default action would leave the processes this one
   started running, and their output files behind. [stoppable f] runs [f got], where [got ()] is
   the signal received so far, if any: the handler only records it (and calls [wake]), and the
   blocking call it interrupts returns with EINTR. [f] then ends what it started ([stop_child])
   and cleans up; once it has returned or raised, the signal is sent again with its previous
   action back, so that the process still ends by it. A signal that was ignored (nohup, a
   background job's SIGINT) stays so. On Windows nothing is done: a process ended by another gets
   no signal there, and a Ctrl+C reaches the whole console. *)
let stoppable ?(wake = fun () -> ()) f =
  if Sys.win32 then f (fun () -> None)
  else begin
    let got = ref None in
    let handle s = Unix.Signal_handle (fun _ -> (if Option.is_none !got then got := Some s); wake ()) in
    let previous = List.map (fun s ->
        let old = Unix.signal s (handle s) in
        (match old with Unix.Signal_ignore -> Unix.set_signal s old | _ -> ());
        (s, old)) [ Unix.sigterm; Unix.sighup; Unix.sigint ] in
    Fun.protect ~finally:(fun () ->
        List.iter (fun (s, old) -> Unix.set_signal s old) previous;
        Option.iter (fun s -> Unix.kill (Unix.getpid ()) s) !got)
      (fun () -> f (fun () -> !got))
  end

let stop_child pid = try Unix.kill pid Unix.sigterm with Unix.Unix_error _ -> ()

(* waitpid, begun again when a signal interrupts it; [interrupted] is called each time it does. *)
let rec waitpid ?(interrupted = fun () -> ()) pid =
  try Unix.waitpid [] pid with Unix.Unix_error (Unix.EINTR, _, _) -> interrupted (); waitpid ~interrupted pid

(* [program]: the built program, run by snakehead run: while it runs this process ignores SIGINT
   (on Windows the C runtime's SIGINT, which takes the console's Ctrl+C), so that a Ctrl+C at the
   terminal, which reaches both, leaves the program to raise KeyboardInterrupt, write its report
   and end, and snakehead run to report its status. A signal that ends this process ends the
   one it runs (stoppable). [quiet]: its output is printed only when it fails; [silent] too: not then
   either (a test whose failure is an answer). [output]: a quiet one's output goes here. *)
let run ?env ?(quiet = false) ?(silent = false) ?output ?(program = false) ?(stdout = Unix.stdout) prog args =
  let previous = if program then Some (Unix.signal Unix.sigint Unix.Signal_ignore) else None in
  Fun.protect ~finally:(fun () -> Option.iter (Unix.set_signal Unix.sigint) previous) @@ fun () ->
  stoppable @@ fun got ->
  let argv = Array.of_list (prog :: args) in
  let env = match env with Some e -> e | None -> Unix.environment () in
  let out_fd, err_fd =
    if quiet then
      let tmp = Filename.temp_file "snakehead" ".log" in
      let fd = Unix.openfile tmp [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o644 in
      (fd, Some (fd, tmp))
    else (stdout, None)
  in
  let pid = Unix.create_process_env prog argv env Unix.stdin out_fd (if quiet then out_fd else Unix.stderr) in
  let interrupted () = if got () <> None then stop_child pid in
  interrupted ();   (* (a signal that came before there was a process to end) *)
  let _, status = waitpid ~interrupted pid in
  (* a program SIGINT ended (an uncaught KeyboardInterrupt ends so, as CPython's): 128 + 2, as a shell says *)
  let code = match status with Unix.WEXITED c -> c | Unix.WSIGNALED s when s = Unix.sigint -> 130 | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 255 in
  (match err_fd with
   | Some (fd, tmp) ->
     Unix.close fd;
     if code <> 0 && got () = None && not silent then prerr_string (Syntax.Parse.read_file tmp);
     Option.iter (fun r -> r := Syntax.Parse.read_file tmp) output;
     Sys.remove tmp
   | None -> ());
  code

(* Windows starts no command longer than 32767 characters: the arguments of a longer one (the link of a program of hundreds of modules) are
   given in a file, which the compilers read (@FILE). SNAKEHEAD_RESPONSE_FILES=1: of each, for the tests. *)
let in_file prog args use =
  let length = List.fold_left (fun n a -> n + String.length a + 3) (String.length prog) args in
  if not (Sys.win32 && length > 30000 || Sys.getenv_opt "SNAKEHEAD_RESPONSE_FILES" = Some "1") then use args
  else begin
    (* (clang and GCC read a backslash as the next character's; cl, and clang-cl, only before a quotation mark) *)
    let cl = List.mem (String.lowercase_ascii (Filename.remove_extension (Filename.basename prog))) [ "cl"; "clang-cl"; "link"; "lld-link" ] in
    let quoted a =
      let b = Buffer.create (String.length a + 2) in
      Buffer.add_char b '"';
      String.iter (fun c -> if c = '"' || (c = '\\' && not cl) then Buffer.add_char b '\\'; Buffer.add_char b c) a;
      Buffer.add_char b '"';
      Buffer.contents b in
    let file = Filename.temp_file "snakehead" ".rsp" in
    let oc = open_out_bin file in
    output_string oc (String.concat "\n" (List.map quoted args) ^ "\n");
    close_out oc;
    Fun.protect ~finally:(fun () -> Sys.remove file) (fun () -> use [ "@" ^ file ])
  end

let run_exn ?env ?quiet prog args =
  let code = in_file prog args (fun args -> run ?env ?quiet prog args) in
  if code <> 0 then failwith (Printf.sprintf "%s failed (exit status %d)" (Filename.basename prog) code)

(* All that [fd] gives, which is then closed *)
let read_all fd =
  let b = Buffer.create 4096 and part = Bytes.create 4096 in
  let rec go () = match Unix.read fd part 0 4096 with
    | 0 -> ()
    | n -> Buffer.add_string b (Bytes.sub_string part 0 n); go ()
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> go () in
  go ();
  Unix.close fd;
  Buffer.contents b

(* What a program writes to its output ([errors]: to its errors, its output being dropped), and how it ended *)
let output_of ?(errors = false) prog args =
  let r, w = Unix.pipe () in
  let null = if errors then Some (Unix.openfile Filename.null [ Unix.O_RDWR ] 0) else None in
  let pid = try
      match null with
      | None -> Unix.create_process prog (Array.of_list (prog :: args)) Unix.stdin w Unix.stderr
      | Some null -> Unix.create_process prog (Array.of_list (prog :: args)) null null w
    with e -> Unix.close r; Unix.close w; Option.iter Unix.close null; raise e in
  Unix.close w;
  Option.iter Unix.close null;
  let text = read_all r in
  (text, snd (waitpid pid))

let capture prog args = fst (output_of prog args)

(* The first line that a program writes, where it ends well *)
let first_line prog args = match output_of prog args with
  | text, Unix.WEXITED 0 -> Some (String.trim (match String.index_opt text '\n' with Some i -> String.sub text 0 i | None -> text))
  | _ -> None

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

(* A name for a file written beside [path] and renamed over it: no two processes, and no two
   writes of one process, share one (the process id, and a random part for a recycled id). *)
let unique_tmp path = Printf.sprintf "%s.%d.%08x.tmp" path (Unix.getpid ()) (Unix.random_bits ())

(* Written beside and renamed, so that a reader (or a build that crashed halfway) sees the old
   file or the new one, never a part of it. Safe for processes writing one path at once (the
   shared cache's): each has a temporary of its own; where the rename is refused (Windows, when
   the target is open in another process, or a file system that will not replace it) and the
   target already holds this very text, the other process won and that is success. *)
let write_file_atomic path text =
  let tmp = unique_tmp path in
  write_file tmp text;
  try Sys.rename tmp path
  with Sys_error _ as e ->
    (try Sys.remove tmp with Sys_error _ -> ());
    let same = match In_channel.with_open_bin path In_channel.input_all with
      | t -> t = text
      | exception Sys_error _ -> false in
    if not same then raise e

(* [f] with the build directory [dir] locked (dir/snakehead.lock): two builds into the same directory
   (say, with and without --debug=none, which share it) run one after the other, so that neither
   compiles an object the other is writing or keys it. The lock goes with the process. A file
   system without locks (ENOLCK and the like) builds unlocked, and says so, since two builds
   into one directory are then not serialised. *)
let with_lock ?(quiet = false) dir f =
  let prerr_endline s = if not quiet then prerr_endline s in
  match Unix.openfile (Filename.concat dir "snakehead.lock") [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_CLOEXEC ] 0o644 with
  | exception Unix.Unix_error _ when quiet -> f ()
  | fd ->
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      (try Unix.lockf fd Unix.F_TLOCK 0 with
       | Unix.Unix_error ((Unix.EAGAIN | Unix.EACCES | Unix.EWOULDBLOCK), _, _) ->
         prerr_endline ("note: waiting for another build in " ^ dir);
         Unix.lockf fd Unix.F_LOCK 0
       | Unix.Unix_error ((Unix.ENOLCK | Unix.EINVAL | Unix.EOPNOTSUPP | Unix.ENOSYS), _, _) ->
         prerr_endline ("note: " ^ dir ^ " cannot be locked (its file system has no locks): builds into it at the same time are not serialised"));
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

let clang ?(exe = "clang++") ?(profile = Dev) ?(checks = false) ~debug () =
  let exe =
    if Filename.is_implicit exe then
      match find_on_path (try Sys.getenv "PATH" with Not_found -> "") (if Sys.win32 then exe ^ ".exe" else exe) with
      | Some p -> p
      | None -> failwith (exe ^ " not found on PATH")
    else exe
  in
  let first = match String.split_on_char '\n' (capture exe [ "--version" ]) with l :: _ -> l | [] -> "" in
  let major =
    let rec version i = match Syntax.Find.first "version " first i with
      | None -> "x"
      | Some i ->
        let from = i + 8 in
        let till = Syntax.Find.run Syntax.Find.digit first from in
        if till > from then String.sub first from (till - from) else version (i + 1) in
    version 0
  in
  (* the build directory's name: Windows and Linux (WSL) may share a checkout, and the runtime
     module built by one clang 18 is no use to the other *)
  { kind = Clang exe; name = "clang-" ^ major ^ (if Sys.win32 then "" else "-linux"); debug; checks = checks_of ~checks ~debug profile; profile;
    lld = find_lld ~windows_clang:true exe; static_cxx = false; small = false; separate_methods = false; cpu = None; pgo = No_profile; debug_lines = None }

(* g++ on PATH, or another (--cc gcc=PATH). Its version is the last word of the first line of
   `g++ --version` ("g++ (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0"). *)
let gcc ?(exe = "g++") ?(profile = Dev) ?(checks = false) ~debug () =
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
  { kind = Gcc exe; name = "gcc-" ^ major ^ (if Sys.win32 then "" else "-linux"); debug; checks = checks_of ~checks ~debug profile; profile;
    lld = find_lld ~windows_clang:false exe; static_cxx = false; small = false; separate_methods = false; cpu = None; pgo = No_profile; debug_lines = None }

(* em++ on PATH (after emsdk_env.sh), or in $EMSDK *)
let emscripten ?(profile = Dev) ?(checks = false) ~debug () =
  let path = try Sys.getenv "PATH" with Not_found -> "" in
  let exe = match find_on_path path "em++" with
    | Some p -> p
    | None -> (
      match Sys.getenv_opt "EMSDK" with
      | Some d when Sys.file_exists (Filename.concat d "upstream/emscripten/em++") -> Filename.concat d "upstream/emscripten/em++"
      (* Windows: emsdk's launcher, em++.exe *)
      | Some d when Sys.win32 && Sys.file_exists (Filename.concat d "upstream/emscripten/em++.exe") -> Filename.concat d "upstream/emscripten/em++.exe"
      | _ -> failwith "em++ not found: source emsdk_env.sh first") in
  { kind = Emscripten exe; name = "wasm"; debug; checks = checks_of ~checks ~debug profile; profile; lld = None; static_cxx = false; small = false; separate_methods = false; cpu = None; pgo = No_profile; debug_lines = None }

let vcvars () =
  let pf = try Sys.getenv "ProgramFiles(x86)" with Not_found -> "C:\\Program Files (x86)" in
  let vswhere = Filename.concat pf "Microsoft Visual Studio\\Installer\\vswhere.exe" in
  if not (Sys.file_exists vswhere) then None
  else
    let path = String.trim (capture vswhere [ "-latest"; "-property"; "installationPath" ]) in
    let bat = Filename.concat path "VC\\Auxiliary\\Build\\vcvars64.bat" in
    if Sys.file_exists bat then Some bat else None

let msvc ~build_dir ?(profile = Dev) ?(checks = false) ~debug () =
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
      (* (not in the build directory: cmd splits a path at a "=", which its name may have) *)
      let script = Filename.temp_file "snakehead_msvc_env" ".bat" in
      write_file script (Printf.sprintf "@call \"%s\" >nul 2>nul\r\n@set\r\n" bat);
      (* cmd reads a forward slash as the start of an option: give it a Windows path *)
      let abs = if Filename.is_relative script then Filename.concat (Sys.getcwd ()) script else script in
      let win = String.map (fun c -> if c = '/' then '\\' else c) abs in
      let out = Fun.protect ~finally:(fun () -> try Sys.remove script with Sys_error _ -> ()) (fun () -> capture "cmd" [ "/c"; win ]) in
      let lines = List.filter (fun l -> String.contains l '=')
          (List.map (fun l -> String.trim l) (String.split_on_char '\n' out)) in
      (* cache only an environment with a PATH: a failed capture is not kept; written beside
         and renamed, so a write that fails halfway leaves no cache *)
      if has_path lines then begin
        (try write_file_atomic cache (String.concat "\n" lines) with Sys_error _ -> ())
      end;
      lines
  in
  let env = Array.of_list (List.filter (fun l -> l <> "") env_lines) in
  let path = Array.fold_left (fun acc l ->
      match String.index_opt l '=' with
      | Some k when String.uppercase_ascii (String.sub l 0 k) = "PATH" -> String.sub l (k + 1) (String.length l - k - 1)
      | _ -> acc) "" env in
  match find_on_path path "cl.exe" with
  | Some cl -> { kind = Msvc { cl; env }; name = "msvc"; debug; checks = checks_of ~checks ~debug profile; profile; lld = None; static_cxx = false; small = false; separate_methods = false; cpu = None; pgo = No_profile; debug_lines = None }
  | None -> failwith "cl.exe not found after vcvars64.bat"

(* -- compiling and linking -------------------------------------------------------- *)

(* Compile one translation unit. [interface]: a module interface unit, whose
   BMI goes to [bmi]. *)
(* SNAKEHEAD_CLANG_FLAGS: more clang flags for compiling and linking, for testing (the escape
   analysis's AddressSanitizer run: SNAKEHEAD_CLANG_FLAGS="-fsanitize=address"). *)
(* [vm_flags]: what every unit of a program that holds the register VM is compiled with, its runtime too (Build) *)
let vm_flags : string list ref = ref []

(* The debug information of a unit, where --debug does not say (debug_lines). A release build with clang or GCC has -g1: the lines, and which call was
   expanded where, which is all that a fatal error's report and a profiler read; the types and variables
   of -g, of which an optimised build shows a debugger few, are a quarter of the time a release build
   takes. -g as Emscripten's em++ has no such level, and on Windows, whose report DbgHelp makes.
   Before SNAKEHEAD_CLANG_FLAGS, so that a -g there has the last word. *)
let debug_info t =
  if not t.debug then [] else
    match t.kind with
    | Clang _ when Sys.win32 -> [ (if t.debug_lines = Some true then "-g1" else "-g"); "-gcodeview" ]
    | Clang _ | Gcc _ when Option.value t.debug_lines ~default:(t.profile = Release) -> [ "-g1" ]
    | Emscripten _ when t.debug_lines = Some true -> [ "-gline-tables-only" ]
    | _ -> [ "-g" ]

let extra_clang_flags () =
  !vm_flags @
  match Sys.getenv_opt "SNAKEHEAD_CLANG_FLAGS" with
  | Some s -> List.filter (fun x -> x <> "") (String.split_on_char ' ' s)
  | None -> []

(* SNAKEHEAD_LINK_FLAGS: more flags for the link alone (the link's cache key names them, so a
   changed value links again: tests/cache_test.py). *)
let extra_link_flags () =
  match Sys.getenv_opt "SNAKEHEAD_LINK_FLAGS" with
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
   --cxx-modules=off), which reads no BMI and defines SNAKEHEAD_NO_MODULES, so that a hand-written main
   can include the generated headers instead of importing the modules. *)
(* --hash-seed, hash-seed in [build]: the seed of the hashes of strs and bytes, which a program else draws or reads from the
   environment (docs/design/core-tables.md) *)
let hash_seed : int option ref = ref None

(* --int (Syntax.Int_mode): every unit, the runtime's included, with SNAKEHEAD_INT_BITS *)
let int_mode_defines d =
  (if !Syntax.Int_mode.bigint then [] else [ d ^ "SNAKEHEAD_INT_BITS=" ^ string_of_int !Syntax.Int_mode.bits ])
  (* a program that imports threading, and --threads=racy (Syntax.Threads): the same *)
  @ (if !Syntax.Threads.on then [ d ^ "SNAKEHEAD_THREADS" ] else [])
  @ (if !Syntax.Threads.on && Syntax.Threads.unlocked () then [ d ^ "SNAKEHEAD_THREADS_RACY" ] else [])
  @ (if !Syntax.Threads.on && !Syntax.Threads.alone then [ d ^ "SNAKEHEAD_THREADS_ALONE" ] else [])
  @ (if !Syntax.Threads.on && !Syntax.Threads.host_keeps then [ d ^ "SNAKEHEAD_HOST_KEEPS" ] else [])
  @ (if !Syntax.Threads.on && !Syntax.Threads.host_enters then [ d ^ "SNAKEHEAD_HOST_ENTERS" ] else [])
  @ (match !hash_seed with Some n -> [ Printf.sprintf "%sSNAKEHEAD_HASH_SEED=%du" d n ] | None -> [])

(* The header a precompiled header is made from: MSVC finds the units' use of it by this name (/Yu) *)
let pch_header = "snakehead-pch.hpp"

(* MSVC's debug information. The header form's is in the objects (/Z7): a unit that uses a precompiled header must
   write to the PDB that the header's compile did, which units compiled at once cannot, and an object of the shared cache
   would name a PDB of another build directory. The module form keeps a PDB for each object (/Zi). *)
let msvc_debug t ~modules obj =
  if not t.debug then [] else if modules then [ "/Zi"; "/Fd" ^ Filename.remove_extension obj ^ ".pdb" ] else [ "/Z7" ]

(* The object MSVC makes with a precompiled header, which holds the header's debug information: every program that
   has a unit compiled with the header is linked with it *)
let pch_object t pch = match t.kind with Msvc _ -> Some (pch ^ ".obj") | Clang _ | Gcc _ | Emscripten _ -> None

let compile_steps t ~include_dir ?(extra_includes = []) ?(defines = []) ?deps ~bmi ?bmi_dirs ?(interface = false) ?(modules = true)
    ?(generated = false) ?(engine = false) ?(cflags = []) ?pch src obj =
  (* the generated C++ (not the runtime's, not a host's): no warning of a comparison the Python
     wrote whose C++ is a tautology (x == x of an object or an Enum value); before
     SNAKEHEAD_CLANG_FLAGS, which may turn it back on (the corpus test's -Werror). The nesting
     clang allows a fold: a function's frame (Roots) folds over its locals, of which one of
     dynamic code, or a module of many globals, may have more than the default, 256 *)
  let gen_flags = if not generated then [] else
      "-Wno-tautological-compare" :: (match t.kind with Clang _ | Emscripten _ -> [ "-fbracket-depth=65536" ] | Gcc _ | Msvc _ -> []) in
  let step ?env ?(quiet = false) prog args = { prog; args; env; quiet } in
  (* [bmi] is where a module interface's BMI is written; [bmi_dirs] are the directories the
     compiler looks for the BMIs it imports (default: [bmi]'s). A build's modules are in its
     build directory and the runtime's may be in the shared runtime cache (Build). *)
  let bmi_dirs = match bmi_dirs with Some l -> l | None -> [ bmi ] in
  let clang_modules () =
    if not modules then [ "-DSNAKEHEAD_NO_MODULES" ]
    else List.map (fun d -> "-fprebuilt-module-path=" ^ d) bmi_dirs
         @ (if interface && not (two_phase t ~interface ~modules) then [ "-fmodule-output=" ^ Option.get (bmi_file t ~bmi src) ] else []) in
  let includes = List.map (fun d -> "-I" ^ d) (include_dir :: extra_includes) @ List.map (fun d -> "-D" ^ d) defines @ cflags in
  (* the headers the unit read, written beside the object: clang's, gcc's and em++'s make rules
     (without the system headers), MSVC's JSON *)
  let dep_args = match (deps, t.kind) with
    | None, _ -> []
    | Some f, (Clang _ | Gcc _ | Emscripten _) -> [ "-MMD"; "-MF"; f ]
    | Some f, Msvc _ -> [ "/sourceDependencies"; f ] in
  match t.kind with
  | Clang exe ->
    (* -gcodeview: the PDB-style debug information DbgHelp reads on Windows; on Linux it would
       replace DWARF with nothing, and the error report would lose its line *)
    let debug = (if t.debug then no_tail_merge else []) @ check_define "-D" t @ int_mode_defines "-D" in
    let flags = clang_flags @ opt_flags ~engine t @ gen_flags @ debug_info t @ extra_clang_flags () @ debug @ clang_modules () in
    (* [pch]: the runtime's headers, precompiled (the header form's; Build.runtime_pch) *)
    let pch_args = match pch with Some p -> [ "-include-pch"; p ] | None -> [] in
    if two_phase t ~interface ~modules then
      let pcm = Option.get (bmi_file t ~bmi src) in
      (* the object from the BMI: no include directories (clang would warn they are unused) *)
      [ step exe (flags @ includes @ dep_args @ [ "--precompile"; src; "-o"; pcm ]);
        step exe (flags @ [ "-c"; pcm; "-o"; obj ]) ]
    else [ step exe (flags @ pch_args @ includes @ dep_args @ [ "-c"; src; "-o"; obj ]) ]
  | Gcc exe ->
    if modules then failwith "GCC builds only the header form (--cxx-modules=off)";
    let debug = (if t.debug then gcc_no_tail_merge else []) @ check_define "-D" t @ int_mode_defines "-D" in
    [ step exe (clang_flags @ opt_flags ~engine t @ gen_flags @ debug_info t @ extra_clang_flags () @ debug @ clang_modules () @ includes @ dep_args @ [ "-c"; src; "-o"; obj ]) ]
  | Emscripten exe ->
    (* -g: DWARF, which emsymbolizer reads to turn an error's wasm offset into a line *)
    let debug = (if t.debug then no_tail_merge else []) @ check_define "-D" t @ int_mode_defines "-D" in
    (* SNAKEHEAD_CLANG_FLAGS too: em++ is clang (the stress mode's defines, tests/corpus_test.py --stress) *)
    [ step exe (clang_flags @ opt_flags ~engine t @ gen_flags @ emscripten_flags @ debug_info t @ extra_clang_flags () @ debug @ clang_modules () @ includes @ dep_args @ [ "-c"; src; "-o"; obj ]) ]
  | Msvc { cl; env } ->
    let debug = msvc_debug t ~modules obj @ check_define "/D" t @ int_mode_defines "/D" in
    let modules =
      if not modules then [ "/DSNAKEHEAD_NO_MODULES" ]
      else List.map (fun d -> "/ifcSearchDir" ^ d) bmi_dirs
           @ (if interface then [ "/interface"; "/TP"; "/ifcOutput" ^ bmi ^ "\\" ] else []) in
    (* [pch]: its header is found beside it, after every other directory *)
    let pch_args, pch_dirs = match pch with
      | Some p -> [ "/Yu" ^ pch_header; "/FI" ^ pch_header; "/Fp" ^ p ], [ Filename.dirname p ]
      | None -> [], [] in
    [ step ~env ~quiet:true cl (msvc_flags @ opt_flags ~engine t @ debug @ modules @ pch_args @ List.map (fun d -> "/I" ^ d) (include_dir :: extra_includes @ pch_dirs)
                                @ List.map (fun d -> "/D" ^ d) defines @ cflags
                                @ dep_args @ [ "/c"; src; "/Fo" ^ obj ]) ]

(* Compile the runtime's headers [src] into the precompiled header [pch] (clang's -include-pch;
   the header form's default): the same flags, include directories and defines as a unit of the
   program's, so that the state precompiled is the one the units read. The headers it read, the
   system's too, are written to [pch].d. [base]: the precompiled header that this one goes on from (clang).
   -fpch-instantiate-templates: what the headers use of the templates is instantiated here once, and not at the end of
   each unit. [shown]: the commands are looked at, not run: nothing is written. *)
let pch_steps ?(shown = false) t ~include_dir ~extra_includes ~defines ?base src pch =
  let includes = List.map (fun d -> "-I" ^ d) (include_dir :: extra_includes) @ List.map (fun d -> "-D" ^ d) defines in
  match t.kind with
  | Clang exe ->
    let debug = (if t.debug then no_tail_merge else []) @ check_define "-D" t @ int_mode_defines "-D" in
    (* no -flto=thin: a precompiled header is no object to link, and clang 23 refuses it *)
    let opt = List.filter (fun f -> f <> "-flto=thin") (opt_flags t) in
    [ { prog = exe; args = clang_flags @ opt @ debug_info t @ extra_clang_flags () @ debug @ includes
                   (* what the headers themselves instantiate is made here, once, and not again by each unit *)
                   @ [ "-fpch-instantiate-templates" ]
                   @ (match base with Some b -> [ "-include-pch"; b; "-Wno-tautological-compare"; "-fbracket-depth=65536" ] | None -> [])
                   @ [ "-MD"; "-MF"; pch ^ ".d"; "-x"; "c++-header"; src; "-o"; pch ]; env = None; quiet = false } ]
  | Msvc { cl; env } ->
    (* the header alone, by /FI: the source beside it is a comment *)
    let source = Filename.remove_extension src ^ ".cpp" in
    if not shown then write_file source "// The unit that MSVC precompiles snakehead-pch.hpp in.\n";
    let debug = msvc_debug t ~modules:false pch @ check_define "/D" t @ int_mode_defines "/D" in
    [ { prog = cl; args = msvc_flags @ opt_flags t @ debug @ List.map (fun d -> "/D" ^ d) defines
                   @ [ "/Yc" ^ pch_header; "/FI" ^ pch_header; "/Fp" ^ pch ]
                   @ List.map (fun d -> "/I" ^ d) (include_dir :: extra_includes @ [ Filename.dirname src ])
                   @ [ "/sourceDependencies"; pch ^ ".d"; "/c"; source; "/Fo" ^ pch ^ ".obj" ]; env = Some env; quiet = true } ]
  | Gcc _ | Emscripten _ -> []

(* (stdlib/snakehead_system_build.py locks a file's buffer in a program with threads) *)
let threads_define d = if !Syntax.Threads.on then [ d ^ "SNAKEHEAD_THREADS" ] else []

(* The steps that compile a C translation unit [src] (snakehead.ffi's, Semantic.Ffi.c_unit) into
   [obj] as C11, with the profile's optimisation and debug information, [includes] and the
   headers it read written to [deps] (as compile_steps does). *)
let c_compile_steps ?(library = false) ?(defines = []) t ~includes ~deps src obj =
  (* [library]: of a C library's sources (Native): optimised in every profile, no debug information, no warnings *)
  let opt_flags t =
    if library && t.profile = Dev then
      List.filter_map (function "/Od" -> Some "/O2" | "-O0" -> Some "-O2" | "/Ob1" -> None | f -> Some f) (opt_flags t)
    else opt_flags t in
  let t' = if library then { t with debug = false } else t in
  let quiet_flags gnu msvc = if not library then [] else match t.kind with Msvc _ -> msvc | _ -> gnu in
  let t = t' in
  let step ?env ?(quiet = false) prog args = { prog; args; env; quiet } in
  match t.kind with
  | Clang exe | Gcc exe | Emscripten exe ->
    let debug = debug_info t in
    let em = match t.kind with Emscripten _ -> emscripten_flags | _ -> [] in
    [ step exe ([ "-x"; "c"; "-std=c11" ] @ (if library then [] else threads_define "-D") @ opt_flags t @ quiet_flags [ "-w" ] [] @ List.map (fun d -> "-D" ^ d) defines @ em @ debug @ List.map (fun d -> "-I" ^ d) includes
                @ [ "-MMD"; "-MF"; deps; "-c"; src; "-o"; obj ]) ]
  | Msvc { cl; env } ->
    let debug = if t.debug then [ "/Zi"; "/Fd" ^ Filename.remove_extension obj ^ ".pdb" ] else [] in
    [ step ~env ~quiet:true cl ([ "/nologo"; "/TC"; "/std:c11"; "/utf-8" ] @ (if library then [ "/w" ] else [ "/W3" ]) @ (if library then [] else threads_define "/D") @ opt_flags t @ List.map (fun d -> "/D" ^ d) defines @ debug
                                @ List.map (fun d -> "/I" ^ d) includes @ [ "/sourceDependencies"; deps; "/c"; src; "/Fo" ^ obj ]) ]

(* A C program of one file, compiled and linked in one go: Native's test for a library. *)
let c_program_step ?(trace = false) t ~cflags ~libs ~deps src exe =
  match t.kind with
  | Clang c | Gcc c | Emscripten c ->
    let linker = if t.lld <> None && wants_lld t then [ "-fuse-ld=lld" ] else [] in
    { prog = c; args = [ "-w"; "-x"; "c" ] @ cflags @ extra_clang_flags () @ [ "-MD"; "-MF"; deps; src; "-x"; "none" ] @ linker @ extra_link_flags () @ libs @ (if trace then [ "-Wl,-t" ] else []) @ [ "-o"; exe ];
      env = None; quiet = true }
  | Msvc { cl; env } ->
    { prog = cl; args = [ "/nologo"; "/w"; "/TC" ] @ cflags @ [ "/sourceDependencies"; deps; src; "/Fe" ^ exe; "/Fo" ^ exe ^ ".obj"; "/link" ] @ libs;
      env = Some env; quiet = true }

(* What -march=native stands for in [asked], which the compiler [driver] printed for -###: the processor and the
   instructions that its own compiler proper is given (clang's -cc1 line: -target-cpu, -target-feature,
   -tune-cpu; GCC's cc1plus: its -m options). None where no such line is there. *)
let native_cpu asked =
  let words line = List.filter_map (fun w ->
      let w = String.concat "" (String.split_on_char '"' w) in if w = "" then None else Some w) (String.split_on_char ' ' line) in
  let of_line ws =
    if List.mem "-cc1" ws then
      let rec go = function
        | ("-target-cpu" | "-target-feature" | "-tune-cpu" as o) :: v :: rest -> o :: v :: go rest
        | _ :: rest -> go rest
        | [] -> [] in
      go ws
    else match ws with
      | p :: rest when String.starts_with ~prefix:"cc1" (Filename.basename p) -> List.filter (String.starts_with ~prefix:"-m") rest
      | _ -> [] in
  match List.concat_map (fun l -> of_line (words l)) (String.split_on_char '\n' asked) with
  | [] -> None
  | cpu -> Some (String.concat " " cpu)

let native_cpus : (string, string) Hashtbl.t = Hashtbl.create 1

(* [driver] asked once in the process which processor this is (nothing is kept on disk: a cache, or a container,
   may be on another machine the next time). An answer that cannot be read is one that no other build shares. *)
let ask_native driver =
  match Hashtbl.find_opt native_cpus driver with
  | Some cpu -> cpu
  | None ->
    let said, _ = output_of ~errors:true driver [ "-march=native"; "-x"; "c++"; "-E"; Filename.null; "-###" ] in
    let cpu = match native_cpu said with
      | Some c -> c
      | None -> Printf.sprintf "unknown %d %.6f" (Unix.getpid ()) (Unix.gettimeofday ()) in
    Hashtbl.add native_cpus driver cpu;
    cpu

(* What a cache key holds beside the flags for --cpu native, whose flag is the same word on every machine: the
   processor it stands for. Nothing, and no process, for any other build. *)
let cpu_key t =
  match (t.cpu, t.kind, t.profile) with
  | Some "native", (Clang c | Gcc c), Release -> [ "native=" ^ ask_native c ]
  | _ -> []

(* What decides how [compile] compiles a unit, besides the unit and the include paths: an
   object built with other flags (another profile, link-time optimisation or not, debug
   information or not, the debug checks or not, SNAKEHEAD_CLANG_FLAGS) is not reused. *)
let flags_key t =
  let compiler = match t.kind with Clang c | Gcc c | Emscripten c -> c | Msvc { cl; _ } -> cl in
  String.concat " " ([ t.name; compiler; "debug=" ^ String.concat "," (debug_info t); "checks=" ^ string_of_bool t.checks; "int=" ^ (if !Syntax.Int_mode.bigint then "big" else string_of_int !Syntax.Int_mode.bits);
                       "hash_seed=" ^ (match !hash_seed with Some n -> string_of_int n | None -> "none");
                       "threads=" ^ (if not !Syntax.Threads.on then "none" else if !Syntax.Threads.alone then "alone" else if !Syntax.Threads.racy then "racy" else "atomic") ^ (if !Syntax.Threads.on && !Syntax.Threads.host_keeps then ",host_keeps" else "") ^ (if !Syntax.Threads.on && !Syntax.Threads.host_enters then ",host_enters" else ""); profile_name t.profile;
                       "lto=" ^ string_of_bool (lto t) ] @ opt_flags t @ cpu_key t @ extra_clang_flags ())

(* The files a dependency file written by [compile ~deps] names (not the system headers: MSVC's
   lists them, those under its INCLUDE are left out, but with [system]). *)
let read_deps ?(system = false) t path =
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
      (match Syntax.Find.first "\"Includes\"" text 0 with
       | None -> []
       | Some start ->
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
         List.filter (fun f -> system || not (List.exists (fun d -> String.starts_with ~prefix:d (norm f)) sys_dirs)) (List.rev !out))
    | Clang _ | Gcc _ | Emscripten _ ->
      (* "obj.o: a.cpp b.hpp <backslash><newline> c.hpp": the target dropped, the words split on
         white space, a space escaped by a backslash kept, a line continuation a space *)
      let after = match Syntax.Find.first ": " text 0 with
        | Some k -> String.sub text (k + 2) (String.length text - k - 2)
        | None -> "" in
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

(* [libraries]: the project's (libraries in [host] of snakehead.toml), after the objects: files, or names for the
   linker (a name of a system library is passed as written: -lm, ws2_32.lib). *)
(* The link of the [lld] found (-fuse-ld=lld), or a one-line note and the platform's linker. With
   ThinLTO the code is generated in the link: it gets the optimisation level and, with debug
   information, no_tail_merge, given to lld itself (clang's driver does not pass -mllvm on to
   lld-link). *)
(* The symbols an ar archive at [path] defines, from its symbol table (the System V / GNU form
   of ELF archives: a first member "/" or "/SYM64/", a count, the members' offsets and the names);
   none for any other file. *)
let archive_symbols path =
  match In_channel.with_open_bin path In_channel.input_all with
  | exception Sys_error _ -> []
  | data ->
    let n = String.length data in
    if n < 68 || String.sub data 0 8 <> "!<arch>\n" then []
    else
      let name = String.trim (String.sub data 8 16) in
      let size = try int_of_string (String.trim (String.sub data 56 10)) with _ -> 0 in
      let body = 68 in
      let word w at =
        let rec go i acc = if i = w then acc else go (i + 1) ((acc lsl 8) lor Char.code data.[at + i]) in
        go 0 0 in
      let w = match name with "/" -> 4 | "/SYM64/" -> 8 | _ -> 0 in
      if w = 0 || body + size > n || size < w then []
      else
        let count = word w body in
        let names_at = body + w + (count * w) in
        let stop = body + size in
        let rec names at k acc =
          if k = 0 || at >= stop then List.rev acc
          else
            let e = try String.index_from data at '\000' with Not_found -> stop in
            names (e + 1) (k - 1) (String.sub data at (e - at) :: acc) in
        if names_at > stop then [] else names names_at count []

(* Whether this is an ELF system: Unix, not macOS (Mach-O). *)
let elf = lazy (not Sys.win32 && String.trim (try capture "uname" [ "-s" ] with _ -> "") <> "Darwin")

(* [t] with a release build for size (--size=small, opt-level = "s" in [profile.release]). *)
let with_small t = { t with small = true }

(* [t] whose release build keeps methods out of the headers (--separate-methods, separate-methods = true in [profile.release]). *)
let with_separate_methods t = { t with separate_methods = true }

(* [t] with release builds for the processor [cpu] (--cpu, cpu in [profile.release]); "baseline": for any *)
let valid_cpu c = c <> "" && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' | '.' | '+' -> true | _ -> false) c
let with_cpu cpu t = { t with cpu = (if cpu = "baseline" then None else Some cpu) }

(* An executable's manifest, which MSVC's linker embeds: written beside it (write_manifest) *)
let manifest_file exe = Filename.remove_extension exe ^ ".manifest"

(* [t] with the C++ standard library in the program (--static-cxx, static-cxx = true in [build]). *)
let with_static_cxx t =
  (match t.kind with
   | (Clang _ | Gcc _) when not Sys.win32 && not (Lazy.force elf) ->
     failwith "--static-cxx (static-cxx = true in [build] of the project file): macOS has no static C++ standard library to link: \
               its libc++ is a part of the system, on every Mac a program runs on"
   | _ -> ());
  { t with static_cxx = true }

(* The link's flags for it: libstdc++ (libc++ with -stdlib=libc++) and the compiler's support
   library. Clang on Windows links the static C runtime by default, em++ has no other. *)
let static_cxx_flags t =
  match t.kind with
  | (Clang _ | Gcc _) when t.static_cxx && not (Sys.win32 && (match t.kind with Clang _ -> true | _ -> false)) ->
    [ "-static-libstdc++"; "-static-libgcc" ]
  | _ -> []

(* [undefined]: symbols the link pulls from the static archives among [libraries] (-u), as if an
   object referenced them strongly: each one an archive defines (archive_symbols), since -u of a
   symbol nothing defines is a link error with lld. snakehead.ffi's looked-up functions
   (Ffi.c_unit) are weak references, which GNU ld and lld never resolve from an archive member
   alone. ELF only: Windows' /alternatename pulls the member from a .lib already. *)
type output = Program | Exporting | Library of string  (** a program; one whose names a library that it opens finds; a library, and the file of its version script *)

let link_command ?(note = false) ?cache ?(as_needed = []) ?(output = Program) t ~libraries ~undefined objs exe =
  let debug = if t.debug then [ "-g" ] else [] in
  match t.kind with
  | Clang c | Gcc c ->
    let linker = match t.lld with
      | _ when not (wants_lld t) -> [ "-Wl,/INCREMENTAL" ]
      | Some _ -> [ "-fuse-ld=lld" ]
      | None ->
        let lld = if Sys.win32 && (match t.kind with Clang _ -> true | _ -> false) then "lld-link" else "ld.lld" in
        if note then
          prerr_endline ("note: " ^ lld ^ " not found: linking with the platform's linker"
                         ^ (if t.profile = Release && (match t.kind with Clang _ -> true | _ -> false)
                            then ", without link-time optimisation" else ""));
        [] in
    let no_tail_merge_lld = if Sys.win32 then "-Wl,/mllvm:-enable-tail-merge=false" else "-Wl,-mllvm,-enable-tail-merge=false" in
    (* ThinLTO's cache, in the shared cache ([cache]; beside the executable without one): a link
       generates code again only for the modules whose bitcode or imports changed, not for the
       runtime. lld names an entry by everything it is made from, writes it beside and renames it, and
       prunes the directory itself, at most every 20 minutes: what no link has used for 14 days, then
       the oldest past 1 GB *)
    let beside = Filename.concat (Filename.dirname exe) "thinlto-cache" in
    let cache = match cache with Some c -> c | None -> beside in
    (* (lld-link reads its arguments in the system's code page and takes them for UTF-8: a directory whose name has a letter that is
       not ASCII, as the user's own may, is another to it, and the cache's pruning then ends it. So the cache is beside the executable,
       whose path is usually relative, or there is none) *)
    let readable p = not Sys.win32 || String.for_all (fun c -> Char.code c < 128) p in
    let cache = if readable cache then Some cache else if readable beside then Some beside else None in
    let policy = "prune_interval=20m:prune_after=336h:cache_size_bytes=1g" in
    let lto_cache = match cache with
      | None -> []
      | Some cache when Sys.win32 -> [ "-Wl,/lldltocache:" ^ cache; "-Wl,/lldltocachepolicy:" ^ policy ]
      | Some cache -> [ "-Wl,--thinlto-cache-dir=" ^ cache; "-Wl,--thinlto-cache-policy=" ^ policy ] in
    (* (LLVM's check of its own work, a twentieth of the time) *)
    let no_verify = if Sys.win32 || not (Lazy.force elf) then [] else [ "-Wl,--disable-verify" ] in
    let lto_args = if lto t then [ "-flto=thin"; "-O3" ] @ no_verify @ lto_cache @ (if t.debug then [ no_tail_merge_lld ] else []) else [] in
    let pulls =
      if undefined = [] || not (Lazy.force elf) then []
      else
        let defined = List.concat_map archive_symbols (List.filter Sys.file_exists libraries) in
        List.filter_map (fun f -> if List.mem f defined then Some ("-Wl,-u," ^ f) else None) undefined in
    (* [as_needed]: the shared libraries that snakehead.ffi opens (whether each is a file, which the build
       copies next to the executable, or a name): the program is linked with one only if a C translation
       unit refers to a function of it (not weakly, as the slots do). A name the compiler does not find is
       left out: such a reference is then a link error that names the function. ELF only. *)
    let shared =
      if as_needed = [] || not (Lazy.force elf) then []
      else
        let one (beside, path) =
          if beside then [ "-L" ^ Filename.dirname path; "-l:" ^ Filename.basename path ]
          else
            let found = String.trim (try capture c [ "-print-file-name=" ^ path ] with _ -> path) in
            if Filename.is_relative found || not (Sys.file_exists found) then [] else [ found ] in
        match List.concat_map one as_needed with
        | [] -> []
        | ls -> (if List.exists fst as_needed then [ "-Wl,-rpath,$ORIGIN" ] else []) @ ("-Wl,--push-state,--as-needed" :: ls) @ [ "-Wl,--pop-state" ] in
    (* A release build without debug information is for its size too (docs/usage.md): the linker leaves
       out what nothing refers to, and the symbol table, which only a debugger or a profiler reads (the
       runtime finds its frames without it). A build with debug information keeps both. A section that
       code finds by __start_NAME and __stop_NAME alone, as a host library's registry may, is kept:
       lld drops it by default. Functions of the same code are one where nothing takes their address (safe: all would
       make `f is g` true of two functions with one body). ELF only *)
    let relocs = match t.pgo with Profile { relocs; _ } -> relocs | No_profile | Counting -> false in
    let trim =
      if t.debug || t.profile <> Release || not (Lazy.force elf) then []
      else (if t.lld <> None && wants_lld t then [ "-Wl,--gc-sections"; "-Wl,-z,nostart-stop-gc"; "-Wl,--icf=safe" ] else []) @ (if relocs then [] else [ "-Wl,-s" ]) in
    let trim = trim @ if relocs then [ "-Wl,--emit-relocs" ] else [] in
    (* the fault report's DbgHelp calls and the hashes' random secret on Windows: the runtime's sources carry
       #pragma comment(lib, "dbghelp.lib") and bcrypt's, which MinGW's GCC does not read *)
    let platform_libs = match t.kind with Gcc _ when Sys.win32 -> [ "-ldbghelp"; "-lbcrypt" ] | _ -> [] in
    let kind = match output with Program -> [] | Exporting -> [ "-rdynamic" ] | Library script -> [ "-shared"; "-Wl,--version-script=" ^ script ] in
    (c, None, true, extra_clang_flags () @ kind @ debug @ linker @ static_cxx_flags t @ stack_link_flags t @ lto_args @ (if t.pgo = Counting then [ "-fprofile-generate" ] else []) @ trim @ pulls @ extra_link_flags () @ objs @ libraries @ shared @ platform_libs @ [ "-o"; exe ])
  | Emscripten e ->
    (* release: from -O2 emcc's link optimises the WebAssembly too (Binaryen's wasm-opt), and
       rewrites the DWARF as it goes, losing where inlined functions start and end: a traceback
       then named a function twice, or the first line of a frame's region (rep_tb_reread,
       rep_close_at_exit). With debug information the link stops at -O1, which leaves the
       compiler's code (-O2) and its DWARF as they are *)
    let opt = if t.profile <> Release then [] else if t.debug then [ "-O1" ] else [ optimise t ] in
    (e, None, true, emscripten_link @ debug @ opt @ extra_link_flags () @ objs @ libraries @ [ "-o"; exe ])
  | Msvc { cl; env } ->
    (* link.exe: incremental in dev, link-time code generation of the /GL objects in release *)
    let link_opts = (match t.profile with Dev -> [ "/INCREMENTAL" ] | Release -> [ "/LTCG" ]) @ (if t.debug then [ "/DEBUG" ] else [])
                    @ stack_link_flags t
                    (* the manifest that python.exe has too: paths past 260 characters where the system's setting
                       allows them (docs/design/files.md, 2) *)
                    @ [ "/MANIFEST:EMBED"; "/MANIFESTINPUT:" ^ manifest_file exe ] in
    (cl, Some env, false, [ "/nologo" ] @ objs @ libraries @ [ "/Fe" ^ exe; "/link" ] @ link_opts @ extra_link_flags ())

(* What --pgo needs of clang beside the compiler: llvm-profdata, of its own version, and the library that writes the
   counts, which Debian and Ubuntu have in a package of its own. [dir]: where a program may be made to see. *)
let clang_version t = match String.split_on_char '-' t.name with _ :: v :: _ -> v | _ -> ""

(* A tool of LLVM's: beside [exe], a clang, or on PATH, of its version or any *)
let llvm_tool t exe name =
  let suffix = if Sys.win32 then ".exe" else "" in
  let beside = List.map (fun d -> Filename.concat (Filename.dirname d) (name ^ suffix))
      [ (try Unix.realpath exe with Unix.Unix_error _ -> exe); exe ] in
  let path = try Sys.getenv "PATH" with Not_found -> "" in
  match List.find_opt Sys.file_exists beside with
  | Some f -> Some f
  | None ->
    match List.find_map (find_on_path path) [ name ^ "-" ^ clang_version t ^ suffix; name ^ suffix ] with
    | Some f -> Some f
    | None ->
      let f = String.trim (try capture exe [ "-print-prog-name=" ^ name ] with _ -> "") in
      if f <> "" && Sys.file_exists f then Some f else None

let profdata t ~dir =
  match t.kind with
  | Clang exe when t.profile = Release ->
    let version = clang_version t in
    let tool = match llvm_tool t exe "llvm-profdata" with
      | Some f -> f
      | None -> failwith "--pgo needs llvm-profdata, a tool of LLVM's, beside clang++ or on PATH (Debian, Ubuntu: the package llvm)" in
    mkdir_p dir;
    let src = Filename.concat dir "counts.c" in
    write_file src "int main(void) { return 0; }\n";
    if run ~quiet:true ~silent:true exe ([ "-fprofile-generate"; "-x"; "c"; src; "-o"; Filename.concat dir "counts" ]) <> 0 then
      failwith (Printf.sprintf "--pgo needs clang's library that counts (Debian, Ubuntu: the package libclang-rt-%s-dev)" version);
    tool
  | Clang _ -> failwith "--pgo makes a release build: not with --dev"
  | Gcc _ | Msvc _ | Emscripten _ -> failwith "--pgo is built with clang only (--cc clang)"

(* What --bolt needs: llvm-bolt and the program that joins its counts. Linux alone: BOLT reads no other system's
   executables so far. *)
type bolt = { bolt : string; merge : string }
let bolt t =
  match t.kind with
  | Clang exe ->
    if not (Lazy.force elf) then failwith "--bolt is for Linux: LLVM's BOLT reads no other system's executables";
    let find name = match llvm_tool t exe name with
      | Some f -> f
      | None -> failwith (Printf.sprintf "--bolt needs %s, a tool of LLVM's, beside clang++ or on PATH (Debian, Ubuntu: the package bolt-%s)" name (clang_version t)) in
    { bolt = find "llvm-bolt"; merge = find "merge-fdata" }
  | Gcc _ | Msvc _ | Emscripten _ -> failwith "--bolt is built with clang only (--cc clang)"

(* [exe], linked with its relocations, laid out again by what a run of it does ([train]: runs the executable that it is
   given), which takes its place: the blocks that run often one after the other and the functions that call each other near,
   what never runs apart. [dir]: where the counts go. *)
let lay_out t (b : bolt) ~dir ~train exe =
  let at = Filename.concat dir in
  let counts () = List.filter (fun f -> String.starts_with ~prefix:"layout." f) (Array.to_list (Sys.readdir dir)) |> List.map at in
  List.iter Sys.remove (counts ());
  let counting = at (Filename.basename exe) in
  (* (a file for each process, where the program starts others) *)
  run_exn ~quiet:true b.bolt [ exe; "-instrument"; "-o"; counting; "--instrumentation-file=" ^ at "layout"; "--instrumentation-file-append-pid" ];
  train counting;
  Sys.remove counting;
  (match counts () with
   | [] -> failwith "--bolt: the training run left no counts: the program must end by itself, not by os._exit() or a signal"
   | files ->
     let merged = at "layout.merged" in
     (* (it writes what it joined to its standard output) *)
     let fd = Unix.openfile merged [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o644 in
     let n = Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> run ~stdout:fd b.merge files) in
     if n <> 0 then failwith (Printf.sprintf "%s failed (%d)" (Filename.basename b.merge) n);
     let made = exe ^ ".laid" in
     (* (a build without debug information has no symbols: BOLT leaves them out, as strip after it makes a file that does not run) *)
     run_exn ~quiet:true b.bolt ([ exe; "-o"; made; "-data=" ^ merged; "-reorder-blocks=ext-tsp"; "-reorder-functions=hfsort+"; "-split-functions"; "-split-all-cold"; "-icf=1" ]
                     @ if t.debug then [ "-update-debug-sections" ] else [ "-remove-symtab" ]);
     Sys.rename made exe)

let write_manifest exe =
  let text = {|<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings xmlns:ws2="http://schemas.microsoft.com/SMI/2016/WindowsSettings">
      <ws2:longPathAware>true</ws2:longPathAware>
    </windowsSettings>
  </application>
</assembly>
|} in
  Out_channel.with_open_bin (manifest_file exe) (fun oc -> output_string oc text)

let link ?cache ?output t ?(libraries = []) ?(undefined = []) ?(as_needed = []) objs exe =
  (match t.kind with Msvc _ -> write_manifest exe | _ -> ());
  let prog, env, loud, args = link_command ~note:true ?cache ?output ~as_needed t ~libraries ~undefined objs exe in
  run_exn ?env ~quiet:(not loud) prog args

(* What decides how [link] links, besides the objects' own keys and the libraries' contents: the
   whole command line (every flag, the libraries as named, the symbols pulled) and the identity
   of the linker driver and the toolchain, so that a changed link flag (here, or a new Snakehead's)
   links again. The objects and the executable stand for themselves, not by path. *)
let link_flags_key ?as_needed ?output t ~libraries ~undefined =
  let prog, _, _, args = link_command ?as_needed ?output t ~libraries ~undefined [ "<objects>" ] "<exe>" in
  String.concat "\n" ([ "link"; t.name; prog; String.concat " " args ] @ cpu_key t)

(* A runtime module whose entities are attached to the global module (snakehead.cppm, with
   clang 19 and 20): a host header that includes the runtime's headers declares the same entities
   again, which the compiler merges, so such a host builds in the module form. Clang 18 fails
   to merge a class with inline virtual members (measured), clang 21 with
   libstdc++ 15 the standard headers' functions (measured), and MSVC is not measured. *)
let runtime_global (t : t) =
  match t.kind with
  | Clang _ -> (
    match String.split_on_char '-' t.name with
    | _ :: v :: _ -> (match int_of_string_opt v with Some m -> m = 19 || m = 20 | None -> false)
    | _ -> false)
  | _ -> false

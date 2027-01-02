(* SPDX-License-Identifier: MIT *)
(* The C libraries of standard modules (zlib, ...; docs/design/native-libs.md): the one table of them,
   and where a build takes one from: the system's, found by compiling and linking a small program
   with the build's toolchain, or sources of a pinned version, fetched, checked and compiled here.
   A program that imports none of the modules never comes here. *)

module Unix = Host_unix

(* The library's own sources. With no [urls] they are in the repository: runtime/native/[top] (and its
   include/), of the library's revision [version]. *)
type sources = {
  version : string;
  archive : string;  (** the archive's file name, as SNAKEHEAD_NATIVE_SOURCES has it *)
  urls : string list;  (** where it is fetched from, tried in order *)
  sha256 : string;
  top : string;  (** the directory in the archive *)
  files : string list;  (** its C files *)
  includes : string list;  (** the directories of its headers *)
  defines : string list;
}

type t = {
  name : string;  (** the binding's: runtime/native/NAME.cpp, runtime/modules/snakehead_NAME.cpp *)
  modules : string list;  (** the standard modules that need it *)
  header : string;
  test : string;  (** a C program that links only with the library *)
  pkg : string;  (** pkg-config's name for it *)
  link : string;  (** the library as -l names it; on Windows as LINK.lib *)
  windows : string;
  port : string list;  (** Emscripten's flags for its port of it *)
  sources : sources;
  install : string;  (** how to install it, for the error *)
}

let none = { version = ""; archive = ""; urls = []; sha256 = ""; top = ""; files = []; includes = []; defines = [] }

let libraries = [
  { name = "zlib"; modules = [ "zlib" ]; header = "zlib.h";
    test = "#include <zlib.h>\nint main(void) { return zlibVersion()[0] == 0; }\n";
    pkg = "zlib"; link = "z"; windows = "zlib"; port = [ "-sUSE_ZLIB=1" ];
    sources = { version = "1.3.2"; archive = "zlib-1.3.2.tar.gz";
                urls = [ "https://github.com/madler/zlib/releases/download/v1.3.2/zlib-1.3.2.tar.gz";
                         "https://zlib.net/fossils/zlib-1.3.2.tar.gz" ];
                sha256 = "bb329a0a2cd0274d05519d61c667c062e06990d72e125ee2dfa8de64f0119d16"; top = "zlib-1.3.2";
                files = [ "adler32.c"; "crc32.c"; "deflate.c"; "inffast.c"; "inflate.c"; "inftrees.c"; "trees.c"; "zutil.c" ];
                includes = [ "" ];
                defines = [] };
    install = "Debian, Ubuntu: apt install zlib1g-dev; Fedora: dnf install zlib-devel" };
  (* (its sources: the archive CPython's builds take, SQLite's own amalgamation) *)
  { name = "sqlite3"; modules = [ "sqlite3" ]; header = "sqlite3.h";
    test = "#include <sqlite3.h>\nint main(void) { return sqlite3_libversion()[0] == 0; }\n";
    pkg = "sqlite3"; link = "sqlite3"; windows = "sqlite3"; port = [];   (* (Emscripten's is 3.39, of 2022) *)
    sources = { version = "3.53.4"; archive = "sqlite-3.53.4.0.tar.gz";
                urls = [ "https://github.com/python/cpython-source-deps/archive/refs/tags/sqlite-3.53.4.0.tar.gz" ];
                sha256 = "acc27a72ca7745781bb902269370303e778736a090585cc13acd2ea9ab785666"; top = "cpython-source-deps-sqlite-3.53.4.0";
                files = [ "sqlite3.c" ];
                includes = [ "" ];
                (* CPython's Windows build's; no load_extension *)
                defines = [ "SQLITE_ENABLE_MATH_FUNCTIONS"; "SQLITE_ENABLE_FTS4"; "SQLITE_ENABLE_FTS5"; "SQLITE_ENABLE_RTREE";
                            "SQLITE_THREADSAFE=1"; "SQLITE_OMIT_LOAD_EXTENSION" ] };
    install = "Debian, Ubuntu: apt install libsqlite3-dev; Fedora: dnf install sqlite-devel" };
  { name = "bz2"; modules = [ "bz2"; "_bz2" ]; header = "bzlib.h";
    test = "#include <bzlib.h>\nint main(void) { return BZ2_bzlibVersion()[0] == 0; }\n";
    pkg = "bzip2"; link = "bz2"; windows = "bz2"; port = [ "-sUSE_BZIP2=1" ];
    sources = { version = "1.0.8"; archive = "bzip2-1.0.8.tar.gz";
                urls = [ "https://github.com/python/cpython-source-deps/archive/refs/tags/bzip2-1.0.8.tar.gz" ];
                sha256 = "ab8d1b0cc087c20d4c32c0e4fcf7d0c733a95da12cedc6d63b3f0a9af07427e2"; top = "cpython-source-deps-bzip2-1.0.8";
                files = [ "blocksort.c"; "bzlib.c"; "compress.c"; "crctable.c"; "decompress.c"; "huffman.c"; "randtable.c" ];
                includes = [ "" ];
                defines = [ "_POSIX_C_SOURCE=200809L" ] };
    install = "Debian, Ubuntu: apt install libbz2-dev; Fedora: dnf install bzip2-devel" };
  (* (its command-line tools and its threads left out, and what only they need. The defines: what its configure
     finds, for a processor whose lowest byte is first, without the instructions some have) *)
  { name = "lzma"; modules = [ "lzma"; "_lzma" ]; header = "lzma.h";
    test = "#include <lzma.h>\nint main(void) { return lzma_version_number() == 0; }\n";
    pkg = "liblzma"; link = "lzma"; windows = "lzma"; port = [];
    sources = { version = "5.8.5"; archive = "xz-5.8.5.tar.gz";
                urls = [ "https://github.com/python/cpython-source-deps/archive/refs/tags/xz-5.8.5.tar.gz" ];
                sha256 = "e8fa0d70a851824e002015729992667313b469a24b4817f5bf900a5970fed901"; top = "cpython-source-deps-xz-5.8.5";
                files = List.map (fun f -> "src/liblzma/check/" ^ f ^ ".c")
                              [ "check"; "crc32_fast"; "crc64_fast"; "sha256" ]
                          @ List.map (fun f -> "src/liblzma/common/" ^ f ^ ".c")
                              [ "alone_decoder"; "alone_encoder"; "auto_decoder"; "block_decoder"; "block_encoder";
                                "block_header_decoder"; "block_header_encoder"; "block_util"; "common"; "easy_encoder"; "easy_preset";
                                "filter_common"; "filter_decoder"; "filter_encoder"; "filter_flags_decoder"; "filter_flags_encoder";
                                "index"; "index_encoder"; "index_hash"; "stream_decoder"; "stream_encoder"; "stream_flags_common";
                                "stream_flags_decoder"; "stream_flags_encoder"; "vli_decoder"; "vli_encoder"; "vli_size" ]
                          @ List.map (fun f -> "src/liblzma/delta/" ^ f ^ ".c")
                              [ "delta_common"; "delta_decoder"; "delta_encoder" ]
                          @ List.map (fun f -> "src/liblzma/lz/" ^ f ^ ".c")
                              [ "lz_decoder"; "lz_encoder"; "lz_encoder_mf" ]
                          @ List.map (fun f -> "src/liblzma/lzma/" ^ f ^ ".c")
                              [ "fastpos_table"; "lzma2_decoder"; "lzma2_encoder"; "lzma_decoder"; "lzma_encoder";
                                "lzma_encoder_optimum_fast"; "lzma_encoder_optimum_normal"; "lzma_encoder_presets" ]
                          @ List.map (fun f -> "src/liblzma/rangecoder/" ^ f ^ ".c")
                              [ "price_table" ]
                          @ List.map (fun f -> "src/liblzma/simple/" ^ f ^ ".c")
                              [ "arm"; "arm64"; "armthumb"; "ia64"; "powerpc"; "riscv"; "simple_coder"; "simple_decoder";
                                "simple_encoder"; "sparc"; "x86" ];
                includes = List.map (fun d -> "src/" ^ d)
                    [ "liblzma/api"; "common"; "liblzma/common"; "liblzma/check"; "liblzma/lz"; "liblzma/lzma"; "liblzma/rangecoder";
                      "liblzma/delta"; "liblzma/simple" ];
                defines = [ "_POSIX_C_SOURCE=200809L"; "HAVE_STDBOOL_H"; "HAVE_STDINT_H"; "HAVE_INTTYPES_H"; "HAVE__BOOL"; "HAVE_VISIBILITY=0"; "TUKLIB_SYMBOL_PREFIX=lzma_";
                            "LZMA_API_STATIC"; "HAVE_CHECK_CRC32"; "HAVE_CHECK_CRC64"; "HAVE_CHECK_SHA256"; "HAVE_ENCODERS"; "HAVE_DECODERS";
                            "HAVE_MF_HC3"; "HAVE_MF_HC4"; "HAVE_MF_BT2"; "HAVE_MF_BT3"; "HAVE_MF_BT4" ]
                          @ List.concat_map (fun f -> [ "HAVE_ENCODER_" ^ f; "HAVE_DECODER_" ^ f ])
                              [ "LZMA1"; "LZMA2"; "DELTA"; "X86"; "POWERPC"; "IA64"; "ARM"; "ARMTHUMB"; "ARM64"; "RISCV"; "SPARC" ] };
    install = "Debian, Ubuntu: apt install liblzma-dev; Fedora: dnf install xz-devel" };
  (* (one thread a stream; no assembly) *)
  { name = "zstd"; modules = [ "compression.zstd"; "_zstd" ]; header = "zstd.h";
    test = "#include <zdict.h>\n#include <zstd.h>\nint main(void) { return ZSTD_versionString()[0] == 0 || ZDICT_isError(0); }\n";
    pkg = "libzstd"; link = "zstd"; windows = "zstd"; port = [];
    sources = { version = "1.6.0"; archive = "zstd-1.6.0.tar.gz";
                urls = [ "https://github.com/python/cpython-source-deps/archive/refs/tags/zstd-1.6.0.tar.gz" ];
                sha256 = "eb34eed79af88b8dd7c07481d55192520b9545f865416c31c828b96b01d335d3"; top = "cpython-source-deps-zstd-1.6.0";
                files = List.map (fun f -> "lib/" ^ f ^ ".c")
                    [ "common/debug"; "common/entropy_common"; "common/error_private"; "common/fse_decompress"; "common/pool"; "common/threading";
                      "common/xxhash"; "common/zstd_common"; "compress/fse_compress"; "compress/hist"; "compress/huf_compress";
                      "compress/zstd_compress"; "compress/zstd_compress_literals"; "compress/zstd_compress_sequences";
                      "compress/zstd_compress_superblock"; "compress/zstd_double_fast"; "compress/zstd_fast"; "compress/zstd_lazy";
                      "compress/zstd_ldm"; "compress/zstd_opt"; "compress/zstd_preSplit"; "compress/zstdmt_compress";
                      "decompress/huf_decompress"; "decompress/zstd_ddict"; "decompress/zstd_decompress"; "decompress/zstd_decompress_block";
                      "dictBuilder/cover"; "dictBuilder/divsufsort"; "dictBuilder/fastcover"; "dictBuilder/zdict" ];
                includes = [ "lib" ];
                defines = [ "ZSTD_DISABLE_ASM=1"; "_POSIX_C_SOURCE=200809L" ] };
    install = "Debian, Ubuntu: apt install libzstd-dev; Fedora: dnf install libzstd-devel" };
  (* (HACL*, as CPython carries it: no system has it, and it has no archive of its own) *)
  { name = "hashlib"; modules = [ "hashlib" ]; header = ""; test = ""; pkg = ""; link = ""; windows = ""; port = [];
    sources = { version = "8ba599b2f6c9"; archive = ""; urls = []; sha256 = ""; top = "hacl";
                files = [ "Hacl_Hash_Blake2b.c"; "Hacl_Hash_Blake2s.c"; "Hacl_Hash_MD5.c"; "Hacl_Hash_SHA1.c"; "Hacl_Hash_SHA2.c";
                          "Hacl_Hash_SHA3.c"; "Lib_Memzero0.c" ];
                includes = [ ""; "include" ];
                defines = [ "_BSD_SOURCE"; "_DEFAULT_SOURCE" ] };
    install = "" };
  (* (the system's own functions: the binding alone, and Windows' libraries for them) *)
  { name = "socket"; modules = [ "socket" ]; header = ""; test = ""; pkg = ""; link = ""; windows = "ws2_32 iphlpapi"; port = [];
    sources = none; install = "" };
  (* (the system's alone: its security updates must be the system's) *)
  { name = "ssl"; modules = [ "ssl" ]; header = "ssl.h";
    test = "#include <openssl/ssl.h>\n#if OPENSSL_VERSION_MAJOR < 3\n#error OpenSSL 3 is needed\n#endif\nint main(void) { return TLS_method() == 0 || OpenSSL_version_num() == 0; }\n";
    pkg = "openssl"; link = "ssl crypto"; windows = "libssl libcrypto crypt32 ws2_32"; port = []; sources = none;
    install = "Debian, Ubuntu: apt install libssl-dev; Fedora: dnf install openssl-devel" } ]

let in_repository l = l.sources.urls = [] && l.sources.files <> []

(* No library at all: functions of the system's *)
let of_the_system l = l.header = "" && l.sources.files = []

(* It is taken from the system alone *)
let no_sources l = l.sources.urls = [] && l.sources.files = []

(* c-libs in [build] of snakehead.toml *)
type mode = Auto | System | Static | Source

let mode_of = function "auto" -> Some Auto | "system" -> Some System | "static" -> Some Static | "source" -> Some Source | _ -> None
let mode_name = function Auto -> "auto" | System -> "system" | Static -> "static" | Source -> "source"

(* The libraries of the program just loaded: those of the standard modules it has (Hir.mod_files). *)
let needed () =
  let std = Hashtbl.fold (fun m file acc ->
      if Semantic.Stdmods.in_dir file then Option.value (Hashtbl.find_opt Hir.mod_pynames m) ~default:m :: acc else acc) Hir.mod_files [] in
  (* (a program that loads modules gives them hashlib, whose sources are here: Semantic.Given_std) *)
  List.filter (fun l -> List.exists (fun m -> List.mem m std) l.modules || !Semantic.Front_units.loads && !Semantic.Front_units.loaded = None && l.name = "hashlib") libraries

(* What a build gets of a library. *)
type found = {
  lib : t;
  cflags : string list;  (** the binding's compile *)
  libs : string list;  (** the link's flags *)
  objects : string list;  (** the library's own objects, of its sources *)
  jobs : Jobs.t list;  (** the compiles of those not up to date *)
  archives : string list;  (** the static libraries the system's link takes, whose text the program depends on *)
  inside : bool;  (** the library's code is in the program, which then carries its licence *)
  identity : string;  (** what the binding's object is keyed by *)
}

let quiet prog args = try Toolchain.capture prog args with Unix.Unix_error _ -> ""

let words s = List.filter (fun w -> w <> "") (String.split_on_char ' ' (String.trim s))

(* A library's headers are the system's wherever they are (Homebrew's are under /opt): not held to the runtime's warnings. Not /usr/include, which
   the compiler has in its place by itself. *)
let rec as_system = function
  | "-I" :: d :: rest -> as_system (("-I" ^ d) :: rest)
  | f :: rest when String.starts_with ~prefix:"-I" f && f <> "-I" && f <> "-I/usr/include" ->
    "-isystem" :: String.sub f 2 (String.length f - 2) :: as_system rest
  | f :: rest -> f :: as_system rest
  | [] -> []

(* pkg-config's flags, or none where it is not there or does not know the library *)
let pkg_config l args =
  match Toolchain.find_on_path (Option.value (Sys.getenv_opt "PATH") ~default:"") (if Sys.win32 then "pkg-config.exe" else "pkg-config") with
  | None -> None
  | Some exe ->
    (* (it writes to stderr what it does not know: asked first) *)
    if Toolchain.run ~quiet:true ~silent:true exe [ "--exists"; l.pkg ] <> 0 then None else Some (words (quiet exe (args @ [ l.pkg ])))

(* The files a link took, of the linker's trace (-Wl,-t: a path a line; an archive with the member after it,
   or before it in older ones): the shared libraries and the archives. *)
let traced text =
  let files = List.filter_map (fun line ->
      let line = String.trim line in
      let line = if String.starts_with ~prefix:"(" line then String.sub line 1 (String.length line - 1) else line in
      let rec archive i = match Syntax.Find.first ".a" line i with
        | Some i when i + 2 = String.length line || line.[i + 2] = '(' || line.[i + 2] = ')' -> Some (String.sub line 0 (i + 2))
        | Some i -> archive (i + 1)
        | None -> if line = "" then None else Some line in
      archive 0) (String.split_on_char '\n' text) in
  List.partition (fun f -> not (Filename.check_suffix f ".a")) (List.sort_uniq compare files)

(* MSVC's NAME.lib, in the directories of LIB: its link has no trace *)
let msvc_library env name =
  let dirs = List.concat_map (fun l -> match String.index_opt l '=' with
      | Some k when String.uppercase_ascii (String.sub l 0 k) = "LIB" -> String.split_on_char ';' (String.sub l (k + 1) (String.length l - k - 1))
      | _ -> []) (Array.to_list env) in
  Option.to_list (List.find_opt Sys.file_exists (List.filter_map (fun d -> if d = "" then None else Some (Filename.concat d name)) dirs))

(* The system's library: its flags, once the test program has been compiled and linked with them. *)
let system (toolchain : Toolchain.t) l ~static ~dir =
  let src = Filename.concat dir ("native-" ^ l.name ^ ".c") in
  let exe = Filename.concat dir ("native-" ^ l.name ^ ".exe") in
  let deps = src ^ ".d" in
  Toolchain.write_file src l.test;
  let output = ref "" in
  let builds (cflags, libs) =
    let step = Toolchain.c_program_step ~trace:true toolchain ~cflags ~libs ~deps src exe in
    Toolchain.run ?env:step.Toolchain.env ~quiet:true ~silent:true ~output step.prog step.args = 0 in
  let as_static libs = if static then ("-Wl,-Bstatic" :: libs) @ [ "-Wl,-Bdynamic" ] else libs in
  let plain = match toolchain.kind with
    | Toolchain.Msvc _ -> List.map (fun n -> n ^ ".lib") (words l.windows)
    | _ when Sys.win32 -> List.map (fun n -> "-l" ^ n) (words l.windows)
    | _ -> List.map (fun n -> "-l" ^ n) (words l.link) in
  let candidates =
    if static && not (Lazy.force Toolchain.elf) then []
    else
      (match toolchain.kind with
       | Toolchain.Msvc _ -> []
       | _ ->
         (match pkg_config l [ "--cflags" ], pkg_config l (if static then [ "--static"; "--libs" ] else [ "--libs" ]) with
          | Some c, Some ls -> [ (as_system c, as_static ls) ]
          | _ -> []))
      @ [ ([], as_static plain) ] in
  let result = List.find_opt builds candidates in
  (* its header, which the binding is compiled with: another version compiles it again *)
  let header = match result with
    | None -> ""
    | Some _ ->
      String.concat " " (List.filter_map (fun f -> if Filename.basename f = l.header then Some (f ^ " " ^ Digest.to_hex (Digest.file f)) else None)
                           (Toolchain.read_deps ~system:true toolchain deps)) in
  List.iter (fun f -> try Sys.remove f with Sys_error _ -> ()) [ src; exe; deps ];
  Option.map (fun (cflags, libs) ->
      (* whether its code is in the program is what the link took, not what was asked: a libz.pc may name libz.a.
         Where it cannot be told (MSVC: a .lib is an import library or a static one) the notice is added. *)
      let shared, archives = match toolchain.kind with
        | Toolchain.Msvc { env; _ } -> ([], List.concat_map (fun n -> msvc_library env (n ^ ".lib")) (words l.windows))
        | _ -> traced !output in
      let named f = List.exists (fun n -> String.starts_with ~prefix:("lib" ^ n) (Filename.basename f)) (words l.link) in
      let inside = static || not (List.exists named shared) || List.exists named archives in
      { lib = l; cflags; libs; objects = []; archives = List.filter Sys.file_exists archives; jobs = []; inside; identity = String.concat " " ([ "system" ] @ cflags @ libs @ [ header ]) }) result

exception Not_fetched of string

(* The archive of [l]'s sources: from SNAKEHEAD_NATIVE_SOURCES, from [store] (the user's cache), or
   fetched into it. Its SHA-256 is the table's, or it is an error. *)
let archive l ~store =
  let s = l.sources in
  let digest file = Sha256.hex (In_channel.with_open_bin file In_channel.input_all) in
  let check file =
    let got = digest file in
    if got <> s.sha256 then
      failwith (Printf.sprintf "%s is not the archive of %s %s that Snakehead knows: its SHA-256 is %s, not %s" file l.name s.version got s.sha256) in
  let given = match Sys.getenv_opt "SNAKEHEAD_NATIVE_SOURCES" with
    | Some d when d <> "" -> Some (Filename.concat d s.archive)
    | _ -> None in
  let kept = Filename.concat store s.archive in
  (* (a damaged one in the cache is fetched again) *)
  if given = None && Sys.file_exists kept && digest kept <> s.sha256 then (try Sys.remove kept with Sys_error _ -> ());
  match given with
  | Some f when Sys.file_exists f -> check f; f
  | Some f -> raise (Not_fetched (f ^ " does not exist"))
  | None when Sys.file_exists kept -> kept
  | None ->
    let curl = match Toolchain.find_on_path (Option.value (Sys.getenv_opt "PATH") ~default:"") (if Sys.win32 then "curl.exe" else "curl") with
      | Some c -> c
      | None -> raise (Not_fetched "there is no curl on PATH") in
    Toolchain.mkdir_p store;
    let tmp = Toolchain.unique_tmp kept in
    let errors = tmp ^ ".err" in
    let remove f = try Sys.remove f with Sys_error _ -> () in
    let rec fetch why = function
      | [] -> raise (Not_fetched why)
      | url :: rest ->
        Syntax.Diag.notice (Printf.sprintf "note: fetching %s %s (%s)" l.name s.version url);
        if Toolchain.run ~quiet:true ~silent:true curl [ "-q"; "--fail"; "--silent"; "--show-error"; "--location"; "--proto"; "=https"; "--connect-timeout"; "20"; "--speed-limit"; "1000"; "--speed-time"; "30"; "--stderr"; errors; "-o"; tmp; url ] = 0
        then ()
        else fetch (match String.split_on_char '\n' (try Syntax.Parse.read_file errors with Sys_error _ -> "") with e :: _ when e <> "" -> e | _ -> "curl failed") rest in
    Fun.protect ~finally:(fun () -> remove tmp; remove errors) (fun () ->
        fetch "" s.urls;
        check tmp;
        (try Sys.rename tmp kept with Sys_error _ when Sys.file_exists kept -> ()));
    kept

(* The sources unpacked under [store], once: into a directory beside, then renamed. *)
let unpacked l ~store =
  let s = l.sources in
  let dir = Filename.concat store (s.top ^ "-" ^ String.sub s.sha256 0 12) in
  if not (Sys.file_exists dir) then begin
    let file = archive l ~store in
    Toolchain.mkdir_p store;
    let tmp = Toolchain.unique_tmp dir in
    Toolchain.mkdir_p tmp;
    let tar = if Sys.win32 then "tar.exe" else "tar" in
    (* (without the sources' tests, where nothing of the library is: zstd's have symbolic links, which
       Windows makes only for some users, and tar then fails) *)
    Toolchain.run_exn tar [ "-xzf"; file; "-C"; tmp; "--exclude"; s.top ^ "/tests" ];
    (try Sys.rename (Filename.concat tmp s.top) dir with Sys_error _ when Sys.file_exists dir -> ());
    (try Sys.rmdir tmp with Sys_error _ -> ())
  end;
  dir

(* The files of a directory, by name and text *)
let rec tree_digest dir =
  let files = List.sort compare (Array.to_list (Sys.readdir dir)) in
  Digest.to_hex (Digest.string (String.concat "" (List.map (fun f ->
      let p = Filename.concat dir f in
      f ^ " " ^ (if Sys.is_directory p then tree_digest p else Digest.to_hex (Digest.file p)) ^ "\n") files)))

(* The library compiled from its sources: optimised in a dev build too, without debug information.
   The objects are in the build's directory, and copied from and to the user's cache ([cache]). *)
let from_sources (toolchain : Toolchain.t) l ~runtime ~cache ~dir =
  let s = l.sources in
  let root = Filename.concat (Option.value cache ~default:dir) "native" in
  let src = if in_repository l then Filename.concat runtime ("native/" ^ s.top) else unpacked l ~store:root in
  let includes = List.map (function "" -> src | d -> Filename.concat src d) s.includes in
  let digest = if in_repository l then tree_digest src else s.sha256 in
  let key = String.concat " " ([ l.name; s.version; digest; Toolchain.flags_key toolchain ] @ s.defines) in
  let shared = Filename.concat root (Printf.sprintf "%s-%s-%s" l.name s.version (String.sub (Digest.to_hex (Digest.string key)) 0 16)) in
  let own = Filename.concat dir (l.name ^ "-" ^ s.version) in
  Toolchain.mkdir_p own;
  let copy a b = Toolchain.mkdir_p (Filename.dirname b); Toolchain.write_file_atomic b (In_channel.with_open_bin a In_channel.input_all) in
  let current obj = Sys.file_exists obj && (try Syntax.Parse.read_file (obj ^ ".key") = key with Sys_error _ -> false) in
  let units = List.map (fun f ->
      let name = Filename.remove_extension f ^ Toolchain.obj_ext toolchain in
      let obj = Filename.concat own name and there = Filename.concat shared name in
      Toolchain.mkdir_p (Filename.dirname obj);   (* (a C file in a subdirectory) *)
      if not (current obj) && current there then begin copy there obj; copy (there ^ ".key") (obj ^ ".key") end;
      if current obj then (obj, [])
      else
        let steps = Toolchain.c_compile_steps ~library:true ~defines:s.defines toolchain ~includes ~deps:(obj ^ ".d") (Filename.concat src f) obj in
        (obj, List.map (fun step ->
             Jobs.job ~label:(Printf.sprintf "compile (%s %s) %s" l.name s.version f) step
               ~on_success:(fun () ->
                   Toolchain.write_file_atomic (obj ^ ".key") key;
                   if cache <> None then (try copy obj there; copy (obj ^ ".key") (there ^ ".key") with Sys_error _ -> ()))) steps)) s.files in
  (* (a library's headers, not held to the runtime's warnings; their text is in the key) *)
  let include_flags = List.concat_map (fun d -> match toolchain.kind with Toolchain.Msvc _ -> [ "/I" ^ d ] | _ -> [ "-isystem"; d ]) includes in
  { lib = l; cflags = include_flags; libs = []; objects = List.map fst units;
    archives = []; jobs = List.concat_map snd units; inside = true; identity = "sources " ^ key }

(* The error of a library that is not there, at the import that needs it. *)
let missing l why =
  (* (the program may have ssl through another module that it imports: docs/design/socket.md, 3) *)
  let tls = l.name = "ssl" in
  let what = if tls then "https and TLS need OpenSSL 3, which" else Printf.sprintf "import of %s: the library %s" (List.hd l.modules) l.name in
  let msg = Printf.sprintf "%s was not found%s: install it (%s)%s" what why l.install
      (if why = "" || no_sources l then "" else Printf.sprintf ", or put %s into the directory that SNAKEHEAD_NATIVE_SOURCES names" l.sources.archive) in
  match Semantic.Stdmods.import_place (if tls then l.modules @ [ "urllib.request"; "http.client"; "http.server" ] else l.modules) with
  | Some (file, loc) -> Syntax.Diag.file := file; Syntax.Diag.error loc "%s" msg
  | None -> failwith msg

(* The library [l] for this toolchain, as [mode] says; [dir]: the build's directory; [cache]: the
   user's (Build.cache_root). *)
let find (toolchain : Toolchain.t) ~runtime ~mode ~cache ~dir l =
  let sources () =
    try from_sources toolchain l ~runtime ~cache ~dir
    with Not_fetched why -> missing l (Printf.sprintf ", and its sources could not be fetched (%s)" why) in
  match toolchain.kind, mode with
  | kind, _ when of_the_system l ->
    let libs = match kind with
      | Toolchain.Msvc _ -> List.map (fun n -> n ^ ".lib") (words l.windows)
      | _ when Sys.win32 -> List.map (fun n -> "-l" ^ n) (words l.windows)
      | _ -> [] in
    { lib = l; cflags = []; libs; objects = []; archives = []; jobs = []; inside = false; identity = "" }
  (* (its static library where --libs=static finds one; a program that carries it is as old as that library) *)
  | _ when no_sources l ->
    (match (if mode = Static then system toolchain l ~static:true ~dir else None) with
     | Some f -> f
     | None -> (match system toolchain l ~static:false ~dir with Some f -> f | None -> missing l ""))
  | _, Source -> sources ()
  | _ when in_repository l -> sources ()
  (* (a port is fetched by em++: not for c-libs = "system", nor where SNAKEHEAD_NATIVE_SOURCES says no network) *)
  | Toolchain.Emscripten _, (Auto | Static) when l.port <> [] && (match Sys.getenv_opt "SNAKEHEAD_NATIVE_SOURCES" with Some d -> d = "" | None -> true) ->
    { lib = l; cflags = l.port; libs = l.port; objects = []; archives = []; jobs = []; inside = true; identity = "port " ^ String.concat " " l.port }
  | _, System -> (match system toolchain l ~static:false ~dir with Some f -> f | None -> missing l "")
  | _, Auto -> (match system toolchain l ~static:false ~dir with Some f -> f | None -> sources ())
  | _, Static -> (match system toolchain l ~static:true ~dir with Some f -> f | None -> sources ())

(* The library's licence: runtime/native/NAME_notice.inc, a raw string literal that the binding
   includes too (third_party_notices()), without its delimiters. *)
let notice_file ~runtime name = Filename.concat runtime ("native/" ^ name ^ "_notice.inc")

let notice ~runtime name =
  let t = String.concat "" (String.split_on_char '\r' (Syntax.Parse.read_file (notice_file ~runtime name))) in
  let first = Option.get (Syntax.Find.first "R\"notice(" t 0) + 9 in
  let last = Option.get (Syntax.Find.last ")notice\"" t) in
  String.sub t first (last - first)

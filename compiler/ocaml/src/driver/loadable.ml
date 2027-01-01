(* SPDX-License-Identifier: MIT *)
(* A module compiled to C++ that a program loads while it runs (docs/design/loading.md, 4): `snakehead build --lib FILE` makes libNAME.so of
   it, a shared library, and a program that loads modules opens it (runtime/vm/native.cpp).

   It is what `build --lib --vm` makes an image of, dynamic code compiled alone (Syntax.Loaded), and hands itself over as a program's modules are
   handed to those that it loads (Exports.load_module). It holds nothing of the runtime's: it calls the program's functions, by the
   names that the program's linker keeps for it, and shares the layouts, the inline functions and the templates of its headers. So the two are
   compiled by the same compiler with the same options from the same runtime, which the key says that each has in it. *)

(* The system's own name for a library, which CPython takes for no module (docs/design/libraries.md, 5.2); as runtime/vm/loading.inc has it *)
let file_name name = if Sys.win32 then name ^ ".dll" else if Lazy.force Toolchain.elf then "lib" ^ name ^ ".so" else "lib" ^ name ^ ".dylib"

(* What is in a library before its key (native.cpp) *)
let mark = "\nsnakehead-module-key\n"

(* What the library [path] says that it was made with, without its sources: None for another file *)
let key_of path =
  if not (Sys.file_exists path) then None else
    let text = In_channel.with_open_bin path In_channel.input_all in
    match Str.search_forward (Str.regexp_string mark) text 0 with
    | exception Not_found -> None
    | at -> let from = at + String.length mark in
      Some (String.split_on_char '\n' (String.sub text from (String.index_from text from '\000' - from)) |> List.filter (fun l -> not (String.starts_with ~prefix:"source " l)))

(* What stands in the way of the library of [name] in [dir]: on Linux CPython would take it for the module lib[name]; and a library that is not
   Snakehead's is not written over (libssl.so) *)
let check_place ~dir name =
  let file = file_name name in
  let path = Filename.concat dir file in
  let other = "lib" ^ name in
  if Filename.check_suffix file ".so" then
    List.iter (fun f ->
        if Sys.file_exists (Filename.concat dir f) then
          failwith (Printf.sprintf "build --lib: %s cannot be beside %s: `import %s` of CPython's would take the library for that module: rename one, or put them in two directories"
                      path (Filename.concat dir f) other)) [ other ^ ".py"; other ];
  if Sys.file_exists path then
    let text = In_channel.with_open_bin path In_channel.input_all in
    match Str.search_forward (Str.regexp_string mark) text 0 with
    | _ -> ()
    | exception Not_found -> failwith (Printf.sprintf "build --lib: %s is there already, and is no library of Snakehead's: it is not written over" path)

(* What a module's units are compiled with beside a program's. The state of a thread is the program's (errors.hpp, gc.hpp: SNAKEHEAD_NATIVE_MODULE),
   which was there when the thread began: reached without a call *)
let flags = [ "-DSNAKEHEAD_NATIVE_MODULE=1"; "-fPIC"; "-fno-semantic-interposition"; "-ftls-model=initial-exec" ]

let check (t : Toolchain.t) ~modules =
  let no fmt = Printf.ksprintf (fun s -> failwith ("compiled modules (build --lib, native = true in [load]) " ^ s)) fmt in
  (match t.kind with
   | Msvc _ | Emscripten _ -> no "are built by clang and GCC alone: a program loads bytecode there (snakehead build --lib --vm)"
   | Clang _ | Gcc _ -> ());
  if not (Lazy.force Toolchain.elf) then no "are for Linux alone yet: a program loads bytecode here (snakehead build --lib --vm)";
  if modules then no "are not built as C++ modules (--no-modules)";
  if t.static_cxx then no "need the C++ standard library that the program shares with them: not with static-cxx = true in [build]"

let supported t ~modules = match check t ~modules with () -> true | exception Failure _ -> false

let digest text = String.sub (Digest.to_hex (Digest.string text)) 0 16

(* The release, as `snakehead --version` says it (Cli.Main sets it) *)
let version = ref "?"

(* What the two must agree on, a line for each: "NAME VALUE" (runtime/vm/native.cpp compares them, and says which differ). Not the profile, the
   optimisation or the debug information: they change no layout, so a module made with the dev profile is one for a release program too, and for
   the VM, whose Context has more at its end alone. [checks]: the runtime's debug checks, which only stop a program that breaks a rule: a module without
   them goes with either program, one with them (debug-checks) with a program that has them *)
let key (t : Toolchain.t) ~checks ~runtime =
  let compiler = match t.kind with Clang c | Gcc c | Emscripten c -> c | Msvc { cl; _ } -> cl in
  let compiler = match String.split_on_char '\n' (try Toolchain.capture compiler [ "--version" ] with Failure _ | Sys_error _ | Unix.Unix_error _ -> "") with l :: _ -> String.trim l | [] -> "" in
  let rec files d =
    List.concat_map (fun n ->
        let f = Filename.concat d n in
        if n = "__pycache__" then [] else if Sys.is_directory f then files f else [ f ]) (List.sort compare (Array.to_list (Sys.readdir d))) in
  let sources = List.concat_map (fun d -> files (Filename.concat runtime d)) [ "include"; "src"; "vm" ] in
  let from = String.length runtime in
  let runtime = String.concat "\n" (List.map (fun f -> String.sub f from (String.length f - from) ^ " " ^ Digest.to_hex (Digest.file f)) sources) in
  let flags = match Sys.getenv_opt "SNAKEHEAD_CLANG_FLAGS" with Some f when String.trim f <> "" -> String.trim f | _ -> "none" in
  String.concat "\n" [ Printf.sprintf "snakehead %s (%s)" !version (digest (Digest.file Sys.executable_name));
                       "compiler " ^ compiler;
                       "int " ^ (if !Syntax.Int_mode.bigint then "big" else string_of_int !Syntax.Int_mode.bits);
                       "collector " ^ (if List.mem "-DSNAKEHEAD_GC_MINI" (String.split_on_char ' ' flags) then "mini" else "incremental");
                       "threads " ^ (if !Syntax.Threads.on then "several" else "one at a time");
                       "checks " ^ (if checks then "on" else "off");
                       "flags " ^ flags;
                       "runtime " ^ digest runtime ] ^ "\n"

(* What the processor must have for the module's code, as the compiler says it by its macros (cpu in [profile.NAME]): the last line of the module's key, but for its sources' digest *)
let cpu_line =
  let features = [ ("SSE3", "sse3"); ("SSSE3", "ssse3"); ("SSE4_1", "sse4.1"); ("SSE4_2", "sse4.2"); ("POPCNT", "popcnt"); ("AVX", "avx"); ("AVX2", "avx2"); ("BMI", "bmi"); ("BMI2", "bmi2");
                   ("FMA", "fma"); ("F16C", "f16c"); ("LZCNT", "lzcnt"); ("MOVBE", "movbe"); ("AVX512F", "avx512f"); ("AVX512CD", "avx512cd"); ("AVX512BW", "avx512bw"); ("AVX512DQ", "avx512dq");
                   ("AVX512VL", "avx512vl"); ("AVX512VNNI", "avx512vnni"); ("AVX512IFMA", "avx512ifma"); ("AVX512VBMI", "avx512vbmi"); ("AVX512VBMI2", "avx512vbmi2");
                   ("AVX512BITALG", "avx512bitalg"); ("AVX512VPOPCNTDQ", "avx512vpopcntdq") ] in
  "    \"cpu\"\n" ^ String.concat "" (List.map (fun (m, f) -> Printf.sprintf "#if defined(__%s__)\n    \" %s\"\n#endif\n" m f) features) ^ "    \"\\n\""

(* A C++ literal of [text], a line on each of its own *)
let literal ?(blank = false) ?(line = "\\n") text =
  String.concat "\n" (List.map (fun l -> Printf.sprintf "    \"%s%s\""
      (String.concat "" (List.map (function '"' -> "\\\"" | '\\' -> "\\\\" | '?' -> "\\?" | c -> String.make 1 c) (List.of_seq (String.to_seq l)))) line)
      (List.filter (fun l -> blank || l <> "") (String.split_on_char '\n' text)))

(* The unit that a module has in the place of main(): its key, which is read in the file, what hands its modules over, and their [sources], each with
   the file's name as a traceback has it, for the lines that that shows *)
let entry ~name ~key ~root ~sources =
  (* (a line of a source with what no literal takes is left empty: a NUL) *)
  let text source = literal ~blank:true (String.concat "\n" (List.map (fun l -> if String.contains l '\000' then "" else l) (String.split_on_char '\n' source))) in
  Printf.sprintf {|// What a program finds in the module %s (generated by Snakehead; runtime/vm/native.cpp).
#include "%s.hpp"

extern "C" {
extern const char snakehead_module_key[];
const char snakehead_module_key[] =
    "\nsnakehead-module-key\n"
%s
%s
    "source %s\n";
struct snakehead_module_source {
    const char* file;
    const char* text;
};
extern const snakehead_module_source snakehead_module_sources[];
const snakehead_module_source snakehead_module_sources[] = {
%s    {nullptr, nullptr},
};
void snakehead_module_start() { %s::snk_h_start(); }
}
|} name root (literal ("module " ^ name ^ "\n" ^ key)) cpu_line !Syntax.Loaded.source
    (String.concat "" (List.map (fun (file, source) -> Printf.sprintf "    {%s,\n%s},\n" (String.trim (literal ~line:"" file)) (text source)) sources)) (Hir.namespace_of root)

let program_key key =
  Printf.sprintf "// What the compiled modules that this program loads must have been made with (generated by Snakehead; runtime/vm/native.cpp).\n\
                  extern const char snakehead_native_key[];\nconst char snakehead_native_key[] =\n%s;\n" (literal key)

(* The names of the module's own code (namespace snk), and of the runtime's templates over its types, are not seen outside it: another module, or the
   program, may have a copy of the same standard module that was compiled for other uses. What it has of the runtime's inline functions
   and templates is seen, and is one with the program's *)
let version_script = "{\n  local: *3snk*;\n};\n"

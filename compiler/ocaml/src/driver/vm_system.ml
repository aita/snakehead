(* SPDX-License-Identifier: MIT *)
(* The register VM's natives for the C functions of the system that stdlib/ calls (snakehead_system; docs/design/files.md,
   section 9), for a program compiled to C++ that loads modules. What runtime/vm/system.py writes for shvm, in the compiler, so
   that such a program is built without Python: the two files are the same (tests/loading_test.py compares them).

   - system_unit.c: set_source's C code of stdlib/snakehead_system_build.py, and a function with external linkage over each one of
     the cdef, which takes and gives 64-bit words;
   - system_natives.cpp, from runtime/vm/system_natives.cpp.in: a native for each function ("sys:NAME"). *)
module A = Syntax.Ast

(* The cdef and the C source of the build file *)
let read path =
  let cdef = Buffer.create 4096 and source = ref "" in
  let texts args = List.filter_map (fun (e : A.expr) -> match e.desc with A.Constant (A.Str s) -> Some s | _ -> None) args in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.Expr { desc = A.Call ({ desc = A.Attribute (_, "cdef"); _ }, args, _); _ } -> List.iter (Buffer.add_string cdef) (texts args)
      | A.Expr { desc = A.Call ({ desc = A.Attribute (_, "set_source"); _ }, args, _); _ } ->
        (match texts args with _ :: code :: _ -> source := code | _ -> ())
      | _ -> ()) (Syntax.Parse.module_ (Syntax.Parse.read_file path)).body;
  (Buffer.contents cdef, !source)

let is_word c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false
let has c s = String.contains s c

(* What is before the name that [s] ends with, and the name *)
let split_name s =
  let s = String.trim s in
  let i = ref (String.length s) in
  while !i > 0 && is_word s.[!i - 1] do decr i done;
  (String.trim (String.sub s 0 !i), String.sub s !i (String.length s - !i))

(* The functions of the cdef: the result's C type, the name, the types of the parameters. (It has int64_t and pointers alone) *)
let functions cdef =
  List.filter_map (fun d ->
      let d = String.trim d in
      match String.index_opt d '(' with
      | Some i when not (String.starts_with ~prefix:"typedef" d) && String.ends_with ~suffix:")" d ->
        let ret, name = split_name (String.sub d 0 i) in
        let params = String.trim (String.sub d (i + 1) (String.length d - i - 2)) in
        Some (ret, name, if params = "void" then [] else List.map (fun p -> fst (split_name p)) (String.split_on_char ',' params))
      | _ -> None) (String.split_on_char ';' cdef)

(* The functions that never wait for anything (system.py's SHORT) *)
let short = [ "sys_strerror"; "sys_is_windows"; "sys_no_children"; "sys_utf8_whole"; "sys_open_flag"; "sys_errno"; "sys_stat_field"; "sys_pid"; "sys_environ";
              "sys_cpus"; "sys_exit_now"; "sys_signal_name" ]

let replace_line what by text =
  let line = "\n" ^ what ^ "\n" in
  let k = String.length line in
  let rec at i = if String.sub text i k = line then i else at (i + 1) in
  let i = at 0 in
  String.sub text 0 (i + 1) ^ by ^ String.sub text (i + k - 1) (String.length text - i - k + 1)

(* The two files' texts; [vm]: the directory runtime/vm *)
let texts ~build_file ~vm =
  let cdef, source = read build_file in
  let sp = Printf.sprintf in
  let wrappers = Buffer.create 4096 and prototypes = ref [] and entries = ref [] in
  List.iter (fun (ret, name, types) ->
      let each f = String.concat ", " (List.mapi f types) in
      let words t = if types = [] then "void" else each (fun i _ -> sp "%s a%d" t i) in
      let call = sp "%s(%s)" name (each (fun i t -> if has '*' t then sp "(%s)(uintptr_t)a%d" t i else sp "(%s)a%d" t i)) in
      let body = if ret = "void" then call ^ "; return 0;" else sp "return %s%s;" (if has '*' ret then "(uint64_t)(uintptr_t)" else "(uint64_t)") call in
      Buffer.add_string wrappers (sp "uint64_t snk_vm_%s(%s) { %s }\n" name (words "uint64_t") body);
      prototypes := sp "std::uint64_t snk_vm_%s(%s);" name (words "std::uint64_t") :: !prototypes;
      let given = each (fun i t -> sp "%s(a[%d])" (if has '*' t then "pointer_arg" else "int_arg") i) in
      let checked = if types = [] then "" else sp "std::uint64_t v[] = {%s}; if (raised()) return; " given in
      let free = String.ends_with ~suffix:"_free" name in
      let made = sp "snk_vm_%s(%s)" name (each (fun i _ -> sp "v[%d]" i)) in
      let made = if List.mem name short || free then made else sp "[&] { const threading::Blocked waiting; return %s; }()" made in
      let words_with sub s = List.exists (fun i -> i + String.length sub <= String.length s && String.sub s i (String.length sub) = sub) (List.init (String.length s) Fun.id) in
      let result =
        if ret = "void" then sp "static_cast<void>(%s); *r = 0;" made
        else if has '*' ret then
          sp "*r = to_word(ffi::make_cdata(%s, pointer_of(%s), -1, nullptr));" (if words_with "char" ret then "ffi::char_pointer_type" else "file_pointer") made
        else sp "*r = to_word(Int(static_cast<std::int64_t>(%s)));" made in
      entries := sp "    {\"sys:%s\", []([[maybe_unused]] std::uint64_t* a, std::uint32_t, std::uint64_t* r) { %s%s }}," name checked result :: !entries;
      if free then
        entries := sp "    {\"sys:$gc_%s\", [](std::uint64_t* a, std::uint32_t, std::uint64_t* r) {\n        *r = to_word(ffi::Destructor{+[](const ffi::CData* c) noexcept {\n            snk_vm_%s(static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(c->data))); }}(\n            pointer_from_word<ffi::CData*>(a[0]))); }}," name name :: !entries)
    (functions cdef);
  let lines l = String.concat "\n" (List.rev l) in
  let unit = "/* written by runtime/vm/system.py from stdlib/snakehead_system_build.py: do not edit */\n#define _GNU_SOURCE 1\n#include <stdbool.h>\n#include <stddef.h>\n#include <stdint.h>\n"
             ^ source ^ "\n" ^ Buffer.contents wrappers in
  let vm_text = String.map (fun c -> if c = '\\' then '/' else c) vm in
  let template = Syntax.Parse.read_file (Filename.concat vm "system_natives.cpp.in") in
  let include_ = "#include \"VMDIR/vm_host.hpp\"" in
  let template = String.concat "\n" (List.map (fun l -> if l = include_ then sp "#include \"%s/vm_host.hpp\"" vm_text else l) (String.split_on_char '\n' template)) in
  (unit, template |> replace_line "PROTOTYPES" (lines !prototypes) |> replace_line "ENTRIES" (lines !entries))

(* The files in [dir], each written where it is not so already *)
let write ~build_file ~vm ~dir =
  let unit, natives = texts ~build_file ~vm in
  let put name text =
    let path = Filename.concat dir name in
    if not (Sys.file_exists path) || Syntax.Parse.read_file path <> text then Out_channel.with_open_bin path (fun oc -> output_string oc text);
    path in
  let unit = put "system_unit.c" unit in
  (unit, put "system_natives.cpp" natives)

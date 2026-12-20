(* SPDX-License-Identifier: MIT *)
(* The C++ glue of a VM program's host calls (docs/design/microcontroller.md, 9.13): one native
   per host function, host method, host constructor and host field read or write the program
   uses, which reads its arguments from the VM's words as the
   types generated code holds (runtime/vm/vm_host.hpp), calls the host exactly as generated code
   does (Lowering.Lexpr.host_call: snakehead::host_call, an int checked against std::int64_t, a
   str as its view, a str result copied), and writes the result's word. shvm is built with it and
   the hosts' sources (runtime/vm/build.py --host-glue). *)

open Hir
module C = Cppgen.Cpp

(* How the glue reads a word as a value of type [t] (vm_host.hpp). *)
let from_word (t : ty) w =
  let h = "snakehead::vm::host::" in
  match t with
  | TInt -> h ^ "from_word<snakehead::Int>(" ^ w ^ ")"
  | TFloat | TFixed F64 -> h ^ "from_word<double>(" ^ w ^ ")"
  | TFixed F32 -> h ^ "from_word<float>(" ^ w ^ ")"
  | TBool -> h ^ "from_word<bool>(" ^ w ^ ")"
  | TStr -> h ^ "from_word<snakehead::str>(" ^ w ^ ")"
  | TFixed k -> h ^ "fixed_from_word<" ^ Lowering.Cnames.fixed_cty k ^ ">(" ^ w ^ ")"
  | TClass { chost = Some q; _ } | TOptional (TClass { chost = Some q; _ }) -> h ^ "pointer_from_word<" ^ q ^ "*>(" ^ w ^ ")"
  | t -> failwith ("Host_glue.from_word: " ^ ty_name t)

(* What a native of the glue does: call a host function, call a host class's method (the
   receiver first), make an object of a host class with its constructor, read or write a field
   of one. *)
type call =
  | Fn of func * extern
  | Meth of meth * extern
  | New of cls
  | Get of cls * field
  | Set of cls * field

let host_name (c : cls) = Option.get c.chost

let native_name = function
  | Fn (_, x) -> "host:" ^ x.cpp
  | Meth (_, x) -> "host:m:" ^ x.cpp
  | New c -> "host:new:" ^ host_name c
  | Get (c, f) -> "host:get:" ^ host_name c ^ "." ^ f.fname
  | Set (c, f) -> "host:set:" ^ host_name c ^ "." ^ f.fname

let same a b =
  match a, b with
  | Fn (f, _), Fn (g, _) -> f == g
  | Meth (m, _), Meth (n, _) -> m == n
  | _ -> native_name a = native_name b

(* The C++ type a parameter of type [t] is read as. *)
let param_cty (t : ty) = match t with TOptional t -> Lowering.Cnames.cty t | t -> Lowering.Cnames.cty t

(* Its parameters read from words a[first], a[first+1] ... as a<first>, ...; the dummy
   expressions and the C++ arguments Lexpr's host lowering takes. *)
let read_params b loc first (params : param list) =
  List.iteri (fun j (p : param) ->
      Printf.bprintf b "    %s const a%d = %s;\n" (param_cty p.pty) (first + j) (from_word p.pty (Printf.sprintf "a[%d]" (first + j)))) params;
  let args = List.map (fun (p : param) -> { e = None_; ty = p.pty; loc }) params in
  let kargs = List.mapi (fun j (p : param) ->
      (C.Id (Printf.sprintf "a%d" (first + j)), (match p.pty with TInt -> Lowering.Lexpr.KInt | _ -> Lowering.Lexpr.KNone))) params in
  (args, kargs)

let result b (ret : ty) call =
  if ret = TNone then Printf.bprintf b "    %s;\n    *r = 0;\n" call
  else Printf.bprintf b "    *r = snakehead::vm::host::to_word(%s);\n" call

(* One native: its function's text. *)
let native i (c : call) =
  let b = Buffer.create 256 in
  Printf.bprintf b "void h%d(std::uint64_t* a, std::uint32_t, std::uint64_t* r)\n{\n" i;
  (match c with
   | Fn (f, x) ->
     let args, kargs = read_params b f.floc_ 0 f.fsig.params in
     result b f.fsig.ret (Cppgen.Emit.expr (Lowering.Lexpr.host_call f x args kargs))
   | Meth (m, x) ->
     Printf.bprintf b "    %s* const a0 = snakehead::vm::host::pointer_from_word<%s*>(a[0]);\n" (host_name m.mcls) (host_name m.mcls);
     let args, kargs = read_params b m.mloc 1 m.msig.params in
     result b m.msig.ret (Cppgen.Emit.expr (Lowering.Lexpr.host_method_call m x (C.Id "a0") args kargs))
   | New c ->
     let params = Semantic.Check.ctor_params c in
     let args, kargs = read_params b c.cloc 0 params in
     let cargs = Lowering.Lexpr.host_args params args kargs in
     result b (TClass c) (Cppgen.Emit.expr (C.Call (C.Id ("snakehead::make<" ^ host_name c ^ ">"), cargs)))
   | Get (c, f) ->
     Printf.bprintf b "    *r = snakehead::vm::host::to_word(snakehead::vm::host::pointer_from_word<%s*>(a[0])->%s);\n"
       (host_name c) (Semantic.Names.cpp f.fname)
   | Set (c, f) ->
     Printf.bprintf b "    snakehead::vm::host::pointer_from_word<%s*>(a[0])->%s = %s;\n    *r = 0;\n"
       (host_name c) (Semantic.Names.cpp f.fname) (from_word f.fty "a[1]"));
  Buffer.add_string b "}\n";
  Buffer.contents b

(* The glue of [calls] for program [p]: its hosts' headers included, or their C++ modules
   imported (the runtime then as the module snakehead too: [modules]). [abs] makes a header's
   path absolute. *)
let text ~(abs : string -> string) (p : program) (calls : call list) =
  let headers = List.concat_map (fun (m : module_) ->
      List.filter_map (function HostHeader h -> Some (abs h) | HostModule _ -> None) m.host_imports) p.modules in
  let host_modules = List.concat_map (fun (m : module_) ->
      List.filter_map (function HostModule n -> Some n | HostHeader _ -> None) m.host_imports) p.modules in
  let uniq l = List.fold_left (fun acc x -> if List.mem x acc then acc else acc @ [ x ]) [] l in
  let headers = uniq headers and host_modules = uniq host_modules in
  let modules = host_modules <> [] in
  let b = Buffer.create 1024 in
  Buffer.add_string b "// SPDX-License-Identifier: MIT\n";
  Buffer.add_string b "// Generated by snakehead vm (runtime/vm/vm_host.hpp): the host functions the program calls, as\n";
  Buffer.add_string b "// natives of shvm. Do not edit.\n";
  List.iter (fun h -> Printf.bprintf b "#include <%s>\n" h)
    [ "cstdint"; "optional"; "string"; "string_view"; "tuple"; "utility"; "variant" ];
  Buffer.add_string b "\n#include \"snakehead/gc/gc.hpp\"\n#include \"snakehead/gc/ref.hpp\"\n";
  List.iter (fun h -> Printf.bprintf b "#include %S\n" h) headers;
  if modules then begin
    Buffer.add_string b "import snakehead;\n";
    List.iter (fun n -> Printf.bprintf b "import %s;\n" n) host_modules
  end
  else Buffer.add_string b "#include \"snakehead/snakehead.hpp\"\n";
  Buffer.add_string b "#include \"vm_host.hpp\"\n\nnamespace {\n\n";
  List.iteri (fun i c -> Buffer.add_string b (native i c); Buffer.add_char b '\n') calls;
  Buffer.add_string b "}  // namespace\n\n";
  Buffer.add_string b "extern const snakehead::vm::host::Entry snakehead_vm_host_natives[] = {\n";
  List.iteri (fun i c -> Printf.bprintf b "    {%S, h%d},\n" (native_name c) i) calls;
  Buffer.add_string b "    {nullptr, nullptr},\n};\n";
  (Buffer.contents b, modules)

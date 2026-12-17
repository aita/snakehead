(* SPDX-License-Identifier: MIT *)
(* snakehead.ffi's C++ (Semantic.Ffi; COMPILER.md, "snakehead.ffi"): for each module that cffi
   generates and a module imports, how its C functions are reached and a wrapper per function,
   in the importing module's namespace before its functions.

   A function is reached through a pointer, one of two kinds:
   - looked up (desktop, set_source with libraries=): each library opened and each symbol looked
     up once, when the program starts: variables of the module (`void* const`) whose
     initializers call the runtime's loader (snakehead::ffi::open and symbol, runtime/src/ffi.cpp,
     the one translation unit of the runtime that sees <windows.h> or <dlfcn.h>), in this order;
     a library file is opened by its absolute path next to the executable, where the build copies
     it. A function no library has is called through the slot of the C translation unit
     (Ffi.c_unit): set_source's code, an inline function of the header or the C runtime, as
     cffi calls them; with none, the call raises AttributeError (a weak symbol).
   - linked (a WebAssembly build, which links the libraries statically, or no libraries=: the C
     runtime and the set_source code): the C translation unit of the module (Ffi.c_unit) defines
     the pointer as `&function`; this declares it extern "C".
   They are definitions and declarations the source or the implementation unit holds (Cppgen.Split
   moves them there: an inline variable of a module interface is not emitted by MSVC unless the
   interface uses it); the wrappers are ordinary functions, declared in the header or interface
   and defined beside them. The generated C++ never sees the library's header.

   A call reaches a wrapper through snakehead::host_call, as a host function's. The wrapper
   converts as cffi does (an int that does not fit the C type is an OverflowError) and reports a
   error as host code does, so the caller raises it at the line of the call. *)

module C = Cppgen.Cpp
module F = Semantic.Ffi
module D = Semantic.Cdef

(* The C++ spelling of a function pointer type to [f]. *)
let fptr (f : D.fn) = F.fn_type ~spell:(fun (t : D.ctype) -> t.cpp) f ""

let wrapper (m : F.cmod) (f : D.fn) : C.decl =
  let param i (t : D.ctype) = match t.kind with
    | KInt -> Printf.sprintf "snakehead::Int a%d" i
    | KFloat -> Printf.sprintf "double a%d" i
    | KBool -> Printf.sprintf "bool a%d" i in
  let conv i (t : D.ctype) = match t.kind with
    | KInt -> Printf.sprintf "static_cast<%s>(a%d.low_bits())" t.cpp i   (* checked by fits() *)
    | KFloat when t.cpp = "float" -> Printf.sprintf "static_cast<float>(a%d)" i
    | KFloat | KBool -> Printf.sprintf "a%d" i in
  (* what host_call gives back, as a host function returns it *)
  let ret = match f.ret with
    | None -> "void"
    | Some { kind = KInt; cpp; _ } -> Printf.sprintf "snakehead::ffi::result_t<%s>" cpp
    | Some { kind = KFloat; _ } -> "double"
    | Some { kind = KBool; _ } -> "bool" in
  let fail = C.s (C.Return (if f.ret = None then None else Some (C.Id "{}"))) in
  let id t = C.Id t in
  let looked_up = F.looked_up m in
  (* looked up: the library's function, or else the slot (Ffi.c_unit), which is null when
     nothing in the program defines the function *)
  let target = if looked_up then "fn" else F.slot_c m f in
  let call = Printf.sprintf "%s(%s)" target (String.concat ", " (List.mapi conv f.args)) in
  (* each int argument that does not fit its C type: cffi's OverflowError *)
  let checks = List.concat (List.mapi (fun i (t : D.ctype) ->
      match t.kind with
      | KInt -> [ C.s (C.If (id (Printf.sprintf "!snakehead::ffi::fits<%s>(a%d)" t.cpp i), [ fail ], [])) ]
      | KFloat | KBool -> []) f.args) in
  let missing =
    if not looked_up then []
    else [ C.s (C.Decl ("auto const", "fn", C.Eq (id (Printf.sprintf "%s != nullptr ? reinterpret_cast<%s>(%s) : %s"
                                                         (F.sym_cpp m f) (fptr f) (F.sym_cpp m f) (F.slot_c m f)))));
           C.s (C.If (id "fn == nullptr",
                      [ C.s (C.ExprS (C.Call (id "snakehead::ffi::missing", [ id (Cnames.c_string m.mname); id (Cnames.c_string f.name) ]))); fail ], [])) ] in
  let sig_text = Printf.sprintf "%s(%s) -> %s" f.name
      (String.concat ", " (List.map (fun (t : D.ctype) -> t.c) f.args))
      (match f.ret with None -> "void" | Some t -> t.c) in
  C.DFunc {
    comment = [ Printf.sprintf "%s.lib.%s (%s): %s" m.mname f.name (if looked_up then "looked up" else "linked") sig_text ];
    ret; name = F.wrapper_cpp m f; params = List.mapi param f.args; qual = " noexcept"; inits = []; fsrc = None; prefix = "";
    body = missing @ checks @ [
        (match f.ret with
         | None -> C.s (C.ExprS (id call))
         | Some _ -> C.s (C.Return (Some (C.Call (id "snakehead::ffi::result", [ id call ]))))) ] }

(* The pieces of one generated module [m]. *)
let module_decls (m : F.cmod) : C.decl list =
  let slots = List.map (fun (f : D.fn) ->
      C.DText (Printf.sprintf "extern \"C\" %s;" (F.fn_type ~spell:(fun (t : D.ctype) -> t.cpp) f ("const " ^ F.slot_c m f)))) m.fns in
  let pointers =
    if F.looked_up m then begin
      let libs = F.libs m in
      let libs = List.mapi (fun i (l : F.lib) ->
          (* a file: by its name next to the executable, where the build copied it *)
          let name = if l.beside then Filename.basename l.path else l.path in
          C.DText (Printf.sprintf "void* const %s = snakehead::ffi::open(%s, %s, %b);" (F.lib_cpp m i) (Cnames.c_string name)
                     (Cnames.c_string l.key) l.beside)) libs in
      let n = List.length libs in
      let syms = List.map (fun (f : D.fn) ->
          (* the first library that has it *)
          let rec chain i =
            let one = Printf.sprintf "snakehead::ffi::symbol(%s, %s)" (F.lib_cpp m i) (Cnames.c_string f.name) in
            if i = n - 1 then one else Printf.sprintf "snakehead::ffi::either(%s, %s)" one (chain (i + 1)) in
          C.DText (Printf.sprintf "void* const %s = %s;" (F.sym_cpp m f) (chain 0))) m.fns in
      libs @ syms @ slots
    end
    else slots in
  [ C.DComment [ Printf.sprintf "snakehead.ffi: the C functions of %s (%s), %s" m.mname (Filename.basename m.build_file)
                   (if F.looked_up m then "each library opened and each symbol looked up once, when the program starts"
                    else "linked (the C translation unit of the module defines each pointer)") ] ]
  @ pointers @ List.concat_map (fun f -> [ C.DBlank; wrapper m f ]) m.fns

(* The module's pieces, none when it imports no generated module. *)
let decls (cname : string) : C.decl list =
  match F.imports_of cname with
  | [] -> []
  | names ->
    Cnames.need "cstddef"; Cnames.need "cstdint";
    List.concat_map (fun n -> module_decls (F.find n)) names

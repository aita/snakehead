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
let fptr (f : D.fn) = F.fn_type ~cpp:true f ""

let wrapper cname (m : F.cmod) (f : D.fn) : C.decl =
  let param i (t : D.ctype) = match t.d with
    | D.Scalar (_, _, D.KInt) -> Printf.sprintf "snakehead::Int a%d" i
    | D.Scalar (_, _, D.KFloat) -> Printf.sprintf "double a%d" i
    | D.Scalar (_, _, D.KBool) -> Printf.sprintf "bool a%d" i
    | D.Scalar (_, _, D.KChar) -> Printf.sprintf "const snakehead::bytes& a%d" i
    | _ -> Printf.sprintf "const snakehead::ffi::CData* a%d" i in
  let conv i (t : D.ctype) = match t.d with
    | D.Scalar (_, cpp, D.KInt) -> Printf.sprintf "static_cast<%s>(a%d.low_bits())" cpp i   (* checked by fits() *)
    | D.Scalar (_, "float", _) -> Printf.sprintf "static_cast<float>(a%d)" i
    | D.Scalar (_, _, (D.KFloat | D.KBool)) -> Printf.sprintf "a%d" i
    | D.Scalar (_, _, D.KChar) -> Printf.sprintf "a%d.view()[0]" i
    | D.Rec _ -> Printf.sprintf "a%d->data" i   (* by its address: F.by_value_c *)
    | _ -> Printf.sprintf "reinterpret_cast<%s>(a%d->data)" (D.cpp_name t) i in
  (* what host_call gives back, as a host function returns it: a number, or the object cffi
     makes of a char or a pointer *)
  let ret, convert = match f.ret.d with
    | D.Void -> ("void", None)
    | D.Scalar (_, cpp, D.KInt) -> (Printf.sprintf "snakehead::ffi::result_t<%s>" cpp, Some "snakehead::ffi::result")
    | D.Scalar (_, _, D.KFloat) -> ("double", Some "snakehead::ffi::result")
    | D.Scalar (_, _, D.KBool) -> ("bool", Some "snakehead::ffi::result")
    | D.Scalar (_, _, D.KChar) -> ("snakehead::bytes", Some "snakehead::ffi::of_char")
    | _ ->
      F.note_type cname f.ret;
      ("snakehead::ffi::CData*", Some (Printf.sprintf "snakehead::ffi::of_pointer<%s>" (F.type_cpp f.ret))) in
  let fail = C.s (C.Return (if convert = None then None else Some (C.Id "{}"))) in
  let id t = C.Id t in
  let looked_up = F.looked_up m in
  (* looked up: the library's function, or else the slot (Ffi.c_unit), which is null when
     nothing in the program defines the function *)
  let target = if looked_up then "fn" else F.slot_c m f in
  let args = List.mapi conv f.args in
  (* a struct passed or returned by value: through the C translation unit, which knows it; a
     result is written into the memory of a new cdata *)
  let result_record = match f.ret.d with D.Rec _ -> true | _ -> false in
  let call =
    if not (F.by_value f) then Printf.sprintf "%s(%s)" target (String.concat ", " args)
    else Printf.sprintf "%s(%s)" (F.by_value_c m f) (String.concat ", " (target :: (if result_record then [ "result->data" ] else []) @ args)) in
  (* each int argument that does not fit its C type: cffi's OverflowError; a char that is not
     one byte: its TypeError *)
  let checks = List.concat (List.mapi (fun i (t : D.ctype) ->
      match t.d with
      | D.Scalar (n, cpp, D.KInt) ->
        (* (an enum's error has its name) *)
        let name = if D.is_enum t then ", " ^ Cnames.c_string n else "" in
        [ C.s (C.If (id (Printf.sprintf "!snakehead::ffi::fits<%s>(a%d%s)" cpp i name), [ fail ], [])) ]
      | D.Scalar (_, _, D.KChar) -> [ C.s (C.If (id (Printf.sprintf "!snakehead::ffi::one_byte(a%d)" i), [ fail ], [])) ]
      | _ -> []) f.args) in
  let missing =
    if not looked_up then []
    else [ C.s (C.Decl ("auto const", "fn", C.Eq (id (Printf.sprintf "%s != nullptr ? reinterpret_cast<%s>(%s) : %s"
                                                         (F.sym_cpp m f) (fptr f) (F.sym_cpp m f) (F.slot_c m f)))));
           C.s (C.If (id "fn == nullptr",
                      [ C.s (C.ExprS (C.Call (id "snakehead::ffi::missing", [ id (Cnames.c_string m.mname); id (Cnames.c_string f.name) ]))); fail ], [])) ] in
  let sig_text = Printf.sprintf "%s(%s) -> %s" f.name (String.concat ", " (List.map D.c_name f.args)) (D.c_name f.ret) in
  C.DFunc {
    comment = [ Printf.sprintf "%s.lib.%s (%s): %s" m.mname f.name (if looked_up then "looked up" else "linked") sig_text ];
    ret; name = F.wrapper_cpp m f; params = List.mapi param f.args; qual = " noexcept"; inits = []; fsrc = None; prefix = "";
    body = missing @ checks
           @ (if not result_record then []
              else [ C.s (C.Decl ("snakehead::ffi::CData* const", "result", C.Eq (id (Printf.sprintf "snakehead::ffi::new_record(%s)" (F.type_cpp f.ret)))));
                     C.s (C.If (id "result == nullptr", [ fail ], []));
                     C.s (C.ExprS (id call)) ])
           @ [
        C.s (match convert with
            | _ when result_record -> C.Return (Some (id "result"))
            | None -> C.ExprS (id call)
            | Some convert -> C.Return (Some (C.Call (id convert, [ id call ])))) ] }

(* The constants of the C types whose cdata the module [cname] makes (Ffi.types_made). *)
let types cname : C.decl list =
  List.map (fun (t : D.ctype) ->
      let kind, bytes, item, length = match t.d with
        | D.Void -> ("void_", "0", None, -1)
        | D.Scalar (_, cpp, _) -> ("number", "sizeof(" ^ cpp ^ ")", None, -1)
        | D.Ptr b -> ("pointer", "sizeof(void*)", Some b, -1)
        | D.Arr (b, n) -> ("array", "0", Some b, Option.value n ~default:(-1))
        | D.Rec _ -> ("record", "0", None, -1)
        | D.Fn _ -> ("function", "0", None, -1) in
      let layout = match t.d with D.Rec ({ members = Some _; _ } as r) -> F.layout_c r | _ -> "nullptr" in
      C.DText (Printf.sprintf "constexpr snakehead::ffi::CType %s{%s, snakehead::ffi::CKind::%s, %s, %s, %d, %s};" (F.type_cpp t)
                 (Cnames.c_string (D.show t)) kind bytes
                 (match item with Some b -> "&" ^ F.type_cpp b | None -> "nullptr") length layout))
    (Option.value (Hashtbl.find_opt F.types_made cname) ~default:[])

(* The pieces of one generated module [m]. *)
let module_decls cname (m : F.cmod) : C.decl list =
  let slots = List.concat_map (fun (f : D.fn) ->
      if F.by_value f then [ C.DText (Printf.sprintf "extern \"C\" %s;" (F.by_value_decl ~cpp:true m f)) ] else []) m.fns
    @ List.map (fun (f : D.fn) ->
      C.DText (Printf.sprintf "extern \"C\" %s;" (F.fn_type ~cpp:true f ("const " ^ F.slot_c m f)))) m.fns in
  let consts = List.filter_map (fun (c : D.const) ->
      if c.value <> None then None
      else Some (C.DText (Printf.sprintf "extern \"C\" unsigned long long %s(int*);" (F.const_c m c)))) m.consts in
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
  @ consts @ pointers @ List.concat_map (fun f -> [ C.DBlank; wrapper cname m f ]) m.fns

(* The module's pieces, none when it imports no generated module. *)
let decls (cname : string) : C.decl list =
  match F.imports_of cname with
  | [] -> []
  | names ->
    Cnames.need "cstddef"; Cnames.need "cstdint";
    let ds = List.concat_map (fun n -> module_decls cname (F.find n)) names in
    let layouts = List.concat_map (fun n -> List.map (fun (r : D.record) ->
        C.DText (Printf.sprintf "extern \"C\" const std::size_t %s[%d];" (F.layout_c r) (1 + List.length (Option.value r.members ~default:[])))) (F.find n).records) names in
    match layouts @ types cname with
    | [] -> ds
    | ts -> C.DComment [ "snakehead.ffi: the C types of the module's cdata" ] :: ts @ [ C.DBlank ] @ ds

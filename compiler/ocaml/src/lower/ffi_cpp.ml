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

(* [by_type]: the wrapper of the functions of [f]'s type in a library that ffi.dlopen opened (F.callers),
   whose first parameter is the function *)
let wrapper ?(by_type = false) cname (m : F.cmod) (f : D.fn) : C.decl =
  let plain = f in
  let f = if by_type then F.with_callee f else f in
  let waits = !Syntax.Threads.on && not !Syntax.Threads.alone && F.waits (F.wrapper_cpp m f) in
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
    | D.Scalar (_, _, D.KChar) -> if waits then Printf.sprintf "c%d" i else Printf.sprintf "a%d.view()[0]" i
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
  let target = if by_type then Printf.sprintf "reinterpret_cast<%s>(a0->data)" (fptr plain) else if looked_up then "fn" else F.slot_c m f in
  let args = List.mapi conv f.args in
  let args = if by_type then List.tl args else args in
  (* a struct passed or returned by value: through the C translation unit, which knows it; a
     result is written into the memory of a new cdata *)
  let calls_back = F.may_call_back () in
  (* what the call reads kept in a frame while the thread waits, which holds up no collection *)
  let kept = if not waits then [] else List.concat (List.mapi (fun i (t : D.ctype) ->
      match t.d with
      | D.Scalar _ -> []
      | _ -> [ C.s (C.ExprS (id (Printf.sprintf "const snakehead::shadow::Kept<snakehead::ffi::CData*> kept%d(const_cast<snakehead::ffi::CData*>(a%d))" i i))) ]) f.args) in
  (* (a char is read out of its bytes object before the wait: that is in no frame) *)
  let chars = if not waits then [] else List.concat (List.mapi (fun i (t : D.ctype) ->
      match t.d with
      | D.Scalar (_, _, D.KChar) -> [ C.s (C.Decl ("const char", Printf.sprintf "c%d" i, C.Eq (id (Printf.sprintf "a%d.view()[0]" i)))) ]
      | _ -> []) f.args) in
  let result_record = match f.ret.d with D.Rec _ -> true | _ -> false in
  let call =
    if not (F.by_value plain) then Printf.sprintf "%s(%s)" target (String.concat ", " args)
    else Printf.sprintf "%s(%s)" (F.by_value_c m f) (String.concat ", " (target :: (if result_record then [ "result->data" ] else []) @ args)) in
  let call = if waits then Printf.sprintf "[&] { const snakehead::threading::Blocked waiting; return %s; }()" call else call in
  (* each int argument that does not fit its C type: cffi's OverflowError; a char that is not
     one byte: its TypeError; a cdata of a buffer given back: a RuntimeError *)
  let checks = List.concat (List.mapi (fun i (t : D.ctype) ->
      match t.d with
      | D.Scalar (n, cpp, D.KInt) ->
        (* (an enum's error has its name) *)
        (* (as every C type's in the ABI mode) *)
        let name = if by_type || D.is_enum t then ", " ^ Cnames.c_string n else "" in
        [ C.s (C.If (id (Printf.sprintf "!snakehead::ffi::fits<%s>(a%d%s)" cpp i name), [ fail ], [])) ]
      | D.Scalar (_, _, D.KChar) -> [ C.s (C.If (id (Printf.sprintf "!snakehead::ffi::one_byte(a%d)" i), [ fail ], [])) ]
      | D.Scalar _ | D.Void -> []
      | _ when by_type && i = 0 -> [ C.s (C.If (id "!snakehead::ffi::callable(a0)", [ fail ], [])) ]
      (* an address into a buffer given back (ffi.release) *)
      | _ -> [ C.s (C.If (id (Printf.sprintf "!snakehead::ffi::in_use(a%d)" i), [ fail ], [])) ]) f.args) in
  let missing =
    if not looked_up then []
    else [ C.s (C.Decl ("auto const", "fn", C.Eq (id (Printf.sprintf "%s != nullptr ? reinterpret_cast<%s>(%s) : %s"
                                                         (F.sym_cpp m f) (fptr f) (F.sym_cpp m f) (F.slot_c m f)))));
           C.s (C.If (id "fn == nullptr",
                      [ C.s (C.ExprS (C.Call (id "snakehead::ffi::missing", [ id (Cnames.c_string m.mname); id (Cnames.c_string f.name) ]))); fail ], [])) ] in
  let sig_text = Printf.sprintf "%s(%s) -> %s" f.name (String.concat ", " (List.map D.c_name plain.args)) (D.c_name f.ret) in
  C.DFunc {
    comment = [ if by_type then Printf.sprintf "%s: a call of a C function by its pointer, %s" m.mname (D.show (F.fn_ptr plain))
                else Printf.sprintf "%s.lib.%s (%s): %s" m.mname f.name (if looked_up then "looked up" else "linked") sig_text ];
    ret; name = F.wrapper_cpp m f; params = List.mapi param f.args; qual = " noexcept"; inits = []; fields = []; fsrc = None; prefix = "";
    body = (if calls_back then [ C.s (C.ExprS (C.Call (id "snakehead::ffi::before_call", []))) ] else [])
           @ missing @ checks @ chars @ kept
           @ (if not result_record then []
              else [ C.s (C.Decl ("snakehead::ffi::CData* const", "result", C.Eq (id (Printf.sprintf "snakehead::ffi::new_record(%s)" (F.type_cpp f.ret)))));
                     C.s (C.If (id "result == nullptr", [ fail ], [])) ]
                   @ (if waits then [ C.s (C.ExprS (id "const snakehead::shadow::Kept<snakehead::ffi::CData*> kept_result(result)")) ] else [])
                   @ [ C.s (C.ExprS (id call)) ])
           (* C may have run the program's code: a fatal error there goes on from here *)
           @ (if not calls_back then []
              else
                (if result_record then []
                 else if convert = None then [ C.s (C.ExprS (id call)) ]
                 else [ C.s (C.Decl ("auto const", "returned", C.Eq (id call))) ])
                @ [ C.s (C.ExprS (C.Call (id "snakehead::ffi::called_back", []))) ])
           @ [
        C.s (match convert with
            | _ when result_record -> C.Return (Some (id "result"))
            | None -> C.ExprS (id (if calls_back then "static_cast<void>(0)" else call))
            | Some convert -> C.Return (Some (C.Call (id convert, [ id (if calls_back then "returned" else call) ])))) ] }

(* The constants of the C types whose cdata the module [cname] makes (Ffi.types_made). *)
let types cname : C.decl list =
  List.concat_map (fun (t : D.ctype) ->
      let kind, bytes, item, length = match t.d with
        | D.Void -> ("void_", "0", None, -1)
        | D.Scalar (_, cpp, _) -> ("number", "sizeof(" ^ cpp ^ ")", None, -1)
        | D.Ptr b -> ("pointer", "sizeof(void*)", Some b, -1)
        | D.Arr (b, n) -> ("array", "0", Some b, Option.value n ~default:(-1))
        | D.Rec _ -> ("record", "0", None, -1)
        | D.Fn _ -> ("function", "0", None, -1) in
      let layout = match t.d with D.Rec ({ members = Some _; _ } as r) -> F.layout_c r | _ -> "nullptr" in
      (* an enum's enumerators, for the repr() of a number cast to it *)
      let names = match t.d with
        | D.Scalar (n, _, _) when D.is_enum t ->
          List.find_map (fun (m : F.cmod) ->
              Option.map (fun (e : D.enum_) -> List.filter_map (fun x -> Option.map (fun c -> (m, c)) (List.find_opt (fun (c : D.const) -> c.cname = x) m.consts)) e.enumerators)
                (List.find_opt (fun (e : D.enum_) -> e.ename = n) m.enums))
            (List.map F.find (F.imports_of cname) @ F.used ())
        | _ -> None in
      let table = F.type_cpp t ^ "N_" in
      let names_decls = match names with
        | None -> []
        | Some cs ->
          List.filter_map (fun ((m : F.cmod), (c : D.const)) ->
              if c.value <> None then None else Some (C.DText (Printf.sprintf "extern \"C\" unsigned long long %s(int*);" (F.const_c m c)))) cs
          @ [ C.DText (Printf.sprintf "constexpr snakehead::ffi::EnumName %s[] = {%s{nullptr, 0, nullptr}};" table
                         (String.concat "" (List.map (fun ((m : F.cmod), (c : D.const)) ->
                              match c.value with
                              | Some v -> Printf.sprintf "{%s, %s, nullptr}, " (Cnames.c_string c.cname)
                                            (if v = Int64.min_int then "INT64_MIN" else Printf.sprintf "%LdLL" v)
                              | None -> Printf.sprintf "{%s, 0, &%s}, " (Cnames.c_string c.cname) (F.const_c m c)) cs))) ] in
      names_decls @ [ C.DText (Printf.sprintf "constexpr snakehead::ffi::CType %s{%s, snakehead::ffi::CKind::%s, %s, %s, %d, %s%s};" (F.type_cpp t)
                 (Cnames.c_string (D.show t)) kind bytes
                 (match item with Some b -> "&" ^ F.type_cpp b | None -> "nullptr") length layout (match t.d with
                    | D.Scalar (_, cpp, _) ->
                      let cpp = if String.starts_with ~prefix:"std::" cpp then String.sub cpp 5 (String.length cpp - 5) else cpp in
                      Printf.sprintf ", %s, %s" (if names = None then "nullptr" else table)
                        (if cpp = D.enum_int then "snakehead::ffi::enums_unsigned"
                         else string_of_bool (String.starts_with ~prefix:"u" cpp || cpp = "size_t"))
                    | _ -> "")) ])
    (Option.value (Hashtbl.find_opt F.types_made cname) ~default:[])

(* The pieces of a module without C source, whose library ffi.dlopen opens: the cdef's functions by name,
   each looked up when the program first reads it, and a wrapper for each type of function *)
let library_decls cname (m : F.cmod) : C.decl list =
  let table = F.library_cpp m ^ "functions_" in
  List.iter (fun f -> F.note_type cname (F.fn_ptr f)) m.fns;
  let callers = F.callers m in
  [ C.DComment [ Printf.sprintf "snakehead.ffi: the C functions of %s (%s), of a library that ffi.dlopen opens" m.mname (Filename.basename m.build_file) ] ]
  @ List.filter_map (fun f -> if F.by_value f then Some (C.DText (Printf.sprintf "extern \"C\" %s;" (F.by_value_decl ~cpp:true m f))) else None) callers
  @ [ C.DText (Printf.sprintf "constexpr snakehead::ffi::LibraryFunction %s[] = {%s{nullptr, nullptr}};" table
                 (String.concat "" (List.map (fun (f : D.fn) -> Printf.sprintf "{%s, &%s}, " (Cnames.c_string f.name) (F.type_cpp (F.fn_ptr f))) m.fns)));
      C.DText (Printf.sprintf "constexpr snakehead::ffi::LibraryType %s{%s, %d};" (F.library_cpp m) table (List.length m.fns)) ]
  @ List.concat_map (fun f -> [ C.DBlank; wrapper ~by_type:true cname m f ]) callers

(* The pieces of one generated module [m]. *)
let module_decls cname (m : F.cmod) : C.decl list =
  if F.by_dlopen m then library_decls cname m else
  let slots = List.concat_map (fun (f : D.fn) ->
      if F.by_value f then [ C.DText (Printf.sprintf "extern \"C\" %s;" (F.by_value_decl ~cpp:true m f)) ] else []) m.fns
    @ List.map (fun (f : D.fn) ->
      C.DText (Printf.sprintf "extern \"C\" %s;" (F.fn_type ~cpp:true f ("const " ^ F.slot_c m f)))) m.fns in
  let consts = List.filter_map (fun (c : D.const) ->
      if c.value <> None then None
      else if c.ctype <> None then Some (C.DText (Printf.sprintf "extern \"C\" void %s(void*);" (F.const_c m c)))
      else Some (C.DText (Printf.sprintf "extern \"C\" unsigned long long %s(int*);" (F.const_c m c)))) m.consts in
  let consts = consts @ List.concat_map (fun (c : D.callback) ->
      [ C.DText (Printf.sprintf "extern \"C\" const void* const %s;" (F.python_address_c m c.cfn));
        C.DText (Printf.sprintf "extern \"C\" %s;" (F.python_decl ~cpp:true c.cfn (Printf.sprintf "(*%s)" (F.python_c m c.cfn)))) ]) m.callbacks in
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
          (* (a macro of the header's: the C translation unit's function that calls it) *)
          C.DText (Printf.sprintf "void* const %s = %s != 0 ? nullptr : %s;" (F.sym_cpp m f) (F.is_macro_c m f) (chain 0))) m.fns in
      let macros = List.map (fun (f : D.fn) -> C.DText (Printf.sprintf "extern \"C\" const unsigned char %s;" (F.is_macro_c m f))) m.fns in
      libs @ macros @ syms @ slots
    end
    else slots in
  [ C.DComment [ Printf.sprintf "snakehead.ffi: the C functions of %s (%s), %s" m.mname (Filename.basename m.build_file)
                   (if F.looked_up m then "each library opened and each symbol looked up once, when the program starts"
                    else "linked (the C translation unit of the module defines each pointer)") ] ]
  @ consts @ pointers @ List.concat_map (fun f -> [ C.DBlank; wrapper cname m f ]) m.fns

(* The functions C calls of the module [cname]'s under @ffi.def_extern() (F.defined), after the
   module's own functions ([cpp_name]: a function's C++ name): each takes what the C translation
   unit's gives it, makes Python values of it, runs the function as a host runs script code,
   and gives C its result, or error= (0) after an exception, which is printed as cffi prints
   it. *)
let callbacks cname ~cpp_name : C.decl list =
  let id t = C.Id t in
  List.concat_map (fun (d : F.defined) ->
      let m = d.cmod and f = d.cb.cfn in
      let thunk = Printf.sprintf "ffi_python_%s_%s_" (F.mangle m) f.name in
      (* an integer that an int of a fixed size may not hold: read, and tested, before the call *)
      let tested (t : D.ctype) = match t.d with
        | D.Scalar (_, _, D.KInt) -> not !Syntax.Int_mode.bigint
        | _ -> false in
      let args_read = List.concat (List.mapi (fun i t ->
          if tested t then [ Printf.sprintf "const auto p%d = snakehead::ffi::to_python(a%d);" i i; "if (snakehead::raised())"; "return;" ] else []) f.args) in
      let from i (t : D.ctype) = match t.d with
        | D.Scalar _ when tested t -> Printf.sprintf "p%d" i
        | D.Scalar _ -> Printf.sprintf "snakehead::ffi::to_python(a%d)" i
        | D.Rec _ -> Printf.sprintf "snakehead::ffi::copied_record(%s, a%d)" (F.type_cpp t) i
        | _ -> Printf.sprintf "snakehead::ffi::of_pointer<%s>(a%d)" (F.type_cpp t) i in
      let record = F.is_record f.ret in
      let call = Printf.sprintf "%s(%s)" (cpp_name d.pyname) (String.concat ", " (List.mapi from f.args)) in
      let params = (if record then [ "void* result" ] else [])
                   @ List.mapi (fun i t -> if F.is_record t then Printf.sprintf "const void* a%d" i else D.declare_as ~cpp:true t (Printf.sprintf "a%d" i)) f.args in
      let error = match d.on_error with
        | None -> "{}"
        | Some e ->
          let rec text (e : Syntax.Ast.expr) = match e.desc with
            | Syntax.Ast.UnaryOp (_, x) -> "-" ^ text x
            | Syntax.Ast.Constant (Syntax.Ast.Int n | Syntax.Ast.Float (_, n)) -> String.concat "" (String.split_on_char '_' n)
            | Syntax.Ast.Constant (Syntax.Ast.Bool b) -> string_of_bool b
            | _ -> "{}" in
          Printf.sprintf "static_cast<%s>(%s)" (D.cpp_name f.ret) (text e) in
      let returns = f.ret.d <> D.Void && not record in
      let keep = match f.ret.d with
        | D.Void -> []
        | D.Scalar (_, cpp, _) -> [ Printf.sprintf "snakehead::ffi::store<%s>(reinterpret_cast<unsigned char*>(&result), value, &%s);" cpp (F.type_cpp f.ret) ]
        | D.Rec _ -> [ "snakehead::ffi::give_record(result, value);" ]
        | _ -> [ Printf.sprintf "result = reinterpret_cast<%s>(value->data);" (D.cpp_name f.ret) ] in
      let body = String.concat " "
          ([ "[&](bool& converting) {" ]
           @ args_read
           @ (if keep = [] then [ call ^ ";"; "static_cast<void>(converting);" ]
              else [ Printf.sprintf "const auto value = %s;" call; "if (snakehead::raised())"; "return;"; "converting = true;" ] @ keep)
           @ [ "}" ]) in
      [ C.DBlank;
        C.DFunc { comment = [ Printf.sprintf "%s.lib.%s, called from C: %s" m.mname f.name (D.declare_as ~cpp:false (D.plain (D.Fn (f.ret, f.args))) f.name) ];
                  ret = (if record then "void" else D.cpp_name f.ret); name = thunk; params; qual = " noexcept"; inits = []; fields = []; fsrc = None; prefix = "";
                  body = (if returns then [ C.s (C.Decl (D.cpp_name f.ret, "result", C.Eq (id error))) ] else [])
                         @ [ C.s (C.ExprS (C.Call (id "snakehead::ffi::callback", [ id (Cnames.c_string d.pyname); id body ]))) ]
                         @ (if returns then [ C.s (C.Return (Some (id "result"))) ] else []) };
        C.DText (Printf.sprintf "static const bool %sset_ = (%s = &%s, true);" thunk (F.python_c m f) thunk) ])
    (List.rev (List.filter (fun (d : F.defined) -> d.in_module = cname) !F.defined))

(* The module's pieces, none when it imports no generated module. *)
let decls (cname : string) : C.decl list =
  match F.imports_of cname with
  | [] -> []
  | names ->
    Cnames.need "cstddef"; Cnames.need "cstdint";
    List.iter (fun (d : F.defined) ->
        if d.in_module = cname then
          List.iter (fun (t : D.ctype) -> if t.d <> D.Void then F.note_type cname t) (d.cb.cfn.ret :: d.cb.cfn.args)) !F.defined;
    let ds = List.concat_map (fun n -> module_decls cname (F.find n)) names in
    let layouts = List.concat_map (fun n -> List.map (fun (r : D.record) ->
        C.DText (Printf.sprintf "extern \"C\" const std::size_t %s[%d];" (F.layout_c r) (1 + List.length (Option.value r.members ~default:[])))) (F.find n).records) names in
    match layouts @ types cname with
    | [] -> ds
    | ts -> C.DComment [ "snakehead.ffi: the C types of the module's cdata" ] :: ts @ [ C.DBlank ] @ ds

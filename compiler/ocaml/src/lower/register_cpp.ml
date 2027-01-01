(* SPDX-License-Identifier: MIT *)
(* The record of a program's functions and classes by name for a host (build(register=...) in
   snakehead.build; snakehead/program.hpp; docs/hosts.md): one function per registered module, in the
   module's own source, that gives its snakehead::registry::Module, and <program>_register.cpp, which gathers
   them. Every C++ name of the record that generated code writes is here. *)

open Hir
open Cnames
module C = Cppgen.Cpp

let ns = "snakehead::registry::"
let module_t = ns ^ "Module" and function_t = ns ^ "Function" and class_t = ns ^ "Class" and program_t = ns ^ "Program"
let program_symbol = "snakehead_program"

(* The function of a module that gives its record *)
let entry = Semantic.Names.cpp (Semantic.Names.hidden "register")

let python_name (m : module_) = Option.value (Hashtbl.find_opt mod_pynames m.mod_name) ~default:m.mod_name

let wanted (r : Semantic.Project.register) (m : module_) =
  match r with
  | Reg_none -> false
  | Reg_all -> not (Semantic.Stdmods.is_std_module m.mod_name)
  | Reg_modules names -> List.mem (python_name m) names

let text_or_null = function Some s -> c_string s | None -> "nullptr"

let param_rows ps =
  String.concat ", " (List.map (fun (p : param) ->
      Printf.sprintf "{%s, %d, %b}" (c_string p.pname)
        (match p.pkind with PosOnly -> 1 | KwOnly -> 2 | VarArgs -> 3 | KwArgs -> 4 | Positional -> 0) (p.pdefault <> None)) ps)

(* A static array of the function's, and what names it (null where it is empty) *)
let array ty name rows =
  if rows = [] then ([], "nullptr")
  else ([ Printf.sprintf "static const %s %s[] = {\n%s\n};" ty name (String.concat "\n" (List.map (fun r -> "    " ^ r ^ ",") rows)) ], name)

(* A module's function: its parameters' rows, and its own *)
let function_rows ~default_of i (f : func) =
  let ps = f.fsig.params in
  let args = List.mapi (fun i (p : param) ->
      let a = Printf.sprintf "a[%d]" i in
      Option.bind (Dyn_conv.to_text p.pty a) (fun x ->
          match default_of_param p with
          | None -> Some x
          | Some _ -> Option.map (fun d -> Dyn_conv.or_default ~arg:a p.pty d x) (default_of (default_of_param p)))) ps in
  let refused =
    if f.mono <> [] || f.fast.type_params <> [] then Some "it is generic"
    else if f.fast.is_async then Some "it is a coroutine function"
    else match Dyn_tables.why_not_by_name ps f.fsig.ret with
      | Some w -> Some w
      | None -> if List.mem None args then Some "a default of its parameters is not a value that can be written there" else None in
  let call =
    if refused <> None then "nullptr"
    else
      let held, given = Dyn_conv.held_args (List.filter_map Fun.id args) in
      let run = if f.generator <> None then Printf.sprintf "snakehead::make<%s>(%s)" (func_cpp f) given else Printf.sprintf "%s(%s)" (func_cpp f) given in
      let run = if f.generator <> None then Printf.sprintf "static_cast<%s>(%s)" (ret_cty f.fsig.ret) run else run in
      let body = if f.fsig.ret = TNone then run ^ "; return snakehead::Any();"
        else "return " ^ Option.get (Dyn_conv.box_text f.fsig.ret run) ^ ";" in
      Printf.sprintf "[]([[maybe_unused]] const snakehead::Any* a) -> snakehead::Any { %s%s }" held body in
  let params, pname = array "snakehead::dyn::Param" (Printf.sprintf "params%d" i) (if ps = [] then [] else [ param_rows ps ]) in
  (params, Printf.sprintf "{%s, %s, %d, %s, %s}" (c_string (func_shown f)) pname (List.length ps) call (text_or_null refused))

(* The virtual methods of the host's classes above [c] that its objects override *)
let overrides (c : cls) =
  let rec hosts (c : cls) = match c.base with
    | Some b -> (if b.chost <> None then List.filter_map (fun (m : meth) -> if m.mvirtual && m.mhost <> None then Some m.mname else None) b.methods else []) @ hosts b
    | None -> [] in
  List.filter (fun n -> match find_method c n with Some m -> m.mhost = None | None -> false) (List.sort_uniq compare (hosts c))

let class_rows ~cpp_name ~default_of mod_vars i (c : cls) =
  let row ?(type_ = Printf.sprintf "&%s::descriptor" (cls_cpp c)) ?(table = "nullptr") ?(m = "nullptr") ?(f = "nullptr") ?(p = "nullptr") ?(o = ("nullptr", 0)) refused =
    Printf.sprintf "{%s, %s, %s, %s, %s, %s, %s, %s, %d}" (c_string c.cname) type_ table (text_or_null refused) m f p (fst o) (snd o) in
  if c.tparams <> [] then ([], row ~type_:"nullptr" (Some "it is generic"))
  else if c.ckind <> CKPlain && c.ckind <> CKNamedTuple then ([], row ~type_:"nullptr" (Some "it is no class of objects (a Protocol or a TypedDict)"))
  else if c.value && not (value_boxes c) then ([], row (Some "it is a value class with a field that an Any does not carry yet"))
  else begin
    let text, table, r = Dyn_tables.class_table ~purpose:Registered ~cpp_name ~default_of mod_vars c in
    let texts name xs = array "char* const" (Printf.sprintf "%s%d" name i) xs in
    let texts name xs = let d, n = texts name xs in (List.map (fun t -> "static const " ^ String.sub t 13 (String.length t - 13)) d, n) in
    let why name xs = texts name (List.map text_or_null xs) in
    let md, m = why "methods_refused" r.methods in
    let fd, f = why "fields_refused" r.fields in
    let pd, p = why "properties_refused" r.properties in
    let os = overrides c in
    let od, o = texts "overrides" (List.map c_string os) in
    ((text :: md) @ fd @ pd @ od, row ~table:("&" ^ table) ~m ~f ~p ~o:(o, List.length os) r.making)
  end

(* The function that gives the record of [m]: its definition goes to the module's source *)
let module_record ~cpp_name ~default_of ~init mod_vars (m : module_) : C.decl list =
  let public n = not (List.mem n m.private_names || Semantic.Names.is_hidden n) in
  let funcs = List.filter_map (function IFunc f when f.extern = None && public f.name -> Some f | _ -> None) m.items in
  let funcs = List.stable_sort (fun (a : func) (b : func) -> compare a.floc_.line b.floc_.line) funcs in   (* (a generator is a class among the items) *)
  let classes = List.filter_map (function IClass c when c.chost = None && not c.cbuiltin && c.origin = None && public c.cname -> Some c | _ -> None) m.items in
  let fdecls, frows = List.split (List.mapi (fun i f -> function_rows ~default_of i f) funcs) in
  let cdecls, crows = List.split (List.mapi (fun i c -> class_rows ~cpp_name ~default_of mod_vars i c) classes) in
  let fd, fref = array function_t "functions" frows in
  let cd, cref = array class_t "classes" crows in
  let texts = List.concat fdecls @ fd @ List.concat cdecls @ cd in
  let result = "record" in
  let texts = texts @ [ Printf.sprintf "static const %s %s{%s, %s, %d, %s, %d, %s};" module_t result (c_string (python_name m)) fref (List.length funcs) cref
                          (List.length classes) (match init with Some i -> "&" ^ i | None -> "nullptr") ] in
  let head = Printf.sprintf "const %s& %s()" module_t entry in
  let indented = String.concat "\n" (List.map (fun l -> if l = "" then l else "    " ^ l) (String.split_on_char '\n' (String.concat "\n" texts))) in
  [ C.DText (head ^ ";   // the module's public functions and classes by name, for a host (snakehead::program())"); C.DBlank;
    C.DText (Printf.sprintf "%s\n%s\n{\n%s\n    return %s;\n}" Cppgen.Split.record_mark head indented result) ]

(* <program>_register.cpp, a unit of no module: the program's record, of [ms] *)
let program_file ~(root : module_) (ms : module_ list) : C.file =
  let rows = String.concat ", " (List.map (fun (m : module_) -> Printf.sprintf "&%s::%s()" (namespace_of m.mod_name) entry) ms) in
  { C.header = [ "The program's functions and classes by name, for a host (generated by Snakehead). It is an";
                 "ordinary translation unit, not part of a module: snakehead::program() of snakehead/program.hpp." ];
    pragma_once = false; includes = []; local_includes = []; module_name = None;
    imports = "snakehead" :: List.sort_uniq compare (root.mod_name :: List.map (fun (m : module_) -> m.mod_name) ms);
    decls =
      [ C.DText (Printf.sprintf "extern \"C\" const %s* %s()\n{\n    static const %s* const modules[] = {%s};\n    static const %s program{%sversion, {%s}, modules, %d};\n    return &program;\n}"
                   program_t program_symbol module_t rows program_t ns
                   (String.concat ", " (List.map (fun t -> "sizeof(" ^ t ^ ")")
                                          [ program_t; module_t; class_t; function_t; "snakehead::dyn::ClassTable"; "snakehead::dyn::Method"; "snakehead::dyn::Field";
                                            "snakehead::dyn::Param"; "snakehead::Any" ]))
                   (List.length ms)) ];
    names = [] }

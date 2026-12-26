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

(* whether each dict of the program but a dict[str, Any] is one of dynamic code (Vmgen.tagged): it crosses as a copy then *)
let tagged = ref false
let include_host () = (if !tagged then "#define SNAKEHEAD_VM_TAGGED_DICTS 1\n" else "") ^ "#include \"vm_host.hpp\"\n"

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
  | TCoro _ -> h ^ "coroutine_from_word<" ^ Lowering.Cnames.cty t ^ ">(" ^ w ^ ")"
  (* `X | None` of a value type: the VM's Any word, as generated code's std::variant *)
  | TUnion [ x; TNone ] -> h ^ "union_from_word<" ^ Lowering.Cnames.cty x ^ ">(" ^ w ^ ")"
  (* a tuple of the VM's as the host's std::pair or std::tuple, item by item *)
  | TTuple _ -> h ^ "tuple_from_word<" ^ Lowering.Cnames.cty t ^ ">(" ^ w ^ ")"
  (* a list, a dict or a set (shared or copied), a function value (vm_host.hpp's crossing) *)
  | TList _ | TDict _ | TSet _ | TFunc _ -> h ^ "cross_from<" ^ Lowering.Cnames.cty t ^ ">(" ^ w ^ ")"
  | t -> failwith ("Host_glue.from_word: " ^ ty_name t)

(* a container the VM holds otherwise than the host (vm_host.hpp): copied in, written back after
   the call *)
let copied (t : ty) = match t with TList _ | TDict _ | TSet _ -> true | _ -> false

(* The tuple types a signature names (its tuples, and those inside its containers), in the
   order the VM gives their types after the arguments (Vmgen.tuple_args) *)
let tuple_types (ts : ty list) =
  let rec go acc (t : ty) =
    match t with
    | TTuple items -> let acc = List.fold_left go acc items in if List.mem t acc then acc else acc @ [ t ]
    | TList e | TSet e | TFrozenSet e | TOptional e -> go acc e
    | TDict (k, v) -> go (go acc k) v
    | TFunc (ps, r) -> List.fold_left go acc (ps @ [ r ])
    | TUnion xs -> List.fold_left go acc xs
    | _ -> acc in
  List.fold_left go [] ts

(* What a native of the glue does: call a host function, call a host class's method (the
   receiver first), make an object of a host class with its constructor, read or write a field
   of one. *)
type call =
  | Fn of func * extern
  | Meth of meth * extern
  | SuperMeth of meth * extern  (** super().m(...) of a host method: the host's own, named with its class *)
  | New of cls
  | Get of cls * field
  | Set of cls * field
  | Exc of cls  (** a host's exception class: in the table of classes, not a native *)
  | Ready of cls  (** an awaitable of this class is ready *)
  | Result of cls * ty  (** its error raised, or its result read (of this type) *)
  | Desc of cls  (** a host class a script class derives from: its descriptor in the table *)
  | Sub of cls * cls * string * int * (meth * meth) list
      (** a script class deriving from a host class: the class, the host class, its link in the
          image, its fields' count, and each host virtual method a script method overrides (the
          host's, the script's): the glue's C++ class of its objects, in the table *)
  | NewSub of cls * cls * string * param list
      (** one made by the glue (the class, its host class, its link): with the host's
          constructor's parameters, or none where a script __init__ runs after *)
  | Var of string * ty  (** a host's module variable (its C++ name), read at each use *)

let host_name (c : cls) = Option.get c.chost

let native_name = function
  | Fn (_, x) -> "host:" ^ x.cpp
  (* (o[i], which tests the index, beside the C++ method itself, which a loop calls) *)
  | Meth (m, x) when is_host_special m && m.mname = "__getitem__" -> "host:i:" ^ x.cpp
  | Meth (_, x) -> "host:m:" ^ x.cpp
  | SuperMeth (_, x) -> "host:s:" ^ x.cpp
  | New c -> "host:new:" ^ host_name c
  | Get (c, f) -> "host:get:" ^ host_name c ^ "." ^ f.fname
  | Set (c, f) -> "host:set:" ^ host_name c ^ "." ^ f.fname
  | Exc c -> "host:" ^ host_name c
  | Ready c -> "host:ready:" ^ host_name c
  | Result (c, _) -> "host:await:" ^ host_name c
  | Desc c -> "host:" ^ host_name c
  | Sub (_, _, link, _, _) -> "hostsub:" ^ link
  | NewSub (_, _, link, ps) -> "host:new:" ^ link ^ (if ps = [] then "/0" else "")
  | Var (q, _) -> "host:var:" ^ q

(* the C++ name of the glue's class of a script class's objects (its link in the image) *)
let sub_cpp link =
  "snkvm_" ^ String.map (fun ch -> match ch with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> ch | _ -> '_') link

let same a b =
  match a, b with
  | Fn (f, _), Fn (g, _) -> f == g
  | Meth (m, _), Meth (n, _) | SuperMeth (m, _), SuperMeth (n, _) -> m == n
  | _ -> native_name a = native_name b

(* the native being written: its copied containers' write-backs, after the call *)
let write_backs : string list ref = ref []

(* The types the VM gives the parameters as *)
let param_types (ps : param list) = List.map (fun p -> (Semantic.Host_spans.wire p).pty) ps

(* The C++ type a parameter of type [t] is read as. *)
let param_cty (t : ty) = match t with TOptional t -> Lowering.Cnames.cty t | t -> Lowering.Cnames.cty t

(* Its parameters read from words a[first], a[first+1] ... as a<first>, ...; the dummy
   expressions and the C++ arguments Lexpr's host lowering takes. *)
let read_params b loc first (params : param list) =
  let declared = params in
  let params = List.map Semantic.Host_spans.wire params in   (* (a span's items come as a list) *)
  List.iteri (fun j (p : param) ->
      Printf.bprintf b "    %s const a%d = %s;\n" (param_cty p.pty) (first + j) (from_word p.pty (Printf.sprintf "a[%d]" (first + j)))) params;
  write_backs := List.concat (List.mapi (fun j (p : param) ->
      if copied p.pty && Semantic.Host_spans.item (List.nth declared j) = None then [ Printf.sprintf "    snakehead::vm::host::write_back(a[%d], a%d);\n" (first + j) (first + j) ] else []) params);
  let args = List.map (fun (p : param) -> { e = None_; ty = p.pty; loc }) params in
  let kargs = List.mapi (fun j (p : param) ->
      (C.Id (Printf.sprintf "a%d" (first + j)), (match p.pty with TInt -> Lowering.Lexpr.KInt | _ -> Lowering.Lexpr.KNone))) params in
  (args, kargs)

(* the result's word; a tuple made with the image's type the VM gave after the n arguments
   (Vmgen.tuple_arg) *)
let result ?(n = 0) ?(sig_types = []) b (ret : ty) call =
  (* the image's types of the tuples the signature names, after the n arguments *)
  let types = Buffer.create 64 in
  List.iteri (fun i t ->
      Printf.bprintf types "    snakehead::vm::host::tuple_type_word<%s> = a[%d];\n" (Lowering.Cnames.cty t) (n + i))
    (tuple_types (sig_types @ [ ret ]));
  Buffer.add_buffer b types;
  (* (set again after the call: a callback the host made in it may have set them to its own) *)
  let backs = Buffer.contents types ^ String.concat "" !write_backs in
  if ret = TNone then Printf.bprintf b "    %s;\n%s    *r = 0;\n" call backs
  else if Buffer.length types = 0 && !write_backs = [] then Printf.bprintf b "    *r = snakehead::vm::host::cross_to(%s);\n" call
  else Printf.bprintf b "    const auto res = %s;\n%s    *r = snakehead::vm::host::cross_to(res);\n" call backs;
  write_backs := []

(* One native: its function's text. *)
let native i (c : call) =
  let b = Buffer.create 256 in
  Printf.bprintf b "void h%d(std::uint64_t* a, std::uint32_t, std::uint64_t* r)\n{\n" i;
  write_backs := [];
  (match c with
   | Fn (f, x) ->
     let args, kargs = read_params b f.floc_ 0 f.fsig.params in
     result ~n:(List.length f.fsig.params) ~sig_types:(param_types f.fsig.params) b f.fsig.ret (Cppgen.Emit.expr (Lowering.Lexpr.host_call f x args kargs))
   | Meth (m, x) | SuperMeth (m, x) ->
     let super = (match c with SuperMeth _ -> true | _ -> false) in
     Printf.bprintf b "    %s* const a0 = snakehead::vm::host::pointer_from_word<%s*>(a[0]);\n" (host_name m.mcls) (host_name m.mcls);
     let args, kargs = read_params b m.mloc 1 m.msig.params in
     result ~n:(1 + List.length m.msig.params) ~sig_types:(param_types m.msig.params) b m.msig.ret (Cppgen.Emit.expr (Lowering.Lexpr.host_method_call ~super m x (C.Id "a0") args kargs))
   | New c ->
     let params = Semantic.Check.ctor_params c in
     let args, kargs = read_params b c.cloc 0 params in
     let cargs = Lowering.Lexpr.host_args params args kargs in
     result ~n:(List.length params) ~sig_types:(param_types params) b (TClass c)
       (Cppgen.Emit.expr (Lowering.Lexpr.host_make c (host_name c) cargs))
   | Get (c, f) ->
     result ~n:1 b f.fty (Printf.sprintf "snakehead::vm::host::pointer_from_word<%s*>(a[0])->%s" (host_name c) (Semantic.Names.cpp f.fname))
   | Exc _ | Desc _ | Sub _ -> ()
   | Var (q, _) -> Printf.bprintf b "    *r = snakehead::vm::host::to_word(%s);\n" q
   | NewSub (_, h, link, params) ->
     let args, kargs = read_params b Syntax.Ast.no_loc 0 params in
     let cargs = Lowering.Lexpr.host_args params args kargs in
     Printf.bprintf b "    auto* const o = %s;\n" (Cppgen.Emit.expr (Lowering.Lexpr.host_make h (sub_cpp link) cargs));
     (* (no object where an argument did not convert) *)
     Printf.bprintf b "    if (o)\n        snakehead::vm::adopt(o, %S);\n" link;
     Buffer.add_string b "    *r = snakehead::vm::host::to_word(o);\n"
   | Ready c ->
     Printf.bprintf b "    *r = snakehead::vm::host::to_word(snakehead::vm::host::pointer_from_word<%s*>(a[0])->ready());\n" (host_name c)
   | Result (c, t) ->
     Printf.bprintf b "    %s* const w = snakehead::vm::host::pointer_from_word<%s*>(a[0]);\n" (host_name c) (host_name c);
     Buffer.add_string b "    *r = 0;\n    if (snakehead::await_failed(w))\n        return;\n";
     if t <> TNone then
       Printf.bprintf b "    *r = snakehead::vm::host::to_word(%s);\n"
         (if t = TStr then "snakehead::str(w->result())" else "w->result()")
   | Set (c, f) ->
     Printf.bprintf b "    snakehead::vm::host::pointer_from_word<%s*>(a[0])->%s = %s;\n    *r = 0;\n"
       (host_name c) (Semantic.Names.cpp f.fname) (from_word f.fty "a[1]"));
  Buffer.add_string b "}\n";
  Buffer.contents b

(* The glue of [calls] for program [p]: its hosts' headers included, or their C++ modules
   imported (the runtime then as the module snakehead too: [modules]). [abs] makes a header's
   path absolute. *)
(* The program's hosts: their headers (made absolute by [abs]) and their C++ modules. *)
let host_imports ~(abs : string -> string) (p : program) =
  let headers = List.concat_map (fun (m : module_) ->
      List.filter_map (function HostHeader h -> Some (abs h) | HostModule _ -> None) m.host_imports) p.modules in
  let host_modules = List.concat_map (fun (m : module_) ->
      List.filter_map (function HostModule n -> Some n | HostHeader _ -> None) m.host_imports) p.modules in
  let uniq l = List.fold_left (fun acc x -> if List.mem x acc then acc else acc @ [ x ]) [] l in
  (uniq headers, uniq host_modules)

let text ?(force_modules = false) ?runner ~(abs : string -> string) (p : program) (calls : call list) =
  let headers, host_modules = host_imports ~abs p in
  let modules = force_modules || host_modules <> [] in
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
  Buffer.add_string b (include_host () ^ "\nnamespace {\n\n");
  (* the glue's classes of the script's subclasses of host classes *)
  List.iter (function
      | Sub (c, h, link, nfields, overrides) ->
        let q = host_name h and d = sub_cpp link in
        Printf.bprintf b "// %s (%s), deriving from the host class %s: its objects as the VM makes them\n" c.cname link h.cname;
        Printf.bprintf b "struct %s final : %s {\n" d q;
        Buffer.add_string b "    static const snakehead::GcType gc_type;\n    static const snakehead::Descriptor descriptor;\n";
        Printf.bprintf b "    using %s::%s;\n" q (let i = try String.rindex q ':' + 1 with Not_found -> 0 in String.sub q i (String.length q - i));
        Printf.bprintf b "    std::uint64_t vm_fields[%d] = {};\n\n" (max 1 nfields);
        List.iter (fun ((hm : meth), (sm : meth)) ->
            let ps = List.mapi (fun j (p : param) -> Printf.sprintf "%s a%d" (Lowering.Cnames.param_ty p.pty) j) hm.msig.params in
            let n = List.length ps in
            Printf.bprintf b "    %s %s(%s) override\n    {\n" (Lowering.Cnames.cty hm.msig.ret) hm.mname (String.concat ", " ps);
            Printf.bprintf b "        const std::uint64_t args[%d] = {%s};\n" (max 1 n)
              (if n = 0 then "0" else String.concat ", " (List.mapi (fun j _ -> Printf.sprintf "snakehead::vm::host::to_word(a%d)" j) ps));
            let call = Printf.sprintf "snakehead::vm::call_method(this, %S, args, %d)" sm.mname n in
            if hm.msig.ret = TNone then Printf.bprintf b "        (void)%s;\n" call
            else Printf.bprintf b "        return %s;\n" (from_word hm.msig.ret call);
            Buffer.add_string b "    }\n") overrides;
        Printf.bprintf b "\n    void trace_fields(snakehead::Tracer& t) const\n    {\n        snakehead::trace_base<%s>(this, t);\n" q;
        Buffer.add_string b "        snakehead::vm::trace_script_fields(t, this);\n    }\n\n";
        Printf.bprintf b "    static std::size_t vm_field_offset()\n    {\n        alignas(%s) static unsigned char cell[sizeof(%s)];\n" d d;
        Printf.bprintf b "        auto* const p = reinterpret_cast<%s*>(cell);\n" d;
        Buffer.add_string b "        return static_cast<std::size_t>(reinterpret_cast<const char*>(p->vm_fields)\n";
        Buffer.add_string b "                                        - reinterpret_cast<const char*>(static_cast<const snakehead::Object*>(p)));\n    }\n};\n";
        Printf.bprintf b "const snakehead::GcType %s::gc_type{sizeof(%s), &snakehead::trace_object<%s>, %s::gc_type.finalize, false, 0, &%s::descriptor};\n" d d d q d;
        Printf.bprintf b "const snakehead::Descriptor %s::descriptor = snakehead::describe<%s>(%S, \"__main__\");\n\n" d d c.cname
      | _ -> ()) calls;
  Buffer.add_string b "}  // namespace

";
  (* the descriptors the VM fills in for those classes: a driver's entry module names them *)
  List.iter (function
      | Sub (_, _, link, _, _) -> Printf.bprintf b "snakehead::Descriptor %s_descriptor{};\n" (sub_cpp link)
      | _ -> ()) calls;
  Buffer.add_string b "
namespace {

";
  let is_exc = function Exc _ | Desc _ | Sub _ -> true | _ -> false in
  List.iteri (fun i c -> if not (is_exc c) then (Buffer.add_string b (native i c); Buffer.add_char b '\n')) calls;
  Buffer.add_string b "}  // namespace\n\n";
  Buffer.add_string b "extern const snakehead::vm::host::Entry snakehead_vm_host_natives[] = {\n";
  List.iteri (fun i c -> if not (is_exc c) then Printf.bprintf b "    {%S, h%d},\n" (native_name c) i) calls;
  Buffer.add_string b "    {nullptr, nullptr},\n};\n";
  Buffer.add_string b "extern const snakehead::vm::host::Class snakehead_vm_host_classes[] = {\n";
  List.iter (function
      | Exc c ->
        let q = host_name c in
        Printf.bprintf b "    {%S, &%s::descriptor, sizeof(%s), []() -> snakehead::BaseException* { return snakehead::make<%s>(); }},\n"
          (native_name (Exc c)) q q q
      | Desc c ->
        let q = host_name c in
        Printf.bprintf b "    {%S, &%s::descriptor, sizeof(%s), nullptr},\n" (native_name (Desc c)) q q
      | Sub (_, _, link, _, _) as x ->
        let d = sub_cpp link in
        Printf.bprintf b "    {%S, &%s::descriptor, sizeof(%s), nullptr, &%s::gc_type, &%s::vm_field_offset, snakehead::object_offset_of<%s>, &%s_descriptor},\n"
          (native_name x) d d d d d d
      | _ -> ()) calls;
  Buffer.add_string b "    {nullptr, nullptr, 0, nullptr},\n};\n";
  (* build(runner=...): shvm's main hands its body (the image's run) to the host's function, as
     the C++ path's generated main hands it the program's entry; with the program's source file
     where build(source_path=True) asks for it *)
  (match runner with
   | Some (r, program_file) ->
     Buffer.add_string b "\nextern \"C++\" int snakehead_vm_runner(void (*body)(), int argc, char** argv)\n{\n";
     Printf.bprintf b "    return %s(body, argc, argv, %s);\n}\n" r
       (match program_file with Some f -> Printf.sprintf "%S" f | None -> "nullptr")
   | None -> ());
  (Buffer.contents b, modules)

(* -- a host's own driver (build(main=...)) ------------------------------------------------ *)

(* The program's image linked into the executable (vm.cpp's snakehead_vm_program), as the glue's
   last part. *)
let program_text (image : string) =
  let b = Buffer.create (String.length image * 5 + 256) in
  Buffer.add_string b "\n// the program's image (vm.cpp: snakehead::vm::call loads it at the first call)\n";
  Buffer.add_string b "const std::uint8_t* snakehead_vm_program(std::size_t* size)\n{\n";
  Printf.bprintf b "    alignas(8) static const std::uint8_t bytes[%d] = {" (max 1 (String.length image));
  String.iteri (fun i c ->
      if i mod 20 = 0 then Buffer.add_string b "\n        ";
      Printf.bprintf b "%d," (Char.code c)) image;
  Buffer.add_string b "\n    };\n";
  Printf.bprintf b "    *size = %d;\n    return bytes;\n}\n" (String.length image);
  Buffer.contents b

(* A type a driver passes to or gets from a script function through the VM (vm_host.hpp's). *)
(* A script class a driver names (as the C++ path's pointer to snk::mod::C): in the entry module an opaque
   type, derived from snakehead::Object as the VM's objects are, which the driver holds in a
   Handle and passes back; its fields and methods are the program's, not the driver's. *)
let entry_class (m : module_) (c : cls) =
  let rec plain (c : cls) =
    c.chost = None && not c.cbuiltin && not c.value && c.tparams = [] && c.origin = None && c.cmod = m.mod_name
    && match c.base with None -> true | Some b -> plain b || b.chost <> None in
  plain c

(* a script field a driver reads and writes through the entry module's class (vm_host.hpp's
   Field): of a type that crosses *)
let rec entry_field_ok (m : module_) (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TFixed _ -> true
  | TClass c | TOptional (TClass c) -> c.chost <> None || entry_class m c
  | TList e | TSet e -> entry_field_ok m e
  | TDict (k, v) -> entry_field_ok m k && entry_field_ok m v
  | TTuple ts -> List.for_all (function TInt | TFloat | TBool | TStr -> true | _ -> false) ts
  | _ -> false

let entry_type_ok (m : module_) ~result (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TFixed _ -> true
  | TNone -> result
  | TClass { chost = Some _; _ } | TOptional (TClass { chost = Some _; _ }) -> true
  | TClass c | TOptional (TClass c) -> entry_class m c
  (* (a list of objects, given to the driver as a list of its own: a copy) *)
  | TList (TClass c) -> result && (c.chost <> None || entry_class m c)
  | _ -> false

(* the word of a value of type t as the driver's C++ type *)
let entry_from_word (t : ty) w =
  match t with
  | TClass c | TOptional (TClass c) when c.chost = None ->
    Printf.sprintf "snakehead::vm::host::pointer_from_word<%s*>(%s)" (Semantic.Names.cpp c.cname) w
  | TList (TClass c) ->
    Printf.sprintf "snakehead::vm::host::list_from_word<%s*>(%s)" (match c.chost with Some q -> q | None -> Semantic.Names.cpp c.cname) w
  | t -> from_word t w

(* The C++ module a driver imports in place of the program's first module (the C++ path's: its
   module name, and its functions under their C++ names, snk::mod::f): each function of plain
   types calls the program's function in the VM (snakehead::vm::call); each generator function is
   a class the driver makes (snakehead::make<snk::mod::g>(args...)) and resumes with next(), as
   the C++ path's generator class (vm_host.hpp's VmGenerator); each class of the module the
   driver names is an opaque type. The others are left out. *)
(* a class's own __init__, written in the script *)
let own_init (c : cls) =
  List.find_opt (fun (x : meth) -> x.mname = "__init__" && x.mhost = None) c.methods

let entry_module ~(abs : string -> string) (p : program) (m : module_) =
  let headers, host_modules = host_imports ~abs p in
  let b = Buffer.create 1024 in
  Buffer.add_string b "// Generated by snakehead vm: the program's functions as a host's driver calls them, each running\n";
  Buffer.add_string b "// in the register VM (runtime/vm/vm.hpp, call). Do not edit.\n";
  Buffer.add_string b "module;\n\n#include <bit>\n#include <concepts>\n#include <cstddef>\n#include <cstdint>\n#include <type_traits>\n\n";
  List.iter (fun h -> Printf.bprintf b "#include %S\n" h) headers;
  Printf.bprintf b "export module %s;\n\nimport snakehead;\n" m.mod_name;
  List.iter (fun n -> Printf.bprintf b "import %s;\n" n) host_modules;
  Buffer.add_string b "\n";
  Buffer.add_string b ("extern \"C++\" {\n" ^ include_host ());
  Buffer.add_string b "namespace snakehead::vm {\nstd::uint64_t call(const char* name, const std::uint64_t* args, std::uint32_t n);\n}\n}\n\n";
  List.iter (function
      | IClass ({ base = Some { chost = Some _; _ }; _ } as c) when entry_class m c ->
        Printf.bprintf b "extern \"C++\" snakehead::Descriptor %s_descriptor;   // (the glue's)\n" (sub_cpp (c.cmod ^ "." ^ c.cname))
      | _ -> ()) m.items;
  Printf.bprintf b "export namespace %s {\n\n" (namespace_of m.mod_name);
  List.iter (function
      | IClass c when entry_class m c -> Printf.bprintf b "struct %s;\n" (Semantic.Names.cpp c.cname)
      | _ -> ()) m.items;
  Buffer.add_string b "\n";
  let ok = entry_type_ok m in
  let ct t = match t with
    | TNone -> "void"
    | TClass c | TOptional (TClass c) when c.chost = None -> Semantic.Names.cpp c.cname ^ "*"
    | TList (TClass c) -> "snakehead::list<" ^ (match c.chost with Some q -> q | None -> Semantic.Names.cpp c.cname) ^ "*>"
    | TOptional t -> Lowering.Cnames.cty t
    | t -> Lowering.Cnames.cty t in
  (* the template argument of a generator's yield or result type *)
  let targ t = match t with
    | TNone -> "snakehead::NoneType"
    | TClass c | TOptional (TClass c) when c.chost = None -> Semantic.Names.cpp c.cname ^ "*"
    | t -> Lowering.Cnames.cty t in
  let args_words b params =
    let n = List.length params in
    Printf.bprintf b "    const std::uint64_t args[%d] = {%s};\n" (max 1 n)
      (if n = 0 then "0" else String.concat ", " (List.mapi (fun j _ -> Printf.sprintf "snakehead::vm::host::to_word(a%d)" j) params)) in
  let is_exc (c : cls) =
    let rec up (c : cls) = (c.cbuiltin && c.cname = "BaseException") || match c.base with Some b -> up b | None -> false in
    up c in
  List.iter (function
      | IClass c when entry_class m c && not (is_exc c) ->
        let name = Semantic.Names.cpp c.cname in
        let base = match c.base with
          | Some { chost = Some q; _ } -> q
          | Some b -> Semantic.Names.cpp b.cname
          | None -> "snakehead::Object" in
        Printf.bprintf b "struct %s : %s {\n    %s() = delete;   // (an object of the program's, made by it)\n" name base name;
        (* a script class deriving from a host class: its descriptor, which the VM fills in
           (the glue's), so that snakehead::is<T> and snakehead::as<T> know its objects *)
        (match c.base with
         | Some { chost = Some _; _ } ->
           Printf.bprintf b "    static constexpr const snakehead::Descriptor& descriptor = ::%s_descriptor;\n"
             (sub_cpp (c.cmod ^ "." ^ c.cname))
         | _ -> ());
        (* its __init__ (a script one): what snakehead::init runs on what snakehead::make<T>()
           gave (the specialization below), the C++ path's two phases *)
        (match own_init c with
         | Some (im : meth) when List.for_all (fun (p : param) -> ok ~result:false p.pty) im.msig.params ->
           let params = List.mapi (fun j (p : param) -> Printf.sprintf "%s a%d" (ct p.pty) j) im.msig.params in
           Printf.bprintf b "    void init_(%s)\n    {\n" (String.concat ", " params);
           args_words b params;
           Printf.bprintf b "    (void)snakehead::vm::call_method(this, \"__init__\", args, %d);\n    }\n" (List.length params)
         | _ -> ());
        (* its own script fields, read and written in the VM's object (vm_host.hpp's Field) *)
        let fields = List.filter (fun (f : field) -> entry_field_ok m f.fty) c.fields in
        List.iteri (fun i (f : field) ->
            Printf.bprintf b "    snakehead::vm::host::Field<%s, %s, %d> %s;\n" name (ct f.fty) i (Semantic.Names.cpp f.fname)) fields;
        if fields <> [] then begin
          Printf.bprintf b "    static const char* snk_field_name(int i)\n    {\n        static const char* const names[] = {%s};\n        return names[i];\n    }\n"
            (String.concat ", " (List.map (fun (f : field) -> Printf.sprintf "%S" f.fname) fields));
          Printf.bprintf b "    static std::size_t snk_field_offset(int i)\n    {\n        alignas(%s) static unsigned char cell[sizeof(%s)];\n" name name;
          Printf.bprintf b "        const auto* p = reinterpret_cast<const %s*>(cell);\n        const char* const at[] = {%s};\n" name
            (String.concat ", " (List.map (fun (f : field) -> Printf.sprintf "reinterpret_cast<const char*>(&p->%s)" (Semantic.Names.cpp f.fname)) fields));
          Buffer.add_string b "        return static_cast<std::size_t>(at[i] - reinterpret_cast<const char*>(p));\n    }\n"
        end;
        Buffer.add_string b "};\n\n"
      | IFunc f when f.extern = None && f.fast.type_params = [] && f.generator = None
                     && List.for_all (fun (p : param) -> ok ~result:false p.pty) f.fsig.params
                     && ok ~result:true f.fsig.ret ->
        let params = List.mapi (fun j (p : param) -> Printf.sprintf "%s a%d" (ct p.pty) j) f.fsig.params in
        let n = List.length params in
        Printf.bprintf b "%s %s(%s)\n{\n" (ct f.fsig.ret) (Option.value f.fcname ~default:(Semantic.Names.cpp f.name)) (String.concat ", " params);
        args_words b params;
        let call = Printf.sprintf "snakehead::vm::call(%S, args, %d)" (f.fmod ^ "." ^ f.name) n in
        if f.fsig.ret = TNone then Printf.bprintf b "    (void)%s;\n" call
        else Printf.bprintf b "    return %s;\n" (entry_from_word f.fsig.ret call);
        Buffer.add_string b "}\n\n"
      | IFunc f when f.extern = None && f.fast.type_params = [] && f.generator <> None && not f.fast.is_async
                     && List.for_all (fun (p : param) -> ok ~result:false p.pty) f.fsig.params
                     && (match f.fsig.ret with
                         | TIter y -> ok ~result:true y
                         | TGen (y, TNone, r) -> ok ~result:true y && ok ~result:true r
                         | _ -> false) ->
        let y, r = match f.fsig.ret with TIter y -> (y, TNone) | TGen (y, _, r) -> (y, r) | _ -> assert false in
        let name = Option.value f.fcname ~default:(Semantic.Names.cpp f.name) in
        let params = List.mapi (fun j (p : param) -> Printf.sprintf "%s a%d" (ct p.pty) j) f.fsig.params in
        let n = List.length params in
        Printf.bprintf b "struct %s final : snakehead::vm::host::VmGenerator<%s, snakehead::Generator<%s, snakehead::NoneType, %s>> {\n"
          name name (targ y) (targ r);
        Buffer.add_string b "    static const snakehead::GcType gc_type;\n    static const snakehead::Descriptor descriptor;\n\n";
        Printf.bprintf b "    explicit %s(%s)\n    {\n" name (String.concat ", " params);
        args_words b params;
        Printf.bprintf b "        this->gen = snakehead::shaded(snakehead::vm::host::pointer_from_word<snakehead::Object*>(snakehead::vm::call(%S, args, %d)));\n"
          (f.fmod ^ "." ^ f.name) n;
        Buffer.add_string b "    }\n};\n";
        Printf.bprintf b "const snakehead::GcType %s::gc_type = snakehead::heap_type<%s>();\n" name name;
        Printf.bprintf b "const snakehead::Descriptor %s::descriptor = snakehead::describe<%s>(\"generator\", \"builtins\");\n\n" name name
      | _ -> ()) m.items;
  Printf.bprintf b "}  // namespace %s\n" (namespace_of m.mod_name);
  (* snakehead::make<T>() of a class with a script __init__: the VM's object, its __init__ not run
     (snakehead::init runs it: init_ above) *)
  let inits = List.filter_map (function
      | IClass c when entry_class m c && not (is_exc c) && own_init c <> None -> Some c
      | _ -> None) m.items in
  if inits <> [] then begin
    Buffer.add_string b "\nnamespace snakehead {\n";
    List.iter (fun (c : cls) ->
        let q = namespace_of m.mod_name ^ "::" ^ Semantic.Names.cpp c.cname in
        Printf.bprintf b "template <>\ninline unbuilt<%s> make<%s>()\n{\n" q q;
        Printf.bprintf b "    return {static_cast<%s*>(snakehead::vm::host::pointer_from_word<snakehead::Object*>(snakehead::vm::make_object(%S)))};\n}\n"
          q (c.cmod ^ "." ^ c.cname)) inits;
    Buffer.add_string b "}  // namespace snakehead\n"
  end;
  Buffer.contents b

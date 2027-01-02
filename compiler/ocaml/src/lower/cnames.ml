(* SPDX-License-Identifier: MIT *)
(* C++ names (specification 7.5): of the module's types, classes, functions and other
   modules' names, and of literals; and the standard headers and helpers the module needs. *)

open Hir
module C = Cppgen.Cpp

(* A restriction the lowering met although Restrictions rejects it first: the compiler's bug,
   not the program's. *)
let internal fmt =
  Printf.ksprintf (fun msg ->
      let file = Option.fold ~none:"" ~some:(fun f -> f ^ ": ") (Hashtbl.find_opt mod_files !cur_mod) in
      failwith ("internal error: " ^ file ^ msg)) fmt

(* The other operand [o] of a call of the eq_ of class [k]'s objects: boxed where its __eq__
   takes `other: Any`; as is otherwise (a generated eq_, or other: object or a class). (eq_ is a
   bridge where there is one: Hir.bridges) *)
let eq_other (k : cls) o =
  match plain_method k "__eq__" with
  | Some { msig = { params = [ { pty = TAny; _ } ]; _ }; _ } -> C.Call (C.Id "snakehead::box", [ o ])
  | _ -> o

(* Whether the program has a record for a host (modules in [exports], Register_cpp), whose calls take and give Anys *)
let registers = ref false

(* Whether values of [c], a value class, go into an Any, in a snakehead::ValueBox *)
let value_boxes (c : cls) =
  c.value && (Semantic.Types.unboxable (TClass c) = None || (!registers && c.tparams = [] && c.targs = [] && not c.cbuiltin && c.chost = None))

(* CPython's reflected operand: a == b and a != b call b's method first where b's class
   is a proper subclass of a's, even one it only inherits (then with the operands swapped).
   Snakehead asks so at run time (snakehead::reflected_first: one descriptor compare) for
   objects of a class with subclasses whose __eq__ (or __ne__) is the program's own; elsewhere
   the left operand's is called, with nothing to ask. *)
let reflecting (c : cls) = (not c.value) && c.chost = None && (generic_of c).subclasses <> []

let own_method (c : cls) name = match find_method c name with Some m -> m.mcls.chost = None | None -> false

(* == of [c]'s objects: their __eq__ is a class's own (not one @dataclass generates) *)
let reflects_eq (c : cls) = reflecting c && (own_method c "__eq__" || List.exists Semantic.Types.replaces_gen_eq (Semantic.Types.subtree c))

(* == of [c]'s objects may meet a __eq__ that returns NotImplemented for one of them: the other's is
   asked then (snakehead::asked) *)
let eq_declines (c : cls) = Semantic.Dunders.eq_may_decline c

(* != of [c]'s objects: a class's own __ne__, the default one a __ne__ below overrides
   (Hir.ne_defaults), or not eq_ of a class's own __eq__ *)
let reflects_ne (c : cls) = reflecting c && (own_method c "__ne__" || find_ne_default c <> None || reflects_eq c)

(* -- standard headers the module needs -------------------------------------------- *)

let includes : (string, unit) Hashtbl.t = Hashtbl.create 8
let need h = Hashtbl.replace includes h ()

(* The machine integer that holds an int the compiler proves a range of: a range() counter, a constant *)
let raw_int () = need "cstdint"; if Syntax.Int_mode.narrow () then "std::int32_t" else "std::int64_t"

(* what taking a tuple of type [t] apart needs, where the module does not name the type: another
   module's function gave it *)
let need_parts (t : ty) = match t with TTuple [ _; _ ] -> need "utility" | TTuple _ -> need "tuple" | _ -> ()

(* whether the module calls fixed_overflow_ (i32(x) and the like) *)
let fixed_helper = ref false

(* whether the module calls union_text_ and union_repr_ (printing a union) *)
let union_helper = ref false

(* The C++ name of a variable the compiler writes by hand into generated code (a parameter, a
   local of a generated method): hidden ("snk_h_other"), so a program's names never meet it.
   *)
let hidden_cpp s = Semantic.Names.cpp (Semantic.Names.hidden s)

(* A closure's C++ struct: an ordinal within the module, so that moving a line above the
   function that makes it changes no name (B6: a function's digest is its code alone).
   The ordinals are set per module from the closures the checker collected (Decls.lower_module,
   set_closure_names); a closure not among them keeps its own line and column, which still
   makes it unique in the module. *)
let closure_names : (func * string) list ref = ref []

(* the name a closure's C++ name starts with: without the underscore at the end of one that is a C++
   keyword (double_), as C++ keeps names with two in a row for itself *)
let closure_base (f : func) =
  let n = Semantic.Context.func_cname f in
  let rec stop i = if i > 0 && n.[i - 1] = '_' then stop (i - 1) else i in
  String.sub n 0 (stop (String.length n))

let set_closure_names xs = closure_names := xs

let closure_struct (f : func) =
  match List.find_opt (fun (g, _) -> g == f) !closure_names with
  | Some (_, n) -> n
  | None -> Printf.sprintf "%s_closure_%d_%d" (closure_base f) f.floc_.line f.floc_.col

(* A closure's ordinal within the module, if it has one: a stable identity for the facts its
   lowering reads (B6). *)
let closure_ordinal (f : func) =
  Option.map snd (List.find_opt (fun (g, _) -> g == f) !closure_names)

(* `<T, U>` after the name of a template made inside a generic function (its parameters) *)
let template_args (tps : Syntax.Ast.type_param list) =
  match tps with
  | [] -> ""
  | _ -> "<" ^ String.concat ", " (List.map (fun (t : Syntax.Ast.type_param) -> Semantic.Names.cpp t.tname) tps) ^ ">"

let union_index ts t = let rec f i = function [] -> assert false | m :: r -> if equal_ty m t then i else f (i + 1) r in f 0 ts

(* -- names of other modules ----------------------------------------------------- *)

(* The program's other modules this module's C++ names: it imports them. *)
let used_modules : (string, unit) Hashtbl.t = Hashtbl.create 8

(* A name defined by module [md] as this module (Hir.cur_mod) writes it: another module's
   fully qualified (::geometry::vec::Vec), since a local or a namespace of this module may
   have the same name. Only exported names can be named from another module. *)
let qualify md name =
  if md = "" || md = !cur_mod then name
  else begin
    let base = match String.index_opt name '<' with Some k -> String.sub name 0 k | None -> name in
    if Semantic.Cpp_shape.private_in md base then
      internal "module %s names %s, private to module %s (Restrictions rejects it)" !cur_mod base md;
    Hashtbl.replace used_modules md ();
    "::" ^ namespace_of md ^ "::" ^ name
  end

(* A module variable of module [md] as any code names it: fully qualified, in its own module
   too (a method's member of the same name would hide the unqualified name). *)
let module_var_cpp md name = if md = !cur_mod then "::" ^ namespace_of md ^ "::" ^ name else qualify md name

(* A `T | None` of a type parameter T, whose representation the instance's T decides: made, tested and read by the runtime *)
let open_optional (t : ty) = match base_ty t with TUnion [ (TVar _ as v); TNone ] -> Some v | _ -> None
let is_union (t : ty) = match t with TUnion _ -> open_optional t = None | _ -> false

(* a call of the module's helper for a union's text, qualified: argument-dependent lookup would
   also find the helper of the module that the union's classes come from *)
let union_text name c = union_helper := true; C.Call (C.Id (module_var_cpp !cur_mod name), [ c ])

(* The C++ names of the runtime's constants (Hir.runtime_const). *)
let runtime_const_cpp = function SysArgv -> "snakehead::sys::argv" | HostValue q -> q

(* A class's name as an identifier: its definition's, without type arguments *)
let cls_name (c : cls) = qualify c.cmod (Semantic.Names.type_cpp ~md:c.cmod c.cname)

(* A module's constant as code names it: fully qualified where something else is named so too (a
   method would read its class's field of that name). *)
let const_cpp (k : const) =
  let n = Semantic.Names.cpp k.kname in
  if k.kmod <> "" && Hashtbl.mem Semantic.Names.hidden_types (k.kmod, n) then module_var_cpp k.kmod n else qualify k.kmod n

(* Fills Names.hidden_types for the program [p]. Not a class the code of a [host] names. Any module's use of a name hides it in every
   module that has a type of that name; where the library is compiled apart (Library_apart), its own modules' alone, as each names
   those of another in full: a class has the names of its bases too. *)
let note_hidden_types ~host (p : program) =
  let module N = Semantic.Names in
  Hashtbl.reset N.hidden_types;
  let types = Hashtbl.create 64 in   (* (by the name, the modules) *)
  let items f = List.iter (fun (m : module_) -> List.iter (f m.mod_name) m.items) p.modules in
  let add md n = if not (List.mem md (Hashtbl.find_all types n)) then Hashtbl.add types n md in
  items (fun md -> function
      | IClass c when c.chost = None && not (host && c.host_export) ->
        add md (N.cpp c.cname);
        (* a Protocol's wrapper class (Types.wrapper_of) *)
        if is_protocol c then add md (N.cpp (Semantic.Types.wrapper_name c))
      | IEnum en -> add md (N.cpp en.ename)
      | IConst k -> add md (N.cpp k.kname)
      | _ -> ());
  let apart = Semantic.Library_apart.apart () in
  let taken md n = List.iter (fun m -> if m = md || not apart then Hashtbl.replace N.hidden_types (m, n) ()) (Hashtbl.find_all types n) in
  let body md params (b : stmt list) =
    List.iter (fun (q : param) -> taken md q.pvar.cname_) params;
    List.iter (iter_stmt (fun s ->
        List.iter (fun (v : var) -> if v.vglobal = None then taken md v.cname_)
          (Semantic.Cpp_shape.own_handler_vars (Semantic.Cpp_shape.own_vars s) s))) b in
  let func md (f : func) =
    List.iter (fun (t : Syntax.Ast.type_param) -> taken md (N.cpp t.tname)) f.fast.type_params;
    body md f.fsig.params f.body in
  let rec members md (c : cls) =
    List.iter (fun (f : field) -> taken md (N.cpp f.fname)) c.fields;
    List.iter (fun (k : const) -> taken md (N.cpp k.kname)) c.classvars;
    List.iter (fun (me : meth) -> taken md (N.cpp me.mname)) c.methods;
    if apart then Option.iter (fun b -> members md (generic_of b)) c.base in
  items (fun md -> function
      | IFunc f -> func md f
      | IClass c ->
        List.iter (fun (t : Syntax.Ast.type_param) -> taken md (N.cpp t.tname)) c.tparams;
        members md c;
        List.iter (fun (me : meth) ->
            List.iter (fun (t : Syntax.Ast.type_param) -> taken md (N.cpp t.tname)) me.mast.type_params;
            body md me.msig.params me.mbody) c.methods
      | _ -> ());
  List.iter (fun (m : module_) ->
      List.iter (fun (f, _) -> func m.mod_name f) m.closures;
      List.iter (fun (f, _) -> func m.mod_name f) m.method_closures) p.modules

(* The static member that holds the constant [n] of [c]: under a hidden name where an object has a
   field of that name, a base's (`o.n` is the field's, `C.n` the constant), or the class has it *)
let const_member (c : cls) n =
  Semantic.Names.cpp (if n = c.cname || find_field c n <> None then Semantic.Names.hidden ("value_" ^ n) else n)
(* an Enum of the runtime's (reflect.Kind) is in namespace snakehead::reflect *)
let enum_cpp (en : enum_) =
  if en.emod = Semantic.Reflect_types.runtime_mod then "snakehead::reflect::" ^ en.ename
  else qualify en.emod (Semantic.Names.type_cpp ~md:en.emod en.ename)
(* The name a function is declared and defined under: its own, unqualified (a declarator is not
   qualified inside its namespace). *)
let func_decl_cpp (f : func) = Semantic.Context.func_cname f
(* A module function as code names it: fully qualified, in its own module too. A local of the
   same spelling would hide the unqualified name (a composed one: _Suit_str beside Suit_str_),
   and an unqualified call also looks in the namespaces of its arguments' classes, so another
   module's function of the same name taking the same class made it ambiguous. *)
let func_cpp (f : func) =
  let n = Semantic.Context.func_cname f in
  if f.fmod = "" then n else module_var_cpp f.fmod n

(* -- C++ types -------------------------------------------------------------------- *)

(* A class as a C++ type: a generic class with its own parameters (Box<T>), an instance with
   its type arguments (Box<snakehead::Int>). *)
let rec cls_cpp (c : cls) =
  match c.origin with
  | Some g when c.targs = [] -> cls_name g   (* a class's Self *)
  | Some g -> cls_name g ^ "<" ^ String.concat ", " (List.map (fun t -> cty t) c.targs) ^ ">"
  | None -> cls_name c ^ template_args c.tparams

and cty ?(q = "") (t : ty) =
  match t with
  | TInt -> "snakehead::Int"
  | TFloat -> "double"
  | TBool -> "bool"
  | TStr -> "snakehead::str"
  | TBytes -> "snakehead::bytes"
  | TByteArray -> "snakehead::bytearray"
  | TArray t -> "snakehead::array<" ^ cty ~q t ^ ">"
  | TNone -> "snakehead::NoneType"   (* as a value, held in a dict or a field; a function's result: ret_cty *)
  | TList t -> "snakehead::list<" ^ cty ~q t ^ ">"
  | TTupleOf t -> "snakehead::tuple_of<" ^ cty ~q t ^ ">"
  | TTuple [ a; b ] -> need "utility"; "std::pair<" ^ cty ~q a ^ ", " ^ cty ~q b ^ ">"
  | TTuple ts -> need "tuple"; "std::tuple<" ^ String.concat ", " (List.map (cty ~q) ts) ^ ">"
  | TClass { chost = Some ("snakehead::ffi::StructView" as q); _ } -> q   (* a value (Semantic.Cdata_views) *)
  | TClass { chost = Some q; _ } -> q ^ "*"
  | TClass c when c.cbuiltin -> "snakehead::" ^ c.cname ^ "*"
  | TClass c -> q ^ cls_cpp c ^ if c.value then "" else "*"
  | TOptional t -> cty ~q t
  | TIter t -> "snakehead::Iterator<" ^ cty ~q t ^ ">*"
  | TGen (y, s, r) -> "snakehead::Generator<" ^ cty ~q y ^ ", " ^ cty ~q s ^ ", " ^ cty ~q r ^ ">*"
  | TCoro t -> "snakehead::Coroutine<" ^ cty ~q t ^ ">*"
  | TJob t -> "snakehead::Future<" ^ cty ~q t ^ ">*"
  | TExecutor -> "snakehead::Executor*"
  | TDict (k, v) -> "snakehead::dict<" ^ cty ~q k ^ ", " ^ cty ~q v ^ ">"
  | TDictView (w, k, v) -> "snakehead::" ^ dview_name w ^ "<" ^ cty ~q k ^ ", " ^ cty ~q v ^ ">"
  | TSet t -> "snakehead::set<" ^ cty ~q t ^ ">"
  | TFrozenSet t -> "snakehead::frozenset<" ^ cty ~q t ^ ">"
  | TExcType -> "const snakehead::Descriptor*"   (* the exception's class, as type(e) gives it *)
  | TTraceback -> "snakehead::Traceback*"
  | TEnum en -> q ^ enum_cpp en
  | TFixed k -> fixed_cty k
  | TVar n -> Semantic.Names.cpp n
  | TFunc (ps, r) ->
    "snakehead::fn<" ^ ret_cty ~q r ^ "(" ^ String.concat ", " (List.map (cty ~q) ps) ^ ")>"
  | TAny -> "snakehead::Any"
  | TType _ -> "const snakehead::Descriptor*"
  | TLiteral (b, _) -> cty ~q b   (* a Literal is held as its type *)
  | TMaybe t -> cty ~q (or_none t)
  | TUnion [ (TVar _ as t); TNone ] -> "snakehead::Optional<" ^ cty ~q t ^ ">"   (* the runtime chooses what holds it *)
  | TUnion ts ->
    need "variant";
    "std::variant<" ^ String.concat ", " (List.map (function TNone -> "std::monostate" | t -> cty ~q t) ts) ^ ">"

(* The type of a function's result *)
and ret_cty ?(q = "") (t : ty) = if t = TNone then "void" else cty ~q t

and fixed_cty k =
  match k with
  | F32 -> "float"
  | F64 -> "double"
  | I8 -> need "cstdint"; "std::int8_t"
  | I16 -> need "cstdint"; "std::int16_t"
  | I32 -> need "cstdint"; "std::int32_t"
  | I64 -> need "cstdint"; "std::int64_t"
  | U8 -> need "cstdint"; "std::uint8_t"
  | U16 -> need "cstdint"; "std::uint16_t"
  | U32 -> need "cstdint"; "std::uint32_t"
  | U64 -> need "cstdint"; "std::uint64_t"

(* The C++ class whose `descriptor` a class's is: a host class's, a built-in exception's
   (snakehead::Exception), a generated one's. *)
let desc_owner (c : cls) =
  match c.chost with
  | Some q -> q
  | None when c.cbuiltin -> "snakehead::" ^ c.cname
  | None -> cls_cpp c

(* [c], a value of type [ty], as the object isinstance() asks and a narrowing casts: of a Protocol's
   value, the object it wraps *)
let object_of ty c =
  match ty with
  | TClass p | TOptional (TClass p) when is_protocol p -> C.Call (C.Id "snakehead::proto_object", [ c ])
  | _ -> c

(* A local of type [vty] read as [ty]: the subclass an isinstance() or `type(x) is C` narrowed
   it to, which its C++ reads through a static_cast. *)
let narrowed_class vty ty =
  match (vty, ty) with
  | (TClass b | TOptional (TClass b)), TClass d when d != b && not d.value -> Some d
  | _ -> None

(* The C++ name of an Enum's descriptor, a constant next to it (Enum_cpp): Color_type_. *)
let enum_desc (en : enum_) =
  if en.emod = Semantic.Reflect_types.runtime_mod then "snakehead::reflect::" ^ en.ename ^ "_type_"
  else qualify en.emod (Semantic.Names.join (Semantic.Names.cpp en.ename) "type_")

(* The descriptor of a type (type(x) and a class named as a value): a heap class's own; the
   runtime's for the built-in types; the constant the compiler generates for a value struct
   (its static `descriptor`) or an Enum (enum_desc), whose values carry none (N10). *)
let type_desc (t : ty) =
  match t with
  | TInt | TFixed _ -> "&snakehead::int_type"
  | TFloat -> "&snakehead::float_type"
  | TBool -> "&snakehead::bool_type"
  | TStr -> "&snakehead::StrObject::descriptor"
  | TNone -> "&snakehead::none_type"
  | TList _ -> "&snakehead::list_type"
  | TDict _ -> "&snakehead::dict_type"
  | TSet _ -> "&snakehead::set_type"
  | TTuple _ -> "&snakehead::tuple_type"
  | TBytes -> "&snakehead::BytesObject::descriptor"
  | TByteArray -> "&snakehead::ByteArrayObject::descriptor"
  | TClass c when c.value -> "&" ^ cls_cpp c ^ "::descriptor"
  | TClass c | TOptional (TClass c) -> "&" ^ desc_owner c ^ "::descriptor"
  | TEnum en -> "&" ^ enum_desc en
  | t -> internal "type() of a %s (the checker rejects it)" (ty_name t)

let param_ty ?(q = "") (t : ty) =
  match t with TClass c when c.value -> "const " ^ q ^ cls_cpp c ^ "&" | _ -> cty ~q t

(* A field type held in a snakehead::member<T>: a reference to an object, which the member shades
   when it is stored. *)
let is_member_field (t : ty) =
  match t with TClass c | TOptional (TClass c) -> (not c.value) && not c.cbuiltin | _ -> false

let field_ty (t : ty) =
  match t with
  | TClass ({ chost = Some q; _ }) | TOptional (TClass ({ chost = Some q; _ })) -> "snakehead::member<" ^ q ^ ">"
  | TClass c | TOptional (TClass c) when is_member_field t -> "snakehead::member<" ^ cls_cpp c ^ ">"
  | _ -> cty t

(* A raw local's machine integer (the header form's header always includes <cstdint>: Build) *)
let var_ty (v : var) =
  if v.raw then raw_int ()
  else if Hashtbl.mem Semantic.Direct_fns.locals v.vid then closure_struct (Hashtbl.find Semantic.Direct_fns.locals v.vid)
  else if v.boxed then "snakehead::Cell<" ^ cty v.vty ^ ">*"   (* shared with a closure *)
  else cty v.vty

(* The initialiser of a local declared before it has a value. A type parameter's may be a pointer, which C++ leaves
   with whatever the stack held, and the collector may come by before the first assignment; and `T x{}` of a list makes one, as
   `snakehead::list<double> x;` does: `= snakehead::unset<T>()`, which refers to nothing and allocates nothing. (A type that is a
   pointer on its face is Shadow's: its slot stays null.) *)
let unset_value t = C.Eq (C.Call (C.Id ("snakehead::unset<" ^ t ^ ">"), []))
let unset_init (t : ty) =
  let rec makes = function
    | TVar _ -> true
    | TList _ | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _ | TByteArray -> true   (* (its default constructor makes the object) *)
    | TTuple ts -> List.exists makes ts
    | TUnion (t :: _) -> makes t
    | TMaybe t -> makes (or_none t)
    | _ -> false in
  if makes t then unset_value (cty t) else C.NoInit

let rec error_value (t : ty) : C.expr option =
  match t with
  | TNone -> None
  | TInt -> Some (C.Id "0")
  | TFloat -> Some (C.Id "0.0")
  | TBool -> Some (C.Id "false")
  | TClass c when not c.value -> Some (C.Id "nullptr")
  | TOptional _ | TType _ -> Some (C.Id "nullptr")
  | TLiteral (b, _) -> error_value b
  | TMaybe t -> error_value (or_none t)
  | _ -> Some (C.Braced (None, []))

(* -- literals --------------------------------------------------------------------- *)

(* MSVC takes a string literal of 16,380 bytes at most (C2026), and 65,535 with the ones beside it (C1091); this is less, for its lines *)
let longest_literal = 16000

(* A text past that, as unicodedata's tables are: an array of its bytes, of the type that a literal has *)
let long_string s =
  let n = String.length s in
  let b = Buffer.create (4 * n + 120) in
  Buffer.add_string b (Printf.sprintf "[]() noexcept -> const char (&)[%d] { static constexpr char text[] = {" (n + 1));
  String.iteri (fun i c ->
      if i mod 64 = 0 then Buffer.add_char b '\n';
      Buffer.add_string b (match c with
          | '\'' -> "'\\''," | '\\' -> "'\\\\',"
          | c when Char.code c < 0x20 || Char.code c >= 0x7F -> Printf.sprintf "'\\%03o'," (Char.code c)
          | c -> Printf.sprintf "'%c'," c)) s;
  Buffer.add_string b "0}; return text; }()";
  Buffer.contents b

let c_string s =
  let s = Syntax.Own_member.written s in
  if String.length s > longest_literal then long_string s else
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  (* a lone surrogate's 3 bytes (ED A0..BF xx, which a str may hold) as octal escapes: raw, they
     are no valid UTF-8 source (clang's -Winvalid-source-encoding); an escape is the byte itself
     on every compiler, and an octal one takes at most 3 digits, so no digit after it joins it *)
  let n = String.length s in
  let surrogate_left = ref 0 in
  String.iteri (fun i c ->
      if !surrogate_left = 0 && c = '\xED' && i + 2 < n && Char.code s.[i + 1] >= 0xA0 then surrogate_left := 3;
      match c with
      | c when !surrogate_left > 0 -> decr surrogate_left; Buffer.add_string b (Printf.sprintf "\\%03o" (Char.code c))
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\t' -> Buffer.add_string b "\\t"
      | '\r' -> Buffer.add_string b "\\r"
      | c when Char.code c < 0x20 || Char.code c = 0x7F -> Buffer.add_string b (Printf.sprintf "\\%03o" (Char.code c))
      | c -> Buffer.add_char b c) s;
  Buffer.add_char b '"';
  Buffer.contents b

(* A str literal of one character as a char32_t ('(' is U'('), or none: what s[i] == "(" compares
   the code point at i with (snakehead::str::code_at). *)
let code_point_literal s =
  let s = Syntax.Own_member.written s in
  let n = String.length s in
  if n = 0 then None
  else begin
    let b k = Char.code s.[k] in
    let size, c =
      if b 0 < 0x80 then (1, b 0)
      else if n >= 2 && b 0 < 0xE0 then (2, ((b 0 land 0x1F) lsl 6) lor (b 1 land 0x3F))
      else if n >= 3 && b 0 < 0xF0 then (3, ((b 0 land 0x0F) lsl 12) lor ((b 1 land 0x3F) lsl 6) lor (b 2 land 0x3F))
      else if n >= 4 then (4, ((b 0 land 0x07) lsl 18) lor ((b 1 land 0x3F) lsl 12) lor ((b 2 land 0x3F) lsl 6) lor (b 3 land 0x3F))
      else (0, 0) in
    if size <> n then None
    else
      Some (C.Id (match s with
          | "'" -> "U'\\''" | "\\" -> "U'\\\\'" | "\n" -> "U'\\n'" | "\t" -> "U'\\t'" | "\r" -> "U'\\r'"
          | _ when c < 0x20 || c = 0x7F || (c >= 0xD800 && c < 0xE000) -> Printf.sprintf "char32_t{0x%X}" c
          | _ -> "U'" ^ s ^ "'"))
  end

(* A literal with a NUL inside, which a C string literal would end at: UTF-8 with its length. *)
let text_with_nul s =
  let s = Syntax.Own_member.written s in
  need "string_view";
  C.Call (C.Id "std::string_view", [ C.Id (c_string s); C.Id (string_of_int (String.length s)) ])

(* A bytes literal: its one object, in the program's data (snakehead::bytes_literal; a NUL may be among
   its bytes), each byte outside printable ASCII an octal escape (no source encoding is assumed). The
   header is for MSVC's module form, which finds std::string_view's operators only where it is. *)
let bytes_literal s =
  need "string_view";
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter (fun c ->
      match c with
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '?' -> Buffer.add_string b "\\?"   (* no trigraph *)
      | c when Char.code c < 0x20 || Char.code c >= 0x7F -> Buffer.add_string b (Printf.sprintf "\\%03o" (Char.code c))
      | c -> Buffer.add_char b c) s;
  Buffer.add_char b '"';
  C.Call (C.Id (Printf.sprintf "snakehead::bytes_literal<%s>" (Buffer.contents b)), [])

let int_literal n =
  if Syntax.Int_mode.narrow () && n = -2147483648L then "(-2147483647 - 1)"
  else if Int64.compare n 2147483647L <= 0 && Int64.compare n (-2147483647L) >= 0 then Int64.to_string n
  else if n = Int64.min_int then
    (* C++ has no literal of it: -9223372036854775808 negates a literal beyond int64 *)
    (need "cstdint"; "(-std::int64_t{9223372036854775807} - 1)")
  else (need "cstdint"; "std::int64_t{" ^ Int64.to_string n ^ "}")

let float_literal f text =
  let text = String.concat "" (String.split_on_char '_' text) in
  if Float.is_nan f then (need "limits"; (if Float.sign_bit f then "-" else "") ^ "std::numeric_limits<double>::quiet_NaN()")
  else if Float.abs f = Float.infinity then
    (need "limits"; (if f < 0.0 then "-" else "") ^ "std::numeric_limits<double>::infinity()")
  else if text <> "" then text
  else
    let rec find p = let s = Printf.sprintf "%.*g" p f in if p >= 17 || float_of_string s = f then s else find (p + 1) in
    let s = find 1 in
    if String.contains s '.' || String.contains s 'e' || String.contains s 'n' || String.contains s 'i' then s else s ^ ".0"

(* A value that can refer to a heap object: storing it into the heap needs the write barrier. *)
let rec holds_references = function
  | TInt -> !Syntax.Int_mode.bigint   (* a big int is a Big on the heap *)
  | TFloat | TBool | TNone | TEnum _ | TFixed _ | TExcType | TType _ -> false   (* (a class: its descriptor, no object; a traceback is one) *)
  | TClass c when c.value -> List.exists (fun (f : field) -> holds_references f.fty) c.fields
  | TTuple ts | TUnion ts -> List.exists holds_references ts
  | TLiteral (b, _) -> holds_references b
  | TMaybe t -> holds_references (or_none t)
  | _ -> true

(* A value stored into the heap or a root, through the write barrier when its type holds
   references (snakehead::shaded); a literal of C++ int or bool is a small int or no
   reference, and needs none. *)
let shaded_store ty (c : C.expr) =
  let literal = match c with
    | C.Id s ->
      (* at most 18 digits: inside the small range *)
      s = "true" || s = "false"
      || (s <> "" && String.length s <= 19 && String.for_all (fun ch -> (ch >= '0' && ch <= '9') || ch = '-') s
          && String.length (if s.[0] = '-' then String.sub s 1 (String.length s - 1) else s) <= 18)
    | C.Call (C.Id "snakehead::small", _) -> true   (* an int proven small (Lexpr_values.int_value) *)
    | _ -> false in
  if holds_references ty && not literal then C.Call (C.Id "snakehead::shaded", [ c ]) else c

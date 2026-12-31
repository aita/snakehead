(* SPDX-License-Identifier: MIT *)
(* The header form (snakehead build --cxx-modules=off, cxx-modules = false in [build]): a module's C++ as an
   ordinary header and source instead of a C++20 module.

   The header (`m.hpp`, `#pragma once`) holds what a file including it compiles or names: the
   standard headers, the runtime's (`snakehead/snakehead.hpp`), the host headers and the headers of the
   modules it imports, then the namespace with its classes, Enums, constants (`inline
   constexpr`), inline functions, templates, and a declaration of each other function. The
   source (`m.cpp`) includes the header and holds what must be defined once: the bodies of the
   functions that are not inline, constexpr or templates (namespace-scope functions, and the
   member functions of the classes that are not templates, defined out of line), and the
   descriptors and collector types of the heap classes. The one entity with internal linkage the generated code has, an exception
   class's registration of its __str__, goes to the source, so nothing of the kind lands in a
   header. *)

open Cpp

let words s = String.split_on_char ' ' s

(* A namespace-scope function a file using it compiles a copy of: it stays in the header
   (and, with modules, in the interface an importer reads). *)
let copied (f : func) =
  List.exists (fun w -> w = "inline" || w = "constexpr" || w = "consteval" || w = "template" || String.starts_with ~prefix:"template<" w)
    (words f.prefix @ words f.ret)

(* A parameter without its default argument (the declaration in the header has it, and a
   definition may not repeat it): "T x = 3" is "T x". *)
let strip_default p =
  let n = String.length p in
  let rec find i quote =
    if i + 3 > n then p
    else if quote then find (if p.[i] = '\\' then i + 2 else i + 1) (p.[i] <> '"')
    else if p.[i] = '"' then find (i + 1) true
    else if String.sub p i 3 = " = " then String.sub p 0 i
    else find (i + 1) false
  in
  find 0 false

let contains s sub =
  let n = String.length s and k = String.length sub in
  let rec go i = i + k <= n && (String.sub s i k = sub || go (i + 1)) in
  go 0

(* A member function defined after its class (`Cls::f`): declared in the class already. *)
let is_member_definition (f : func) = contains f.name "::"

(* A full explicit specialisation (`template <> inline`, `template <> template <> inline`: no
   template parameter left) of a member function of a class template, named with the class's
   type arguments (`Box<snakehead::Int>::twice`). *)
let is_class_template_member_specialization (f : func) =
  let ws = List.filter (fun w -> w <> "") (words f.prefix) in
  List.mem "<>" ws
  && List.for_all (fun w -> w = "template" || w = "<>" || w = "inline") ws
  && (* the last `::` outside angle brackets (`double_<snakehead::Int>` has none) *)
  (let n = String.length f.name in
   let rec last i depth found =
     if i >= n then found
     else match f.name.[i] with
       | '<' -> last (i + 1) (depth + 1) found
       | '>' -> last (i + 1) (depth - 1) found
       | ':' when depth = 0 && i + 1 < n && f.name.[i + 1] = ':' -> last (i + 2) depth (Some i)
       | _ -> last (i + 1) depth found in
   match last 0 0 None with
   | Some k -> String.contains (String.sub f.name 0 k) '<'
   | None -> false)

(* The definition of a heap class's collector type (`const snakehead::GcType C::gc_type{...}`) and
   of its descriptor (`const snakehead::Descriptor C::descriptor{...}`), which follows it: one, in
   the source, unless the class is a template. An explicit specialisation's (`template <> ...`)
   is one definition, so it goes to the source too. *)
let without_specialization_prefix t =
  if String.starts_with ~prefix:"template <> " t then String.sub t (String.length "template <> ") (String.length t - String.length "template <> ")
  else t
let is_gc_type_definition t = String.starts_with ~prefix:"const snakehead::GcType " (without_specialization_prefix t)
let is_descriptor_definition t = String.starts_with ~prefix:"const snakehead::Descriptor " (without_specialization_prefix t)

(* snakehead.ffi's libraries and symbols (Lowering.Ffi_cpp: `void* const ffi_lib_x_ = ...`),
   looked up when the program starts, defined once, in the source; and the pointers the C
   translation unit defines (`extern "C" int ( *const snakehead_ffi_x_f)(int);`), declared
   there beside the wrappers that use them. *)
let is_ffi_definition t =
  String.starts_with ~prefix:"void* const ffi_" t
  (* what points an extern "Python" function's C at the program's, before main *)
  || String.starts_with ~prefix:"static const bool ffi_python_" t
  || (String.starts_with ~prefix:"extern \"C\" " t && contains t "(*const snakehead_ffi_")

(* What else the C translation unit gives (snakehead_ffi_const_..., _layout_..., _by_value_...:
   functions and arrays with C linkage): declared in the interface, whose constants and templates
   name them, and again beside the functions that use them, since a declaration of the global
   module's is not visible in a module's implementation unit. *)
let is_ffi_declaration t =
  String.starts_with ~prefix:"extern \"C\" " t && contains t "snakehead_ffi_" && not (contains t "(*const snakehead_ffi_")

(* A class's registration of its own __str__ or __repr__ for the text of exceptions (Lowering.Decls: `static const bool
   C_str_registered_ = snakehead::register_exception_str(...)`): beside the descriptor, in the
   source or the implementation unit, never in an interface (it has internal linkage). *)
let is_str_registration t =
  String.starts_with ~prefix:"static const bool " t && List.exists (contains t) [ "_str_registered_ = snakehead::register_exception_str"; "_repr_registered_ = snakehead::register_exception_repr";
                               "_str_registered_ = snakehead::register_object_str"; "_repr_registered_ = snakehead::register_object_repr" ]

(* A module's record for a host (Lowering.Register_cpp), which starts with this comment: a function, declared
   in the header, whose definition goes to the source or the implementation unit. *)
let record_mark = "// The module's public functions and classes by name, for a host (snakehead/program.hpp)."
let is_record_definition t = String.starts_with ~prefix:record_mark t

(* The names of a class for dynamic code (Lowering.Dyn_tables), which start with this comment and end with their
   registration: nothing else names them, so they are the source's or the implementation unit's, and no
   importer compiles them again. *)
let is_dynamic_table t = String.starts_with ~prefix:"// the names of class " t && contains t " for dynamic code (snakehead::dyn::ClassTable)"
let own_table t =
  let line l = if List.exists (fun prefix -> String.starts_with ~prefix l) [ "inline const "; "inline snakehead::dyn::PickledClass " ] then "static" ^ String.sub l 6 (String.length l - 6) else l in
  String.concat "\n" (List.map line (String.split_on_char '\n' t))

let rec collapse_blanks = function
  | DBlank :: (DBlank :: _ as rest) -> collapse_blanks rest
  | d :: rest -> d :: collapse_blanks rest
  | [] -> []

let trim ds =
  let rec drop = function DBlank :: r -> drop r | r -> r in
  List.rev (drop (List.rev (drop (collapse_blanks ds))))

(* A template (a generic class): an importer instantiates it, so its member functions stay in
   the header or the interface ([split_template_struct]). *)
let is_template_struct name = String.starts_with ~prefix:"template" name

let drop_words drop s = String.concat " " (List.filter (fun w -> w <> "" && not (List.mem w drop)) (words s))

(* What a member function's out-of-line definition (`Cls::f`) keeps of its declaration: no
   `virtual`, `explicit`, `static`, `override` or `final`, no default arguments. *)
let member_definition cls (f : func) =
  let prefix = drop_words [ "virtual"; "explicit"; "static" ] f.prefix in
  let qual = drop_words [ "override"; "final" ] f.qual in
  { f with name = cls ^ "::" ^ f.name; params = List.map strip_default f.params;
           prefix = (if prefix = "" then "" else prefix ^ " "); qual = (if qual = "" then "" else " " ^ qual) }

(* A member function's declaration in its class: its comment (the Python line and signature),
   then the declaration with its defaults. *)
let member_declaration (f : func) =
  List.map (fun l -> MText (Emit.comment_line l)) f.comment @ [ MText (f.prefix ^ Emit.signature f ^ ";") ]

(* A class's member functions move out of it (declared in the class, defined in the source or
   the implementation unit) unless the class (see [split_template_struct]) or the function is a
   template or the function is inline or constexpr (COMPILER.md "Build speed", S2): a method's body is then compiled by its
   module alone, and an edit of it leaves the header (or the interface) unchanged. *)
let split_struct (comment, name, base, members, src) : decl list * decl list =
  let moved = ref [] in
  (* "values final": the class's name is its first word *)
  let cls = match words name with n :: _ -> n | [] -> name in
  let members = List.concat_map (function
      | MFunc f when not (copied f) ->
        moved := DFunc (member_definition cls f) :: DBlank :: !moved;
        member_declaration f
      | m -> [ m ]) members in
  ([ DStruct (comment, name, base, members, src) ], List.rev !moved)

(* A template's head and the arguments that name its class: "template <class T, Concept U>"
   gives "T, U" ("class... Ts" gives "Ts..."). *)
let template_arguments head =
  let inner = match (String.index_opt head '<', String.rindex_opt head '>') with
    | Some a, Some b when b > a -> String.sub head (a + 1) (b - a - 1)
    | _ -> "" in
  String.concat ", " (List.map (fun p ->
      let ws = List.filter (fun w -> w <> "") (words (String.trim p)) in
      let pack = List.exists (fun w -> String.ends_with ~suffix:"..." w) ws in
      match List.rev ws with
      | n :: _ -> if pack then n ^ "..." else n
      | [] -> "") (String.split_on_char ',' inner))

(* A generic class's member functions move out of it too, but stay beside it (in the header,
   or the interface), since an importer instantiates them: `template <class T> R C<T>::f(...)`
   after the class. Defined in their class they are implicitly inline, and MSVC's dev build
   (/Od /Ob1) inlines them without writing an inline-frame record, so an error in one was
   reported at the line of its call (a generic generator's `raise` in its `finally` at
   its `try:`). *)
let split_template_struct (comment, name, base, members, src) : decl list * decl list =
  let k = String.index name '>' in
  let head = String.sub name 0 (k + 1) in
  (* the head is read back from the class's name: parameters of a class, a pack or a concept
     without arguments only. A default argument, a concept with arguments or a requires clause
     is never emitted; were one emitted, the split must not misread it. *)
  let inner = String.sub head 0 (String.length head - 1) in
  let after = String.sub name (k + 1) (String.length name - k - 1) in
  let first_word s = match words (String.trim s) with w :: _ -> w | [] -> "" in
  if String.contains inner '=' || String.contains inner '(' || String.contains inner '>'
     || String.index_from_opt inner (String.index inner '<' + 1) '<' <> None
     || first_word after = "requires" then
    failwith ("internal error: a template head split cannot read: " ^ name);
  let cls = match words (String.trim after) with
    | n :: _ -> n | [] -> name in
  (* a partial specialisation (`template <class U> struct C<Int, U>`) names its class with
     its own arguments, up to the last `>` (they may hold spaces after commas) *)
  let cls = if String.contains cls '<' then
      (let a = String.trim after in String.sub a 0 (String.rindex a '>' + 1))
    else cls ^ "<" ^ template_arguments head ^ ">" in
  let moved = ref [] in
  let members = List.concat_map (function
      | MFunc f when not (copied f) ->
        let d = member_definition cls f in
        moved := DFunc { d with prefix = head ^ " " ^ d.prefix } :: DBlank :: !moved;
        member_declaration f
      | m -> [ m ]) members in
  (DStruct (comment, name, base, members, src) :: List.rev !moved @ (if !moved = [] then [] else [ DBlank ]), [])

(* An explicit specialisation of a class template (`template <> struct C<Int>`, of a
   constrained generic generator): an ordinary class definition, not a template, so its member
   functions move out of it as a normal class's do, named `C<Int>::f`. *)
let split_specialization_struct (comment, name, base, members, src) : decl list * decl list =
  let after = String.trim (without_specialization_prefix name) in
  (* the class is the name with its type arguments; those may hold spaces after commas
     (`C<Int, double>`), so take up to the last `>` rather than the first word *)
  let cls = match String.rindex_opt after '>' with
    | Some k -> String.trim (String.sub after 0 (k + 1))
    | None -> after in
  let moved = ref [] in
  let members = List.concat_map (function
      | MFunc f when not (copied f) ->
        moved := DFunc (member_definition cls f) :: DBlank :: !moved;
        member_declaration f
      | m -> [ m ]) members in
  ([ DStruct (comment, name, base, members, src) ], List.rev !moved)

(* A header whose classes' member functions stay in it (a release build without link-time optimisation, which then
   still inlines a method into other modules: COMPILER.md "Build speed", S2, B4b): each one inline, but after the
   last declaration and not in its class, since a body may make a generator or a closure whose struct comes
   after the class. A generic class keeps them inside. *)
let inline_members (decls : decl list) : decl list =
  let rec out d = match d with
    | DStruct (comment, name, base, ms, src) when not (is_template_struct name) -> split_struct (comment, name, base, ms, src)
    | DStruct (comment, name, base, ms, src) when String.starts_with ~prefix:"template <> " name -> split_specialization_struct (comment, name, base, ms, src)
    | DNamespace (n, exported, ds) ->
      let hs, ms = List.split (List.map out ds) in
      let ms = List.concat ms in
      ([ DNamespace (n, exported, List.concat hs) ], if ms = [] then [] else [ DNamespace (n, exported, trim ms) ])
    | DComment _ | DText _ | DFunc _ | DStruct _ | DBlank -> ([ d ], []) in
  let hs, ms = List.split (List.map out decls) in
  let inline = List.map (function DFunc f -> DFunc { f with prefix = "inline " ^ f.prefix } | d -> d) in
  let rec merged = function
    | DNamespace (n, e, a) :: DNamespace (n', _, b) :: rest when n = n' -> merged (DNamespace (n, e, a @ [ DBlank ] @ b) :: rest)
    | DNamespace (n, e, a) :: rest -> DNamespace (n, e, inline a) :: merged rest
    | d :: rest -> d :: merged rest
    | [] -> [] in
  List.concat hs @ (match merged (List.concat ms) with [] -> [] | ms -> DBlank :: ms)

(* What a declaration leaves in the header, and what it puts in the source. With [members]
   false a class keeps its member functions ([inline_members] has moved them). [templates] (default: [members]): the same for the
   generic classes. *)
let rec split_decl ?(members = true) ?(templates = members) d : decl list * decl list =
  match d with
  | DFunc f when copied f -> ([ d ], [])
  | DFunc f when is_member_definition f -> ([], [ DBlank; d ])
  | DFunc f ->
    (* the declaration keeps the comment (the Python line and signature) and the defaults *)
    ([ DComment f.comment; DText (f.prefix ^ Emit.signature f ^ ";") ],
     [ DBlank; DFunc { f with params = List.map strip_default f.params } ])
  | DText t when is_gc_type_definition t -> ([], [ DBlank; d ])
  | DText t when is_descriptor_definition t -> ([], [ d ])
  | DText t when (is_str_registration t || is_record_definition t) -> ([], [ d ])
  | DText t when is_dynamic_table t -> ([], [ DBlank; DText (own_table t) ])
  | DText t when is_ffi_definition t -> ([], [ d ])
  | DText t when is_ffi_declaration t -> ([ d ], [ d ])
  | DText t when String.starts_with ~prefix:"constexpr " t -> ([ DText ("inline " ^ t) ], [])
  | DStruct (comment, name, base, ms, src) when members && not (is_template_struct name) -> split_struct (comment, name, base, ms, src)
  | DStruct (comment, name, base, ms, src) when members && String.starts_with ~prefix:"template <> " name ->
    split_specialization_struct (comment, name, base, ms, src)
  | DStruct (comment, name, base, ms, src) when templates && String.starts_with ~prefix:"template <" name ->
    split_template_struct (comment, name, base, ms, src)
  | DNamespace (n, _, ds) ->
    let hs, ss = List.split (List.map (split_decl ~members ~templates) ds) in
    let hs = trim (List.concat hs) and ss = trim (List.concat ss) in
    ((if hs = [] then [] else [ DNamespace (n, false, hs) ]), if ss = [] then [] else [ DNamespace (n, false, ss) ])
  | DComment _ | DText _ | DStruct _ | DBlank -> ([ d ], [])

(* What the collector and reflection read of the classes, and no line of the program's: a source has it at its end. *)
let is_table = function
  | DText t -> not (String.starts_with ~prefix:"template" t) && (is_gc_type_definition t || is_descriptor_definition t || is_str_registration t || is_dynamic_table t)
  | DFunc f -> f.prefix = "" && String.ends_with ~suffix:"::trace_fields" f.name
  | _ -> false

let tables_last (ds : decl list) =
  let inside = List.concat_map (function DNamespace (_, _, ds) -> List.filter is_table ds | _ -> []) ds in
  if inside = [] then ds
  else begin
    (* (one blank line before each class's) *)
    let spaced = List.concat_map (function DFunc _ as d -> [ DBlank; d; DBlank ] | d -> [ d ]) inside in
    let tables = [ DBlank; DComment [ "---- The classes' tables: for the collector and for reflection ----" ]; DBlank ] @ spaced in
    let rec go = function
      | DNamespace (n, e, ds) :: rest ->
        let own = List.filter (fun d -> not (is_table d)) ds in
        if List.exists (function DNamespace _ -> true | _ -> false) rest then
          (match trim own with [] -> go rest | own -> DNamespace (n, e, own) :: go rest)
        else DNamespace (n, e, trim (own @ tables)) :: rest
      | d :: rest -> d :: go rest
      | [] -> [] in
    go ds
  end

(* [f], a module's C++ (its module form), as its header and its source. [header_name] is the
   header's file name; [imports] are the headers of the program's modules it imports, and
   [closure] those of its whole import closure, each after the ones it includes: the source
   includes them all before its own header, so that each header's includes of the others find
   it included already (`#pragma once`) and includes nest two deep, not as deep as the chain of
   imports (clang stops at 200; COMPILER.md "The header form"). [members]: as [split_decl]. *)
let split ?(members = true) (f : file) ~header_name ~imports ~closure : file * file =
  let hs, ss = List.split (List.map (split_decl ~members) (if members then f.decls else inline_members f.decls)) in
  let header = { f with pragma_once = true; module_name = None; imports = [];
                        local_includes = ("snakehead/snakehead.hpp" :: f.local_includes) @ imports;
                        decls = List.concat hs } in
  let source = { header = f.header; pragma_once = false; includes = []; local_includes = closure @ [ header_name ];
                 module_name = None; imports = []; decls = tables_last (List.concat ss); names = [] } in
  (header, source)

(* -- the module form: interface and implementation units (COMPILER.md "Build speed", S2) ------ *)

(* What a declaration leaves in the module interface unit, and what it puts in the
   implementation unit: as [split_decl], except that constants stay as they are and the
   namespaces keep whether they are exported. [templates]: as [split_decl]'s (a class that is
   not a template always moves its member functions to the implementation unit).

   An explicit specialisation of a class template's member function (`template <> inline
   snakehead::Int Box<snakehead::Int>::twice()`, a constrained generic class's combination)
   is declared in the interface, where it was defined, and defined once, without
   `inline`, in the implementation unit, as a member function of a class that is not a
   template. MSVC (19.43) emits no definition of such a specialisation defined inline in an
   interface, neither in the interface's object nor in an importer's or the implementation
   unit's, which reference it: the link failed. Clang took either. *)
let rec split_module_decl ~templates d : decl list * decl list =
  match d with
  | DText t when String.starts_with ~prefix:"constexpr " t -> ([ d ], [])
  | DFunc f when templates && is_class_template_member_specialization f ->
    let prefix = drop_words [ "inline" ] f.prefix ^ " " in
    ([ DComment f.comment; DText (prefix ^ Emit.signature f ^ ";") ], [ DBlank; DFunc { f with prefix } ])
  | DNamespace (n, exported, ds) ->
    let hs, ss = List.split (List.map (split_module_decl ~templates) ds) in
    let hs = trim (List.concat hs) and ss = trim (List.concat ss) in
    ((if hs = [] then [] else [ DNamespace (n, exported, hs) ]), if ss = [] then [] else [ DNamespace (n, false, ss) ])
  | _ -> split_decl ~templates d

(* [f], a module's C++ as one module interface unit, as its interface unit (`export module m;`:
   the declarations, what importers read from its BMI) and its implementation unit (`module m;`,
   emitted with [Emit.file ~implementation:true]: the bodies, which no importer reads). The
   implementation unit repeats the interface's headers (its global module fragment) and
   imports. *)
let split_module ?(templates = true) (f : file) : file * file =
  let hs, ss = List.split (List.map (split_module_decl ~templates) f.decls) in
  ({ f with decls = List.concat hs }, { f with decls = tables_last (List.concat ss) })

(* The generated entry point, which includes the first module's header instead of importing
   the modules, after the headers of its import closure ([closure], as [split]'s). *)
let entry_point (f : file) ~header_name ~closure : file =
  let first = match f.header with l :: _ -> l | [] -> "" in
  let first = match String.index_opt first ')' with Some k -> String.sub first 0 (k + 1) ^ "." | None -> first in
  { f with header = [ first ]; imports = []; local_includes = closure @ [ header_name ] }

(* -- a source in parts ------------------------------------------------------------------------- *)

(* A source of more text than this is several: its compiler holds a unit whole, and compiles units at once. (The tests lower
   it, so that small programs are in parts too.) *)
let part_size = Option.value (Option.bind (Sys.getenv_opt "SNAKEHEAD_PART_SIZE") int_of_string_opt) ~default:2_500_000

(* The parts of a module's source (m.cpp, m.2.cpp, ...). It has definitions alone, whose declarations are in the header: any
   function may start a part. The declarations it has all the same, of C functions (Ffi_cpp), each part has. What stands outside the module's namespace stays in the first. *)
let parts (source : file) : file list =
  let size = List.fold_left (fun n d -> n + Spelling.text_size d) 0 source.decls in
  if size <= part_size then [ source ]
  else begin
    let limit = size / (1 + (size / part_size)) + 1 in
    (* (a function goes with the comment and the blank line before it) *)
    let rec chunks acc part n = function
      | [] -> List.rev (if part = [] then acc else List.rev part :: acc)
      | DBlank :: rest when n >= limit && (match part with DFunc _ :: _ -> true | _ -> false) -> chunks (List.rev part :: acc) [] 0 rest
      | d :: rest -> chunks acc (d :: part) (n + Spelling.text_size d) rest in
    let inside = List.filter_map (function DNamespace (n, e, ds) -> Some (n, e, ds, List.fold_left (fun n d -> n + Spelling.text_size d) 0 ds) | _ -> None) source.decls in
    match List.sort (fun (_, _, _, a) (_, _, _, b) -> compare b a) inside with
    | [] -> [ source ]
    | (name, exported, all, _) :: _ ->
      match chunks [] [] 0 all with
      | [] -> [ source ]
      | first :: rest ->
        { source with decls = List.map (function DNamespace (_, _, ds) when ds == all -> DNamespace (name, exported, first) | d -> d) source.decls }
        :: List.map (fun ds ->
            let declared = List.filter (function DText t -> String.starts_with ~prefix:"extern " t | _ -> false) all in
            let ds = List.filter (fun d -> not (List.memq d declared)) ds in
            { source with decls = [ DNamespace (name, exported, declared @ ds) ] }) rest
  end

(* -- what a header need not say ---------------------------------------------------------------- *)

(* A closure's struct: <function>_closure_<n> (Lower.Decls) *)
let is_closure_struct = function
  | DStruct (_, name, _, _, _) when String.for_all Spelling.is_ident_char name -> (
    match String.rindex_opt name '_' with
    | Some k ->
      let before = String.sub name 0 k in
      k + 1 < String.length name && String.ends_with ~suffix:"_closure" before
      && String.for_all Spelling.is_digit (String.sub name (k + 1) (String.length name - k - 1))
    | None -> false)
  | _ -> false

(* The structs of the closures that nothing else in the header names go to the sources, each to those of [parts] that name it (or
   name one that does): only the functions that make a closure know it, and every module that imports this one read them all, half of
   the text of a large program's headers. *)
let hide_closures (header : file) (parts : file list) : file * file list =
  let words d =
    let found = Hashtbl.create 16 in
    Spelling.decl_texts ~bodies:true (fun t -> Spelling.words (fun i e _ -> Hashtbl.replace found (String.sub t i (e - i)) ()) t) ignore d;
    found in
  let closures = Hashtbl.create 64 and order = ref [] in
  let rec find ns = function
    | DNamespace (n, _, ds) -> List.iter (find (ns @ [ n ])) ds
    | DStruct (_, name, _, _, _) as d when is_closure_struct d && List.length ns = 1 ->
      Hashtbl.replace closures name (List.hd ns, d, words d); order := name :: !order
    | _ -> () in
  List.iter (find []) header.decls;
  if !order = [] then (header, parts)
  else begin
    let order = List.rev !order in
    (* the closures that these declarations name, and those that these name *)
    let reached ds =
      let got = Hashtbl.create 64 in
      let rec name w = if Hashtbl.mem closures w && not (Hashtbl.mem got w) then begin
          Hashtbl.replace got w ();
          let _, _, ws = Hashtbl.find closures w in Hashtbl.iter (fun w () -> name w) ws
        end in
      let rec go = function
        | DNamespace (_, _, ds) -> List.iter go ds
        | d when is_closure_struct d -> ()
        | d -> Hashtbl.iter (fun w () -> name w) (words d) in
      List.iter go ds;
      got in
    let public = reached header.decls in
    let hidden = function
      | DStruct (_, n, _, _, _) as d -> is_closure_struct d && Hashtbl.mem closures n && not (Hashtbl.mem public n)
      | _ -> false in
    let rec without = function
      | DNamespace (n, e, ds) -> DNamespace (n, e, blanks (List.map without (List.filter (fun d -> not (hidden d)) ds)))
      | d -> d
    and blanks = function
      | DBlank :: (DBlank :: _ as rest) -> blanks rest
      | d :: rest -> d :: blanks rest
      | [] -> [] in
    let give (f : file) =
      let named = reached f.decls in
      match List.filter_map (fun n ->
          let ns, d, _ = Hashtbl.find closures n in
          if Hashtbl.mem named n && not (Hashtbl.mem public n) then Some (ns, d) else None) order with
      | [] -> f
      | (ns, _) :: _ as mine -> { f with decls = DNamespace (ns, false, List.concat_map (fun (_, d) -> [ d; DBlank ]) mine) :: f.decls } in
    ({ header with decls = List.map without header.decls }, List.map give parts)
  end

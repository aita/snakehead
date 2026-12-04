(* The header form (snakehead build --no-modules, build(modules=False)): a module's C++ as an
   ordinary header and source instead of a C++20 module.

   The header (`m.hpp`, `#pragma once`) holds what a file including it compiles or names: the
   standard headers, the runtime's (`snakehead/snakehead.hpp`), the host headers and the headers of the
   modules it imports, then the namespace with its classes, Enums, constants (`inline
   constexpr`), inline functions, templates, and a declaration of each other function. The
   source (`m.cpp`) includes the header and holds what must be defined once: the bodies of the
   functions that are not inline, constexpr or templates (namespace-scope functions, and the
   member functions of the classes that are not templates, defined out of line), and the
   descriptors and collector types of the heap classes. The generated code has no entity with internal linkage, so nothing of the kind
   lands in a header. *)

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

(* The definition of a heap class's collector type (`const snakehead::GcType C::gc_type{...}`) and
   of its descriptor (`const snakehead::Descriptor C::descriptor{...}`), which follows it: one, in
   the source, unless the class is a template. *)
let is_gc_type_definition t = String.starts_with ~prefix:"const snakehead::GcType " t
let is_descriptor_definition t = String.starts_with ~prefix:"const snakehead::Descriptor " t

let rec collapse_blanks = function
  | DBlank :: (DBlank :: _ as rest) -> collapse_blanks rest
  | d :: rest -> d :: collapse_blanks rest
  | [] -> []

let trim ds =
  let rec drop = function DBlank :: r -> drop r | r -> r in
  List.rev (drop (List.rev (drop (collapse_blanks ds))))

(* A struct whose members stay defined inside it: a template (a generic class), which an
   importer instantiates. *)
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
   the implementation unit) unless the class or the function is a template or the function is
   inline or constexpr (COMPILER.md "Build speed", S2): a method's body is then compiled by its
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

(* What a declaration leaves in the header, and what it puts in the source. With [members]
   false a class keeps its member functions defined inside it (implicitly inline): a release
   build without link-time optimisation then still inlines a method into other modules
   (COMPILER.md "Build speed", S2, B4b). *)
let rec split_decl ?(members = true) d : decl list * decl list =
  match d with
  | DFunc f when copied f -> ([ d ], [])
  | DFunc f when is_member_definition f -> ([], [ DBlank; d ])
  | DFunc f ->
    (* the declaration keeps the comment (the Python line and signature) and the defaults *)
    ([ DComment f.comment; DText (f.prefix ^ Emit.signature f ^ ";") ],
     [ DBlank; DFunc { f with params = List.map strip_default f.params } ])
  | DText t when is_gc_type_definition t -> ([], [ DBlank; d ])
  | DText t when is_descriptor_definition t -> ([], [ d ])
  | DText t when String.starts_with ~prefix:"constexpr " t -> ([ DText ("inline " ^ t) ], [])
  | DStruct (comment, name, base, ms, src) when members && not (is_template_struct name) -> split_struct (comment, name, base, ms, src)
  | DNamespace (n, _, ds) ->
    let hs, ss = List.split (List.map (split_decl ~members) ds) in
    let hs = trim (List.concat hs) and ss = trim (List.concat ss) in
    ((if hs = [] then [] else [ DNamespace (n, false, hs) ]), if ss = [] then [] else [ DNamespace (n, false, ss) ])
  | DComment _ | DText _ | DStruct _ | DBlank -> ([ d ], [])

(* [f], a module's C++ (its module form), as its header and its source. [header_name] is the
   header's file name; [imports] are the headers of the program's modules it imports, and
   [closure] those of its whole import closure, each after the ones it includes: the source
   includes them all before its own header, so that each header's includes of the others find
   it included already (`#pragma once`) and includes nest two deep, not as deep as the chain of
   imports (clang stops at 200; COMPILER.md "The header form"). [members]: as [split_decl]. *)
let split ?(members = true) (f : file) ~header_name ~imports ~closure : file * file =
  let hs, ss = List.split (List.map (split_decl ~members) f.decls) in
  let header = { f with pragma_once = true; module_name = None; imports = [];
                        local_includes = ("snakehead/snakehead.hpp" :: f.local_includes) @ imports;
                        decls = List.concat hs } in
  let source = { header = f.header; pragma_once = false; includes = []; local_includes = closure @ [ header_name ];
                 module_name = None; imports = []; decls = List.concat ss } in
  (header, source)

(* -- the module form: interface and implementation units (COMPILER.md "Build speed", S2) ------ *)

(* What a declaration leaves in the module interface unit, and what it puts in the
   implementation unit: as [split_decl], except that constants stay as they are and the
   namespaces keep whether they are exported. *)
let rec split_module_decl d : decl list * decl list =
  match d with
  | DText t when String.starts_with ~prefix:"constexpr " t -> ([ d ], [])
  | DNamespace (n, exported, ds) ->
    let hs, ss = List.split (List.map split_module_decl ds) in
    let hs = trim (List.concat hs) and ss = trim (List.concat ss) in
    ((if hs = [] then [] else [ DNamespace (n, exported, hs) ]), if ss = [] then [] else [ DNamespace (n, false, ss) ])
  | _ -> split_decl d

(* [f], a module's C++ as one module interface unit, as its interface unit (`export module m;`:
   the declarations, what importers read from its BMI) and its implementation unit (`module m;`,
   emitted with [Emit.file ~implementation:true]: the bodies, which no importer reads). The
   implementation unit repeats the interface's headers (its global module fragment) and
   imports. *)
let split_module (f : file) : file * file =
  let hs, ss = List.split (List.map split_module_decl f.decls) in
  ({ f with decls = List.concat hs }, { f with decls = List.concat ss })

(* The generated entry point, which includes the first module's header instead of importing
   the modules, after the headers of its import closure ([closure], as [split]'s). *)
let entry_point (f : file) ~header_name ~closure : file =
  let first = match f.header with l :: _ -> l | [] -> "" in
  let first = match String.index_opt first ')' with Some k -> String.sub first 0 (k + 1) ^ "." | None -> first in
  { f with header = [ first ]; imports = []; local_includes = closure @ [ header_name ] }

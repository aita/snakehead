(* The header form (snakehead build --no-modules, build(modules=False)): a module's C++ as an
   ordinary header and source instead of a C++20 module.

   The header (`m.hpp`, `#pragma once`) holds what a file including it compiles or names: the
   standard headers, the runtime's (`snakehead/snakehead.hpp`), the host headers and the headers of the
   modules it imports, then the namespace with its classes, Enums, constants (`inline
   constexpr`), inline functions, templates, and a declaration of each other function. The
   source (`m.cpp`) includes the header and holds what must be defined once: the bodies of the
   functions that are not inline, constexpr or templates (namespace-scope functions, and the
   member functions defined after the classes), and the descriptors and collector types of the
   heap classes. The generated code has no entity with internal linkage, so nothing of the kind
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

(* What a declaration leaves in the header, and what it puts in the source. *)
let rec split_decl d : decl list * decl list =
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
  | DNamespace (n, _, ds) ->
    let hs, ss = List.split (List.map split_decl ds) in
    let hs = trim (List.concat hs) and ss = trim (List.concat ss) in
    ((if hs = [] then [] else [ DNamespace (n, false, hs) ]), if ss = [] then [] else [ DNamespace (n, false, ss) ])
  | DComment _ | DText _ | DStruct _ | DBlank -> ([ d ], [])

(* [f], a module's C++ (its module form), as its header and its source. [header_name] is the
   header's file name; [imports] are the headers of the program's modules it imports. *)
let split (f : file) ~header_name ~imports : file * file =
  let hs, ss = List.split (List.map split_decl f.decls) in
  let header = { f with pragma_once = true; module_name = None; imports = [];
                        local_includes = ("snakehead/snakehead.hpp" :: f.local_includes) @ imports;
                        decls = List.concat hs } in
  let source = { header = f.header; pragma_once = false; includes = []; local_includes = [ header_name ];
                 module_name = None; imports = []; decls = List.concat ss } in
  (header, source)

(* The generated entry point, which includes the first module's header instead of importing
   the modules. *)
let entry_point (f : file) ~header_name : file =
  let first = match f.header with l :: _ -> l | [] -> "" in
  let first = match String.index_opt first ')' with Some k -> String.sub first 0 (k + 1) ^ "." | None -> first in
  { f with header = [ first ]; imports = []; local_includes = [ header_name ] }

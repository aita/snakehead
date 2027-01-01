(* SPDX-License-Identifier: MIT *)
(* The C++ of an import cycle (PR 4b): the modules of a strongly connected component of the
   imports share one unit, since C++ modules (and headers) cannot import each other in a cycle.

   - One interface unit (`export module <first>.cycle_;`), or in the header form one header
     (`<first>.cycle_.hpp`), holds every member's declarations, each in its own namespace, as
     each member's own interface would (Split). A module's declarations keep their order; those
     of the members are interleaved where one needs another's: a base class, a value field, a
     constant, an Enum (what C++ needs complete, or defined, before its use). Every class of the
     cycle is declared first, so a pointer to another member's class needs nothing more in a
     declaration. A body needs the class itself, so the bodies come after every class ([body_last]).
   - Each member keeps its implementation unit (`module <first>.cycle_;`), or its source in the
     header form, which reads the whole unit: an edit of a body recompiles that member alone.
   - Each member keeps its module name through a forwarding module (`export module m; export
     import <first>.cycle_;`), or a forwarding header (`m.hpp` including the cycle's), so an
     importer, the entry point and a hand-written main still write `import m;`. *)

open Cpp

(* The C++ name of a cycle's unit: its first member's, and a part no Python module's C++ name
   ends with (Build rejects a program that has such a module). *)
let unit_name first = first ^ ".cycle_"

(* A piece of a member's declarations, in its namespace: what is moved as one. *)
type atom = {
  ns : string;
  exported : bool;
  decls : decl list;
  text : string;  (** the C++ it prints, read for the names of other members it uses *)
  defines : string option;  (** the name it defines, for the other members' uses *)
  cls : string option;  (** the forward declaration of the class it defines *)
}

(* The C++ of an import cycle that no order of its definitions compiles: the message. *)
exception Order of string

let is_ident c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_'

let starts p s = String.starts_with ~prefix:p s

(* The braces a line of C++ opens, less those it closes (not in literals or a comment). *)
let braces t =
  let n = String.length t in
  let rec go i depth quote =
    if i >= n then depth
    else
      let c = t.[i] in
      match quote with
      | Some q -> if c = '\\' then go (i + 2) depth quote else if c = q then go (i + 1) depth None else go (i + 1) depth quote
      | None ->
        if c = '"' || c = '\'' then go (i + 1) depth (Some c)
        else if c = '/' && i + 1 < n && t.[i + 1] = '/' then depth
        else if c = '{' then go (i + 1) (depth + 1) None
        else if c = '}' then go (i + 1) (depth - 1) None
        else go (i + 1) depth None in
  go 0 0 None

(* The identifier ending just before [k] in [t] (spaces skipped). *)
let ident_before t k =
  let rec skip i = if i > 0 && t.[i - 1] = ' ' then skip (i - 1) else i in
  let e = skip k in
  let rec back i = if i > 0 && is_ident t.[i - 1] then back (i - 1) else i in
  let b = back e in
  if b < e then Some (String.sub t b (e - b)) else None

let first_word s = match String.split_on_char ' ' (String.trim s) with w :: _ -> w | [] -> s

(* A class's name and its template head ("template <class T> Box final"). *)
let class_parts name =
  if starts "template <" name then
    let k = String.index name '>' in
    (String.sub name 0 (k + 1) ^ " ", first_word (String.sub name (k + 1) (String.length name - k - 1)))
  else ("", first_word name)

(* What a line of text defines at namespace scope: an Enum, a type alias, a function (declared or
   defined), a variable or a constant; none for a forward declaration or a comment. *)
let text_defines t =
  let t = String.trim t in
  let index c = String.index_opt t c in
  if t = "" || starts "//" t || starts "#" t then None
  else if starts "using " t then ident_before t (match index '=' with Some k -> k | None -> String.length t)
  else if starts "enum " t then
    let rest = String.sub t 5 (String.length t - 5) in
    let rest = if starts "class " rest then String.sub rest 6 (String.length rest - 6)
      else if starts "struct " rest then String.sub rest 7 (String.length rest - 7) else rest in
    let b = ref 0 in
    while !b < String.length rest && is_ident rest.[!b] do incr b done;
    if !b > 0 then Some (String.sub rest 0 !b) else None
  else if (starts "struct " t || starts "template" t) && String.ends_with ~suffix:";" t && index '{' = None && index '(' = None then None
  else
    let pos c = match index c with Some k -> k | None -> max_int in
    let paren = pos '(' and eq = min (pos '=') (pos '{') in
    if paren < eq then ident_before t paren
    else if eq < max_int then ident_before t eq
    else match index ';' with Some k -> ident_before t k | None -> None

let make_atom ns exported decls =
  let text = String.concat "" (List.map Emit.decl_text decls) in
  let defines, cls =
    match List.find_opt (function DComment _ | DBlank -> false | _ -> true) decls with
    | Some (DStruct (_, name, _, _, _)) ->
      let head, c = class_parts name in
      (Some c, Some (head ^ "struct " ^ c ^ ";"))
    | Some (DFunc f) when not (String.contains f.name ':') -> (Some f.name, None)
    | Some (DText t) -> (text_defines t, None)
    | _ -> (None, None) in
  { ns; exported; decls; text; defines; cls }

(* A namespace's declarations as atoms: comments and blank lines go with what follows them, and
   text lines go on until their braces close and one ends a statement (an Enum, a helper). *)
let atoms ns exported (ds : decl list) =
  let out = ref [] and cur = ref [] and depth = ref 0 in
  let flush () = if !cur <> [] then (out := make_atom ns exported (List.rev !cur) :: !out; cur := []) in
  List.iter (fun d ->
      cur := d :: !cur;
      match d with
      | DComment _ | DBlank -> ()
      | DText t ->
        depth := !depth + braces t;
        let t = String.trim t in
        if !depth <= 0 && not (starts "//" t) && (String.ends_with ~suffix:";" t || String.ends_with ~suffix:"}" t) then begin
          depth := 0;
          flush ()
        end
      | DStruct _ | DFunc _ | DNamespace _ -> if !depth <= 0 then flush ()) ds;
  flush ();
  List.rev !out

(* The names of namespace [ns] that [text] uses (`::ns::Name`), each with whether it is of a pointer, for which a declaration of
   its class is enough: a `*` follows it, or it is the class of a `member<...>`. *)
let uses_of ns text =
  let pat = "::" ^ ns ^ "::" in
  let n = String.length text and k = String.length pat in
  let rec go i acc =
    if i + k > n then acc
    else if String.sub text i k = pat && (i = 0 || not (is_ident text.[i - 1] || text.[i - 1] = ':')) then begin
      let j = ref (i + k) in
      while !j < n && is_ident text.[!j] do incr j done;
      let name = String.sub text (i + k) (!j - i - k) in
      let e = ref !j in
      while !e < n && text.[!e] = ' ' do incr e done;
      (* (snakehead::member<C>: a field that is a pointer to an object of C) *)
      let member = "member<" in
      let l = String.length member in
      let pointer = !e < n && (text.[!e] = '*' || (text.[!e] = '>' && i >= l && String.sub text (i - l) l = member)) in
      go !j (if name = "" then acc else (name, pointer) :: acc)
    end
    else go (i + 1) acc in
  List.rev (go 0 [])

(* An atom that defines a function an importer compiles (inline, a template or a specialisation), as what stays in
   its place, a declaration, and the definition, which comes after every declaration of the cycle. Where another
   member's class is only declared, a pointer to it is no pointer to an Object: C++ takes it for a bool, with no
   error, in snakehead::box(p) and wherever else an overload takes either. What C++ must see defined before
   its use stays: a constexpr function, one whose result's type its body gives. *)
let body_last a : atom list * atom option =
  match List.rev a.decls with
  | DFunc f :: before
    when not (List.exists (fun w -> List.mem w [ "constexpr"; "consteval"; "auto"; "decltype(auto)" ]) (Split.words f.prefix @ Split.words f.ret)) ->
    let definition = { a with decls = List.rev (DFunc { f with params = List.map Split.strip_default f.params } :: before); defines = None } in
    (* a generic class's member function is declared in its class; a specialisation of one is not *)
    if Split.is_member_definition f && not (starts "template <> " f.prefix) then ([], Some definition)
    else
      let decls = [ DText (f.prefix ^ Emit.signature f ^ ";") ] in
      ([ { a with decls; text = String.concat "" (List.map Emit.decl_text decls) } ], Some definition)
  | _ -> ([ a ], None)

let rec trim_blanks = function DBlank :: r -> trim_blanks r | r -> r
let trim ds = List.rev (trim_blanks (List.rev (trim_blanks ds)))

(* [members]' declarations (each member's namespace and its interface file's, or header's,
   declarations), in one order C++ accepts: the forward declarations of their classes, then
   their atoms, a member's in its own order, the next atom taken from the member being emitted
   while it can be, else from the first member whose next atom has what it needs; then the
   bodies of their functions ([body_last]). [names]
   names the cycle's modules in the error. *)
let merge_decls ~names (members : (string * decl list) list) : decl list =
  let per = Array.of_list (List.map (fun (ns, ds) ->
      (ns, Array.of_list (List.concat_map (function
           | DNamespace (n, exported, inner) -> atoms n exported inner
           | d -> [ make_atom ns false [ d ] ]) ds))) members) in
  let bodies = ref [] in
  let per = Array.map (fun (ns, ats) ->
      (ns, Array.of_list (List.concat_map (fun a ->
           let here, last = body_last a in
           Option.iter (fun b -> bodies := b :: !bodies) last;
           (* (a specialisation may be declared already: Lowering.Decls) *)
           if last = None then here
           else List.filter (fun d -> not (List.exists (fun b -> b.decls = d.decls) (Array.to_list ats))) here) (Array.to_list ats)))) per in
  let m = Array.length per in
  (* the atom defining each member's name (a class's definition first) *)
  let defs = Hashtbl.create 64 in
  Array.iteri (fun i (ns, ats) ->
      Array.iteri (fun k a ->
          match a.defines with
          | Some d when a.cls <> None || not (match Hashtbl.find_opt defs (ns, d) with Some (_, _, c) -> c | None -> false) ->
            Hashtbl.replace defs (ns, d) (i, k, a.cls <> None)
          | _ -> ()) ats) per;
  let needs = Array.map (fun (ns, ats) ->
      Array.map (fun a ->
          List.concat_map (fun (ns', _) ->
              if ns' = ns then []
              else List.filter_map (fun (name, pointer) ->
                  match Hashtbl.find_opt defs (ns', name) with
                  | Some (_, _, true) when pointer -> None
                  | Some (j, k, _) -> Some (j, k, name)
                  | None -> None) (uses_of ns' a.text)) members) ats) per in
  let pos = Array.make m 0 in
  let ready i = let k = pos.(i) in k < Array.length (snd per.(i)) && List.for_all (fun (j, k', _) -> k' < pos.(j)) needs.(i).(k) in
  let out = ref [] in
  let finished () = List.for_all (fun i -> pos.(i) >= Array.length (snd per.(i))) (List.init m Fun.id) in
  let rec loop cur =
    if finished () then ()
    else
      let next = if ready cur then Some cur else List.find_opt ready (List.init m Fun.id) in
      match next with
      | Some i -> out := (snd per.(i)).(pos.(i)) :: !out; pos.(i) <- pos.(i) + 1; loop i
      | None ->
        let i = List.find (fun i -> pos.(i) < Array.length (snd per.(i))) (List.init m Fun.id) in
        let a = (snd per.(i)).(pos.(i)) in
        let j, _, name = List.find (fun (j, k', _) -> k' >= pos.(j)) needs.(i).(pos.(i)) in
        raise (Order (Printf.sprintf
                        "the modules of the import cycle (%s) need each other's C++ definitions in no order C++ accepts: %s::%s needs %s::%s defined before it, which needs one after it (a base class, a value field or a constant of the other module); move one of them into a module outside the cycle"
                        names (fst per.(i)) (Option.value a.defines ~default:"a declaration") (fst per.(j)) name)) in
  if m > 0 then loop 0;
  let ordered = List.rev !out in
  let fwd = List.concat_map (fun (_, ats) ->
      List.filter_map (fun a -> Option.map (fun c -> (a.ns, a.exported, [ DText c ])) a.cls) (Array.to_list ats)) (Array.to_list per) in
  let body = List.map (fun a -> (a.ns, a.exported, a.decls)) (ordered @ List.rev !bodies) in
  (* consecutive pieces of one namespace and visibility share one namespace block *)
  let rec group = function
    | [] -> []
    | (n, e, ds) :: rest -> (
      match group rest with
      | (n', e', ds') :: more when n' = n && e' = e -> (n, e, ds @ ds') :: more
      | g -> (n, e, ds) :: g) in
  List.map (fun (n, e, ds) -> DNamespace (n, e, trim ds)) (group fwd @ group body)

let union lists = List.fold_left (fun acc l -> acc @ List.filter (fun x -> not (List.mem x acc)) l) [] lists

(* The cycle's interface unit (or, [header], its header), from its members' interface units (or
   headers): [members] are each member's C++ module name, namespace and file; [drop], the
   imports and local includes that name the cycle's own modules or headers. *)
let merge ~unit ~header ~names ~drop (members : (string * string * file) list) : file =
  let files = List.map (fun (_, _, f) -> f) members in
  { header;
    pragma_once = List.exists (fun (f : file) -> f.pragma_once) files;
    includes = List.sort_uniq compare (List.concat_map (fun (f : file) -> f.includes) files);
    local_includes = List.filter (fun i -> not (List.mem i drop)) (union (List.map (fun (f : file) -> f.local_includes) files));
    module_name = (if List.exists (fun (f : file) -> f.module_name <> None) files then Some unit else None);
    imports = List.filter (fun i -> not (List.mem i drop)) (union (List.map (fun (f : file) -> f.imports) files));
    decls = merge_decls ~names (List.map (fun (_, ns, (f : file)) -> (ns, f.decls)) members);
    names = List.concat_map (fun (f : file) -> f.names) files }

(* The namespace each line of [text] (an emitted unit) is in, by line number from 1: the source
   map gives each member the records of its own namespace's lines. *)
let line_namespaces text =
  let lines = String.split_on_char '\n' text in
  let cur = ref "" in
  Array.of_list ("" :: List.map (fun l ->
      let here = !cur in
      let l' = if starts "export " l then String.sub l 7 (String.length l - 7) else l in
      if starts "namespace " l' && String.ends_with ~suffix:" {" l' then begin
        cur := String.sub l' 10 (String.length l' - 12);
        !cur
      end
      else if starts "}  // namespace " l then (cur := ""; here)
      else here) lines)

(* A member's forwarding module: its name, exporting the cycle's unit. *)
let forwarding_module ~member ~unit ~file =
  String.concat "\n"
    [ "// Snakehead source: " ^ file; "//";
      "// " ^ member ^ " is one module of an import cycle, whose C++ is the unit " ^ unit ^ ":";
      "// this module makes " ^ member ^ "'s name import it."; "";
      "export module " ^ member ^ ";"; ""; "export import " ^ unit ^ ";"; "" ]

(* A member's forwarding header, which includes the cycle's (the header form). *)
let forwarding_header ~member ~unit ~file =
  String.concat "\n"
    [ "// Snakehead source: " ^ file; "//";
      "// " ^ member ^ " is one module of an import cycle, whose C++ is the header " ^ unit ^ ".hpp."; "";
      "#pragma once"; ""; "#include \"" ^ unit ^ ".hpp\""; "" ]

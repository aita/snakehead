(* SPDX-License-Identifier: MIT *)
(* python_of_ocaml: OCaml's typed trees to Python in Snakehead's subset. README.md *)

open Typedtree
open Names
open Out
open Trans

let dataclass frozen = "@" ^ std "dataclass" ^ (if frozen then "(slots=True, frozen=True)" else "(slots=True)")

let class_ name params frozen fields =
  [ L (dataclass frozen);
    B (strf "class %s:" (generic name params), if fields = [] then [ L "pass" ] else fields) ]

let type_decl m (d : type_declaration) : block =
  (* (a type a module inside this one holds has the module's name too: its declaration is the one its ident gives) *)
  let i = match Hashtbl.find_opt m.type_ids (Ident.unique_name d.typ_id) with
    | Some (key, _) -> (match Hashtbl.find_opt m.types key with Some i -> i | None -> Hashtbl.find m.types d.typ_name.txt)
    | None -> Hashtbl.find m.types d.typ_name.txt in
  Hashtbl.reset tv;
  List.iteri (fun k p -> Hashtbl.replace tv (T.get_id p) (if List.length i.params = 1 then "T" else String.make 1 (Char.chr (65 + k)))) i.params;
  let names = List.map ty i.params in
  let alias n t = [ L ""; L ""; L (strf "type %s = %s" n t) ] in
  L "" :: L "" :: At (line_of d.typ_loc) ::
  match i.kind, i.decl.type_kind with
  | _ when again i.decl <> None -> []
  | Record (c, _), Type_record (ls, _) ->
    class_ c names (List.for_all (fun (l : T.label_declaration) -> l.ld_mutable = Immutable) ls)
      (List.concat_map (fun (l : T.label_declaration) -> [ At (line_of l.ld_loc); L (field (Ident.name l.ld_id) ^ ": " ^ ty l.ld_type) ]) ls)
  | Enum (c, cs), _ -> [ B (strf "class %s(%s):" c (std "Enum"), List.mapi (fun i (_, n) -> L (strf "%s = %d" n i)) cs) ]
  | Union cs, Type_variant (ds, _) ->
    List.concat (List.map2 (fun (_, c) (d : T.constructor_declaration) ->
        let args = tuple_args d.cd_args in
        let used = List.filteri (fun k _ -> List.exists (occurs (List.nth i.params k)) args) names in
        [ L ""; L ""; At (line_of d.cd_loc) ] @ class_ c.cls used true (List.map2 (fun n t -> L (n ^ ": " ^ ty t)) c.fields args)
        @ (match c.singleton with Some s -> [ L ""; L ""; L (strf "%s = %s()" s c.cls) ] | None -> [])) cs ds)
    @ (match i.name with Some n -> alias n (union_text m i cs []) | None -> [])
  | Alias t, _ -> (match i.name with Some n -> alias n (ty t) | None -> [])
  | _ -> []

let exn m (c : extension_constructor) = match Hashtbl.find_opt m.exns c.ext_name.txt with
  | None -> []
  | Some (k, args) ->
    let ps = List.combine k.fields (List.map ty args) in
    [ B (strf "class %s(Exception):" k.cls,
         if ps = [] then [ L "pass" ]
         else [ B (strf "def __init__(self, %s) -> None:" (String.concat ", " (List.map (fun (n, t) -> n ^ ": " ^ t) ps)),
                   L "super().__init__()" :: List.map (fun (n, _) -> L (strf "self.%s = %s" n n)) ps) ]) ]

(* a comment's text, as a docstring: its backslashes and triple quotes stay in it *)
let docstring_text s =
  let b = Buffer.create (String.length s + 16) and n = String.length s in
  let rec go i =
    if i < n then
      if i + 2 < n && s.[i] = '"' && s.[i + 1] = '"' && s.[i + 2] = '"' then (Buffer.add_string b "\\\"\\\"\\\""; go (i + 3))
      else (if s.[i] = '\\' then Buffer.add_string b "\\\\" else Buffer.add_char b s.[i]; go (i + 1)) in
  go 0; Buffer.contents b

(* a module whose name a value of this one has is imported under another name *)
let import_names m used =
  let taken = ref (Hashtbl.fold (fun _ v acc -> SS.add v acc) m.stamps SS.empty) in
  SS.iter (fun n ->
      let a = if not (SS.mem n !taken) then n else
          let rec go i = let c = n ^ "_mod" ^ (if i = 1 then "" else string_of_int i) in
            if SS.mem c !taken then go (i + 1) else c in
          go 1 in
      Hashtbl.replace module_aliases n a;
      taken := SS.add a !taken) used

(* The generated parser makes a list anew for each item put before it, and a loop's list for each item taken off it: a
   dict display of some thousand entries took their square. In the copy an action puts the item into the list it was
   given, which nothing else has, and such a loop (_fn_each_N(xs, []), _fn_flat) counts through its list. And its _i64
   writes no number past 64 bits, which a program whose ints have 64 (--int 64) cannot. *)
let grown_in_place text =
  let find s p from =
    let n = String.length s and k = String.length p in
    let rec go i = if i + k > n then None else if String.sub s i k = p then Some i else go (i + 1) in
    go from in
  let replace p q s =
    let b = Buffer.create (String.length s) and k = String.length p in
    let rec go i = match find s p i with
      | Some j -> Buffer.add_string b (String.sub s i (j - i)); Buffer.add_string b q; go (j + k)
      | None -> Buffer.add_string b (String.sub s i (String.length s - i)) in
    go 0;
    Buffer.contents b in
  let each = ref false and flat = ref false in
  replace "((x + 0x8000000000000000) & 0xFFFFFFFFFFFFFFFF) - 0x8000000000000000" "(x & 0x7FFFFFFFFFFFFFFF) - ((x >> 63 & 1) << 63)" text
  |> String.split_on_char '\n'
  |> List.map (fun l ->
      let starts p = String.starts_with ~prefix:p l in
      if starts "def " then begin
        each := starts "def _fn_each_" && String.ends_with ~suffix:":" l;
        flat := starts "def _fn_flat(";
        if !each then l ^ "\n    at = 0" else l
      end
      else if !each then
        (if l = "            return done" then "            done.reverse()\n            return done"
         else if String.trim l = "xs = xs[1:]" then replace "xs = xs[1:]" "at += 1" l
         else
           let l = replace "len(xs) == 0" "at == len(xs)" (replace "len(xs) > 0" "at < len(xs)" (replace "xs[0]" "xs[at]" l)) in
           match find l "done = [" 0 with
           | Some i when String.ends_with ~suffix:", *done]" l ->
             String.sub l 0 i ^ "done.append(" ^ String.sub l (i + 8) (String.length l - i - 8 - 8) ^ ")"
           | _ -> l)
      else if !flat then
        (if l = "        acc = [*rev[0], *acc]" then "        acc.extend([x for x in reversed(rev[at])])"
         else if l = "        rev = rev[1:]" then "        at += 1"
         else if l = "        if len(rev) == 0:" then "        if at == len(rev):"
         else if l = "            return acc" then "            acc.reverse()\n            return acc"
         else if l = "    while True:" then "    acc.reverse()\n    at = 0\n    while True:"
         else l)
      else
        match find l "([" 0, find l ", *_p_get_list_" 0 with
        | Some i, Some j when starts "    return V_list_" && String.ends_with ~suffix:")])" l ->
          let rest = String.sub l (j + 3) (String.length l - j - 3 - 2) in
          strf "    rest = %s\n    rest.insert(0, %s)\n    return %s(rest)" rest (String.sub l (i + 2) (j - i - 2)) (String.sub l 11 (i - 11))
        | _ -> l)
  |> String.concat "\n"

let rec module_ ?names m : string =
  out_mod := m; current := Some m;
  let before = !todos in
  rt_used := SS.empty; std_used := SS.empty; Hashtbl.reset mods_used; poly_used := false;
  Hashtbl.reset module_aliases;
  Option.iter (import_names m) names;
  let str = Inline.run (Inline.specialize m.str) in
  find_small str;
  Trans.staged_too m str;
  Hashtbl.reset vars; Hashtbl.reset comparers; comparer_list := []; nodes := []; functor_defs := []; functor_compares := []; Hashtbl.reset local_exns; local_exn_count := 0;
  (* (the module is translated twice: a comparison kept from the first time is made again) *)
  Hashtbl.iter (fun _ f -> f.fcmp <- None) m.functors;
  let f = new_scope None in
  module_frame := Some f;
  let taken = Hashtbl.fold (fun _ v acc -> SS.add v acc) m.stamps SS.empty in
  let taken = SS.union taken (Option.value names ~default:SS.empty) in
  let env = { f; scope = SS.union taken (SS.of_list [ "poly" ]); tail = None } in
  let guard loc g = try (try g () with (Not_found | Assert_failure _ | Failure _ | Invalid_argument _) as e -> if Sys.getenv_opt "PYTHON_OF_OCAML_TRACE" <> None then Printexc.print_backtrace stderr; unsupported loc "%s" ("a form the translator does not know: " ^ Printexc.to_string e)) with Unsupported (l, s) -> todos := ((if l = Location.none then loc else l), s) :: !todos; [ L ""; L ""; L (strf "# not translated (line %d): %s" l.loc_start.pos_lnum s) ] in
  let rec item it : block = match it.str_desc with
    | Tstr_type (_, ds) -> List.concat_map (fun d -> guard d.typ_loc (fun () -> type_decl m d)) ds
    | Tstr_exception x -> guard it.str_loc (fun () -> L "" :: L "" :: At (line_of it.str_loc) :: exn m x.tyexn_constructor)
    | Tstr_value (_, [ { vb_pat = { pat_desc = Tpat_var (id, _, _); _ }; _ } ]) when Hashtbl.mem m.valiases (Ident.unique_name id) -> []
    | Tstr_value (_, vbs) ->
      List.concat_map (fun vb -> guard vb.vb_loc (fun () ->
          Hashtbl.reset tv;
          Hashtbl.reset body_tvars;
          let at = At (line_of vb.vb_loc) in
          let var = var_of vb.vb_pat in
          match vb.vb_pat.pat_desc with
          | _ when var <> None ->
            let id = Option.get var in
            let n = Hashtbl.find m.stamps (Ident.unique_name id) in
            (match (plain_call vb.vb_expr).exp_desc with
             | Texp_function _ when Hashtbl.mem variants (m.mname ^ "." ^ n) ->
               List.concat_map (fun (_, types, n) ->
                   let _, f = Inline.copy ~types [] vb.vb_expr in
                   Hashtbl.reset tv;
                   [ L ""; L ""; at ] @ define ?own:(staged_ident id) env n (Some id) f f.exp_type) (snd (Hashtbl.find variants (m.mname ^ "." ^ n)))
             | Texp_function _ -> [ L ""; L ""; at ] @ define ?own:(staged_ident id) env n (Some id) vb.vb_expr vb.vb_pat.pat_type
             | _ when const_int vb.vb_expr <> None ->
               std_used := SS.add "Final" !std_used;
               [ L ""; at; L (strf "%s: Final = %d" n (Option.get (const_int vb.vb_expr))) ]
             | _ -> [ L ""; at ] @ stmt env (Set (n, ty vb.vb_expr.exp_type, ref true)) vb.vb_expr)
          | Tpat_construct _ | Tpat_any -> [ L ""; at ] @ stmt env Drop vb.vb_expr
          | _ -> unsupported vb.vb_loc "a pattern at the module's level")) vbs
    | Tstr_open _ | Tstr_attribute _ -> []
    (* include M: its names are the module's; a structure's items are written here *)
    | Tstr_include { incl_mod; _ } when (match inside incl_mod with `Items _ -> true | _ -> false) ->
      (match inside incl_mod with `Items l -> L "" :: L "" :: At (line_of it.str_loc) :: List.concat_map item l | _ -> [])
    | Tstr_include _ -> []
    | Tstr_module { mb_id = Some id; _ } when Hashtbl.mem m.aliases (Ident.unique_name id) -> []
    (* a module that Set.Make, Map.Make or Hashtbl.Make made: its values are the runtime's *)
    | Tstr_module { mb_expr; _ } when fkind_of mb_expr <> None -> []
    | Tstr_module { mb_expr; _ } when (match inside mb_expr with `Items _ -> true | _ -> false) ->
      (match inside mb_expr with `Items l -> L "" :: L "" :: At (line_of it.str_loc) :: List.concat_map item l | _ -> [])
    | Tstr_eval (e, _) -> guard it.str_loc (fun () -> At (line_of it.str_loc) :: stmt env Drop e)
    | _ -> guard it.str_loc (fun () -> unsupported it.str_loc "this item") in
  let body = List.concat_map item str.str_items in
  (* (the comparisons and keys made for a type are written before the module's code, which may use one) *)
  let body = List.concat !functor_defs @ List.concat_map (fun t -> L "" :: L "" :: snd (Hashtbl.find comparers t)) (List.rev !comparer_list) @ body in
  match names with
  | None ->
    (* again, now that the modules it uses are known: their names are taken *)
    let used = Hashtbl.fold (fun _ m acc -> SS.add (py_module m) acc) mods_used SS.empty in
    todos := before;
    module_ ~names:used m
  | Some _ ->
  let b = Buffer.create 4096 in
  let comments = ref (if Sys.file_exists m.source then comments_of m.source else []) in
  let doc = match !comments with (n, c) :: rest when n <= 3 -> comments := rest; c | _ -> [] in
  Buffer.add_string b "# SPDX-License-Identifier: MIT\n";
  Buffer.add_string b (strf "\"\"\"%s\n\nWritten by compiler/ocaml/tools/python_of_ocaml from %s: do not edit.\"\"\"\n\n" (docstring_text (String.concat "\n" doc)) m.source);
  Buffer.add_string b "from __future__ import annotations\n\n";
  let from m l =
    let s = strf "from %s import %s" m (String.concat ", " l) in
    if l = [] then () else if String.length s <= 120 then Buffer.add_string b (s ^ "\n")
    else Buffer.add_string b (strf "from %s import (\n%s)\n" m (String.concat "" (List.map (fun n -> "    " ^ n ^ ",\n") l))) in
  let of_std l = List.filter (fun n -> SS.mem n !std_used) l in
  from "collections.abc" (of_std [ "Callable" ]);
  from "dataclasses" (of_std [ "dataclass"; "replace" ]);
  from "enum" (of_std [ "Enum" ]);
  from "typing" (of_std [ "Final"; "NoReturn" ]);
  Buffer.add_string b "\n";
  if !poly_used then Buffer.add_string b "import poly\n";
  from "ocaml_rt" (SS.elements !rt_used);
  Hashtbl.fold (fun _ m acc -> (m.package, py_module m) :: acc) mods_used [] |> List.sort compare
  |> List.iter (fun (p, n) ->
      let a = Option.value (Hashtbl.find_opt module_aliases n) ~default:n in
      Buffer.add_string b (if a = n then strf "from %s import %s\n" p n else strf "from %s import %s as %s\n" p n a));
  print b comments body;
  (* two blank lines at most *)
  let blank = ref 0 in
  String.split_on_char '\n' (Buffer.contents b)
  |> List.filter (fun l -> if l = "" then incr blank else blank := 0; !blank <= 2)
  |> String.concat "\n"

let poly_module () =
  let tags = List.sort compare (Hashtbl.fold (fun t h acc -> (t, h) :: acc) poly []) in
  "# SPDX-License-Identifier: MIT\n\"\"\"The polymorphic variants of the program: a class for each tag, and one for a tag with a value (_of). Written by compiler/ocaml/tools/python_of_ocaml: do not edit.\"\"\"\n\nfrom __future__ import annotations\n\nfrom dataclasses import dataclass\n"
  ^ String.concat "" (List.map (fun (c, h) ->
      if h then strf "\n\n@dataclass(slots=True, frozen=True)\nclass %s[T]:\n    a0: T\n" c
      else strf "\n\n@dataclass(slots=True, frozen=True)\nclass %s:\n    pass\n\n\n%s_ = %s()\n" c c c) tags)

let write path s =
  let rec mk d = if not (Sys.file_exists d) then (mk (Filename.dirname d); Sys.mkdir d 0o755) in
  mk (Filename.dirname path);
  Out_channel.with_open_bin path (fun oc -> output_string oc s)

let () =
  let out = ref "" and mods = ref [] and runtime = ref "" and copies = ref [] in
  Arg.parse
    [ ("-I", Arg.String (fun s -> match String.index_opt s '=' with
          | Some i -> dirs := (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1)) :: !dirs
          | None -> raise (Arg.Bad "-I LIBRARY=DIRECTORY")), "LIB=DIR  the .cmt files of a library");
      ("-o", Arg.Set_string out, "DIR  where the Python goes");
      ("--given", Arg.String (fun s -> match String.index_opt s '=' with
          | Some i -> Hashtbl.replace given (String.sub s 0 i) (String.sub s (i + 1) (String.length s - i - 1))
          | None -> raise (Arg.Bad "--given MODULE=FILE")), "MODULE=FILE  a module that is not translated, and the Python in its place");
      ("--copy", Arg.String (fun s -> match String.index_opt s '=' with
          | Some i -> copies := (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1)) :: !copies
          | None -> raise (Arg.Bad "--copy PATH=FILE")), "PATH=FILE  a file of Python that a given module needs, written at PATH (FILE+FILE: one after the other)");
      ("--runtime", Arg.Set_string runtime, "FILE  ocaml_rt.py") ]
    (fun m -> mods := m :: !mods) "python_of_ocaml -I LIB=DIR ... --runtime FILE -o DIR MODULE ...";
  (* (the idents and the types made here are told from the program's by their numbers, which the .cmt files give those:
     these begin above any of theirs) *)
  for _ = 1 to 20_000_000 do ignore (Ident.create_local "") done;
  for _ = 1 to 20_000_000 do ignore (Btype.newgenty (T.Tnil)) done;
  scan ();
  let src = In_channel.with_open_bin !runtime In_channel.input_all in
  List.iter (fun l -> if String.starts_with ~prefix:"def " l then
                let l = String.sub l 4 (String.length l - 4) in
                let stop = List.fold_left (fun a c -> match String.index_opt l c with Some i -> min a i | None -> a) (String.length l) [ '('; '[' ] in
                if stop < String.length l && l.[stop] = '[' then Hashtbl.replace rt_generic (String.sub l 0 stop) ();
                Hashtbl.replace rt_defs (String.sub l 0 stop) ()) (String.split_on_char '\n' src);
  if !mods = [ "all" ] then mods := List.sort compare (Hashtbl.fold (fun n _ l -> if only_aliases n then l else n :: l) units []);
  (* the functions of any type, with the types that the whole program uses them with *)
  let whole f =
    let names = List.sort compare (Hashtbl.fold (fun n _ l -> if only_aliases n || Hashtbl.mem given n then l else n :: l) units []) in
    List.iter (fun n -> let m = load n in out_mod := m; within m (fun () -> f m)) names;
    Hashtbl.reset mods_used in
  let link (m : modinfo) = Mono.run m.str in
  whole link; whole link; whole Mono.variants;
  (* and what they use, in turn *)
  let made = Hashtbl.create 64 in
  let rec make n =
    if not (Hashtbl.mem made n) then begin
      Hashtbl.replace made n ();
      let m = load n in
      let path = Filename.concat !out (Filename.concat m.package (py_module m ^ ".py")) in
      match Hashtbl.find_opt given n with
      | Some file -> write path (In_channel.with_open_bin file In_channel.input_all)
      | None ->
        write path (module_ m);
        List.iter make (Hashtbl.fold (fun n _ l -> n :: l) mods_used [])
    end in
  List.iter make (List.rev !mods);
  write (Filename.concat !out "poly.py") (poly_module ());
  write (Filename.concat !out "ocaml_rt.py") src;
  List.iter (fun (path, file) -> write (Filename.concat !out path) (String.concat "\n\n" (List.map (fun f -> grown_in_place (In_channel.with_open_bin f In_channel.input_all)) (String.split_on_char '+' file)))) !copies;
  List.iter (fun ((l : Location.t), s) -> Printf.printf "%s:%d: not translated: %s\n" l.loc_start.pos_fname l.loc_start.pos_lnum s) (List.sort_uniq compare !todos);
  exit (if !todos = [] then 0 else 1)

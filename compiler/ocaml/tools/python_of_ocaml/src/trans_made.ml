(* SPDX-License-Identifier: MIT *)
(* Typed trees to Python (Trans): the functions made for a type: the order of its values, a value as bytes and back, a
   key and a hash. *)

open Typedtree
open Names
open Out
open Trans_types
open Trans_trees

(* -- the order of values: a function for each type that is compared ------------------------------ *)

let comparers : (string, string * block) Hashtbl.t = Hashtbl.create 8
let comparer_list : string list ref = ref []

(* the comparisons a functor's argument module gave, made once, before the module's code *)
let functor_defs : block list ref = ref []
(* ... and those of another module's functors, in the module being written *)
let functor_compares : (functor_app * string) list ref = ref []

let generic_var t = match T.get_desc t with T.Tvar _ -> T.get_level t = Btype.generic_level | _ -> false

(* what each variable of the scheme [s] is in its instance [i] *)
let rec matches ?(univ = false) acc s i =
  let matches = matches ~univ in
  if generic_var s || univ && (match T.get_desc s with T.Tunivar _ -> true | _ -> false) then (if List.exists (fun (v, _) -> T.get_id v = T.get_id s) !acc then () else acc := (s, i) :: !acc)
  else match desc s, desc i with
    | T.Tarrow (_, a, b, _), T.Tarrow (_, c, d, _) -> matches acc a c; matches acc b d
    | Ttuple l, Ttuple m when List.length l = List.length m -> List.iter2 (matches acc) l m
    | Tconstr (_, l, _), Tconstr (_, m, _) when List.length l = List.length m -> List.iter2 (matches acc) l m
    | Tpoly (a, _), _ -> matches acc a i
    | _, Tpoly (b, _) -> matches acc s b
    | _ -> ()

(* The functions written once for each type they are used with (Mono.variants): "Module.name", their scheme, and of each
   its types, as a text and as what the scheme's variables are, and its name *)
let variants : (string, T.type_expr * (string * (T.type_expr * T.type_expr) list * string) list) Hashtbl.t = Hashtbl.create 16

(* the types as a text that is the same in every module *)
let type_key types =
  let o = !out_mod and m = Hashtbl.copy mods_used and r = !rt_used and s = !std_used and p = !poly_used in
  out_mod := { o with mname = "" };
  Fun.protect ~finally:(fun () ->
      out_mod := o; Hashtbl.reset mods_used; Hashtbl.iter (Hashtbl.replace mods_used) m; rt_used := r; std_used := s; poly_used := p) (fun () ->
      String.concat ", " (List.map (fun (_, t) -> ty t) (List.sort (fun (a, _) (b, _) -> compare (T.get_id a) (T.get_id b)) types)))

(* the name of the one for the type [t] *)
let variant (m : modinfo) py t = match Hashtbl.find_opt variants (m.mname ^ "." ^ py) with
  | None -> py
  | Some (scheme, l) ->
    let types = ref [] in
    matches types scheme t;
    let key = type_key !types in
    (match List.find_opt (fun (k, _, _) -> k = key) l with Some (_, _, n) -> n | None -> py)

(* A type of several classes: written out (A | B), or by its name (cpp.Expr) *)
let rec several_classes t = String.contains (ty t) '|' || (match desc t with
    | T.Tconstr (p, _, _) -> (match type_of_path p with User (_, _, { kind = Union (_ :: _ :: _); _ }) -> true | _ -> false)
    | T.Ttuple l -> List.exists several_classes l
    | _ -> false)

(* What a fold starts from, where it is one constructor of a union ([], None): it is named, with the union's type, for
   Snakehead takes the fold's type from it, and would take the constructor's alone *)
let starts : expression list ref = ref []
let note_start f args = match f.exp_desc with
  | _ when not (std_ident f = Some "Array.make" || match f.exp_desc with Texp_ident (p, _, _) -> List.mem (Path.last p) [ "fold_left"; "fold_right"; "fold"; "fold_left2"; "fold_right2"; "singleton" ] | _ -> false) -> ()
  | _ ->
    let start = match f.exp_desc, args with
      | _ when std_ident f = Some "Option.fold" -> List.find_opt (fun (l, _) -> l = Asttypes.Labelled "none") args
      | Texp_ident (p, _, _), _ when Path.last p = "fold_left" || Path.last p = "fold_left2" -> List.nth_opt args 1
      | _ -> List.nth_opt (List.rev args) 0 in
    match start with
    | Some (_, Some ({ exp_desc = Texp_construct _ | Texp_tuple _ | Texp_variant _; _ } as e)) when several_classes e.exp_type && not (List.memq e !starts) -> starts := e :: !starts
    | _ -> ()

(* a let exception's class, by its name: its raise and its patterns name it by the ident the path keeps *)
let local_exns : (string, string) Hashtbl.t = Hashtbl.create 8
let local_exn_count = ref 0

(* a function of a type, made once and written before the module's code. Its name is kept before its body, for
   a type that holds itself; a body that cannot be made leaves no name behind, for a later use to find. *)
let registered key prefix build =
  match Hashtbl.find_opt comparers key with
  | Some (n, _) -> n
  | None ->
    let n = helper_name prefix (Hashtbl.length comparers + 1) in
    Hashtbl.replace comparers key (n, []);
    let b = try build n with e -> Hashtbl.remove comparers key; raise e in
    Hashtbl.replace comparers key (n, b);
    comparer_list := key :: !comparer_list;
    n

let rec comparer loc t : string =
  match class_of t with
  | Number when fst (head t) = "float" -> rt "compare_float"
  | Number -> rt "compare_int" | Bytes -> rt "compare_bytes" | Bool -> rt "compare_bool"
  | Unknown -> unsupported loc "compare of values of any type"
  | Pointer ->
    let text = ty t in
    registered text "compare" (fun n ->
      if tvars t [] <> [] then unsupported loc "compare of values with a type that is not known";
      let def a b body = [ B (strf "def %s(%s: %s, %s: %s) -> int:" n a text b text, body) ] in
      (* the first of these pairs that differ *)
      let rec first = function
        | [] -> [ L "return 0" ]
        | [ (t, a, b) ] -> [ L (strf "return %s(%s, %s)" (comparer loc t) a b) ]
        | (t, a, b) :: rest -> L (strf "r = %s(%s, %s)" (comparer loc t) a b) :: B ("if r != 0:", [ L "return r" ]) :: first rest in
      let inst params args t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> unsupported loc "compare of values of this type") in
      match desc t with
        | T.Ttuple l -> def "a" "b" (first (List.mapi (fun i t -> (t, strf "a[%d]" i, strf "b[%d]" i)) l))
        | T.Tvariant row ->
          (* OCaml's order: a tag alone, an int, before one with a value; each by the hash of its name *)
          let tags = List.filter_map (fun (tag, f) -> match T.row_field_repr f with
              | T.Rpresent (Some t) | Reither (false, t :: _, _) -> Some (true, Btype.hash_variant tag, tag, Some t)
              | Rpresent None | Reither (true, _, _) -> Some (false, Btype.hash_variant tag, tag, None)
              | _ -> None) (T.row_fields row) |> List.sort (fun (a, h, _, _) (b, k, _, _) -> compare (a, h) (b, k)) in
          let place = [ B (strf "def rank(x: %s) -> int:" text, [ B ("match x:", List.mapi (fun i (value, _, tag, _) ->
              B (strf "case %s():" (poly_class tag value), [ L (strf "return %d" i) ])) tags) ]) ] in
          let same = List.concat_map (fun (_, _, tag, t) -> match t with
              | None -> []
              | Some t -> let c = poly_class tag true in [ B (strf "if isinstance(a, %s) and isinstance(b, %s):" c c, first [ (t, "a.a0", "b.a0") ]) ]) tags in
          def "a" "b" (place @ same @ [ L (strf "return %s(rank(a), rank(b))" (rt "compare_int")) ])
        | T.Tconstr (p, args, _) ->
          (match type_of_path p with
           | Other "option" ->
             def "a" "b" [ B ("if a is None or b is None:", [ L "return 0 if a is b else -1 if a is None else 1" ]);
                           L (strf "return %s(a.v, b.v)" (comparer loc (List.hd args))) ]
           | Other "list" ->
             def "a" "b" [ B (strf "while isinstance(a, %s) and isinstance(b, %s):" (rt "Cons") (rt "Cons"),
                              [ L (strf "r = %s(a.head, b.head)" (comparer loc (List.hd args))); B ("if r != 0:", [ L "return r" ]); L "a = a.tail"; L "b = b.tail" ]);
                           L (strf "return (1 if isinstance(a, %s) else 0) - (1 if isinstance(b, %s) else 0)" (rt "Cons") (rt "Cons")) ]
           | Other "array" ->
             def "a" "b" [ B ("if len(a) != len(b):", [ L (strf "return %s(len(a), len(b))" (rt "compare_int")) ]);
                           B ("for i in range(len(a)):", [ L (strf "r = %s(a[i], b[i])" (comparer loc (List.hd args))); B ("if r != 0:", [ L "return r" ]) ]);
                           L "return 0" ]
           | User (_, _, ({ kind = Record (_, ls); _ } as i)) ->
             let ds = match i.decl.type_kind with T.Type_record (l, _) -> l | _ -> [] in
             def "a" "b" (first (List.map2 (fun (_, n) (d : T.label_declaration) -> (inst i.params args d.ld_type, "a." ^ n, "b." ^ n)) ls ds))
           | User (_, _, { kind = Enum _; _ }) -> def "a" "b" [ L (strf "return %s(a.value, b.value)" (rt "compare_int")) ]
           | User (m, _, ({ kind = Union cs; _ } as i)) ->
             let ds = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
             let rank = List.filter (fun (_, c) -> c.fields = []) cs @ List.filter (fun (_, c) -> c.fields <> []) cs in
             let place = [ B (strf "def rank(x: %s) -> int:" text, [ B ("match x:", List.concat (List.mapi (fun i (_, c) -> [ B (strf "case %s():" (qualify m c.cls), [ L (strf "return %d" i) ]) ]) rank)) ]) ] in
             let same = List.concat (List.map2 (fun (_, c) (d : T.constructor_declaration) ->
                 if c.fields = [] then [] else
                   [ B (strf "if isinstance(a, %s) and isinstance(b, %s):" (qualify m c.cls) (qualify m c.cls),
                        first (List.map2 (fun f t -> (inst i.params args t, "a." ^ f, "b." ^ f)) c.fields (tuple_args d.cd_args))) ]) cs ds) in
             def "a" "b" (place @ same @ [ L (strf "return %s(rank(a), rank(b))" (rt "compare_int")) ])
           | _ -> unsupported loc "compare of values of this type (%s)" text)
      | _ -> unsupported loc "compare of values of this type (%s)" text)

(* -- a value as bytes, for a dict's key ---------------------------------------------------------- *)

(* the type of a functor's argument, that a functor's own name (Keys.key) stands for *)
let functor_type t = match desc t with
  | T.Tconstr (p, _, _) -> (match type_of_path p with Fun (m, f, _) -> functor_elt m f | _ -> None)
  | _ -> None

let rec key_text loc t v : string =
  match class_of t with
  | Number when fst (head t) = "float" -> strf "%s(%s)" (rt "float_key") v
  | Number -> strf "%s(%s) + b\",\"" (rt "string_of_int") v
  | Bytes -> strf "%s(len(%s)) + b\":\" + %s" (rt "string_of_int") v v
  | Bool -> strf "(b\"1\" if %s else b\"0\")" v
  | Unknown -> unsupported loc "a key of any type"
  | Pointer when is_unit t -> "b\"\""
  | Pointer when functor_type t <> None -> let t, home = Option.get (functor_type t) in within home (fun () -> key_text loc t v)
  | Pointer -> strf "%s(%s)" (keyer loc t) v

and keyer loc t : string =
  let text = ty t in
  registered ("key " ^ text) "key" (fun n ->
    if tvars t [] <> [] then unsupported loc "a key with a type that is not known";
    let def body = [ B (strf "def %s(a: %s) -> bytes:" n text, body) ] in
    let all = function [] -> "b\"\"" | l -> String.concat " + " l in
    let inst params args t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> unsupported loc "a key of this type") in
    match desc t with
      | T.Ttuple l -> def [ L ("return " ^ all (List.mapi (fun i t -> key_text loc t (strf "a[%d]" i)) l)) ]
      | T.Tvariant row ->
        (* a name each: they have types of their own *)
        def [ B ("match a:", List.filter_map (fun (tag, f) -> match T.row_field_repr f with
            | T.Rpresent (Some t) -> let x = "of_" ^ tag in Some (B (strf "case %s(%s):" (poly_class tag true) x, [ L (strf "return b\"%s \" + %s" tag (key_text loc t x)) ]))
            | Rpresent None -> Some (B (strf "case %s():" (poly_class tag false), [ L (strf "return b\"%s \"" tag) ]))
            | _ -> None) (T.row_fields row)) ]
      | T.Tconstr (p, args, _) ->
        (match type_of_path p with
         | Other "option" -> def [ L (strf "return b\"-\" if a is None else b\"+\" + %s" (key_text loc (List.hd args) "a.v")) ]
         | Other "list" ->
           def [ L "b = bytearray()"; B (strf "while a is not None:", [ L (strf "b.extend(b\";\" + %s)" (key_text loc (List.hd args) "a.head")); L "a = a.tail" ]);
                 L "return bytes(b) + b\".\"" ]
         | User (_, _, ({ kind = Record (_, ls); _ } as i)) ->
           let ds = match i.decl.type_kind with T.Type_record (l, _) -> l | _ -> [] in
           if List.exists (fun (d : T.label_declaration) -> d.ld_mutable = Mutable) ds then unsupported loc "a key that changes";
           def [ L ("return " ^ all (List.map2 (fun (_, n) (d : T.label_declaration) -> key_text loc (inst i.params args d.ld_type) ("a." ^ n)) ls ds)) ]
         | User (_, _, { kind = Enum _; _ }) -> def [ L (strf "return %s(a.value) + b\",\"" (rt "string_of_int")) ]
         | User (m, _, ({ kind = Union cs; _ } as i)) ->
           let ds = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
           def [ B ("match a:", List.map2 (fun (name, c) (d : T.constructor_declaration) ->
               B (strf "case %s():" (qualify m c.cls),
                  [ L ("return " ^ all (strf "b\"%s \"" name :: List.map2 (fun f t -> key_text loc (inst i.params args t) ("a." ^ f)) c.fields (tuple_args d.cd_args))) ])) cs ds) ]
         | _ -> unsupported loc "a key of this type")
    | _ -> unsupported loc "a key of this type")

(* -- a value as bytes, and back (Driver.Tree_bytes) ---------------------------------------------------------------

   Two functions for each type that is not a number, a string or a bool: one writes a value of it after others, one reads it. A record that
   may be below itself (a statement, an expression) is a node: it is written once, before what holds it, as its type's number and its parts,
   and elsewhere as its number among those of its type. So what several trees share is one object again where it is read, and reading goes
   down no deeper than a list in a record. A table is written by its buckets, whose order is what iteration gives. *)

let codec_loc = ref Location.none
let inst_of params args t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> unsupported !codec_loc "a value of this type as bytes")
let no_bytes t = unsupported !codec_loc "a value of the type %s as bytes" (ty t)

(* What a value of the type is made of: the types of its parts *)
let parts_of t : T.type_expr list = match class_of t with
  | Number | Bytes | Bool -> []
  | Unknown -> no_bytes t
  | Pointer when is_unit t -> []
  | Pointer ->
    match desc t with
    | T.Ttuple l -> l
    | T.Tvariant row -> List.filter_map (fun (_, f) -> match T.row_field_repr f with T.Rpresent t -> t | _ -> None) (T.row_fields row)
    | T.Tconstr (p, args, _) ->
      (match type_of_path p with
       | Other ("option" | "list" | "array" | "Hashtbl.t" | "Stdlib.Hashtbl.t") -> args
       | User (_, _, ({ kind = Record _; _ } as i)) -> (match i.decl.type_kind with T.Type_record (l, _) -> List.map (fun (d : T.label_declaration) -> inst_of i.params args d.ld_type) l | _ -> no_bytes t)
       | User (_, _, { kind = Enum _; _ }) -> []
       | User (_, _, ({ kind = Union _; _ } as i)) ->
         (match i.decl.type_kind with T.Type_variant (l, _) -> List.concat_map (fun (d : T.constructor_declaration) -> List.map (inst_of i.params args) (tuple_args d.cd_args)) l | _ -> no_bytes t)
       | _ -> no_bytes t)
    | _ -> no_bytes t

let tags_of row = List.filter_map (fun (tag, f) -> match T.row_field_repr f with T.Rpresent t -> Some (tag, t) | _ -> None) (T.row_fields row)

let is_record t = match desc t with T.Tconstr (p, _, _) -> (match type_of_path p with User (_, _, { kind = Record _; _ }) -> true | _ -> false) | _ -> false

(* Is it a record that may be below itself? *)
let node_types : (string, bool) Hashtbl.t = Hashtbl.create 32
let is_node t = is_record t && (
    let text = ty t in
    match Hashtbl.find_opt node_types text with
    | Some b -> b
    | None ->
      let seen = Hashtbl.create 32 and found = ref false in
      let rec go t = List.iter (fun t ->
          let n = ty t in
          if n = text then found := true
          else if not (!found || Hashtbl.mem seen n) then (Hashtbl.replace seen n (); go t)) (parts_of t) in
      go t;
      Hashtbl.replace node_types text !found;
      !found)

(* The nodes' types of the module, the last first: their numbers (from 2: 0 is a string, 1 the whole) *)
let nodes : (string * T.type_expr) list ref = ref []
let node_number t =
  let text = ty t in
  let rec at = function [] -> None | (n, _) :: rest -> if n = text then Some (List.length rest + 2) else at rest in
  match at !nodes with Some k -> k | None -> nodes := (text, t) :: !nodes; List.length !nodes + 1

(* A statement that writes [v] into [b] *)
let rec put_text t v : string = match class_of t with
  | Number when fst (head t) = "float" -> strf "%s(b, %s)" (rt "tree_float") v
  | Number -> strf "%s(b, %s)" (rt "tree_int") v
  | Bytes -> strf "%s(b, w.string(%s))" (rt "tree_int") v
  | Bool -> strf "b.append(1 if %s else 0)" v
  | Unknown -> no_bytes t
  | Pointer when is_unit t -> "pass"
  | Pointer when is_node t -> strf "%s(b, %s(w, %s))" (rt "tree_int") (node_writer t) v
  | Pointer -> strf "%s(w, b, %s)" (writer t) v

and fields_of t v = match desc t with
  | T.Tconstr (p, _, _) ->
    (match type_of_path p with
     | User (_, _, { kind = Record (_, ls); _ }) -> List.map2 (fun (_, n) t -> put_text t (strf "%s.%s" v n)) ls (parts_of t)
     | _ -> no_bytes t)
  | _ -> no_bytes t

and node_writer t : string =
  let text = ty t in
  let number = node_number t in
  registered ("node writer " ^ text) "put" (fun n ->
      [ B (strf "def %s(w: %s, a: %s) -> int:" n (rt "TreeWriter") text,
           [ L "k = w.nodes.get(id(a), -1)"; B ("if k >= 0:", [ L "return k" ]); L "b = bytearray()" ]
           @ List.map (fun l -> L l) (fields_of t "a") @ [ L (strf "return w.node(id(a), %d, b)" number) ]) ])

and writer t : string =
  let text = ty t in
  registered ("writer " ^ text) "put" (fun n ->
      let def body = [ B (strf "def %s(w: %s, b: bytearray, a: %s) -> None:" n (rt "TreeWriter") text, body) ] in
      match desc t, parts_of t with
      | T.Ttuple _, ts -> def (List.mapi (fun i t -> L (put_text t (strf "a[%d]" i))) ts)
      | T.Tvariant row, _ ->
        def [ B ("match a:", List.mapi (fun i (tag, t) -> match t with
            | Some t -> let x = "of_" ^ tag in B (strf "case %s(%s):" (poly_class tag true) x, [ L (strf "%s(b, %d)" (rt "tree_int") i); L (put_text t x) ])
            | None -> B (strf "case %s():" (poly_class tag false), [ L (strf "%s(b, %d)" (rt "tree_int") i) ])) (tags_of row)) ]
      | T.Tconstr (p, _, _), ts ->
        (match type_of_path p, ts with
         | Other "option", [ t ] -> def [ B ("if a is None:", [ L "b.append(0)" ]); B ("else:", [ L "b.append(1)"; L (put_text t "a.v") ]) ]
         | Other "list", [ t ] -> def [ L (strf "%s(b, %s(a))" (rt "tree_int") (rt "list_length")); B ("while a is not None:", [ L (put_text t "a.head"); L "a = a.tail" ]) ]
         | Other "array", [ t ] -> def [ L (strf "%s(b, len(a))" (rt "tree_int")); B ("for x in a:", [ L (put_text t "x") ]) ]
         | Other _, [ k; v ] ->
           def [ L (strf "%s(b, len(a.buckets))" (rt "tree_int")); L (strf "%s(b, a.initial_size)" (rt "tree_int")); L (strf "%s(b, a.count)" (rt "tree_int"));
                 B ("for first in a.buckets:",
                    [ L "e = first"; L "n = 0"; B ("while e is not None:", [ L "n += 1"; L "e = e.next" ]); L (strf "%s(b, n)" (rt "tree_int")); L "e = first";
                      B ("while e is not None:", [ L (strf "%s(b, e.hash)" (rt "tree_int")); L (strf "%s(b, w.string(e.text))" (rt "tree_int"));
                                                   L (put_text k "e.key"); L (put_text v "e.value"); L "e = e.next" ]) ]) ]
         | User (_, _, { kind = Record _; _ }), _ -> def (List.map (fun l -> L l) (fields_of t "a"))
         | User (_, _, { kind = Enum _; _ }), _ -> def [ L (strf "%s(b, a.value)" (rt "tree_int")) ]
         | User (m, _, { kind = Union cs; decl; params; _ }), _ ->
           let ds = match decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] and args = match desc t with T.Tconstr (_, args, _) -> args | _ -> [] in
           def [ B ("match a:", List.mapi (fun i ((_, (c : ctor)), (d : T.constructor_declaration)) ->
               B (strf "case %s():" (qualify m c.cls),
                  L (strf "%s(b, %d)" (rt "tree_int") i) :: List.map2 (fun f t -> L (put_text (inst_of params args t) ("a." ^ f))) c.fields (tuple_args d.cd_args))) (List.combine cs ds)) ]
         | _ -> no_bytes t)
      | _ -> no_bytes t)

let nodes_name t = strf "_nodes_%d" (node_number t)

(* A choice by the number [v], from [lo] on: halves, so that no case is far *)
let rec by_number v lo (cases : block list) : block = match cases with
  | [] -> []
  | [ c ] -> c
  | _ ->
    let half = List.length cases / 2 in
    [ B (strf "if %s < %d:" v (lo + half), by_number v lo (List.filteri (fun i _ -> i < half) cases)) ] @ by_number v (lo + half) (List.filteri (fun i _ -> i >= half) cases)

(* The value that comes next *)
let rec take_text t : string = match class_of t with
  | Number when fst (head t) = "float" -> "r.real()"
  | Number -> "r.number()"
  | Bytes -> "r.strings[r.number()]"
  | Bool -> "r.number() != 0"
  | Unknown -> no_bytes t
  | Pointer when is_unit t -> "None"
  | Pointer when is_node t -> node_maker t; strf "%s[r.number()]" (nodes_name t)
  | Pointer -> strf "%s(r)" (reader t)

and record_of_parts t = match desc t with
  | T.Tconstr (p, _, _) ->
    (match type_of_path p with
     | User (m, _, { kind = Record (c, _); _ }) -> strf "%s(%s)" (qualify m c) (String.concat ", " (List.map take_text (parts_of t)))
     | _ -> no_bytes t)
  | _ -> no_bytes t

and node_maker t =
  let text = ty t in
  let list = nodes_name t in
  ignore (registered ("node maker " ^ text) "take" (fun n ->
      [ L (strf "%s: list[%s] = []" list text); B (strf "def %s(r: %s) -> %s:" n (rt "TreeReader") text, [ L ("return " ^ record_of_parts t) ]) ]))

and reader t : string =
  let text = ty t in
  registered ("reader " ^ text) "take" (fun n ->
      let def body = [ B (strf "def %s(r: %s) -> %s:" n (rt "TreeReader") text, body) ] in
      match desc t, parts_of t with
      | T.Tvariant row, _ ->
        def (L "k = r.number()" :: by_number "k" 0 (List.map (fun (tag, t) -> match t with
            | Some t -> [ L (strf "return %s(%s)" (poly_class tag true) (take_text t)) ]
            | None -> [ L (strf "return %s_" (poly_class tag false)) ]) (tags_of row)))
      | T.Ttuple _, ts -> def [ L (strf "a: %s = (%s)" text (String.concat ", " (List.map take_text ts))); L "return a" ]
      | T.Tconstr (p, _, _), ts ->
        (match type_of_path p, ts with
         | Other "option", [ t ] -> def [ B ("if r.number() == 0:", [ L "return None" ]); L (strf "return %s(%s)" (rt "Some") (take_text t)) ]
         | Other "list", [ t ] ->
           let cell = strf "%s[%s]" (rt "Cons") (ty_arg t) in
           def [ L "n = r.number()"; B ("if n == 0:", [ L "return None" ]);
                 L (strf "first: %s = %s(%s, None)" cell (rt "Cons") (take_text t)); L "last = first";
                 B ("for _ in range(n - 1):", [ L (strf "c: %s = %s(%s, None)" cell (rt "Cons") (take_text t)); L "last.tail = c"; L "last = c" ]); L "return first" ]
         | Other "array", [ t ] -> def [ L (strf "a: %s = []" text); B ("for _ in range(r.number()):", [ L (strf "a.append(%s)" (take_text t)) ]); L "return a" ]
         | Other _, [ k; v ] ->
           let cell = strf "%s[%s, %s]" (rt "Binding") (ty_arg k) (ty_arg v) in
           def [ L "size = r.number()"; L "initial = r.number()"; L "count = r.number()"; L (strf "buckets: list[%s | None] = [None] * size" cell);
                 B ("for i in range(size):",
                    [ L (strf "last: %s | None = None" cell);
                      B ("for _ in range(r.number()):",
                         [ L "h = r.number()"; L "text = r.strings[r.number()]"; L (strf "k: %s = %s" (ty k) (take_text k)); L (strf "e: %s = %s(k, h, text, %s, None)" cell (rt "Binding") (if is_unit v then "True" else take_text v));
                           B ("if last is None:", [ L "buckets[i] = e" ]); B ("else:", [ L "last.next = e" ]); L "last = e" ]) ]);
                 L (strf "return %s(count, buckets, initial)" (rt "Hashtbl")) ]
         | User (_, _, { kind = Record _; _ }), _ -> def [ L ("return " ^ record_of_parts t) ]
         | User (m, _, { kind = Enum (e, _); _ }), _ -> def [ L (strf "return %s(r.number())" (qualify m e)) ]
         | User (m, _, { kind = Union cs; decl; params; _ }), _ ->
           let ds = match decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] and args = match desc t with T.Tconstr (_, args, _) -> args | _ -> [] in
           let one ((_, (c : ctor)), (d : T.constructor_declaration)) = [ L (match c.singleton with
               | Some s -> "return " ^ qualify m s
               | None -> strf "return %s(%s)" (qualify m c.cls) (String.concat ", " (List.map (fun t -> take_text (inst_of params args t)) (tuple_args d.cd_args)))) ] in
           def (L "k = r.number()" :: by_number "k" 0 (List.map one (List.combine cs ds)))
         | _ -> no_bytes t)
      | _ -> no_bytes t)

let bytes_writer t : string =
  registered ("bytes of " ^ ty t) "to_bytes" (fun n ->
      let put = put_text t "a" in
      [ B (strf "def %s(at: bytes, a: %s) -> bytes:" n (ty t), [ L (strf "w = %s(at)" (rt "TreeWriter")); L "b = bytearray()"; L put; L "return w.done(b)" ]) ])

let bytes_reader t : string =
  registered ("of bytes " ^ ty t) "of_bytes" (fun n ->
      let take = take_text t in
      let all = List.rev !nodes in
      List.iter (fun (_, t) -> node_maker t) all;
      let maker t = fst (Hashtbl.find comparers ("node maker " ^ ty t)) in
      [ B (strf "def %s(at: bytes, data: bytes, start: int) -> %s:" n (ty t),
           [ L (strf "r = %s(at, data, start)" (rt "TreeReader"));
             B ("while True:",
                [ L "k = r.number()";
                  B ("if k == 0:", [ L "r.take_string()"; L "continue" ]);
                  B ("if k == 1:", (L ("a = " ^ take) :: List.map (fun (_, t) -> L (nodes_name t ^ ".clear()")) all) @ [ L "return a" ]) ]
                @ by_number "k" 2 (List.map (fun (_, t) -> [ L (strf "%s.append(%s(r))" (nodes_name t) (maker t)); L "continue" ]) all)) ]) ])

(* The key of a union some of whose constructors hold what no key is made of: those are refused when they come *)
let part_key_text loc t v : string =
  match desc t with
  | T.Tconstr (p, args, _) ->
    (match type_of_path p with
     | User (m, _, ({ kind = Union cs; _ } as i)) ->
       let text = ty t in
       let ds = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
       let inst t = if i.params = [] then t else (try Ctype.apply Env.empty i.params t args with _ -> unsupported loc "a key of this type") in
       let cases = List.map2 (fun (name, c) (d : T.constructor_declaration) ->
           (c, try Some (String.concat " + " (strf "b\"%s \"" name :: List.map2 (fun f t -> key_text loc (inst t) ("a." ^ f)) c.fields (tuple_args d.cd_args)))
             with Unsupported _ -> None)) cs ds in
       if not (List.exists (fun ((c : ctor), k) -> c.fields <> [] && k <> None) cases) then unsupported loc "a key of this type";
       strf "%s(%s)" (registered ("part key " ^ text) "key" (fun n ->
           [ B (strf "def %s(a: %s) -> bytes:" n text, [ B ("match a:", List.map (fun ((c : ctor), k) ->
                 B (strf "case %s():" (qualify m c.cls),
                    [ L (match k with Some k -> "return " ^ k | None -> strf "raise %s(b\"a key that holds a %s\")" (rt "InvalidArgument") c.cls) ])) cases) ]) ])) v
     | _ -> unsupported loc "a key of this type")
  | _ -> unsupported loc "a key of this type"

(* A few of a value's parts as bytes, for the hash of a value that may hold itself: of a record its constants and what
   is so of the records in it, of a list its first item's. Never what can change. *)
let rec brief_text loc depth t v : string option =
  match class_of t with
  | Number when fst (head t) = "float" -> None
  | Number | Bytes | Bool -> Some (key_text loc t v)
  | Unknown -> None
  | Pointer when depth = 0 -> None
  | Pointer ->
    let inst params args t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> unsupported loc "a hash of this type") in
    match desc t with
    | T.Tconstr (p, args, _) ->
      (match type_of_path p with
       | Other "list" ->
         Option.map (fun k ->
             let text = ty t in
             strf "%s(%s)" (registered ("brief " ^ text) "brief" (fun n ->
                 [ B (strf "def %s(a: %s) -> bytes:" n text, [ L (strf "return %s if isinstance(a, %s) else b\"\"" k (rt "Cons")) ]) ])) v)
           (brief_text loc (depth - 1) (List.hd args) "a.head")
       | User (_, _, ({ kind = Record (_, ls); _ } as i)) ->
         let ds = match i.decl.type_kind with T.Type_record (l, _) -> l | _ -> [] in
         let parts = List.concat (List.map2 (fun (_, n) (d : T.label_declaration) ->
             if d.ld_mutable = Mutable then [] else Option.to_list (brief_text loc (depth - 1) (inst i.params args d.ld_type) (v ^ "." ^ n))) ls ds) in
         if parts = [] then None else Some (String.concat " + " parts)
       | _ -> None)
    | _ -> None

(* -- a hash of a value, as Hashtbl.hash makes it -------------------------------------------------- *)

(* [caml_hash 10 100 0] walks a value breadth first: a block mixes its header and queues its fields; an
   immediate, a string or a double is mixed when it is taken, and ten of them are. A function is written for
   each type, with a queue of thunks, so that the runtime needs to look into no value itself. *)

let rec hashable visiting t =
  let text = ty t in
  if List.mem text visiting then true
  else match class_of t with
    | Number | Bytes | Bool -> true
    | Unknown -> false
    | Pointer ->
      (match desc t with
       | T.Ttuple l -> List.for_all (hashable (text :: visiting)) l
       | T.Tconstr (p, args, _) ->
         let inst params t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> t) in
         (match type_of_path p with
          | Other "list" | Other "option" ->
            (match args with [ e ] -> hashable (text :: visiting) e | _ -> false)
          | Other ("result" | "Stdlib.result" | "either" | "Stdlib.Either.t") ->
            (match args with [ a; b ] -> hashable (text :: visiting) a && hashable (text :: visiting) b | _ -> false)
          | User (_, _, { kind = Enum _; _ }) -> true
          | User (_, _, { kind = Record (_, _); decl; params; _ }) ->
            (match decl.type_kind with
             | T.Type_record (ds, _) -> List.for_all (fun (d : T.label_declaration) -> hashable (text :: visiting) (inst params d.ld_type)) ds
             | _ -> false)
          | User (_, _, { kind = Union cs; decl; params; _ }) ->
            let ds = match decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
            List.length cs = List.length ds &&
            List.for_all2 (fun (_, _) (d : T.constructor_declaration) ->
                List.for_all (fun t -> hashable (text :: visiting) (inst params t)) (tuple_args d.cd_args)) cs ds
          | _ -> false)
       | _ -> false)

(* Whether Snakehead holds a value of the type without an object: a class of such fields alone has no identity there *)
let rec held_by_value seen t =
  match fst (head t) with
  | "int" | "char" | "bool" | "float" | "int64" | "Stdlib.Int64.t" -> true
  | _ ->
    match desc t with
    | T.Tconstr (p, _, _) ->
      (match type_of_path p with
       | User (_, _, { kind = Enum _; _ }) -> true
       | User (m, n, { kind = Record _; decl = { type_kind = T.Type_record (ls, _); type_params = []; _ }; _ }) when not (List.mem (m.mname, n) seen) ->
         List.for_all (fun (l : T.label_declaration) -> l.ld_mutable = Asttypes.Immutable && within m (fun () -> held_by_value ((m.mname, n) :: seen) l.ld_type)) ls
       | _ -> false)
    | _ -> false

(* OCaml's ( == ) of a union's values: Python's `is` is between two objects of one class. A constructor held by value is
   compared by it: what the compiler asks == of is whether anything changed *)
let rec same_object t : string option =
  let text = ty t in
  let parts = match desc t with
    | T.Tconstr (p, args, _) when fst (head t) <> "option" ->
      (match type_of_path p with
       | User (m, _, ({ kind = Union (_ :: _ :: _ as cs); _ } as i)) ->
         let ds = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
         List.map2 (fun s ((_, c), (d : T.constructor_declaration)) ->
             (s, if c.fields = [] then "True" else if within m (fun () -> List.for_all (held_by_value []) (tuple_args d.cd_args)) then "a == b" else "a is b"))
           (split_union (union_text m i cs args)) (List.combine cs ds)
       | _ -> [])
    | _ -> [] in
  match desc t with
  (* (a tuple is a value: its items are asked) *)
  | T.Ttuple l when List.for_all (fun t -> class_of t <> Unknown) l ->
    let of_item i t = let a = strf "a[%d]" i and b = strf "b[%d]" i in
      match same_object t with
      | Some f -> strf "%s(%s, %s)" f a b
      | None -> strf "%s %s %s" a (if class_of t = Pointer && not (held_by_value [] t) then "is" else "==") b in
    Some (registered ("same " ^ text) "same" (fun n ->
        [ B (strf "def %s(a: %s, b: %s) -> bool:" n text text, [ L ("return " ^ String.concat " and " (List.mapi of_item l)) ]) ]))
  | _ ->
  if parts = [] then None
  else
    Some (registered ("same " ^ text) "same" (fun n ->
        let cls s = match String.index_opt s '[' with Some i -> String.sub s 0 i | None -> s in
        let vars = List.sort_uniq compare (List.filter (fun v -> v <> "object") (List.map ty (tvars t []))) in
        [ B (strf "def %s(a: %s, b: %s) -> bool:" (generic n vars) text text,
             List.map (fun (s, test) ->
                 B (strf "if isinstance(a, %s) and isinstance(b, %s):" (cls s) (cls s), [ L ("return " ^ test) ])) parts
             @ [ L "return False" ]) ]))

(* the mix function of a type, made once; its name is reserved before its body, for recursive types *)
let rec mix_name loc t : string option =
  let text = ty t in
  let key = "mix " ^ text in
  match Hashtbl.find_opt comparers key with
  | Some (n, _) -> Some n
  | None ->
    if not (hashable [] t) then None
    else begin
      let n = helper_name "mix" (Hashtbl.length comparers + 1) in
      Hashtbl.replace comparers key (n, []);
      comparer_list := key :: !comparer_list;
      (* a mix that cannot be made leaves no name behind, which a later hash would take *)
      let forget () = Hashtbl.remove comparers key; comparer_list := List.filter (fun k -> k <> key) !comparer_list in
      match (try mix_body loc t with e -> forget (); raise e) with
      | Some body ->
        Hashtbl.replace comparers key
          (n, [ B (strf "def %s(v: %s, h: Ref[int], q: list[%s[[], None]], num: Ref[int]) -> None:" n text (std "Callable"), body) ]);
        Some n
      | None -> forget (); None
    end

and mix_body loc t : block option =
  let atomic name v = Some [ L (strf "h.v = %s(h.v, %s)" name v); L "num.v -= 1" ] in
  match desc t with
  | T.Tconstr (p, _, _) when (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false) ->
    atomic (rt "hash_mix_int") "v.value"
  | _ ->
    match class_of t with
    | Number when fst (head t) = "float" -> atomic (rt "hash_mix_double") "v"
    | Bool -> atomic (rt "hash_mix_int") "(1 if v else 0)"
    | Number -> atomic (rt "hash_mix_int") "v"
    | Bytes -> atomic (rt "hash_mix_string") "v"
    | Unknown -> None
    | Pointer ->
      let header size tag = L (strf "h.v = %s(h.v, %d)" (rt "hash_mix_intnat") ((size lsl 10) + tag)) in
      let queue loc (et : T.type_expr) e =
        match mix_name loc et with
        | Some m -> [ B ("if len(q) < 100:", [ L (strf "q.append(lambda: %s(%s, h, q, num))" m e) ]) ]
        | None -> [] in
      (match desc t with
       | T.Ttuple l ->
         Some ([ header (List.length l) 0 ] @ List.concat (List.mapi (fun i et -> queue loc et (strf "v[%d]" i)) l))
       | T.Tconstr (p, args, _) ->
         let inst params t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> t) in
         (match type_of_path p with
          | Other "list" ->
            (match args with
             | [ e ] -> Some [ B (strf "if isinstance(v, %s):" (rt "Cons"), [ header 2 0; L "head = v.head"; L "tail = v.tail" ] @ queue loc e "head" @ queue loc t "tail");
                               B ("else:", [ L (strf "h.v = %s(h.v, 0)" (rt "hash_mix_int")); L "num.v -= 1" ]) ]
             | _ -> None)
          | Other "option" ->
            (match args with
             | [ e ] -> Some [ B ("if v is not None:", [ header 1 0; L "x = v.v" ] @ queue loc e "x");
                               B ("else:", [ L (strf "h.v = %s(h.v, 0)" (rt "hash_mix_int")); L "num.v -= 1" ]) ]
             | _ -> None)
          | Other ("result" | "Stdlib.result") ->
            (match args with
             | [ a; b ] -> Some [ B ("match v:", [
                   B (strf "case %s(x):" (rt "Ok"), [ header 1 0 ] @ queue loc a "x");
                   B (strf "case %s(e):" (rt "Error"), [ header 1 1 ] @ queue loc b "e") ]) ]
             | _ -> None)
          | Other ("either" | "Stdlib.Either.t") ->
            (match args with
             | [ a; b ] -> Some [ B ("match v:", [
                   B (strf "case %s(x):" (rt "Left"), [ header 1 0 ] @ queue loc a "x");
                   B (strf "case %s(e):" (rt "Right"), [ header 1 1 ] @ queue loc b "e") ]) ]
             | _ -> None)
          | User (_, _, { kind = Record (_, ls); decl; params; _ }) ->
            (match decl.type_kind with
             | T.Type_record (ds, _) ->
               Some ([ header (List.length ds) 0 ]
                     @ List.concat (List.map2 (fun (_, n) (d : T.label_declaration) -> queue loc (inst params d.ld_type) ("v." ^ n)) ls ds))
             | _ -> None)
          | User (m, _, { kind = Union cs; decl; params; _ }) ->
            let ds = match decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
            if List.length cs <> List.length ds then None
            else begin
              let pairs = List.combine cs ds in
              let consts = List.filter (fun ((_, c), _) -> c.fields = []) pairs in
              let blocks = List.filter (fun ((_, c), _) -> c.fields <> []) pairs in
              let cases =
                List.mapi (fun i ((_, c), _) ->
                    B (strf "case %s():" (qualify m c.cls),
                       [ L (strf "h.v = %s(h.v, %d)" (rt "hash_mix_int") i); L "num.v -= 1" ])) consts
                @ List.mapi (fun i ((_, c), (d : T.constructor_declaration)) ->
                    (* (a name has one type in a function: each constructor has its own) *)
                    let binders = List.mapi (fun k _ -> strf "b%d_%d" i k) c.fields in
                    B (strf "case %s(%s):" (qualify m c.cls) (String.concat ", " binders),
                       [ header (List.length c.fields) i ]
                       @ List.concat (List.map2 (fun f et -> queue loc (inst params et) f)
                                        binders (tuple_args d.cd_args)))) blocks in
              Some [ B ("match v:", cases) ]
            end
          | _ -> None)
       | _ -> None)

(* The mixes of caml_hash of a value whose type says its whole shape, in their order, the queue worked out here: of tuples
   and records of numbers, strings, constants and such again. [parts]: the values the queue starts with. None: some part's
   shape is known only as the program runs. *)
let straight_mixes (parts : (T.type_expr * string) list) : string list option =
  let queue = Queue.create () and out = ref [] and left = ref 10 in
  let mix f v = out := strf "h = %s(h, %s)" (rt f) v :: !out in
  let atom f v = mix f v; decr left in
  List.iter (fun x -> Queue.add x queue) parts;
  let exception Not_known in
  try
    let count = ref (List.length parts) in
    let push x = if !count < 100 then (incr count; Queue.add x queue) in
    while !left > 0 && not (Queue.is_empty queue) do
      let t, v = Queue.pop queue in
      let block l = mix "hash_mix_intnat" (string_of_int (List.length l lsl 10)); List.iter push l in
      match desc t with
      | T.Tconstr (p, _, _) when (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false) -> atom "hash_mix_int" (v ^ ".value")
      | _ ->
        match class_of t with
        | Number when fst (head t) = "float" -> atom "hash_mix_double" v
        | Bool -> atom "hash_mix_int" (strf "1 if %s else 0" v)
        | Number -> atom "hash_mix_int" v
        | Bytes -> atom "hash_mix_string" v
        | Unknown -> raise Not_known
        | Pointer ->
          match desc t with
          | T.Ttuple l -> block (List.mapi (fun i t -> (t, strf "%s[%d]" v i)) l)
          | T.Tconstr (p, args, _) ->
            (match type_of_path p with
             | User (_, _, { kind = Record (_, ls); decl = { type_kind = T.Type_record (ds, _); _ }; params; _ }) ->
               let inst t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> raise Not_known) in
               block (List.map2 (fun (_, n) (d : T.label_declaration) -> (inst d.ld_type, v ^ "." ^ n)) ls ds)
             | _ -> raise Not_known)
          | _ -> raise Not_known
    done;
    Some (List.rev !out)
  with Not_known -> None

(* The body of such a hash; of a union too, each constructor by itself *)
let straight_hash t : block option =
  let whole l = [ L "h = 0" ] @ List.map (fun x -> L x) l @ [ L (strf "return %s(h)" (rt "hash_final")) ] in
  match desc t with
  | T.Tconstr (p, args, _) when (match type_of_path p with User (_, _, { kind = Union _; _ }) -> true | _ -> false) ->
    (match type_of_path p with
     | User (m, _, { kind = Union cs; decl = { type_kind = T.Type_variant (ds, _); _ }; params; _ }) when List.length cs = List.length ds ->
       let inst t = if params = [] then Some t else (try Some (Ctype.apply Env.empty params t args) with _ -> None) in
       let consts = ref (-1) and blocks = ref (-1) in
       let cases = List.map2 (fun (_, c) (d : T.constructor_declaration) ->
           if c.fields = [] then begin
             incr consts;
             Some (B (strf "case %s():" (qualify m c.cls), [ L (strf "return %s(%d)" (rt "hash_int") !consts) ]))
           end else begin
             incr blocks;
             let ts = List.map inst (tuple_args d.cd_args) in
             if List.mem None ts || List.length ts <> List.length c.fields then None
             else
               let head = strf "h = %s(0, %d)" (rt "hash_mix_intnat") ((List.length c.fields lsl 10) + !blocks) in
               Option.map (fun l -> B (strf "case %s():" (qualify m c.cls), L head :: List.map (fun x -> L x) l @ [ L (strf "return %s(h)" (rt "hash_final")) ]))
                 (straight_mixes (List.map2 (fun f t -> (Option.get t, "a." ^ f)) c.fields ts))
           end) cs ds in
       if List.mem None cases then None else Some [ B ("match a:", List.map Option.get cases) ]
     | _ -> None)
  | _ -> Option.map whole (straight_mixes [ (t, "a") ])

(* Whether two keys of a table are the same, of a type that [key_text] makes a text of: a function, or None where the text
   has to say it. (What a key is made of does not change, so it is asked of the key itself, and no text is made.) *)
let rec same_key loc t : string option =
  let text = ty t in
  let exception No in
  (* the test of two values of a type, as an expression *)
  let rec test t a b =
    match desc t with
    | T.Tconstr (p, _, _) when (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false) -> strf "%s.value == %s.value" a b
    | _ ->
      match class_of t with
      | Number when fst (head t) = "float" -> raise No
      | Number | Bytes | Bool -> strf "%s == %s" a b
      | Unknown -> raise No
      | Pointer -> (match same_key loc t with Some f -> strf "%s(%s, %s)" f a b | None -> raise No) in
  let all = function [] -> "True" | l -> String.concat " and " l in
  let def body = Some (registered ("same key " ^ text) "same" (fun n -> [ B (strf "def %s(a: %s, b: %s) -> bool:" n text text, body ()) ])) in
  if class_of t <> Pointer || tvars t [] <> [] || is_unit t || functor_type t <> None then None
  else
    try
      match desc t with
      | T.Ttuple l -> def (fun () -> [ L ("return " ^ all (List.mapi (fun i t -> test t (strf "a[%d]" i) (strf "b[%d]" i)) l)) ])
      | T.Tconstr (p, args, _) ->
        let inst params t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> raise No) in
        (match type_of_path p with
         | User (_, _, { kind = Record (_, ls); decl = { type_kind = T.Type_record (ds, _); _ }; params; _ })
           when List.for_all (fun (d : T.label_declaration) -> d.ld_mutable = Asttypes.Immutable) ds ->
           def (fun () -> [ L ("return " ^ all (List.map2 (fun (_, n) (d : T.label_declaration) -> test (inst params d.ld_type) ("a." ^ n) ("b." ^ n)) ls ds)) ])
         | User (m, _, { kind = Union cs; decl = { type_kind = T.Type_variant (ds, _); _ }; params; _ }) when List.length cs = List.length ds ->
           def (fun () -> [ B ("match a:", List.map2 (fun (_, c) (d : T.constructor_declaration) ->
               let cls = qualify m c.cls in
               B (strf "case %s():" cls, [ L ("return " ^ all (strf "isinstance(b, %s)" cls
                                                               :: List.map2 (fun f t -> test (inst params t) ("a." ^ f) ("b." ^ f)) c.fields (tuple_args d.cd_args))) ])) cs ds) ])
         | _ -> None)
      | _ -> None
    with No | Invalid_argument _ -> None

(* a hash of a value: the queue of caml_hash, run in its order *)
let hasher loc t : string option =
  match desc t with
  | T.Tconstr (p, _, _) when (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false) ->
    let text = ty t in
    Some (registered ("hash " ^ text) "hash" (fun n ->
        [ B (strf "def %s(a: %s) -> int:" n text, [ L (strf "return %s(a.value)" (rt "hash_int")) ]) ]))
  | _ ->
    match class_of t with
    | Number when fst (head t) = "float" -> Some (rt "hash_float")
    | Number | Bool -> Some (rt "hash_int")
    | Bytes -> Some (rt "hash_bytes")
    | _ ->
      let text = ty t in
      match straight_hash t with
      | Some body -> Some (registered ("hash " ^ text) "hash" (fun n -> [ B (strf "def %s(a: %s) -> int:" n text, body) ]))
      | None ->
      (match mix_name loc t with
       | None -> None
       | Some m ->
         Some (registered ("hash " ^ text) "hash" (fun n ->
             [ B (strf "def %s(a: %s) -> int:" n text,
                  [ L (strf "h: %s[int] = %s(0)" (rt "Ref") (rt "Ref"));
                    L (strf "q: list[%s[[], None]] = []" (std "Callable"));
                    L (strf "num: %s[int] = %s(10)" (rt "Ref") (rt "Ref"));
                    L (strf "%s(a, h, q, num)" m);
                    L "i = 0";
                    B ("while i < len(q) and num.v > 0:", [ L "q[i]()"; L "i += 1" ]);
                    L (strf "return %s(h.v)" (rt "hash_final")) ]) ])))

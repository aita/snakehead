(* SPDX-License-Identifier: MIT *)
(* What the program's modules define, and by what name the Python has it. *)

open Typedtree
module T = Types

let strf = Printf.sprintf

exception Unsupported of Location.t * string

let unsupported loc fmt = Printf.ksprintf (fun s -> raise (Unsupported (loc, s))) fmt

(* Names the output uses itself, or that Python keeps *)
let reserved =
  String.split_on_char ' '
    "False None True and as assert async await break class continue def del elif else except finally for from global if import in is \
     lambda nonlocal not or pass raise return try while with yield match case type len str int bytes bytearray list dict set tuple bool \
     float isinstance print min max ord range abs object super repr hash id input open sorted reversed enumerate zip map filter any all \
     sum chr hex next iter vars dir replace dataclass Enum Callable NoReturn Some Cons Nil NIL Ref annotations self"

let python_name s =
  let b = Buffer.create 16 in
  String.iter (fun c -> if c = '\'' then Buffer.add_string b "_p" else Buffer.add_char b c) s;
  let s = Buffer.contents b in
  if List.mem s reserved then s ^ "_" else s

let class_name s = python_name (String.capitalize_ascii s)

type ctor = { cls : string; singleton : string option; fields : string list }

type kind =
  | Record of string * (string * string) list       (* the class; its labels, and their names *)
  | Enum of string * (string * string) list         (* constant constructors alone *)
  | Union of (string * ctor) list
  | Alias of T.type_expr
  | Abstract

(* [name]: of the Python's [type name = ..], for a union or an abbreviation without parameters *)
type tyinfo = { name : string option; params : T.type_expr list; kind : kind; decl : T.type_declaration }

(* A module made by a functor of the standard library: Set.Make, Map.Make, Hashtbl.Make *)
type fkind = FSet | FMap | FHt

type modinfo = {
  mname : string;                                    (* Format_parse *)
  package : string;                                  (* semantic *)
  types : (string, tyinfo) Hashtbl.t;
  exns : (string, ctor * T.type_expr list) Hashtbl.t;
  values : (string, string) Hashtbl.t;               (* the last definition of a name *)
  stamps : (string, string) Hashtbl.t;               (* Ident.unique_name -> the Python's *)
  valiases : (string, Path.t) Hashtbl.t;             (* let f = M.g: only another name *)
  aliases : (string, Path.t) Hashtbl.t;              (* module A = Ast, by the ident's unique name and by its name *)
  functors : (string, functor_app) Hashtbl.t;        (* module S = Set.Make (M), by the ident's unique name and by its name *)
  locals : (string, T.type_declaration) Hashtbl.t;   (* type t of a functor's argument, by the ident's unique name *)
  str : structure;
  source : string;
}
and functor_app = { fkind : fkind; farg : module_expr }

let py_module m = String.lowercase_ascii m.mname

(* -- finding the .cmt files ----------------------------------------------------------------- *)

let dirs : (string * string) list ref = ref []       (* the library, its directory of .cmt files *)

let units : (string, string * string) Hashtbl.t = Hashtbl.create 64      (* Ast -> syntax, path *)
let wrappers : (string, unit) Hashtbl.t = Hashtbl.create 8

let after_wrapper s =
  let n = String.length s in
  let rec go i = if i + 2 >= n then None else if s.[i] = '_' && s.[i + 1] = '_' then Some i else go (i + 1) in
  go 0

(* The name of a module, without the stdlib's wrapping: Stdlib__Map -> Map *)
let unwrapped s = match after_wrapper s with Some i -> String.sub s (i + 2) (String.length s - i - 2) | None -> s

let rec unconstraint (e : module_expr) = match e.mod_desc with Tmod_constraint (a, _, _, _) -> unconstraint a | _ -> e

let rec path_names (p : Path.t) = match p with
  | Path.Pident id -> [ Ident.name id ]
  | Pdot (q, s) -> path_names q @ [ s ]
  | Papply (a, b) -> path_names a @ path_names b
  | Pextra_ty (q, _) -> path_names q

(* Set.Make (M): which functor, and its argument *)
let fkind_of (e : module_expr) : fkind option =
  match (unconstraint e).mod_desc with
  | Tmod_apply (f, _, _) ->
    (match List.rev (match (unconstraint f).mod_desc with Tmod_ident (p, _) -> path_names p | _ -> []) with
     | "Make" :: k :: _ ->
       (match String.capitalize_ascii (unwrapped k) with
        | "Set" -> Some FSet | "Map" -> Some FMap | "Hashtbl" -> Some FHt | _ -> None)
     | _ -> None)
  | _ -> None

let functor_arg (e : module_expr) : module_expr option =
  match (unconstraint e).mod_desc with Tmod_apply (_, a, _) -> Some a | _ -> None

(* the types a functor's argument declares, with their idents (type t = ..) *)
let argument_types (e : module_expr) : Typedtree.type_declaration list =
  match (unconstraint e).mod_desc with
  | Tmod_structure s -> List.concat_map (fun it -> match it.str_desc with Tstr_type (_, ds) -> ds | _ -> []) s.str_items
  | _ -> []

let scan () =
  List.iter (fun (lib, dir) ->
      Array.iter (fun f ->
          if Filename.check_suffix f ".cmt" || (Filename.check_suffix f ".cmti" && not (Sys.file_exists (Filename.concat dir (Filename.chop_suffix f "i")))) then
            let base = Filename.remove_extension f in
            match after_wrapper base with
            | Some i ->
              Hashtbl.replace wrappers (String.capitalize_ascii (String.sub base 0 i)) ();
              Hashtbl.replace units (String.sub base (i + 2) (String.length base - i - 2)) (lib, Filename.concat dir f)
            | None -> if not (Hashtbl.mem units (String.capitalize_ascii base)) then
                Hashtbl.replace units (String.capitalize_ascii base) (lib, Filename.concat dir f))
        (Sys.readdir dir)) !dirs

let exn_ctor name args = { cls = class_name name; singleton = None; fields = List.mapi (fun i _ -> strf "a%d" i) args }

let tuple_args = function T.Cstr_tuple l -> l | T.Cstr_record ls -> List.map (fun (l : T.label_declaration) -> l.ld_type) ls

let rec inside (e : module_expr) = match e.mod_desc with
  | Tmod_ident (p, _) -> `Alias p
  | Tmod_structure s -> `Items s.str_items
  | Tmod_constraint (e, _, _, _) -> inside e
  | _ -> `Other

let loaded : (string, modinfo) Hashtbl.t = Hashtbl.create 64

let load mname : modinfo =
  match Hashtbl.find_opt loaded mname with
  | Some m -> m
  | None ->
    let package, path = try Hashtbl.find units mname with Not_found -> failwith ("no .cmt of the module " ^ mname) in
    let cmt = Cmt_format.read_cmt path in
    let str = match cmt.cmt_annots with
      | Implementation s -> s
      (* of an interface alone (a parser that a generator writes): its types *)
      | Interface s ->
        { str_type = s.sig_type; str_final_env = s.sig_final_env;
          str_items = List.filter_map (fun i -> match i.sig_desc with
              | Tsig_type (r, l) -> Some { str_desc = Tstr_type (r, l); str_loc = i.sig_loc; str_env = i.sig_env }
              | _ -> None) s.sig_items }
      | _ -> failwith (path ^ ": not an implementation") in
    let m = { mname; package; types = Hashtbl.create 16; exns = Hashtbl.create 4; values = Hashtbl.create 64; stamps = Hashtbl.create 64;
              aliases = Hashtbl.create 8; valiases = Hashtbl.create 8; functors = Hashtbl.create 8; locals = Hashtbl.create 16;
              str; source = Option.value cmt.cmt_sourcefile ~default:"" } in
    let used = Hashtbl.create 64 in
    let fresh s =
      let rec go i = let c = if i = 1 then s else strf "%s_%d" s i in if Hashtbl.mem used c then go (i + 1) else (Hashtbl.replace used c (); c) in
      go 1 in
    let add_type prefix (d : type_declaration) =
      let decl = d.typ_type in
      let kind = match decl.type_kind, decl.type_manifest with
        | T.Type_record (ls, _), _ ->
          Record (fresh (class_name d.typ_name.txt), List.map (fun (l : T.label_declaration) -> let n = Ident.name l.ld_id in (n, python_name n)) ls)
        | Type_variant (cs, _), _ when List.for_all (fun (c : T.constructor_declaration) -> tuple_args c.cd_args = []) cs ->
          Enum (fresh (class_name d.typ_name.txt), List.map (fun (c : T.constructor_declaration) -> let n = Ident.name c.cd_id in (n, python_name n)) cs)
        | Type_variant (cs, _), _ ->
          Union (List.map (fun (c : T.constructor_declaration) ->
              let n = Ident.name c.cd_id in
              let cls = fresh (class_name n) in
              let fields = match c.cd_args with
                | T.Cstr_tuple l -> List.mapi (fun i _ -> strf "a%d" i) l
                | Cstr_record ls -> List.map (fun (l : T.label_declaration) -> python_name (Ident.name l.ld_id)) ls in
              (n, { cls; singleton = (if fields = [] then Some (fresh (cls ^ "_")) else None); fields })) cs)
        | _, Some t -> Alias t
        | _ -> Abstract in
      let i = { name = None; params = decl.type_params; kind; decl } in
      Hashtbl.replace m.types (prefix ^ d.typ_name.txt) i;
      if prefix <> "" && not (Hashtbl.mem m.types d.typ_name.txt) then Hashtbl.replace m.types d.typ_name.txt i in
    let rec types prefix items = List.iter (fun it -> match it.str_desc with
        | Tstr_type (_, ds) -> List.iter (add_type prefix) ds
        | Tstr_exception { tyexn_constructor = c; _ } ->
          (match c.ext_kind with
           | Text_decl (_, _, _) ->
             let args = tuple_args c.ext_type.ext_args in
             let k = exn_ctor c.ext_name.txt args in
             Hashtbl.replace m.exns c.ext_name.txt ({ k with cls = fresh k.cls }, args)
           | _ -> ())
        | Tstr_module { mb_id = Some id; mb_expr; _ } ->
          (match inside mb_expr with
           | `Alias p -> Hashtbl.replace m.aliases (Ident.unique_name id) p; Hashtbl.replace m.aliases (Ident.name id) p
           | `Items l -> types (prefix ^ Ident.name id ^ ".") l
           | `Other ->
             (match fkind_of mb_expr, functor_arg mb_expr with
              | Some fk, Some farg ->
                let f = { fkind = fk; farg } in
                Hashtbl.replace m.functors (Ident.unique_name id) f;
                Hashtbl.replace m.functors (prefix ^ Ident.name id) f;
                List.iter (fun (d : Typedtree.type_declaration) ->
                    Hashtbl.replace m.locals (Ident.unique_name d.typ_id) d.typ_type) (argument_types farg)
              | _ -> ()))
        | _ -> ()) items in
    types "" str.str_items;
    (* the names of unions and abbreviations, after all the classes' *)
    Hashtbl.filter_map_inplace (fun n i -> match i.kind with
        | (Union _ | Alias _) when i.params = [] ->
          let n = class_name (List.hd (List.rev (String.split_on_char '.' n))) in
          Some { i with name = Some (if Hashtbl.mem used n then fresh (n ^ "Type") else fresh n) }
        | _ -> Some i) m.types;
    let rec values prefix items = List.iter (fun it -> match it.str_desc with
        | Tstr_value (Nonrecursive, [ { vb_pat = { pat_desc = Tpat_var (id, _, _); _ }; vb_expr = { exp_desc = Texp_ident (p, _, _); _ }; _ } ]) ->
          Hashtbl.replace m.valiases (Ident.unique_name id) p;
          Hashtbl.replace m.valiases (prefix ^ Ident.name id) p
        | Tstr_value (_, vbs) ->
          List.iter (fun id ->
              let py = fresh (python_name (String.lowercase_ascii (String.map (fun c -> if c = '.' then '_' else c) prefix) ^ Ident.name id)) in
              Hashtbl.replace m.stamps (Ident.unique_name id) py;
              Hashtbl.replace m.values (prefix ^ Ident.name id) py) (let_bound_idents vbs)
        | Tstr_module { mb_id = Some id; mb_expr; _ } -> (match inside mb_expr with `Items l -> values (prefix ^ Ident.name id ^ ".") l | _ -> ())
        | _ -> ()) items in
    values "" str.str_items;
    Hashtbl.replace loaded mname m;
    m

(* -- paths ---------------------------------------------------------------------------------- *)

let current : modinfo option ref = ref None

let rec flat = function
  | Path.Pident id ->
    (match !current with
     | Some m when Hashtbl.mem m.aliases (Ident.unique_name id) -> flat (Hashtbl.find m.aliases (Ident.unique_name id))
     | _ ->
       let n = Ident.name id in
       (match after_wrapper n with Some i when Ident.global id || Ident.persistent id ->
          let w = String.sub n 0 i and rest = String.sub n (i + 2) (String.length n - i - 2) in
          if w = "Stdlib" then [ "Stdlib"; rest ] else if rest = "" then [] else [ String.capitalize_ascii rest ]
        | _ -> if Hashtbl.mem wrappers n && not (Hashtbl.mem units n && not (Hashtbl.mem wrappers n)) then [] else [ n ]))
  | Pdot (p, s) ->
    let l = flat p in
    (match l with
     | [ m ] when m <> "Stdlib" && Hashtbl.mem units m ->
       (* an alias of a module, seen through another module *)
       (match Hashtbl.find_opt (load m).aliases s with Some a -> flat a | None -> l @ [ s ])
     | _ -> l @ [ s ])
  | Papply (a, b) -> flat a @ flat b
  | Pextra_ty (p, _) -> flat p

(* The module a path's names make with a functor: S, or Worklist.S of this module, or of another *)
let functor_of_names (names : string list) : (modinfo * functor_app) option =
  let local () = match !current with
    | Some c -> Option.map (fun f -> (c, f)) (Hashtbl.find_opt c.functors (String.concat "." names))
    | None -> None in
  match names with
  | u :: (_ :: _ as rest) when Hashtbl.mem units u ->
    let i = load u in
    (match Hashtbl.find_opt i.functors (String.concat "." rest) with Some f -> Some (i, f) | None -> local ())
  | _ -> local ()

let split_last = function
  | [] -> ([], "")
  | l -> let rev = List.rev l in (List.rev (List.tl rev), List.hd rev)

(* S.add, of a module the standard library's functor made: the instance and the operation *)
let functor_of_path (p : Path.t) : (modinfo * functor_app * string) option =
  let names, op = split_last (flat p) in
  match functor_of_names names with Some (m, f) -> Some (m, f, op) | None -> None

(* What a type's path names: one of a module of the program, or another's (its flat path) *)
type tyref = User of modinfo * string * tyinfo | Fun of modinfo * functor_app * string | Other of string

let type_of_path p =
  match flat p with
  | [ n ] ->
    (match !current with
     | Some m when Hashtbl.mem m.types n && not (Ident.is_predef (Path.head p)) -> User (m, n, Hashtbl.find m.types n)
     | _ -> Other n)
  | l ->
    let names, k = split_last l in
    (* S.t and S.elt (M.key too), of a module the standard library's functor made *)
    match if List.mem k [ "t"; "elt"; "key" ] then functor_of_names names else None with
    | Some (m, f) -> Fun (m, f, k)
    | None ->
      (match l with
       | m :: (_ :: _ as rest) when m <> "Stdlib" && not (Hashtbl.mem units m) && (match !current with Some c -> Hashtbl.mem c.types (String.concat "." (m :: rest)) | None -> false) ->
         let c = Option.get !current and n = String.concat "." (m :: rest) in
         User (c, n, Hashtbl.find c.types n)
       | m :: (_ :: _ as rest) when Hashtbl.mem units m && m <> "Stdlib" ->
         let n = String.concat "." rest in
         let i = load m in
         (match Hashtbl.find_opt i.types n with Some t -> User (i, n, t) | None -> Other (m ^ "." ^ n))
       | l -> Other (String.concat "." l))

(* The type of a functor's argument module (its type t), and the module whose names it uses *)
let rec resolve_alias (m : modinfo) (p : Path.t) : Path.t = match p with
  | Path.Pident id -> (match Hashtbl.find_opt m.aliases (Ident.unique_name id) with Some q -> resolve_alias m q | None -> p)
  | _ -> p

let find_type_t (items : structure_item list) : T.type_declaration option =
  List.find_map (fun it -> match it.str_desc with
      | Tstr_type (_, ds) -> List.find_map (fun d -> if d.typ_name.txt = "t" then Some d.typ_type else None) ds
      | _ -> None) items

let functor_elt (m : modinfo) (f : functor_app) : (T.type_expr * modinfo) option =
  let rec go (e : module_expr) : (T.type_expr * modinfo) option =
    match (unconstraint e).mod_desc with
    | Tmod_structure s ->
      Option.bind (find_type_t s.str_items) (fun (d : T.type_declaration) ->
          Option.map (fun t -> (t, m)) d.type_manifest)
    | Tmod_ident (p, _) ->
      let p = resolve_alias m p in
      (match path_names p with
       | [ n ] when String.capitalize_ascii (unwrapped n) = "Int" -> Some (Predef.type_int, m)
       | [ n ] when String.capitalize_ascii (unwrapped n) = "String" -> Some (Predef.type_string, m)
       | [ "Stdlib"; n ] when String.capitalize_ascii (unwrapped n) = "Int" -> Some (Predef.type_int, m)
       | [ "Stdlib"; n ] when String.capitalize_ascii (unwrapped n) = "String" -> Some (Predef.type_string, m)
       | [ n ] when Hashtbl.mem units n ->
         let i = load n in
         Option.bind (Hashtbl.find_opt i.types "t") (fun ti -> Option.map (fun t -> (t, i)) ti.decl.type_manifest)
       | [ n ] ->
         Option.bind (Hashtbl.find_opt m.types (n ^ ".t")) (fun ti -> Option.map (fun t -> (t, m)) ti.decl.type_manifest)
       | [ u; n ] when Hashtbl.mem units u ->
         let i = load u in
         Option.bind (Hashtbl.find_opt i.types n) (fun ti -> Option.map (fun t -> (t, i)) ti.decl.type_manifest)
       | _ -> None)
    | _ -> None in
  go f.farg

(* A value's path, by the first of its names *)
let rec vflat p =
  let within m p = let c = !current in current := Some m; Fun.protect ~finally:(fun () -> current := c) (fun () -> vflat p) in
  let own l m = match l with
    (* a name of the module itself, seen from outside *)
    | [ n ] when Hashtbl.mem m.values n -> [ m.mname; n ]
    | l -> l in
  match p, !current with
  | Path.Pident i, Some m when Hashtbl.mem m.valiases (Ident.unique_name i) -> vflat (Hashtbl.find m.valiases (Ident.unique_name i))
  | _ ->
    match flat p with
    | m :: (_ :: _ as l) when m <> "Stdlib" && Hashtbl.mem units m ->
      let i = load m in
      (match Hashtbl.find_opt i.valiases (String.concat "." l) with Some a -> own (within i a) i | None -> m :: l)
    | l -> l

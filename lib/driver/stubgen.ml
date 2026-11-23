(* snakehead stubgen: a host API's Python stub from its C++ (a header or a module
   interface unit), read through clang's JSON AST dump, as a .snkstub file
   directs. The stub tells snakehead (and mypy) the API's Python types, the C++ name
   of each function and which host calls can re-enter script code. *)

module P = Semantic.Project
module J = Yojson.Safe.Util

(* -- C++ types to Python types ---------------------------------------------------- *)

let strip s =
  let s = String.trim s in
  let s = if String.length s > 6 && String.sub s 0 6 = "const " then String.sub s 6 (String.length s - 6) else s in
  let s = String.trim s in
  if String.length s > 0 && s.[String.length s - 1] = '&' then String.trim (String.sub s 0 (String.length s - 1)) else s

let fixed_width = [
  ("int", "snakehead.i32"); ("std::int32_t", "snakehead.i32"); ("int32_t", "snakehead.i32");
  ("std::int16_t", "snakehead.i16"); ("int16_t", "snakehead.i16"); ("short", "snakehead.i16");
  ("std::int8_t", "snakehead.i8"); ("int8_t", "snakehead.i8");
  ("std::uint8_t", "snakehead.u8"); ("uint8_t", "snakehead.u8"); ("unsigned char", "snakehead.u8");
  ("std::uint16_t", "snakehead.u16"); ("uint16_t", "snakehead.u16");
  ("std::uint32_t", "snakehead.u32"); ("uint32_t", "snakehead.u32"); ("unsigned int", "snakehead.u32");
  ("std::uint64_t", "snakehead.u64"); ("uint64_t", "snakehead.u64");
  ("float", "snakehead.f32") ]

(* The Python type of a C++ type, or the reason it has none. *)
let py_type ~(classes : (string * string) list) (t : string) : (string, string) result =
  let t = strip t in
  match t with
  | "void" -> Ok "None"
  | "bool" -> Ok "bool"
  | "double" -> Ok "float"
  | "std::int64_t" | "int64_t" | "long long" | "snakehead::Int" -> Ok "int"
  | "std::string_view" | "string_view" | "str_view" | "snakehead::str" -> Ok "str"
  | "const char *" | "char *" -> Error "a bare char pointer: pass std::string_view or str_view (UTF-8 with a length)"
  | _ -> (
    match List.assoc_opt t fixed_width with
    | Some p -> Ok p
    | None ->
      let n = String.length t in
      if n > 2 && t.[n - 1] = '*' then begin
        let base = String.trim (String.sub t 0 (n - 1)) in
        match List.find_opt (fun (cpp, _) -> cpp = base) classes with
        | Some (_, py) -> Ok py
        | None -> (
          (* unqualified or qualified spelling of a class of this API *)
          let short = match String.rindex_opt base ':' with Some k -> String.sub base (k + 1) (String.length base - k - 1) | None -> base in
          match List.find_opt (fun (cpp, _) ->
              let s = match String.rindex_opt cpp ':' with Some k -> String.sub cpp (k + 1) (String.length cpp - k - 1) | None -> cpp in
              s = short) classes with
          | Some (_, py) -> Ok py
          | None -> Error (Printf.sprintf "%s is not a type of this API" base))
      end else Error (Printf.sprintf "the type %s has no Python counterpart yet" t))

(* -- reading the AST ---------------------------------------------------------------- *)

type cmethod = { m_name : string; m_ret : string; m_params : (string * string) list; m_virtual : bool }

type decl =
  | Fn of { qname : string; name : string; ret : string; params : (string * string) list; reenters_attr : bool;
           allocates_attr : bool; noexcept : bool }
  | Class of { qname : string; name : string; bases : string list; methods : cmethod list; complete : bool;
              fields : (string * string) list  (** name, C++ type *) }

let str_field j k = match J.member k j with `String s -> s | _ -> ""
let bool_field j k = match J.member k j with `Bool b -> b | _ -> false
let inner j = match J.member "inner" j with `List l -> l | _ -> []
let qual_type j = match J.member "type" j with `Assoc _ as t -> str_field t "qualType" | _ -> ""

let return_type fn_type =
  match String.index_opt fn_type '(' with Some k -> String.trim (String.sub fn_type 0 k) | None -> fn_type

let params j =
  List.filter_map (fun p -> if str_field p "kind" = "ParmVarDecl" then Some (str_field p "name", qual_type p) else None) (inner j)

let contains s sub =
  let k = String.length sub in
  let rec go i = i + k <= String.length s && (String.sub s i k = sub || go (i + 1)) in
  go 0

let has_annotation name j =
  List.exists (fun a -> str_field a "kind" = "AnnotateAttr" && contains (Yojson.Safe.to_string a) name) (inner j)

let has_reenters_attr = has_annotation "snakehead::reenters"

(* Declarations: those inside an `export` (module interface), or inside the
   namespace given (header). *)
let collect (root : Yojson.Safe.t) ~(module_mode : bool) ~(namespace : string option) : decl list =
  let out = ref [] in
  let rec walk path exported j =
    let kind = str_field j "kind" in
    if bool_field j "isImplicit" then ()
    else
      match kind with
      | "NamespaceDecl" -> List.iter (walk (path @ [ str_field j "name" ]) exported) (inner j)
      | "ExportDecl" -> List.iter (walk path true) (inner j)
      | "LinkageSpecDecl" -> List.iter (walk path exported) (inner j)
      | "FunctionDecl" | "CXXRecordDecl" ->
        let wanted =
          if module_mode then exported
          else match namespace with
            | Some ns -> (match path with first :: _ -> first = ns | [] -> false)
            | None -> false
        in
        if wanted then begin
          let name = str_field j "name" in
          let qname = String.concat "::" (path @ [ name ]) in
          if kind = "FunctionDecl" then
            out := Fn { qname; name; ret = return_type (qual_type j); params = params j; reenters_attr = has_reenters_attr j;
                        allocates_attr = has_annotation "snakehead::allocates" j;
                        noexcept = contains (qual_type j) "noexcept" } :: !out
          else if name <> "" then begin
            let bases = match J.member "bases" j with
              | `List bs -> List.map (fun b -> match J.member "type" b with `Assoc _ as t -> str_field t "qualType" | _ -> "") bs
              | _ -> [] in
            let public = ref (str_field j "tagUsed" <> "class") in
            let methods = List.filter_map (fun m ->
                match str_field m "kind" with
                | "AccessSpecDecl" -> public := (str_field m "access" = "public"); None
                | "CXXMethodDecl" when !public && not (bool_field m "isImplicit") ->
                  let n = str_field m "name" in
                  if String.length n >= 8 && String.sub n 0 8 = "operator" then None
                  else Some { m_name = n; m_ret = return_type (qual_type m); m_params = params m; m_virtual = bool_field m "virtual" }
                | _ -> None) (inner j) in
            let fields = List.filter_map (fun f ->
                if str_field f "kind" = "FieldDecl" then Some (str_field f "name", qual_type f) else None) (inner j) in
            (* a forward declaration followed by the definition: keep the definition *)
            let complete = bool_field j "completeDefinition" in
            out := List.filter (function Class c -> not (c.qname = qname && not c.complete) | _ -> true) !out;
            if complete || not (List.exists (function Class c -> c.qname = qname | _ -> false) !out) then
              out := Class { qname; name; bases; methods; complete; fields } :: !out
          end
        end
      | _ -> ()
  in
  List.iter (walk [] false) (inner root);
  List.rev !out

(* -- writing the stub --------------------------------------------------------------- *)

let glob_match pat s =
  (* `*` matches any run of characters *)
  let pn = String.length pat and sn = String.length s in
  let rec go i j =
    if i = pn then j = sn
    else if pat.[i] = '*' then go (i + 1) j || (j < sn && go i (j + 1))
    else j < sn && pat.[i] = s.[j] && go (i + 1) (j + 1)
  in
  go 0 0

let render (spec : P.stubspec) (decls : decl list) : string =
  let excluded q = List.exists (fun p -> glob_match p q) spec.exclude in
  let decls = List.filter (function Fn f -> not (excluded f.qname) | Class c -> not (excluded c.qname)) decls in
  let classes = List.filter_map (function Class c -> Some (c.qname, c.name) | Fn _ -> None) decls in
  let b = Buffer.create 4096 in
  let add fmt = Printf.bprintf b fmt in
  let source = match (spec.header, spec.module_interface) with
    | Some h, _ -> Filename.basename h
    | _, Some m -> Filename.basename m
    | _ -> "" in
  add "\"\"\"The host API %s, generated by `snakehead stubgen` from %s (%s); do not edit.\"\"\"\n"
    spec.module_name source (Filename.basename spec.spfile);
  let body = Buffer.create 4096 in
  let uses = Hashtbl.create 8 in
  let ty t = match py_type ~classes t with
    | Ok p -> if String.length p > 6 && String.sub p 0 6 = "snakehead." then Hashtbl.replace uses "snakehead" (); Ok p
    | Error e -> Error e in
  let signature ~self params ret =
    let ps = List.map (fun (n, t) -> match ty t with Ok p -> Ok (n ^ ": " ^ p) | Error e -> Error (n ^ ": " ^ e)) params in
    match (List.find_opt Result.is_error ps, ty ret) with
    | Some (Error e), _ -> Error e
    | _, Error e -> Error ("return: " ^ e)
    | _, Ok r ->
      let ps = List.map (function Ok s -> s | Error _ -> "") ps in
      Ok ("(" ^ String.concat ", " ((if self then [ "self" ] else []) @ ps) ^ ") -> " ^ r)
  in
  let skipped = ref [] in
  (* a field pointing into the script heap: v1 host classes have none, so the collector needs no
     trace function for them *)
  let heap_field (_, t) =
    List.exists (contains t) [ "snakehead::member"; "snakehead::list"; "snakehead::dict"; "snakehead::set"; "snakehead::str"; "snakehead::fn" ]
    || (String.contains t '*'
        && List.exists (fun (q, n) -> let s = strip (String.concat "" (String.split_on_char '*' t)) in s = q || s = n) classes) in
  List.iter (function
      | Class c when List.exists heap_field c.fields ->
        let f, t = List.find heap_field c.fields in
        skipped := Printf.sprintf "%s (its field %s (%s) points into the script heap: host classes have no such fields yet)" c.qname f t
                   :: !skipped
      | Class c ->
        let base = match List.find_map (fun bq ->
            let s = strip bq in
            List.find_map (fun (q, n) -> if q = s || n = s then Some n else None) classes) c.bases with
          | Some n -> "(" ^ n ^ ")"
          | None -> "" in
        Printf.bprintf body "\n\n@cpp(%S)\nclass %s%s:\n" c.qname c.name base;
        let methods = List.filter_map (fun m ->
            match signature ~self:true m.m_params m.m_ret with
            | Ok s -> Some ((if m.m_virtual then "    @virtual\n" else "") ^ Printf.sprintf "    def %s%s: ...\n" m.m_name s)
            | Error e -> skipped := Printf.sprintf "%s::%s (%s)" c.qname m.m_name e :: !skipped; None) c.methods in
        if methods = [] then Buffer.add_string body "    ...\n"
        else Buffer.add_string body (String.concat "\n" methods)
      | Fn f ->
        let spec_fn = List.assoc_opt f.qname spec.functions in
        let reenters = f.reenters_attr || (match spec_fn with Some s -> s.reenters | None -> false) in
        let allocates = f.allocates_attr || (match spec_fn with Some s -> s.allocates | None -> false) in
        let name = match spec_fn with Some { rename = Some n; _ } -> n | _ -> f.name in
        if reenters && strip f.ret <> "bool" then
          skipped := Printf.sprintf "%s (a re-entering host call must return bool: true when the script code it called faulted)" f.qname :: !skipped
        else
          match signature ~self:false f.params (if reenters then "void" else f.ret) with
          | Ok _ when not f.noexcept ->
            skipped := Printf.sprintf "%s (not noexcept: an exception would pass through generated code, which has none)" f.qname :: !skipped
          | Ok s ->
            Printf.bprintf body "\n\n@cpp(%S)\n%s%sdef %s%s: ...\n" f.qname (if allocates then "@allocates\n" else "")
              (if reenters then "@reenters\n" else "") name s
          | Error e -> skipped := Printf.sprintf "%s (%s)" f.qname e :: !skipped) decls;
  add "from typing import Final\n\n";
  add "%sfrom snakehead import allocates, cpp, reenters, virtual\n" (if Hashtbl.mem uses "snakehead" then "import snakehead\n" else "");
  (match (spec.header, spec.module_interface) with
   | Some h, _ -> add "\n__cpp_header__: Final = %S\n" (Filename.basename h)
   | _, Some _ -> add "\n__cpp_module__: Final = %S\n" spec.module_name
   | _ -> ());
  Buffer.add_buffer b body;
  if !skipped <> [] then begin
    add "\n\n# Not in this stub (no Python form yet):\n";
    List.iter (fun s -> add "#   %s\n" s) (List.rev !skipped)
  end;
  Buffer.contents b

(* -- running clang ------------------------------------------------------------------ *)

let generate (spec : P.stubspec) ~clang ~extra_args : string =
  let src = match (spec.header, spec.module_interface) with Some h, _ -> h | _, Some m -> m | _ -> assert false in
  let lang = match spec.header with Some _ -> [ "-x"; "c++"; "-Wno-pragma-once-outside-header" ] | None -> [] in
  let args = Toolchain.clang_flags @ [ "-fsyntax-only"; "-Xclang"; "-ast-dump=json" ] @ lang @ extra_args @ spec.clang_args @ [ src ] in
  let tmp = Filename.temp_file "snakehead-ast" ".json" in
  let fd = Unix.openfile tmp [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o644 in
  let pid = Unix.create_process clang (Array.of_list (clang :: args)) Unix.stdin fd Unix.stderr in
  let _, status = Unix.waitpid [] pid in
  Unix.close fd;
  (match status with Unix.WEXITED 0 -> () | _ -> Sys.remove tmp; failwith ("clang could not read " ^ src));
  let json = Yojson.Safe.from_file tmp in
  Sys.remove tmp;
  let decls = collect json ~module_mode:(spec.module_interface <> None) ~namespace:spec.namespace in
  if spec.header <> None && spec.namespace = None then failwith (spec.spfile ^ ": a header needs namespace=");
  render spec decls

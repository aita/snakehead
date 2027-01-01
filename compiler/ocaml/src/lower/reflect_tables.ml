(* SPDX-License-Identifier: MIT *)
(* Reflection's member tables (step 1b; COMPILER.md, Reflection): one constant
   snakehead::TypeTable per class once the program reflects at all (R2 = b), which the class's
   descriptor points to (`members`), and the facts the runtime reads from it.

   - closed: the table lists every non-dunder attribute CPython would find on an instance
     (3.4): a generated class or dataclass whose bases are all closed, not an exception, a
     NamedTuple, a generic class or one deriving from a host class.
   - maybe_unset (4.4): a field an instance may lack when reflection reads it, the class's
     maybe_unset (Semantic.Unset): assigned after super().__init__() where the base's
     construction lets `self` be seen, or after a `return`. A reflective write of one sets its
     bit in fields_set_ (the member's set_offset and set_bit), as a direct write does.
   - complete: every object of the class has each of its fields once made (Semantic.Unset.complete):
     no late field in its chain, and its construction skips no __init__ above it (item 6).
   - the vars() order: the order __init__ first assigns the fields (a base's at its
     super().__init__()), as CPython's __dict__ has them.

   Every table lists its own class's members (fields, InitVars, ClassVars, methods; dunder
   names are left out, since every reflective operation fails on one: R12); lookup walks the
   bases. Names, str tags and metadata keys are offsets into the module's string pool (N6).
   Field offsets are from the object's snakehead::Object part, so they hold in every subclass. *)

open Hir
open Cnames
module C = Cppgen.Cpp

(* -- the module's string pool ------------------------------------------------------ *)

let pool = Buffer.create 256
let pool_index : (string, int) Hashtbl.t = Hashtbl.create 32

(* Whether the module being lowered wrote a table (its pool is then emitted). *)
let used = ref false

let reset () =
  Buffer.clear pool;
  Hashtbl.reset pool_index;
  used := false

(* The offset of [s] in the pool (NUL-terminated, so a name reads as a C string). *)
let intern s =
  match Hashtbl.find_opt pool_index s with
  | Some k -> k
  | None ->
    let k = Buffer.length pool in
    Buffer.add_string pool s;
    Buffer.add_char pool '\000';
    Hashtbl.replace pool_index s k;
    k

let pool_name = "reflect_pool_"

(* The pool's definition, before the module's classes. *)
let pool_decls () =
  if not !used then []
  else [ C.DText "// reflection's string pool: the names in this module's member tables (N6)";
         C.DText (Printf.sprintf "inline constexpr char %s[] = %s;" pool_name (c_string (Buffer.contents pool))) ]

(* -- the analysis ----------------------------------------------------------------- *)

let is_dunder n = String.length n > 4 && String.sub n 0 2 = "__" && String.sub n (String.length n - 2) 2 = "__"

let has_table = Semantic.Unset.has_table
let closed = Semantic.Unset.closed

let own_init = Semantic.Unset.own_init
let is_base_init = Semantic.Unset.is_base_init

(* The fields of [c]'s own that an instance may lack when reflection reads them (4.4). *)
let maybe_unset (c : cls) = List.filter (fun (f : field) -> List.mem f.fname (generic_of c).maybe_unset) c.fields

(* every object of [c] has each of its fields once made (Semantic.Unset.complete) *)
let complete (c : cls) = Semantic.Unset.complete c

(* A field's index in the record of first assignments of an object of [c] (Semantic.Unset): for
   every field of a class that an order root is, or derives from, as the runtime reads it through
   the object's own table. *)
let order_index (c : cls) name =
  let g = generic_of c in
  if Semantic.Unset.order_root c <> None || List.exists (fun ((l : cls), _) -> List.memq g (Semantic.Unset.chain l)) !Semantic.Unset.order_caps
  then Semantic.Unset.layout_index c name
  else None

(* The class whose fields_order_ an object of [c] holds its record in (the order root, as [c]'s
   chain names it: an instance of a generic one), or none. *)
let order_holder (c : cls) =
  match Semantic.Unset.order_root c with
  | None -> None
  | Some l ->
    let rec find (k : cls) = if generic_of k == l then Some k else match k.base with Some b -> find b | None -> None in
    find c

(* The class whose C++ struct holds field [f] of [c] (a redefined dataclass field stays its
   base's member). *)
let rec owner_of (c : cls) name =
  if List.exists (fun (f : field) -> f.fname = name) c.fields then Some c
  else match c.base with Some b when has_table b -> owner_of b name | _ -> None

let vars_order = Semantic.Unset.vars_order

(* -- the C++ ---------------------------------------------------------------------- *)

let fixed_code = function I8 -> 0 | I16 -> 1 | I32 -> 2 | I64 -> 3 | U8 -> 4 | U16 -> 5 | U32 -> 6 | U64 -> 7 | F32 -> 8 | F64 -> 9

(* FieldType's flags: a list[Any] or dict[str, Any] (its elements are boxes); a Literal (stored
   as its type, but a store must be one of its values); opaque (listed, but its value is read
   from step 2 on). *)
let ft_any_elems = 1 and ft_literal = 2 and ft_opaque = 4

let kind_of_name = function
  | "None" -> "None" | k -> k

let container t = Printf.sprintf "snakehead::reflect::container_descriptor<%s>()" (cty t)

(* A field type: its kind, width, whether it may be None, its class or Enum, its flags. *)
let rec field_type (t : ty) : string * int * bool * string * int =
  match t with
  | TNone -> ("None", 0, false, "nullptr", 0)
  | TBool -> ("Bool", 0, false, "nullptr", 0)
  | TInt -> ("Int", 0, false, "nullptr", 0)
  | TFloat -> ("Float", 0, false, "nullptr", 0)
  | TStr -> ("Str", 0, false, "nullptr", 0)
  | TFixed k -> ("Fixed", fixed_code k, false, "nullptr", 0)
  | TEnum en -> ("Enum", (if is_flag en then 8 else 4), false, "&" ^ enum_desc en, 0)
  | TLiteral (b, _) -> let k, w, o, c, f = field_type b in (k, w, o, c, f lor ft_literal)
  | TClass c when c.value -> ("Value", 0, false, "&" ^ cls_cpp c ^ "::descriptor", ft_opaque)
  | TClass c when is_typeddict c -> ("Dict", 0, false, "nullptr", ft_opaque)
  | TClass c when is_protocol c || c.chost <> None || is_instance_cls c || c.cbuiltin || Semantic.Reflect_types.is_runtime_class c ->
    ("Class", 0, false, "nullptr", ft_opaque)
  | TClass c -> ("Class", 0, false, "&" ^ desc_owner c ^ "::descriptor", 0)
  | TMaybe t -> field_type (or_none t)
  | TOptional t -> let k, w, _, c, f = field_type t in (k, w, true, c, f)
  (* (a list's or dict's class: its container's descriptor, which reflect.get_list() and get_dict()
     compare with the one asked for) *)
  | TList TAny -> ("List", 0, false, container t, ft_any_elems)
  | TList _ -> ("List", 0, false, container t, ft_opaque)
  | TDict (TStr, TAny) -> ("Dict", 0, false, container t, ft_any_elems)
  | TDict _ -> ("Dict", 0, false, container t, ft_opaque)
  | TSet _ | TFrozenSet _ -> ("Set", 0, false, "nullptr", ft_opaque)
  | TTuple _ | TTupleOf _ -> ("Tuple", 0, false, "nullptr", ft_opaque)
  | TFunc _ -> ("Function", 0, false, "nullptr", ft_opaque)
  | TType _ -> ("Type", 0, false, "nullptr", ft_opaque)
  | TAny -> ("Any", 0, false, "nullptr", 0)
  | TUnion ts when List.mem TNone ts && List.length ts = 2 ->
    (* T | None of a value type: a std::variant, read from step 2 on *)
    let k, w, _, c, _ = field_type (List.find (fun t -> t <> TNone) ts) in
    (k, w, true, c, ft_opaque)
  | _ -> ("Any", 0, false, "nullptr", ft_opaque)   (* other unions *)

let field_type_text t =
  let k, w, o, c, f = field_type t in
  Printf.sprintf "{snakehead::Kind::%s, %d, %s, %d, %s, nullptr}" (kind_of_name k) w (if o then "true" else "false") f c

(* MemberFlags (runtime/include/snakehead/reflect.hpp) *)
let mf_annotated = 1 and mf_init = 2 and mf_repr = 4 and mf_compare = 8 and mf_hash = 16 and mf_kw_only = 32
and mf_frozen = 64 and mf_maybe_unset = 128 and mf_hash_none = 1024 and mf_has_default = 2048

(* TypeTable's flags *)
let tt_vars_ordered = 1 and tt_slots = 2 and tt_dataclass = 4 and tt_frozen = 8

(* A constant's C++ initialiser, as a value struct's field holds it. *)
let rec tag_cpp (v : tagv) =
  match v with
  | TagInt n -> int_literal n
  | TagFloat (f, s) -> float_literal f s
  | TagBool b -> if b then "true" else "false"
  | TagStr _ | TagNone -> "{}"
  | TagEnum (en, k) -> enum_cpp en ^ "::" ^ Semantic.Names.cpp (fst (List.nth en.members k))
  | TagValue (c, vs) -> cls_cpp c ^ "{" ^ String.concat ", " (List.map tag_cpp vs) ^ "}"

(* A tag or a metadata value as a snakehead::Tag: its type's descriptor, then its value (an int, a
   float, the pool's text, or a value struct's constant [value_name]). *)
let tag_text ~value_name (v : tagv) =
  let tag d i f p len = Printf.sprintf "{%s, %s, %s, %s, %d}" d i f p len in
  match v with
  | TagInt n -> tag "&snakehead::int_type" (int_literal n) "0.0" "nullptr" 0
  | TagFloat (f, s) -> tag "&snakehead::float_type" "0" (float_literal f s) "nullptr" 0
  | TagBool b -> tag "&snakehead::bool_type" (if b then "1" else "0") "0.0" "nullptr" 0
  | TagStr s -> tag "&snakehead::StrObject::descriptor" "0" "0.0" (Printf.sprintf "%s + %d" pool_name (intern s)) (String.length s)
  | TagNone -> tag "&snakehead::none_type" "0" "0.0" "nullptr" 0
  | TagEnum (en, k) ->
    let value = if is_flag en then (match snd (List.nth en.members k) with EInt n -> n | EStr _ -> 0L) else Int64.of_int k in
    tag ("&" ^ enum_desc en) (int_literal value) "0.0" "nullptr" 0
  | TagValue (c, _) -> tag ("&" ^ cls_cpp c ^ "::descriptor") "0" "0.0" ("&" ^ value_name) 0

(* The depth of [c] in its subclasses' displays. *)
let depth (c : cls) = List.length (strict_ancestors c)

type member = { mname_ : string; mkind : string; mflags : int; mtype : ty option; moffset : string; mtags : tagv list;
                mmeta : (string * tagv) list; mvalue : string; mset : string option   (* a maybe_unset field: its set bit *);
                morder : int option   (* a field of a class an order root derives from: its index in the record *);
                mdef : int   (* a field some class gives a class default: how many words after its set bit its default bit is *);
                mdefault : tagv option   (* an InitVar's class default, where it is a constant reflection reads *) }

(* An InitVar's default as a constant getattr() gives (SPEC.md 4.3 row 19): a literal int,
   float, bool or str, or None; another default is answered by hasattr() only. *)
let rec initvar_default (x : expr) =
  match x.e with
  | Int n -> Some (TagInt n)
  | Neg { e = Int n; _ } -> Some (TagInt (Int64.neg n))
  | Float (f, t) -> Some (TagFloat (f, t))
  | Neg { e = Float (f, t); _ } -> Some (TagFloat (-.f, if t = "" then "" else "-" ^ t))
  | Bool b -> Some (TagBool b)
  | Str s -> Some (TagStr s)
  | None_ -> Some TagNone
  | Const k -> initvar_default k.kvalue
  | Widen y | ToUnion (_, y) | WidenUnion y | ToFloat y -> initvar_default y
  | _ -> None

(* [c]'s own members, in declaration order: its fields (a dataclass's redefined ones too, and
   its InitVars), its ClassVars, its methods. *)
(* The C++ name of a property's snakehead::PropertyAccess (its getter's: that and get_). *)
let property_name (c : cls) (m : meth) = Semantic.Names.join (Semantic.Names.cpp c.cname) ("prop_" ^ Syntax.Own_member.written ~with_:"_own" m.mname ^ "_")

let members (c : cls) =
  let cn = cls_cpp c in
  let unset = maybe_unset c in
  let offset owner (f : field) =
    let on = cls_cpp owner in
    Printf.sprintf "static_cast<std::uint32_t>(offsetof(%s, %s) - snakehead::object_offset_of<%s>)" on (Semantic.Names.cpp f.fname) on in
  let base_dfields = match c.base with Some b -> (generic_of b).dfields | None -> [] in
  let field_member (f : field) =
    let annotated = c.dataclass && List.exists (fun (g : field) -> g.fname = f.fname) c.dfields in
    let o = f.fopts in
    let flags =
      (if annotated then mf_annotated else 0)
      lor (if o.finit then mf_init else 0) lor (if o.frepr then mf_repr else 0) lor (if o.fcompare then mf_compare else 0)
      lor (if o.fhash = Some true then mf_hash else 0) lor (if o.fhash = None then mf_hash_none else 0)
      lor (if o.fkw_only then mf_kw_only else 0) lor (if c.frozen then mf_frozen else 0)
      lor (if List.memq f unset then mf_maybe_unset else 0) in
    let owner = Option.value (owner_of c f.fname) ~default:c in
    (* the field's bit in fields_set_, which a reflective write sets as a direct one does *)
    let mset = match bit_field c f.fname with
      | Some (g, bit) ->
        let gn = cls_cpp g in
        (* the word that holds it, past 64 fields an element of the array *)
        Some (Printf.sprintf "static_cast<std::uint32_t>(offsetof(%s, fields_set_) - snakehead::object_offset_of<%s>%s), %d" gn gn
                (if bit < 64 then "" else Printf.sprintf " + %d" (8 * (bit / 64))) (bit mod 64))
      | None -> None in
    { mname_ = f.fname; mkind = "Field"; mflags = flags; mtype = Some f.fty; moffset = offset owner f; mtags = o.ftags; mmeta = o.fmeta;
      mvalue = "nullptr"; mset; morder = order_index c f.fname;
      mdef = (match bit_field c f.fname with Some (g, _) when is_defaultable g f.fname -> default_words g | _ -> 0); mdefault = None } in
  let own_fields =
    if c.dataclass then
      (* in the dataclass's order: new fields and redefinitions, then InitVars of its own *)
      List.filter_map (fun (f : field) ->
          let inherited = List.exists (fun (g : field) -> g.fname = f.fname && g == f) base_dfields in
          if inherited then None
          else if f.fopts.finitvar then
            Some { mname_ = f.fname; mkind = "InitVar"; mflags = (if f.fdefault <> None then mf_has_default else 0);
                   mtype = Some f.fty; moffset = "0"; mtags = []; mmeta = [];
                   mvalue = "nullptr"; mset = None; morder = None; mdef = 0; mdefault = Option.bind f.fdefault initvar_default }
          else Some (field_member f)) c.dfields
      @ List.filter_map (fun (f : field) -> if List.exists (fun (g : field) -> g.fname = f.fname) c.dfields then None else Some (field_member f)) c.fields
    else List.map field_member c.fields in
  let classvars = List.map (fun (k : const) ->
      (* an int ClassVar is a static constexpr std::int64_t (Decls.classvar_member), read as
         one; one past 64 bits is a snakehead::Int *)
      let mtype = match (k.kty, k.kvalue.e) with TInt, BigInt _ -> TInt | TInt, _ -> TFixed I64 | t, _ -> t in
      { mname_ = k.kname; mkind = "ClassVar"; mflags = 0; mtype = Some mtype; moffset = "0"; mtags = []; mmeta = [];
        mvalue = "&" ^ cn ^ "::" ^ const_member c k.kname; mset = None; morder = None; mdef = 0; mdefault = None }) c.classvars
    (* the constants kept in module variables: not read by name yet *)
    @ List.map (fun (n, _) -> { mname_ = n; mkind = "ClassVar"; mflags = 0; mtype = Some (TFunc ([], TNone)); moffset = "0"; mtags = []; mmeta = [];
                                mvalue = "nullptr"; mset = None; morder = None; mdef = 0; mdefault = None }) c.moved in
  let methods = List.filter_map (fun m ->
      if is_dunder m.mname || Semantic.Names.is_hidden m.mname || List.exists (fun (k : const) -> k.kname = m.mname) c.classvars || List.mem_assoc m.mname c.moved then None
      else if is_user_property m then
        (* a property: its getter (property_access) *)
        Some { mname_ = m.mname; mkind = "Property"; mflags = 0; mtype = None; moffset = "0"; mtags = []; mmeta = [];
               mvalue = "&" ^ property_name c m; mset = None; morder = None; mdef = 0; mdefault = None }
      else Some { mname_ = m.mname; mkind = "Method"; mflags = 0; mtype = None; moffset = "0"; mtags = []; mmeta = []; mvalue = "nullptr"; mset = None; morder = None; mdef = 0; mdefault = None })
      c.methods in
  List.map (fun m -> { m with mname_ = Syntax.Own_member.unmarked m.mname_ })
    (List.filter (fun m -> not (is_dunder m.mname_ || Hir.has_ours c m.mname_)) (own_fields @ classvars @ methods))

(* A property's getter (step 2): its method called on the object (virtual, where a subclass
   overrides it), the result boxed where reflection reads its type by name; another type's
   getter still runs (hasattr() runs it), and gives None. *)
let property_access (c : cls) (m : meth) =
  let p = cls_cpp c in
  let call = Printf.sprintf "reinterpret_cast<%s*>(reinterpret_cast<char*>(const_cast<snakehead::Object*>(o)) - snakehead::object_offset_of<%s>)->%s()"
      p p (Lexpr.method_cpp_name m) in
  let boxed, readable = match m.msig.ret with
    | TInt | TFloat | TBool | TStr | TAny | TList TAny | TDict (TStr, TAny) -> (Printf.sprintf "return snakehead::box(%s);" call, true)
    | TNone -> (Printf.sprintf "%s; return {};" call, true)
    | TClass k | TOptional (TClass k) when not (k.value || is_typeddict k || is_protocol k || k.chost <> None || is_instance_cls k || k.cbuiltin || Semantic.Reflect_types.is_runtime_class k) ->
      (Printf.sprintf "return snakehead::box(static_cast<const snakehead::Object*>(%s));" call, true)
    | TFixed (F32 | F64) -> (Printf.sprintf "return snakehead::Any::of_float(static_cast<double>(%s));" call, true)
    | TFixed U64 -> (Printf.sprintf "(void)%s; return {};" call, false)
    | TFixed _ -> (Printf.sprintf "return snakehead::Any::of_int(static_cast<std::int64_t>(%s));" call, true)
    | _ -> (Printf.sprintf "(void)%s; return {};" call, false) in
  let n = property_name c m in
  [ C.DText (Printf.sprintf "inline snakehead::Any %sget_(const snakehead::Object* o) { %s }" n boxed);
    C.DText (Printf.sprintf "inline constexpr snakehead::PropertyAccess %s{&%sget_, %s};" n n (if readable then "true" else "false")) ]

(* The C++ name of [c]'s table, which its descriptor's `members` points to. *)
let table_name (c : cls) = Semantic.Names.join (Semantic.Names.cpp c.cname) "table_"

(* [c]'s table: its pieces, then the table, as constants after its struct. *)
let class_decls (c : cls) : C.decl list =
  if not (!program_reflects && has_table c) then []
  else begin
    used := true;
    need "cstddef";
    need "cstdint";
    let p = Semantic.Names.cpp c.cname in
    let ms = members c in
    let arr ty name items =
      if items = [] then ("nullptr", [])
      else (name, [ C.DText (Printf.sprintf "inline constexpr %s %s[] = {%s};" ty name (String.concat ", " items)) ]) in
    (* value struct constants among the tags *)
    let values = ref [] in
    let value_name (v : tagv) =
      let n = Printf.sprintf "%s_tag%d_" p (List.length !values) in
      values := !values @ [ (n, v) ];
      n in
    let tags = ref [] and metas = ref [] in
    let ms_idx = List.map (fun m ->
        let first_tag = List.length !tags in
        List.iter (fun v ->
            let vn = match v with TagValue _ -> value_name v | _ -> "" in
            tags := !tags @ [ tag_text ~value_name:vn v ]) m.mtags;
        let first_meta = List.length !metas in
        List.iter (fun (k, v) -> metas := !metas @ [ Printf.sprintf "{%d, %s}" (intern k) (tag_text ~value_name:"" v) ]) m.mmeta;
        (m, first_tag, first_meta)) ms in
    (* the InitVars' constant defaults, after every member's tags (no member counts them) *)
    let defaults = List.filter_map (fun m ->
        match m.mdefault with
        | Some v ->
          let k = List.length !tags in
          tags := !tags @ [ tag_text ~value_name:"" v ];
          Some (m, k)
        | None -> None) ms in
    let types_name = Semantic.Names.join p "types_" in
    let typed = List.filter (fun m -> m.mtype <> None) ms in
    let type_index m = let rec go i = function [] -> -1 | x :: r -> if x == m then i else go (i + 1) r in go 0 typed in
    let types, types_decl = arr "snakehead::FieldType" types_name (List.map (fun m -> field_type_text (Option.get m.mtype)) typed) in
    let tags_n, tags_decl = arr "snakehead::Tag" (Semantic.Names.join p "tags_") !tags in
    let meta_n, meta_decl = arr "snakehead::Meta" (Semantic.Names.join p "meta_") !metas in
    let member_text (m, ft, fm) =
      Printf.sprintf "{%d, snakehead::MemberKind::%s, %d, %s, %s, %d, %d, %d, %d, %s%s}" (intern m.mname_) m.mkind m.mflags
        (match m.mtype with Some _ -> Printf.sprintf "&%s[%d]" types (type_index m) | None -> "nullptr")
        m.moffset ft (List.length m.mtags) fm (List.length m.mmeta)
        (match List.assq_opt m defaults with Some k -> Printf.sprintf "&%s[%d]" tags_n k | None -> m.mvalue)
        (match (m.mset, m.morder, m.mdef) with
         | None, None, 0 -> ""
         | Some b, None, 0 -> ", " ^ b
         | b, o, d ->
           Printf.sprintf ", %s, %d%s" (Option.value b ~default:"0, -1") (Option.value o ~default:65535)
             (if d > 0 then Printf.sprintf ", %d" d else "")) in
    let members_n, members_decl = arr "snakehead::Member" (Semantic.Names.join p "members_") (List.map member_text ms_idx) in
    let sorted = List.sort (fun (_, a) (_, b) -> compare a.mname_ b.mname_) (List.mapi (fun i m -> (i, m)) ms) in
    let by_name_n, by_name_decl = arr "std::uint16_t" (Semantic.Names.join p "by_name_") (List.map (fun (i, _) -> string_of_int i) sorted) in
    (* the fields() and vars() orders, as (depth, index) in the classes' own tables *)
    let ref_of name =
      let rec find (k : cls) =
        match List.find_index (fun m -> m.mname_ = Syntax.Own_member.unmarked name && m.mkind = "Field") (members k) with
        | Some i -> Some (depth k, i)
        | None -> (match k.base with Some b when has_table b -> find b | _ -> None) in
      find c in
    let refs names = List.filter_map (fun n -> Option.map (fun (d, i) -> Printf.sprintf "{%d, %d}" d i) (ref_of n)) names in
    let annotated = if List.exists (fun (k : cls) -> k.dataclass) (c :: strict_ancestors c) then List.map (fun (f : field) -> f.fname) (dc_fields (Option.get (List.find_opt (fun (k : cls) -> k.dataclass) (c :: strict_ancestors c)))) else [] in
    let fields_n, fields_decl = arr "snakehead::MemberRef" (Semantic.Names.join p "fields_") (refs annotated) in
    (* (vars() has none of a standard module's own private fields) *)
    let shown n = not (Hir.has_ours c n || (String.starts_with ~prefix:"_snk_" n && not (String.starts_with ~prefix:Syntax.Descriptors.cached_prefix n))) in
    let order = List.filter shown (vars_order c) in
    let rec all_fields (k : cls) = (match k.base with Some b when has_table b -> all_fields b | _ -> []) @ List.map (fun (f : field) -> f.fname) k.fields in
    let ordered = List.sort compare order = List.sort compare (List.filter shown (all_fields c)) && List.length (refs order) = List.length order in
    let vars_n, vars_decl = arr "snakehead::MemberRef" (Semantic.Names.join p "vars_") (if ordered then refs order else []) in
    let is_dc = List.exists (fun (k : cls) -> k.dataclass) (c :: strict_ancestors c) in
    let rec slots (k : cls) = k.dslots || (match k.base with Some b -> slots b | None -> false) in
    let tflags = (if ordered then tt_vars_ordered else 0) lor (if slots c then tt_slots else 0) lor (if is_dc then tt_dataclass else 0)
                 lor (if c.dataclass && c.frozen then tt_frozen else 0) in
    (* an object that records the order its fields were first set in: where its record is *)
    let order_offset = match order_holder c with
      | Some l -> let ln = cls_cpp l in Printf.sprintf ", static_cast<std::int32_t>(offsetof(%s, fields_order_) - snakehead::object_offset_of<%s>)" ln ln
      | None -> "" in
    let value_decls = List.map (fun (n, v) ->
        let ty = match v with TagValue (k, _) -> cls_cpp k | _ -> assert false in
        C.DText (Printf.sprintf "inline constexpr %s %s = %s;" ty n (tag_cpp v))) !values in
    [ C.DText (Printf.sprintf "// %s's member table (step 1)" c.cname);
      C.DText "#if defined(__GNUC__) || defined(__clang__)";
      C.DText "#pragma GCC diagnostic push";
      C.DText "#pragma GCC diagnostic ignored \"-Winvalid-offsetof\"";
      C.DText "#endif" ]
    @ value_decls @ List.concat_map (property_access c) (List.filter (fun m -> is_user_property m && not (is_dunder m.mname)) c.methods)
    @ types_decl @ tags_decl @ meta_decl @ members_decl @ by_name_decl @ fields_decl @ vars_decl
    @ [ C.DText (Printf.sprintf "inline constexpr snakehead::TypeTable %s{%s, %s, %s, %d, %s, %s, %s, %d, %s, %d, %d%s};" (table_name c) pool_name
                   members_n by_name_n (List.length ms) tags_n meta_n fields_n (List.length (refs annotated)) vars_n
                   (if ordered then List.length order else 0) tflags order_offset);
        C.DText "#if defined(__GNUC__) || defined(__clang__)";
        C.DText "#pragma GCC diagnostic pop";
        C.DText "#endif" ]
  end

(* The descriptor's flags reflection computes, and its `members` argument (", &Drone_table_"
   after the display, or nothing when the class has no table). *)
let desc_flags (c : cls) =
  if not (!program_reflects && has_table c) then []
  else (if closed c then [ "snakehead::DescFlags::closed" ] else []) @ (if complete c then [ "snakehead::DescFlags::complete" ] else [])

let members_arg (c : cls) = if !program_reflects && has_table c then Some ("&" ^ table_name c) else None

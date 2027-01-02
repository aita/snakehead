(* SPDX-License-Identifier: MIT *)
(* The C++ of the structural types (COMPILER.md, "Structural types"): what a NamedTuple, a
   TypedDict and a Protocol add to the struct of their class, and the declarations next to it.
   Decls_classes.lower_class calls these. *)

open Hir
open Cnames
module C = Cppgen.Cpp

let fname f = Semantic.Names.cpp f.fname

(* The parameters and locals of the generated methods: hidden, as a field may be named alike
   (other, text, sep, i, keys:). *)
let other = hidden_cpp "other"

(* -- NamedTuple ------------------------------------------------------------------- *)

(* The C++ parameter type of a NamedTuple, and how its fields are read. *)
let nt_param (c : cls) = if c.value then "const " ^ cls_cpp c ^ "&" else "const " ^ cls_cpp c ^ "*"

let nt_read (c : cls) o f = if c.value then o ^ "." ^ f else o ^ "->" ^ f

(* Tuple order (<, <=, >, >=): the first field that differs decides, compared with the
   operator; all equal, <= and >= hold. *)
let nt_order_methods (c : cls) : C.member list =
  if not (nt_ordered c) then []
  else
    List.filter_map (fun (name, op, all_equal) ->
        if not (Hashtbl.mem nt_order_used (c.cmod, c.cname, name)) then None else
        let body = List.map (fun f ->
            let n = fname f in
            let differs = if f.fty = TFloat then C.Un ("!", C.Call (C.Id "snakehead::item_eq", [ C.Id n; C.Id (nt_read c other n) ])) else C.Bin ("!=", C.Id n, C.Id (nt_read c other n)) in
            C.s (C.If (differs, [ C.s (C.Return (Some (C.Bin (op, C.Id n, C.Id (nt_read c other n))))) ], [])))
            c.fields
          @ [ C.s (C.Return (Some (C.Id all_equal))) ] in
        Some (C.MFunc { comment = [ "(tuple order: the first field that differs decides)" ]; ret = "bool"; name;
                        params = [ nt_param c ^ " " ^ other ]; qual = " const"; inits = []; body; fields = []; fsrc = None; prefix = "" }))
      [ ("lt_", "<", "false"); ("le_", "<=", "true"); ("gt_", ">", "false"); ("ge_", ">=", "true") ]

(* Its fields as a tuple (unpacking, a tuple expected), and as a dict key or set element: by
   that tuple, found by argument-dependent lookup. *)
let nt_decls (c : cls) : C.decl list =
  let fs = List.map (fun f -> f.fty) c.fields in
  let tuple = cty (TTuple fs) in
  let p = nt_param c in
  let fields = String.concat ", " (List.map (fun f -> nt_read c "o" (fname f)) c.fields) in
  [ C.DText (Printf.sprintf "inline %s as_tuple_(%s o) { return {%s}; }" tuple p fields) ]
  (* (with a __hash__ of its own: Decls writes them) *)
  @ (if Semantic.Types.hashable (TClass c) && find_method c "__hash__" = None then begin
      need "cstdint";
      [ C.DText (Printf.sprintf "inline std::uint64_t hash_key(%s o) { return snakehead::hash_key(as_tuple_(o)); }" p);
        C.DText (Printf.sprintf "inline bool key_equal(%s a, %s b) { return snakehead::key_equal(as_tuple_(a), as_tuple_(b)); }" p p) ]
    end else [])

(* -- TypedDict ---------------------------------------------------------------------- *)

let keys_ty (c : cls) = Printf.sprintf "snakehead::KeyOrder<%d>" (List.length c.fields)

(* The keys it has, in the order they were added (snakehead::KeyOrder): its repr and == read it. *)
let td_fields (c : cls) : C.member list = [ C.MField (keys_ty c, "keys_", C.NoInit) ]

(* Its constructor: the keys given in the order given, then every field (a missing key's is
   empty, {}). *)
let td_ctor (c : cls) : C.func =
  { C.comment = [ "(made from a dict literal or keyword arguments: the keys given, in the order given)" ]; ret = ""; name = Semantic.Names.type_cpp ~md:c.cmod c.cname;
    params = (keys_ty c ^ " " ^ hidden_cpp "keys") :: List.map (fun f -> param_ty f.fty ^ " " ^ fname f) c.fields; qual = "";
    inits = List.map (fun f -> (fname f, C.Id (fname f))) c.fields @ [ ("keys_", C.Id (hidden_cpp "keys")) ];
    body = []; fields = []; fsrc = None; prefix = "" }

(* A constructor call's arguments: the keys in the order the call evaluates them (Python's
   order of the literal), then the fields, a missing one's empty. *)
let td_ctor_args (c : cls) (order : int list) (cargs : C.expr list) =
  let empty f =
    let t = cty f.fty in
    if String.ends_with ~suffix:"*" t then C.Call (C.Id ("static_cast<" ^ t ^ ">"), [ C.Id "nullptr" ]) else C.Braced (Some t, []) in
  C.Braced (Some (keys_ty c), List.map (fun i -> C.Id (string_of_int i)) order)
  :: List.map2 (fun f a -> match a with C.Id "" -> empty f | a -> a) c.fields cargs

(* A value's repr inside the dict's *)
let value_repr (t : ty) (v : C.expr) =
  match base_ty t with
  | TAny when Hashtbl.length Semantic.Types.dynamic_mods > 0 -> C.Call (C.Id "snakehead::dyn::as_str", [ C.Call (C.Id "snakehead::dyn::repr_text", [ v ]) ])
  | TStr -> C.Call (C.Id "snakehead::repr", [ v ])
  | TEnum _ -> C.Call (C.Id "repr_text", [ v ])
  | TClass k when k.value -> C.Call (C.Dot (v, "repr_"), [])
  | TClass _ -> C.Call (C.Arrow (v, "repr_"), [])
  | TOptional (TClass _) -> C.Cond (v, C.Call (C.Arrow (v, "repr_"), []), C.Call (C.Id "snakehead::str", [ C.Id "\"None\"" ]))
  | t when is_union t -> union_text "union_repr_" v   (* the repr of the member it holds *)
  | _ -> v

(* Its repr: a dict's, {'title': 'x', 'year': 1}, in the order of its keys *)
let td_repr (c : cls) : C.member =
  let text = hidden_cpp "text" and sep = hidden_cpp "sep" and i = hidden_cpp "i" in
  let case i f =
    [ C.s (C.Case (Printf.sprintf "case %d:" i));
      C.s (C.ExprS (C.Bin ("=", C.Id text, C.Call (C.Id "snakehead::format", [ C.Id text; C.Id sep; C.Id (c_string ("'" ^ f.fname ^ "': ")); value_repr f.fty (C.Id (fname f)) ]))));
      C.s C.Break ] in
  let loop =
    C.For ({ ftype = Some "int"; fvar = i; fstart = C.Id "0"; fcond = C.Bin ("<", C.Id i, C.Id "keys_.count"); fstep = C.Post ("++", C.Id i) },
           [ C.s (C.Decl ("const char*", sep, C.Eq (C.Cond (C.Bin (">", C.Id i, C.Id "0"), C.Id "\", \"", C.Id "\"\""))));
             C.s (C.Switch (C.Id ("keys_.order[" ^ i ^ "]"), List.concat (List.mapi case c.fields))) ]) in
  C.MFunc { comment = [ "(a dict's repr, in the order of its keys)" ]; ret = "snakehead::str"; name = "repr_"; params = []; qual = " const"; inits = [];
            body = [ C.s (C.Decl ("snakehead::str", text, C.Eq (C.Call (C.Id "snakehead::str", [ C.Id "\"{\"" ]))));
                     C.s loop;
                     C.s (C.Return (Some (C.Call (C.Id "snakehead::format", [ C.Id text; C.Id "\"}\"" ])))) ];
            fields = []; fsrc = None; prefix = "" }

(* == of dicts: the same keys, each with an equal value *)
let td_eq (c : cls) : C.member =
  let field_eq i f =
    let n = fname f in
    let other = C.Arrow (C.Id other, n) in
    let eq = match base_ty f.fty with
      | TClass k when k.value -> C.Call (C.Dot (C.Id n, "eq_"), [ other ])
      (* (a dict's ==: py_eq, the same object first) *)
      | TOptional TFloat | TFloat | TUnion _ -> C.Call (C.Id "snakehead::item_eq", [ C.Id n; other ])
      | TList _ | TDict _ | TTuple _ | TOptional _ | TClass _ -> C.Call (C.Id "snakehead::py_eq", [ C.Id n; other ])
      | _ -> C.Bin ("==", C.Id n, other) in
    if td_required c f.fname then eq else C.Bin ("||", C.Un ("!", C.Call (C.Id "keys_.has", [ C.Id (string_of_int i) ])), eq) in
  let all = List.fold_left (fun acc x -> C.Bin ("&&", acc, x)) (C.Call (C.Id "keys_.same_keys", [ C.Arrow (C.Id other, "keys_") ])) (List.mapi field_eq c.fields) in
  C.MFunc { comment = [ "(== of dicts: the same keys, with equal values)" ]; ret = "bool"; name = "eq_";
            params = [ "const " ^ cls_cpp c ^ "* " ^ other ]; qual = " const"; inits = [];
            body = [ C.s (C.Return (Some (C.Bin ("||", C.Bin ("==", C.Id "this", C.Id other), all)))) ]; fields = []; fsrc = None; prefix = "" }

(* -- every structural class -------------------------------------------------------- *)

let extra_fields (c : cls) : C.member list = if is_typeddict c then td_fields c else []

let class_members (c : cls) : C.member list =
  match c.ckind with
  | CKNamedTuple -> List.concat_map (fun m -> [ C.MBlank; m ]) (nt_order_methods c)
  | CKTypedDict _ ->
    (if c.printed then [ C.MBlank; td_repr c ] else []) @ (if c.compared then [ C.MBlank; td_eq c ] else [])
  | _ -> []

let class_decls (c : cls) : C.decl list =
  match c.ckind with
  | CKNamedTuple -> nt_decls c
  | _ -> []

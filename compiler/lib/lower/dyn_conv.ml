(* SPDX-License-Identifier: MIT *)
(* Dynamic code's conversions on the C++ path, as text: a value boxed into an Any, and an Any
   converted to a type (Hir.DynTo's runtime functions). What the runtime's class tables
   (Dyn_tables) and function values (Lexpr.box_value) pass to and from dynamic code. *)

open Hir
open Cnames

(* [x], or the default [d] where dynamic code left the argument [arg] out *)
let or_default ~arg t d x = Printf.sprintf "(snakehead::dyn::missing(%s) ? static_cast<%s>(%s) : %s)" arg (cty t) d x

(* Whether a copy of [t] holds lists of its own, whose changes would not reach the field it was read from *)
let rec has_typed_list (t : ty) =
  match t with
  | TList TAny -> false
  | TList _ -> true
  | TTuple ts | TUnion ts -> List.exists has_typed_list ts
  | TTupleOf t | TOptional t -> has_typed_list t
  | _ -> false

(* [c] (a C++ expression of type [t]) as an Any, or None for a type dynamic code does not box here
   yet. [field]: a field, where an object is a snakehead::member. *)
let rec box_text ?(field = false) (t : ty) (c : string) =
  match t with
  | TAny -> Some c
  (* a Protocol's value is a wrapper of the object here (Protocol_cpp), which dynamic code does not know *)
  | TClass k | TOptional (TClass k) when is_protocol k || is_typeddict k -> None
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TList TAny | TDict (TStr, TAny) | TTupleOf TAny -> Some ("snakehead::box(" ^ c ^ ")")
  | TTuple ts when List.for_all (fun t -> match t with TList TAny -> true | TList _ -> false | t -> box_text t "" <> None) ts ->
    Some ("snakehead::box(" ^ c ^ ")")
  (* a typed list: a copy, as the VM's *)
  | TList e when (match e with TInt | TFloat | TBool | TStr | TBytes | TByteArray | TClass _ | TTuple _ | TEnum _ | TTupleOf TAny -> box_text e "" <> None | _ -> false)
                 && not (field && has_typed_list e) ->
    Some ((if field then "snakehead::dyn::box_field_list(" else "snakehead::dyn::box_copy(") ^ c ^ ")")
  | TClass k when value_boxes k -> Some ("snakehead::box(" ^ c ^ ")")   (* (in a box, a copy) *)
  | (TClass k | TOptional (TClass k)) when not k.value && not field -> Some ("snakehead::box(" ^ c ^ ")")
  | (TClass k | TOptional (TClass k)) when not k.value && not k.cbuiltin && k.chost = None && k.tparams = [] ->
    Some (Printf.sprintf "snakehead::box(static_cast<%s*>(%s))" (cls_cpp k) c)
  (* what holds a typed list within it (list[list[int]], tuple[list[int], int]): not boxed, as its copy would
     take what dynamic code changes in it, and the typed list would not have it. (A list alone, an optional one or
     one an iterator gives is a copy) *)
  | t when (match t with
            | (TList e | TOptional (TList e) | TUnion ([ TList e; TNone ] | [ TNone; TList e ])) when not field -> has_typed_list e
            | TIter (TList e) | TIter e -> has_typed_list e
            | t -> has_typed_list t) -> None
  (* tuples of any length, unions within a list: a copy, each part boxed; None where it is *)
  | (TList e | TOptional (TList e)) when not field && parts [ e ] -> boxed c
  | TOptional (TDict (TStr, TAny)) when not field -> boxed c
  | TTuple ts when not field && parts ts -> boxed c
  | (TTupleOf e | TOptional (TTupleOf e)) when parts [ e ] && (not field || Semantic.Types.immutable e) -> boxed c
  | TUnion ts when parts (List.filter (fun t -> t <> TNone) ts) && (not field || List.for_all Semantic.Types.immutable ts) -> boxed c
  (* a generator: an iterator of dynamic code over its values *)
  | TIter e when not field && (e = TAny || parts [ e ]) -> Some ("snakehead::dyn::from_iterator(" ^ c ^ ")")
  | TLiteral (b, _) -> box_text ~field b c
  | TEnum en when Semantic.Enum_twins.has_twin en -> Some ("snakehead::box(" ^ c ^ ")")
  | TMaybe t -> box_text ~field (or_none t) c
  | TUnion ts when Semantic.Types.dyn_reads_as t && not (field && List.exists (function TClass _ -> true | _ -> false) ts) ->
    Some ("snakehead::box(" ^ c ^ ")")
  | _ -> None

and boxed c = Some ("snakehead::dyn::boxed(" ^ c ^ ")")
(* Whether each of these is boxed as a part of another value *)
and parts ts = List.for_all (function TIter _ | TNone -> false | t -> box_text t "" <> None) ts

(* An Any [v] as a [t], or None *)
let rec to_text (t : ty) (v : string) =
  let f n = Some (Printf.sprintf "snakehead::dyn::%s(%s)" n v) in
  match t with
  | TAny -> Some v
  | TInt -> f "to_int"
  | TFloat -> f "to_float"
  | TBool -> f "to_bool"
  | TStr -> f "to_str"
  | TBytes -> f "to_bytes"
  | TByteArray -> f "to_bytearray"
  | TList TAny -> f "to_list"
  | TTupleOf TAny -> f "to_tuple"
  | TList TInt -> f "to_list_int"
  | TList TFloat -> f "to_list_float"
  | TList TBool -> f "to_list_bool"
  | TList TStr -> f "to_list_str"
  | TDict (TStr, TAny) -> f "to_dict"
  | TEnum en when Semantic.Enum_twins.has_twin en -> Some (Printf.sprintf "snakehead::dyn::to_enum<%s>(%s, %s)" (cty t) v (c_string en.ename))
  | TUnion _ when Semantic.Types.dyn_reads_as t ->
    Some (Printf.sprintf "snakehead::dyn::to_union<%s>(%s, %s)" (cty t) v (c_string (ty_name t)))
  | (TClass k | TOptional (TClass k)) when not k.value && not k.cbuiltin && k.chost = None && not (is_protocol k) ->
    Some (Printf.sprintf "snakehead::dyn::to_object<%s>(%s, %b)" (cls_cpp k) v (match t with TOptional _ -> true | _ -> false))
  | TClass k when value_boxes k -> Some (Printf.sprintf "snakehead::dyn::to_object<%s>(%s, false)" (cls_cpp k) v)
  (* a list or a tuple of typed items: a copy, each item converted *)
  | TList e when to_text e "x" <> None && not (has_typed_list e) ->
    Option.map (Printf.sprintf "snakehead::dyn::to_list_by<%s>(%s, %s, [](const snakehead::Any& x) -> %s { return %s; })" (cty e) v
                  (c_string (ty_name t)) (cty e)) (to_text e "x")
  | TTupleOf e when to_text e "x" <> None ->
    Option.map (Printf.sprintf "snakehead::dyn::to_tuple_by<%s>(%s, %s, [](const snakehead::Any& x) -> %s { return %s; })" (cty e) v
                  (c_string (ty_name t)) (cty e)) (to_text e "x")
  | TLiteral (b, _) -> to_text b v   (* (CPython does not look at the value either) *)
  | TOptional ((TList _ | TTupleOf _ | TDict _) as e) ->
    Option.map (fun x -> Printf.sprintf "[](const snakehead::Any& o) -> %s { return o.is_none() ? %s::of_object(nullptr) : %s; }(%s)" (cty t) (cty e) x v)
      (to_text e "o")
  | TUnion [ TNone; e ] | TUnion [ e; TNone ] ->
    Option.map (fun x -> Printf.sprintf "[](const snakehead::Any& o) -> %s { return o.is_none() ? %s(std::monostate{}) : %s(%s); }(%s)" (cty t) (cty t) (cty t) x v)
      (to_text e "o")
  | TTuple ts when ts <> [] ->
    let items = List.mapi (fun i t -> to_text t (Printf.sprintf "snakehead::dyn::item(t, %d)" i)) ts in
    if List.mem None items then None
    else
      Some (Printf.sprintf "[](const snakehead::Any& t) { return %s{%s}; }(snakehead::dyn::tuple_sized(%s, %d, %s))" (cty t)
              (String.concat ", " (List.filter_map Fun.id items)) v (List.length ts) (c_string (ty_name t)))
  | _ -> None

(* The arguments [xs] of a call of a typed function from dynamic code: what converts them, each into a
   variable and tested before the call (a conversion leaves its TypeError pending), and the call's arguments *)
let held_args (xs : string list) =
  let converted x = not (String.starts_with ~prefix:"a[" x) in
  let text = String.concat "" (List.mapi (fun i x -> if converted x then Printf.sprintf "const auto a%d_ = %s; " i x else "") xs) in
  ((if text = "" then "" else text ^ "if (snakehead::raised()) return snakehead::Any(); "),
   String.concat ", " (List.mapi (fun i x -> if converted x then Printf.sprintf "a%d_" i else x) xs))

let thunk_end = ", [[maybe_unused]] const snakehead::Any* a) -> snakehead::Any {"

(* The lines of a generated file that hold a function value's thunk, from 1 *)
let thunk_lines (text : string) =
  let holds line =
    let n = String.length thunk_end and len = String.length line in
    let rec at i = i + n <= len && (String.sub line i n = thunk_end || at (i + 1)) in
    at 0 in
  List.filter_map Fun.id (List.mapi (fun i line -> if holds line then Some (i + 1) else None) (String.split_on_char '\n' text))

(* A function value as an Any (snakehead::dyn::function): [fty] its type (a TFunc), [c] its C++,
   [name] as CPython's errors name it, [params] its parameters where they are known (a module
   function's, a lambda's, a nested def's), [default_of] a parameter's default as C++. The thunk
   converts the bound arguments and calls it; it is null where a parameter or the result is of a
   type dynamic code does not pass yet, or a default it cannot compute here. [tag]: a module
   function's, a C++ type of its own, by which it is one object wherever it is read. *)
let function_text ?tag ~(fty : ty) ~(name : string) ~(params : param list option) ~(default_of : param -> string option) (c : string) =
  let ps, ret = match fty with TFunc (ps, r) -> (ps, r) | _ -> ([], TAny) in
  let fn_ty = cty fty in
  let info_params = match params with
    | Some ps -> List.map (fun (p : param) -> (p.pname, (match p.pkind with PosOnly -> 1 | KwOnly -> 2 | VarArgs -> 3 | KwArgs -> 4 | Positional -> 0), p.pdefault <> None)) ps
    | None -> List.mapi (fun i _ -> (Printf.sprintf "arg%d" i, 1, false)) ps in
  let info =
    if info_params = [] then
      Printf.sprintf "[]() -> const snakehead::dyn::FuncInfo* { static constexpr snakehead::dyn::FuncInfo info{%s, nullptr, 0}; return &info; }()" (c_string name)
    else
      Printf.sprintf "[]() -> const snakehead::dyn::FuncInfo* { static constexpr snakehead::dyn::Param ps[] = {%s}; static constexpr snakehead::dyn::FuncInfo info{%s, ps, %d}; return &info; }()"
        (String.concat ", " (List.map (fun (n, k, d) -> Printf.sprintf "{%s, %d, %b}" (c_string n) k d) info_params)) (c_string name) (List.length info_params) in
  let args = List.mapi (fun i t ->
      let a = Printf.sprintf "a[%d]" i in
      let p = match params with Some ps -> List.nth_opt ps i | None -> None in
        match to_text t a with
        | None -> None
        | Some x ->
          match p with
          | Some ({ pdefault = Some _; _ } as p) ->
            Option.map (fun d -> or_default ~arg:a t d x) (default_of p)
          | _ -> Some x) ps in
  let held, given = held_args (List.filter_map Fun.id args) in
  let call = Printf.sprintf "f(%s)" given in
  let body =
    if List.mem None args then None
    else if ret = TNone then Some (call ^ "; return snakehead::Any();")
    else Option.map (fun b -> "return " ^ b ^ ";") (box_text ret call) in
  let thunk = match body with
    | Some b -> Printf.sprintf "[](const %s& f%s %s%s }" fn_ty thunk_end held b
    | None -> "nullptr" in
  match tag with
  | Some tag -> Printf.sprintf "snakehead::dyn::module_function<%s, %s>(%s, %s, %s)" tag fn_ty c info thunk
  | None -> Printf.sprintf "snakehead::dyn::function(%s(%s), %s, %s)" fn_ty c info thunk

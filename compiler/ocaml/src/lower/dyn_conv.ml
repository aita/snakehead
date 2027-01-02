(* SPDX-License-Identifier: MIT *)
(* Dynamic code's conversions on the C++ path, as text: a value boxed into an Any, and an Any
   converted to a type (Hir.DynTo's runtime functions). What the runtime's class tables
   (Dyn_tables) and function values (Lexpr.box_value) pass to and from dynamic code. *)

open Hir
open Cnames

(* [x], or the default [d] where dynamic code left the argument [arg] out *)
let or_default ~arg t d x = Printf.sprintf "(snakehead::dyn::missing(%s) ? static_cast<%s>(%s) : %s)" arg (cty t) d x

(* a list[e] as an Any that holds it by reference *)
let list_text e c =
  Printf.sprintf "snakehead::dyn::box_list%s(%s, %s)" (match e with TOptional _ -> "<true>" | _ -> "") c (c_string (ty_name (TList e)))

(* Whether [t] holds a typed list *)
let rec has_typed_list (t : ty) =
  match t with
  | TList TAny -> false
  | TList _ -> true
  | TTuple ts | TUnion ts -> List.exists has_typed_list ts
  | TTupleOf t | TOptional t -> has_typed_list t
  | _ -> false

(* Whether dynamic code may hold objects of [c] and reach them by name: a class of any module of a
   program that has dynamic code. Not a Protocol, which is no class of an object here (Protocol_cpp) *)
let reached (c : cls) = Hashtbl.length Semantic.Types.dynamic_mods > 0 && not c.cbuiltin && c.chost = None && (not c.value || value_boxes c) && c.tparams = []
                        && c.origin = None && not (is_protocol c) && (c.ckind = CKPlain || c.ckind = CKNamedTuple)

(* The type for the runtime's typed dicts and sets, which is to know what may be None: a C* does not say it (dynamic.hpp, Maybe) *)
let rec hint (t : ty) =
  match t with
  | TOptional (TClass k) when not k.value -> "snakehead::dyn::Maybe<" ^ cty t ^ ">"
  | TOptional (TList _ | TDict _ | TSet _) -> "snakehead::dyn::Maybe<" ^ cty t ^ ">"
  | TDict (k, v) -> "snakehead::dict<" ^ hint k ^ ", " ^ hint v ^ ">"
  | TSet e -> "snakehead::set<" ^ hint e ^ ">"
  | TFrozenSet e -> "snakehead::frozenset<" ^ hint e ^ ">"
  | TTuple [ a; b ] -> ignore (cty t); "std::pair<" ^ hint a ^ ", " ^ hint b ^ ">"
  | TTuple ts -> ignore (cty t); "std::tuple<" ^ String.concat ", " (List.map hint ts) ^ ">"
  | _ -> cty t
let hinted t = hint t <> cty t
(* The same for is_type(x, T) (dynamic.hpp, Asked), which asks for each part of the type *)
let rec asked (t : ty) =
  match t with
  | TOptional t | TMaybe t -> "snakehead::dyn::Maybe<" ^ asked t ^ ">"
  | TList e -> "snakehead::list<" ^ asked e ^ ">"
  | TTupleOf e -> ignore (cty t); "snakehead::tuple_of<" ^ asked e ^ ">"
  | TDict (k, v) -> "snakehead::dict<" ^ asked k ^ ", " ^ asked v ^ ">"
  | TSet e -> "snakehead::set<" ^ asked e ^ ">"
  | TFrozenSet e -> "snakehead::frozenset<" ^ asked e ^ ">"
  | TTuple [ a; b ] -> ignore (cty t); "std::pair<" ^ asked a ^ ", " ^ asked b ^ ">"
  | TTuple ts -> ignore (cty t); "std::tuple<" ^ String.concat ", " (List.map asked ts) ^ ">"
  | TUnion ts -> ignore (cty t); "std::variant<" ^ String.concat ", " (List.map asked ts) ^ ">"
  | TNone -> "snakehead::NoneType"
  | TLiteral (b, _) -> asked b
  | _ -> cty t

(* A field's value that dynamic code gets as it is, an object, or one that no copy tells apart *)
let rec by_reference (t : ty) =
  match t with
  | TClass k -> not k.value
  | TOptional t | TMaybe t | TTupleOf t -> by_reference t
  | TTuple ts | TUnion ts -> List.for_all by_reference ts
  | t -> Semantic.Types.immutable t

(* (to_text below: what a generator held as an Any is sent, as its send type) *)
let sent_text : (ty -> string -> string option) ref = ref (fun _ _ -> None)
(* Whether an Any may become a Callable: in a program that loads modules, whose functions its typed code takes
   (snakehead::dyn::to_callable). Set by Driver.Exports. *)
let callables = ref false
(* ... and a Callable of typed code's an Any (function_text, below) *)
let function_box : (ty -> string -> string option) ref = ref (fun _ _ -> None)

(* Whether a value of the type may be a typed list, or a tuple with one in it *)
let rec typed_list_in (t : ty) = match t with
  | TList TAny -> false
  | TList _ -> true
  | TTuple ts | TUnion ts -> List.exists typed_list_in ts
  | TOptional t | TMaybe t | TTupleOf t -> typed_list_in t
  | _ -> false

(* [c] (a C++ expression of type [t]) as an Any, or None for a type dynamic code does not box here
   yet. [field]: a field, where an object is a snakehead::member. *)
let rec box_text ?(field = false) (t : ty) (c : string) =
  match t with
  | TAny -> Some c
  (* a Protocol's value is a wrapper of the object here (Protocol_cpp), which dynamic code does not know *)
  | TClass k | TOptional (TClass k) when is_protocol k || is_typeddict k -> None
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TList TAny | TDict (TStr, TAny) | TTupleOf TAny -> Some ("snakehead::box(" ^ c ^ ")")
  | TTuple ts when List.for_all (fun t -> not (typed_list_in t) && box_text t "" <> None) ts ->
    Some ("snakehead::box(" ^ c ^ ")")
  (* ... with a typed list in it: that one by reference *)
  | TTuple ts when List.for_all (fun t -> box_text t "" <> None) ts -> Some ("snakehead::dyn::boxed(" ^ c ^ ")")
  (* a typed dict or set: the one it is, by reference *)
  | (TDict _ | TSet _ | TFrozenSet _ | TOptional (TDict _ | TSet _ | TFrozenSet _)) when Semantic.Types.table (inner t) && tables (inner t) && hinted (inner t) ->
    Some (Printf.sprintf "snakehead::dyn::boxed_as<%s>(%s)" (hint (inner t)) c)
  | TDict _ | TSet _ | TFrozenSet _ when Semantic.Types.table t && tables t -> boxed c
  | TOptional e when Semantic.Types.table e && tables e -> boxed c
  | TUnion [ a; b ] when (a = TNone && Semantic.Types.table b && tables b) || (b = TNone && Semantic.Types.table a && tables a) -> boxed c
  (* a typed list: the list itself, by reference *)
  | TList e when (match e with TInt | TFloat | TBool | TStr | TBytes | TByteArray | TClass _ | TOptional (TClass _) | TTuple _ | TList _ | TEnum _ | TTupleOf TAny -> box_text e "" <> None | _ -> false) ->
    Some (list_text e c)
  | TTraceback | TOptional TTraceback -> Some ("snakehead::box(static_cast<const snakehead::Object*>(" ^ c ^ "))")
  | TClass k when value_boxes k -> Some ("snakehead::box(" ^ c ^ ")")   (* (in a box, a copy) *)
  | (TClass k | TOptional (TClass k)) when not k.value && not field -> Some ("snakehead::box(" ^ c ^ ")")
  | (TClass k | TOptional (TClass k)) when not k.value && not k.cbuiltin && k.chost = None && k.tparams = [] ->
    Some (Printf.sprintf "snakehead::box(static_cast<%s*>(%s))" (cls_cpp k) c)
  (* tuples of any length: a copy, each part boxed, a list in it by reference; None where it is *)
  | TList e when parts [ e ] -> Some (list_text e c)
  | TOptional (TList e) when parts [ e ] -> boxed c
  | TOptional (TDict (TStr, TAny)) when not field -> boxed c
  | TTuple ts when parts ts && (not field || by_reference t) -> boxed c
  | (TTupleOf e | TOptional (TTupleOf e)) when parts [ e ] && (not field || by_reference e) -> boxed c
  | TUnion ts when parts (List.filter (fun t -> t <> TNone) ts) && (not field || List.for_all by_reference ts) -> boxed c
  (* a generator: an iterator of dynamic code over its values *)
  | TGen (e, TAny, _) when not field && (e = TAny || e = TNone || parts [ e ]) -> Some ("snakehead::dyn::from_generator(" ^ c ^ ")")
  | TGen (e, s, _) when not field && s <> TNone && (e = TAny || e = TNone || parts [ e ]) && !sent_text s "v" <> None ->
    Some (Printf.sprintf "snakehead::dyn::from_generator(%s, [](const snakehead::Any& v) -> %s { return %s; })" c (cty s) (Option.get (!sent_text s "v")))
  | (TIter e | TGen (e, _, _)) when not field && (e = TAny || e = TNone || parts [ e ]) -> Some ("snakehead::dyn::from_iterator(" ^ c ^ ")")
  | TLiteral (b, _) -> box_text ~field b c
  | TType _ when not field -> Some ("snakehead::Any::of_type(" ^ c ^ ")")
  | TFunc _ when !callables -> !function_box t c
  | TOptional (TFunc _ as f) when !callables ->
    Option.map (fun b -> Printf.sprintf "[](const auto& snk_f) -> snakehead::Any { return snk_f == nullptr ? snakehead::Any() : %s; }(%s)" b c) (!function_box f "snk_f")
  | TEnum en when Semantic.Enum_twins.has_twin en -> Some ("snakehead::box(" ^ c ^ ")")
  | TMaybe t -> box_text ~field (or_none t) c
  | TUnion ts when Semantic.Types.dyn_reads_as t ->
    Some ("snakehead::box(" ^ c ^ ")")
  (* a union with a typed list (list[int] | None): the member it holds, a list by reference *)
  | TUnion ts when List.exists (function TList e -> e <> TAny | _ -> false) ts ->
    let member i t = if t = TNone then Some "snakehead::Any()" else box_text ~field t (Printf.sprintf "std::get<%d>(snk_u)" i) in
    let members = List.mapi member ts in
    if List.for_all Option.is_some members then
      let () = need "variant" in   (* (the field of another module's class: no text of this module may name it) *)
      let cases = List.mapi (fun i b -> Printf.sprintf "snk_u.index() == %d ? %s : " i (Option.get b)) members in
      Some (Printf.sprintf "[](const auto& snk_u) -> snakehead::Any { return %ssnakehead::Any(); }(%s)" (String.concat "" cases) c)
    else None
  | _ -> None

and inner = function TOptional e -> e | t -> t
and boxed c = Some ("snakehead::dyn::boxed(" ^ c ^ ")")
(* Whether each of these is boxed as a part of another value *)
and parts ts = List.for_all (function TIter _ | TGen _ | TNone -> false | t -> box_text t "" <> None) ts

and tables t = match t with
  | TDict (k, v) -> parts [ k ] && (v = TNone || parts [ v ])   (* (a dict[str, None], an ordered set) *)
  | TSet e | TFrozenSet e -> parts [ e ]
  | _ -> false

(* What becomes of a dict or a set of dynamic code that the conversion being written takes (lent_text sets it) *)
let taking = ref LKeep

let path_like = function TClass c -> c.cname = "PathLike" && Semantic.Stdmods.is_std_module c.cmod | _ -> false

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
  | TArray t -> f (Printf.sprintf "to_array<%s>" (cty t))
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
  (* a path: a str, or the str that an object's __fspath__ gives (Types.expect_ty) *)
  | TUnion ts when List.mem TStr ts && List.exists path_like ts && Semantic.Types.dyn_reads_as (TUnion (List.filter (fun t -> not (path_like t)) ts)) ->
    Some (Printf.sprintf "snakehead::dyn::to_union<%s>(snakehead::dyn::fspath(%s), %s)" (cty t) v (c_string (ty_name t)))
  | (TClass k | TOptional (TClass k)) when not k.value && not k.cbuiltin && k.chost = None && not (is_protocol k) ->
    Some (Printf.sprintf "snakehead::dyn::to_object<%s>(%s, %b)" (cls_cpp k) v (match t with TOptional _ -> true | _ -> false))
  | TTraceback | TOptional TTraceback -> Some (Printf.sprintf "snakehead::dyn::traceback_of(%s, %b)" v (t <> TTraceback))
  (* raise x of an Any *)
  | (TClass k | TOptional (TClass k)) when k.cbuiltin && k.cname = "BaseException" ->
    Some (Printf.sprintf "snakehead::dyn::to_object<snakehead::BaseException>(%s, %b)" v (match t with TOptional _ -> true | _ -> false))
  | (TClass k | TOptional (TClass k)) when !callables && k.cbuiltin && Hir.subclass k Semantic.Exceptions.base_exc ->   (* (an exception that a loaded module gives) *)
    Some (Printf.sprintf "snakehead::dyn::to_object<snakehead::%s>(%s, %b)" k.cname v (match t with TOptional _ -> true | _ -> false))
  | TClass k when value_boxes k -> Some (Printf.sprintf "snakehead::dyn::to_object<%s>(%s, false)" (cls_cpp k) v)
  (* a list or a tuple of typed items: a copy, each item converted *)
  | TList e when to_text e "x" <> None ->
    Option.map (Printf.sprintf "snakehead::dyn::to_list_by<%s%s>(%s, %s, [](const snakehead::Any& x) -> %s { return %s; })" (cty e)
                  (match e with TOptional (TClass k) when not k.value -> ", true" | _ -> "") v
                  (c_string (ty_name t)) (cty e)) (to_text e "x")
  | TTupleOf e when to_text e "x" <> None ->
    Option.map (Printf.sprintf "snakehead::dyn::to_tuple_by<%s>(%s, %s, [](const snakehead::Any& x) -> %s { return %s; })" (cty e) v
                  (c_string (ty_name t)) (cty e)) (to_text e "x")
  | (TDict _ | TSet _ | TFrozenSet _) when Semantic.Types.table t ->
    let how = match !taking with LRead | LBytes | LLoop -> "Read" | LRefuse -> "Refuse" | LKeep | LHold | LBack -> "Keep" in
    let by e = Option.map (Printf.sprintf "[](const snakehead::Any& x) -> %s { return %s; }" (cty e)) (to_text e "x") in
    let call f args = Some (Printf.sprintf "snakehead::dyn::%s(%s, %s, snakehead::dyn::Given::%s, %s)" f v (c_string (ty_name t)) how args) in
    (match t with
     | TDict (k, e) -> (match by k, by e with
         | Some fk, Some fe -> call (Printf.sprintf "to_dict_by<%s, %s%s>" (cty k) (cty e) (if hinted t then ", " ^ hint t else "")) (fk ^ ", " ^ fe)
         | _ -> None)
     | TSet e | TFrozenSet e -> Option.bind (by e) (call (Printf.sprintf "to_set_by<%s, %s%s>" (cty t) (cty e) (if hinted t then ", " ^ hint t else "")))
     | _ -> None)
  (* (what a loaded module gives for an Iterator[T]: any iterable, its values converted one by one) *)
  | TIter e when !callables && to_text e "x" <> None ->
    Option.map (Printf.sprintf "snakehead::dyn::to_steps<%s>(%s, [](const snakehead::Any& x) -> %s { return %s; })" (cty e) v (cty e)) (to_text e "x")
  | TLiteral (b, _) -> to_text b v   (* (CPython does not look at the value either) *)
  | TFunc (ps, r) when !callables ->
    let args = List.mapi (fun i p -> box_text p (Printf.sprintf "a%d" i)) ps in
    if List.mem None args || not (r = TNone || to_text r "r" <> None) then None
    else
      let call = Printf.sprintf "snakehead::dyn::call(f, {%s})" (String.concat ", " (List.filter_map Fun.id args)) in
      let body = if r = TNone then Printf.sprintf "static_cast<void>(%s);" call
        else Printf.sprintf "const snakehead::Any r = %s; if (snakehead::raised()) return snakehead::unfilled<%s>(); return %s;" call (cty r) (Option.get (to_text r "r")) in
      let params = String.concat "" (List.mapi (fun i p -> Printf.sprintf ", %s a%d" (cty p) i) ps) in
      let ret = ret_cty r in
      Some (Printf.sprintf "snakehead::dyn::to_callable<%s>(%s, %s, [](const snakehead::Any& f%s) -> %s { %s })"
              (String.concat ", " (ret :: List.map cty ps)) v (c_string (ty_name t)) params ret body)
  | TOptional (TFunc _ as e) when !callables ->
    Option.map (fun x -> Printf.sprintf "[](const snakehead::Any& o) -> %s { return o.is_none() ? %s(nullptr) : %s; }(%s)" (cty t) (cty t) x v) (to_text e "o")
  | TOptional ((TList _ | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _) as e) ->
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

let () = sent_text := to_text

(* An Any [v] as the Callable [t] *)
let callable_text (t : ty) (v : string) =
  let was = !callables in
  callables := true;
  Fun.protect ~finally:(fun () -> callables := was) (fun () -> to_text t v)

(* An Any [v] as the union [t] that a standard module's constructor takes, by the members that dynamic code has: Decimal() of
   an int, a str, a float or a Decimal, though not of a tuple of its parts, which is the TypeError of to_union here *)
let to_some_text (t : ty) (v : string) =
  match t with
  | TUnion ts when to_text t v = None ->
    (* (Fraction() of an object with as_integer_ratio(): of the text of that ratio) *)
    let v = if List.exists (function TClass k -> k.cname = "_SupportsIntegerRatio" | _ -> false) ts then Printf.sprintf "snakehead::dyn::ratio_text(%s)" v else v in
    let ts = List.filter (function TInt | TFloat | TBool | TStr -> true | TClass k -> not (is_protocol k) && to_text (TClass k) v <> None | _ -> false) ts in
    if List.length ts > 1 && Semantic.Types.dyn_reads_as (TUnion ts) then Some (Printf.sprintf "snakehead::dyn::to_union<%s>(%s, %s)" (cty t) v (c_string (ty_name (TUnion ts)))) else None
  | _ -> None

(* The arguments [xs] of a call of a typed function from dynamic code: what converts them, each into a
   variable and tested before the call (a conversion leaves its TypeError pending), and the call's arguments *)
let lends = ", &lends_)"
let holds_to_end x =
  let n = String.length lends in
  let rec at i = i + n <= String.length x && (String.sub x i n = lends || at (i + 1)) in
  at 0
let held_args (xs : string list) =
  let converted x = not (String.starts_with ~prefix:"a[" x) in
  (* (the lists that the function has until it returns: lent_text) *)
  let text = if List.exists (fun x -> holds_to_end x) xs then "snakehead::dyn::Lends lends_; " else "" in
  let text = text ^ String.concat "" (List.mapi (fun i x -> if converted x then Printf.sprintf "const auto a%d_ = %s; " i x else "") xs) in
  ((if text = "" then "" else text ^ "if (snakehead::raised()) return snakehead::Any(); "),
   String.concat ", " (List.mapi (fun i x -> if converted x then Printf.sprintf "a%d_" i else x) xs))

(* Whether the lists of objects in [t] are all of a hint `C | None`: dynamic code may put None into such a one *)
let nones (t : ty) =
  let rec items (t : ty) = match t with
    | TList (TOptional (TClass k)) when not k.value -> [ true ]
    | TList (TClass k) when not k.value -> [ false ]
    | TList t | TOptional t | TMaybe t | TTupleOf t -> items t
    | TTuple ts | TUnion ts -> List.concat_map items ts
    | _ -> [] in
  match items t with [] -> false | l -> List.for_all Fun.id l

(* The same, and what becomes of the list that the typed one is (Hir.lent). [until]: who says when the call ends of a function that does
   not keep the list: held_args, or statements of the program itself (Opt.Lend); nobody, and it counts as kept *)
type until = Lends | Give_back | Never
let lent_text ?(until = Never) (l : lent) (t : ty) (v : string) =
  let was = !taking in
  taking := l;
  Fun.protect ~finally:(fun () -> taking := was) @@ fun () ->
  if l = LBytes then Some (Printf.sprintf "snakehead::dyn::to_bytes_taken(%s)" v)
  else if l = LRead && t = TDict (TStr, TAny) then Some (Printf.sprintf "snakehead::dyn::to_dict_read(%s)" v)
  else if l = LRead || l = LLoop || not (has_typed_list t) then to_text t v
  else
    let how = match l with LHold when until <> Never -> "Hold" | LBack when until <> Never -> "Back" | LKeep | LHold | LBack -> "Keep" | LRefuse -> "Refuse" | LRead | LBytes | LLoop -> "Read" in
    Option.map (fun x -> Printf.sprintf "snakehead::dyn::given<snakehead::dyn::Given::%s%s>(%s, [](const snakehead::Any& v) -> %s { return %s; }%s)"
                   how (if nones t then ", true" else "") v (cty t) x (if (l = LHold || l = LBack) && until = Lends then ", &lends_" else ""))
      (to_text t "v")

(* The argument [v] of a call from dynamic code: a function of its own too where a Callable is taken, as one that calls it by what it holds *)
let argument_text (l : lent) (t : ty) (v : string) =
  match t with
  | TFunc _ | TOptional (TFunc _) -> callable_text t v
  | _ -> lent_text ~until:Lends l t v

let thunk_end = ", [[maybe_unused]] const snakehead::Any* a) -> snakehead::Any {"

(* The lines of a generated file that hold a function value's thunk, from 1 *)
let thunk_lines (text : string) =
  (* (however its types are spelled: Cppgen.Spelling) *)
  let holds line =
    let len = String.length line in
    let is_at i s = i + String.length s <= len && String.sub line i (String.length s) = s in
    let rec qualifier i = if i < len && (line.[i] = ':' || (line.[i] >= 'a' && line.[i] <= 'z')) then qualifier (i + 1) else i in
    let start = ", [[maybe_unused]] const " and middle = "Any* a) -> " in
    let rec at i =
      i < len
      && ((is_at i start
           && (let m = qualifier (i + String.length start) in
               is_at m middle && is_at (qualifier (m + String.length middle)) "Any {"))
          || at (i + 1)) in
    at 0 in
  List.filter_map Fun.id (List.mapi (fun i line -> if holds line then Some (i + 1) else None) (String.split_on_char '\n' text))

(* The arguments `a` of a call from dynamic code, each converted to its parameter's type *)
let args_text ~lents ~(params : param option list) ~default_of (tys : ty list) =
  List.mapi (fun i t ->
      let a = Printf.sprintf "a[%d]" i in
      match argument_text (match List.nth_opt lents i with Some l -> l | None -> LRefuse) t a with
      | None -> None
      | Some x ->
        match List.nth_opt params i with
        | Some (Some p) when default_of_param p <> None -> Option.map (fun d -> or_default ~arg:a t d x) (default_of p)
        | _ -> Some x) tys

(* One of the defs that a parameter of Iterable or Sequence makes of a function (Syntax.Read_params): its parameters, what
   becomes of the lists that it is given, its result, and its C++ *)
type variant = { vparams : param list; vlents : lent list; vret : ty; vcall : string }

(* What a call from dynamic code does first of a function that has them: which of them takes the arguments (snakehead::dyn::read_variant:
   another iterable than a list, a tuple or an iterator is made a list of), and the calls of all but the first. *)
let variants_text ~default_of ~(kinds : (string * string) list) (first : param list) (others : variant list) =
  let form (p : param) = if not (List.mem_assoc p.pname kinds) then '.' else match p.pty with
      | TList _ | TOptional (TList _) -> 'l' | TTupleOf _ | TOptional (TTupleOf _) -> 't' | TIter _ | TOptional (TIter _) -> 'i' | _ -> '.' in
  let forms ps = String.init (List.length ps) (fun i -> form (List.nth ps i)) in
  let calls = List.filter_map (fun v ->
      let args = args_text ~lents:v.vlents ~params:(List.map Option.some v.vparams) ~default_of (List.map (fun (p : param) -> p.pty) v.vparams) in
      if List.mem None args then None
      else
        let held, given = held_args (List.filter_map Fun.id args) in
        let call = Printf.sprintf "%s(%s)" v.vcall given in
        Option.map (fun b -> (forms v.vparams, held ^ b)) (if v.vret = TNone then Some (call ^ "; return snakehead::Any();") else Option.map (Printf.sprintf "return %s;") (box_text v.vret call))) others in
  let n = List.length first in
  let read = String.init n (fun i -> match List.assoc_opt (List.nth first i).pname kinds with Some "Iterable" -> 'I' | Some "Sequence" -> 'S' | _ -> '.') in
  if List.for_all (fun c -> c = '.') (List.of_seq (String.to_seq read)) then ""
  else
    Printf.sprintf "snakehead::Any given_[%d]; [[maybe_unused]] const int one_ = snakehead::dyn::read_variant(a, given_, %d, %s, %s); if (snakehead::raised()) return snakehead::Any(); a = given_; %s"
      n n (c_string read) (c_string (String.concat "" (forms first :: List.map fst calls)))
      (String.concat "" (List.mapi (fun i (_, c) -> Printf.sprintf "if (one_ == %d) { %s } " (i + 1) c) calls))

(* A function value as an Any (snakehead::dyn::function): [fty] its type (a TFunc), [c] its C++,
   [name] as CPython's errors name it, [params] its parameters where they are known (a module
   function's, a lambda's, a nested def's), [default_of] a parameter's default as C++. The thunk
   converts the bound arguments and calls it; it is null where a parameter or the result is of a
   type dynamic code does not pass yet, or a default it cannot compute here. [tag]: a module
   function's, a C++ type of its own, by which it is one object wherever it is read. [lents]: what becomes of
   the lists it is given (Semantic.Given), where the function is known. *)
let function_text ?tag ?lents ?(variants = fun _ -> "") ~(fty : ty) ~(name : string) ~(params : param list option) ~(default_of : param -> string option) (c : string) =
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
  let args = args_text ~lents:(Option.value lents ~default:[]) ~params:(match params with Some ps -> List.map Option.some ps | None -> []) ~default_of ps in
  let held, given = held_args (List.filter_map Fun.id args) in
  let call = Printf.sprintf "f(%s)" given in
  let body =
    if List.mem None args then None
    else if ret = TNone then Some (call ^ "; return snakehead::Any();")
    else Option.map (fun b -> "return " ^ b ^ ";") (box_text ret call) in
  let thunk = match body with
    | Some b -> Printf.sprintf "[](const %s& f%s %s%s }" fn_ty thunk_end (variants params ^ held) b
    | None -> "nullptr" in
  match tag with
  | Some tag -> Printf.sprintf "snakehead::dyn::module_function<%s, %s>(%s, %s, %s)" tag fn_ty c info thunk
  | None -> Printf.sprintf "snakehead::dyn::function(%s(%s), %s, %s)" fn_ty c info thunk

let () = function_box := fun t c ->
  match t with
  | TFunc (ps, r) when List.for_all (fun p -> to_text p "a" <> None) ps && (r = TNone || box_text r "r" <> None) ->
    Some (function_text ~lents:(List.map (fun _ -> LKeep) ps) ~fty:t ~name:"function" ~params:None ~default_of:(fun _ -> None) c)
  | _ -> None

(* Whether objects of [c] keep the attributes set after __init__ in [c]'s own dyn_attrs_: the first class of dynamic code
   in a chain of plain classes and exceptions (no dataclass that is frozen or has slots, not all with __slots__), as Vmgen.carries_attrs. Not one
   that never has any (Semantic.Extras). *)
let rec carries_extras (c : cls) =
  let rec plain (c : cls) = match c.base with
    | None -> true
    | Some b when b.cbuiltin -> subclass b Semantic.Exceptions.base_exc
    | Some b -> b.chost = None && b.tparams = [] && b.targs = [] && not (carries_extras b) && plain b in
  Hashtbl.mem Semantic.Types.dynamic_mods c.cmod && not (c.dataclass && (c.frozen || c.dslots)) && c.tparams = [] && c.chost = None
  && Semantic.Decl.family_has_dict c && plain c && not (Semantic.Extras.never c)

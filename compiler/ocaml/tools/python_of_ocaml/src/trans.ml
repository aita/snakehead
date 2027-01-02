(* SPDX-License-Identifier: MIT *)
(* Typed trees to Python. What each thing of OCaml becomes is in README.md.

   It is made of the files below, each of which uses only those before it; expressions, calls and patterns are here. *)

open Typedtree
open Names
open Out
include Trans_types
include Trans_trees
include Trans_made

(* -- expressions ------------------------------------------------------------------------------ *)


let assign_text env n t e ~note =
  let s = t in
  if note && (Hashtbl.mem union_names s || String.contains s '|' || has_union s || (String.contains s '[' && not (String.starts_with ~prefix:"tuple" s))) then
    (* (at every assignment: Out leaves it at the first of the function's text) *)
    (ignore env; strf "%s: %s = %s" n s e)
  else strf "%s = %s" n e

let none = atom "None"

(* Where a value goes *)
type dest =
  | Ret                                    (* the function's result *)
  | Done                                   (* the end of a function that returns nothing *)
  | Drop
  | Set of string * string * bool ref      (* a variable of this type; is it still to be annotated? *)
  | Leaf of (pe -> block)                  (* what a loop written in a function's place does with what that gives *)

(* The value of a type as one that says no more than the type: a function of it that gives it back *)
let whole_of text = registered ("whole " ^ text) "whole" (fun n -> [ B (strf "def %s(x: %s) -> %s:" n text text, [ L "return x" ]) ])

(* What is stored in a field or a ref, where its type is a union: Snakehead takes the place to hold the one member that it
   was just given, whatever the functions called since have stored there, and mypy does. [t]: the type, or "" *)
let stored t (v : pe) =
  let is_call =
    let stop = match String.index_opt v.t '(' with Some i -> i | None -> 0 in
    let start = match String.rindex_from_opt v.t (max 0 (stop - 1)) '.' with Some i -> i + 1 | None -> 0 in
    v.p = 14 && stop > 0 && start < stop && v.t.[start] >= 'a' && v.t.[start] <= 'z' in
  if t = "" || is_call then v.t else strf "%s(%s)" (whole_of t) v.t
let stored_type (v : expression) = let t = ty v.exp_type in if tvars v.exp_type [] = [] && has_union t then t else ""

let finish env d (v : pe) : block = match d with
  | Set (n, t, _) when String.contains n '.' -> [ L (strf "%s = %s" n (stored t v)) ]
  | Ret -> [ L (if v.t = "None" then "return None" else "return " ^ v.t) ]
  | Done -> (if v.k = Eff then [ L v.t ] else []) @ (if env.tail <> None then [ L "return" ] else [])
  | Drop -> if v.k = Eff then [ L v.t ] else []
  | Set (n, "", _) when v.t = n -> []
  | Set (n, t, note) -> [ L (assign_text env n t v.t ~note:!note) ]
  | Leaf f -> f v

let spill env hint t (v : pe) : env * block * pe =
  let n = fresh_temp env hint (ty t) in
  (enter env n, [ L (assign_text env n (ty t) v.t ~note:true) ], atom n)

(* Values in the order OCaml works them out, each with its place in the Python, which goes from left to right:
   what would come too late is kept in a variable. *)
let arrange env (items : (int * block * pe * T.type_expr) list) : block * pe list =
  let rec go env = function
    | [] -> ([], [])
    | (at, pre, v, t) :: later ->
      let late = List.exists (fun (at', pre', v', _) ->
          (not (nothing pre') && v.k <> Const) || (at' < at && (match v.k, v'.k with Const, _ | _, Const -> false | Read, Read -> false | _ -> true))) later in
      if late then
        let env, keep, v = spill env "t" t v in
        let rest, vs = go env later in
        (pre @ keep @ rest, (at, v) :: vs)
      else let rest, vs = go env later in (pre @ rest, (at, v) :: vs) in
  let pre, vs = go env items in
  (pre, List.map snd (List.sort (fun (a, _) (b, _) -> compare a b) vs))

let is_const_ctor (c : T.constructor_description) = c.cstr_arity = 0

let const_expr loc = function
  | Asttypes.Const_int n -> if n < 0 then { t = string_of_int n; p = 12; k = Const } else atom (string_of_int n)
  | Const_char c -> atom (char_code c)
  | Const_string (s, _, _) -> atom (bytes_literal s)
  | Const_float s -> 
    let s = String.concat "" (String.split_on_char '_' s) in
    if String.contains s 'x' || String.contains s 'X' then
      let f = float_of_string s in
      let s = Printf.sprintf "%.17g" f in
      let s = List.find (fun s -> float_of_string s = f) [ Printf.sprintf "%.15g" f; Printf.sprintf "%.16g" f; s ] in
      atom (if String.contains s '.' || String.contains s 'e' then s else s ^ ".0")
    else atom (if String.ends_with ~suffix:"." s then s ^ "0" else s)
  | Const_int32 n when n >= 0l -> atom (Int32.to_string n)
  | Const_int32 n -> { t = Int32.to_string n; p = 12; k = Const }
  | Const_int64 n when n < 0L -> { t = Int64.to_string n; p = 12; k = Const }
  | Const_int64 n -> atom (Int64.to_string n)
  | _ -> unsupported loc "a constant of this type"

(* Can Python write it as a float literal? nan and infinity are names there, not literals *)
let py_float_literal s =
  let n = String.length s and i = ref 0 and ok = ref true and digits = ref false in
  if n > 0 && s.[0] = '-' then incr i;
  while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do digits := true; incr i done;
  if !i < n && s.[!i] = '.' then begin
    incr i;
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do digits := true; incr i done
  end;
  if not !digits then ok := false;
  if !i < n && (s.[!i] = 'e' || s.[!i] = 'E') then begin
    incr i;
    if !i < n && (s.[!i] = '+' || s.[!i] = '-') then incr i;
    let d = ref false in
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do d := true; incr i done;
    if not !d then ok := false
  end;
  !ok && !i = n

(* The class of a constructor: its name, qualified, and its singleton's *)
let ctor_ref loc (c : T.constructor_description) =
  match c.cstr_tag with
  | Cstr_extension (p, _) ->
    (match flat p with
     | [ n ] when Hashtbl.mem !out_mod.exns n -> ((fst (Hashtbl.find !out_mod.exns n)).cls, None)
     | m :: (_ :: _ as l) when Hashtbl.mem units m -> let n = List.nth l (List.length l - 1) in (qualify (load m) (fst (Hashtbl.find (load m).exns n)).cls, None)
     | l ->
       (match List.nth l (List.length l - 1) with
        | n when Hashtbl.mem local_exns n -> (Hashtbl.find local_exns n, None)
        | "Not_found" -> (rt "NotFound", None) | "Failure" -> (rt "Failure", None) | "Invalid_argument" -> (rt "InvalidArgument", None)
        | "Exit" -> (rt "Exit", None) | "Division_by_zero" -> ("ZeroDivisionError", None) | "End_of_file" -> ("EOFError", None)
        | "Empty" -> (rt "Empty", None)
        | "Sys_error" -> (rt "SysError", None)
        | n -> unsupported loc "the exception %s" n))
  | _ ->
    match desc c.cstr_res with
    | T.Tconstr (p, _, _) ->
      (match type_of_path p with
       | User (m, _, { kind = Union cs; _ }) -> let k = List.assoc c.cstr_name cs in (qualify m k.cls, Option.map (qualify m) k.singleton)
       | User (m, _, { kind = Enum (e, cs); _ }) -> let n = qualify m e ^ "." ^ List.assoc c.cstr_name cs in (n, Some n)
       | Other ("result" | "Stdlib.result") -> (rt (if c.cstr_name = "Ok" then "Ok" else "Error"), None)
       | Other ("either" | "Stdlib.Either.t") -> (rt (if c.cstr_name = "Left" then "Left" else "Right"), None)
       | _ -> unsupported loc "the constructor %s" c.cstr_name)
    | _ -> unsupported loc "the constructor %s" c.cstr_name

let record_of loc t = match desc t with
  | T.Tconstr (p, _, _) ->
    (match fst (head t) with
     (* a record of the library: its Python class is the runtime's *)
     | "Stdlib.Lexing.position" | "Lexing.position" ->
       (rt "Position", List.map (fun n -> (n, python_name n)) [ "pos_fname"; "pos_lnum"; "pos_bol"; "pos_cnum" ])
     | "ref" | "Stdlib.ref" -> (rt "Ref", [ ("contents", "v") ])
     | _ ->
       (match type_of_path p with User (m, _, { kind = Record (c, ls); _ }) -> (qualify m c, ls) | _ -> unsupported loc "a record of another kind"))
  | _ -> unsupported loc "a record of another kind"

let field_name _loc (l : T.label_description) = if l.lbl_name = "contents" && List.mem (fst (head l.lbl_res)) [ "ref"; "Stdlib.ref" ] then "v" else field l.lbl_name

let is_ref_type t = List.mem (fst (head t)) [ "ref"; "Stdlib.ref" ]

(* Would the type that Python sees of [e] be a part of its type here? *)
let rec narrow e =
  let rec several t = match desc t with
    | T.Tvariant row -> List.length (T.row_fields row) > 1
    | _ when functor_type t <> None -> let t, home = Option.get (functor_type t) in within home (fun () -> several t)
    | T.Tconstr (p, _, _) -> (match type_of_path p with User (_, _, { kind = Union (_ :: _ :: _); _ }) -> true | Other ("option" | "list" | "exn") -> true | _ -> false)
    | _ -> false in
  match e.exp_desc with
  | Texp_construct (_, { cstr_name = "()" | "true" | "false"; _ }, _) -> false
  | Texp_construct _ | Texp_variant _ -> several e.exp_type
  | Texp_tuple l -> List.exists narrow l
  (* (a variable may hold what it was just given, or tested to be: one constructor) *)
  | Texp_ident (Path.Pident _, _, _) | Texp_field ({ exp_desc = Texp_ident _; _ }, _, _) -> several e.exp_type
  | Texp_ifthenelse (_, a, b) -> narrow a || Option.fold ~none:false ~some:narrow b
  | Texp_let (_, _, b) | Texp_sequence (_, b) | Texp_open (_, b) -> narrow b
  | Texp_match (_, cs, _, _) -> List.exists (fun c -> narrow c.c_rhs) cs
  | _ -> false

(* The items of a list written out *)
let rec items e = match e.exp_desc with
  | Texp_construct (_, { cstr_name = "[]"; _ }, []) -> Some []
  | Texp_construct (_, { cstr_name = "::"; _ }, [ a; l ]) -> Option.map (fun l -> a :: l) (items l)
  | _ -> None

(* A function's expression, over the parameters of these types *)
let make_function loc env params res body =
  let ids = List.mapi (fun i (l, t) -> let name = if List.length params = 1 then "x" else String.make 1 (Char.chr (97 + i)) in (l, t, Ident.create_local name)) params in
  let ident (_, t, id) =
    { exp_desc = Texp_ident (Path.Pident id, Location.mknoloc (Longident.Lident (Ident.name id)),
                             { T.val_type = t; val_kind = Types.Val_reg; val_loc = loc; val_attributes = []; val_uid = Uid.internal_not_actually_unique });
      exp_loc = loc; exp_extra = []; exp_type = t; exp_env = env; exp_attributes = [] } in
  let param (l, t, id) =
    { fp_arg_label = l; fp_param = id; fp_partial = Total; fp_newtypes = []; fp_loc = loc;
      fp_kind = Tparam_pat { pat_desc = Tpat_var (id, Location.mknoloc (Ident.name id), Uid.internal_not_actually_unique); pat_loc = loc; pat_extra = []; pat_type = t; pat_env = env; pat_attributes = [] } } in
  let b = { (body (List.map ident ids)) with exp_type = res } in
  { b with exp_desc = Texp_function (List.map param ids, Tfunction_body b);
           exp_type = List.fold_right (fun (l, t) r -> Btype.newgenty (T.Tarrow (l, t, r, T.commu_ok))) params res }

let inlined = [ "List.mem"; "List.memq"; "List.assoc_opt"; "List.assq_opt"; "List.assoc"; "List.assq"; "List.mem_assoc"; "List.mem_assq";
                "List.remove_assoc"; "Array.mem" ]
let std_defined n =
  not (List.mem n inlined) &&
  let n = match n with "@" -> "append" | "**" -> "power" | n -> n in
  let py = String.lowercase_ascii (String.map (fun c -> if c = '.' then '_' else c) n) in
  (* (a generic one says no types as a value: a function with them calls it) *)
  Hashtbl.mem rt_defs py && not (Hashtbl.mem rt_generic py)

(* an operator, or a function of functions (whose arguments come in another order), as a value *)
let eta e = match std_ident e with
  | Some n when is_arrow e.exp_type ->
    let ps, res = signature e.exp_type in
    if std_defined n && not (List.exists (fun p -> is_arrow p.pty) ps) && not (List.exists (fun p -> p.unit) ps) then e
    else make_function e.exp_loc e.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l ->
        { e with exp_desc = Texp_apply (e, List.map2 (fun p a -> (p.lbl, Some a)) ps l) })
  | _ -> e

(* A function of a module a functor made (S.add, M.find), where a value is wanted *)
let eta_functor e =
  let ps, res = signature e.exp_type in
  make_function e.exp_loc e.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l ->
      { e with exp_desc = Texp_apply (e, List.map2 (fun p a -> (p.lbl, Some a)) ps l) })

(* whether [g] is a function of the library's of [n] parameters or more, none a format *)
let of_library g n = std_ident g <> None && not (List.mem (std_ident g) [ Some "@@"; Some "|>" ]) &&
                     (let ps, _ = signature (match g.exp_desc with Texp_ident (_, _, vd) -> vd.val_type | _ -> g.exp_type) in List.length ps >= n && not (List.exists (fun p -> p.fmt) ps))

(* ... or one of the translated modules', all of whose parameters are its own (not [staged], below) *)
let is_staged : (expression -> bool) ref = ref (fun _ -> true)
let of_module g n = match g.exp_desc with
  | Texp_ident (_, _, vd) when std_ident g = None && not (!is_staged g) ->
    let ps, _ = signature vd.val_type in List.length ps >= n && not (List.exists (fun p -> p.fmt) ps)
  | _ -> false

(* [f @@ x] and [x |> f] as plain calls *)
let rec plain_call e = match e.exp_desc with
  (* (the type checker has made x |> List.filter p this) *)
  | Texp_apply (f, more) when full more && (match f.exp_desc with Texp_apply (g, args) -> args <> [] && full args && (let n = List.length args + List.length more in of_library g n || of_module g n) | _ -> false) ->
    (match f.exp_desc with Texp_apply (g, args) -> plain_call { e with exp_desc = Texp_apply (g, args @ more) } | _ -> e)
  | Texp_apply (op, [ (_, Some a); (_, Some b) ]) when List.mem (std_ident op) [ Some "@@"; Some "|>" ] ->
    let f, x = if std_ident op = Some "@@" then (a, b) else (b, a) in
    let f = plain_call f in
    (match f.exp_desc with
     | Texp_apply (g, args) when full args -> { e with exp_desc = Texp_apply (g, args @ [ (Nolabel, Some x) ]) }
     | _ -> { e with exp_desc = Texp_apply (f, [ (Nolabel, Some x) ]) })
  | Texp_ident _ -> eta e
  | Texp_apply (f, args) when full args && std_ident f = Some "Printf.sprintf" && is_arrow e.exp_type ->
    let ps, res = signature e.exp_type in
    make_function e.exp_loc e.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l -> { e with exp_desc = Texp_apply (f, args @ List.map (fun a -> (Asttypes.Nolabel, Some a)) l) })
  | _ -> e

(* the value None, as an argument a call leaves out gives it *)
let is_none e = match (plain_call e).exp_desc with Texp_construct (_, { cstr_name = "None"; _ }, _) -> true | _ -> false

(* A function given where the callee's type has a variable that is unit here (Hashtbl.iter (fun k () -> ..)):
   the callee does not know it for a unit and gives a value, so the parameter stays, as a bool *)
let keep_units callee args =
  let rec held declared t = match desc declared, desc t with
    | T.Tarrow (_, a, r, _), T.Tarrow (l, b, r', c) ->
      let here = is_unit b && (match desc a with T.Tvar _ | Tunivar _ -> true | _ -> false) in
      let more, rest = held r r' in
      (here :: more, if here || List.mem true more then Btype.newgenty (T.Tarrow (l, (if here then Predef.type_bool else b), rest, c)) else t)
    | _ -> ([], t) in
  let params, _ = signature callee in
  List.mapi (fun i (l, a) -> match a, List.nth_opt params i with
      | Some a, Some p when is_arrow p.pty && is_arrow a.exp_type ->
        (match a.exp_desc, signature p.pty with
         | Texp_function (fps, _), (asked, r) when List.length fps > List.length asked && (match desc r with T.Tvar _ -> true | _ -> false) ->
           unsupported a.exp_loc "a function whose result is a function, given where any type may be"
         | Texp_ident _, (asked, r) when List.length (fst (signature a.exp_type)) > List.length asked && (match desc r with T.Tvar _ -> true | _ -> false) ->
           unsupported a.exp_loc "a function whose result is a function, given where any type may be"
         | _ -> ());
        let marks, t = held p.pty a.exp_type in
        if not (List.mem true marks) then (l, Some a)
        else (match a.exp_desc with
            | Texp_function (fps, body) when List.length fps >= List.length marks ->
              let fps = List.mapi (fun k f -> match List.nth_opt marks k, f.fp_kind with
                  | Some true, Tparam_pat q -> { f with fp_kind = Tparam_pat { q with pat_desc = Tpat_any; pat_type = Predef.type_bool } }
                  | _ -> f) fps in
              (l, Some { a with exp_desc = Texp_function (fps, body); exp_type = t })
            | _ ->
              (* not a function literal: a wrapper that takes the unit the callee gives, and drops it *)
              let ps, res = signature a.exp_type in
              if List.length ps <> List.length marks then unsupported a.exp_loc "a function of a unit, given where any type may be"
              else
                let f = make_function a.exp_loc a.exp_env
                    (List.map2 (fun p m -> (p.lbl, if m then Predef.type_bool else p.pty)) ps marks) res
                    (fun l ->
                       (* (every argument is given: a unit one is dropped where the call is written) *)
                       List.map2 (fun p x -> (p.lbl, Some x)) ps l
                       |> fun args -> { a with exp_desc = Texp_apply (a, args) }) in
                (l, Some f))
      | _ -> (l, a)) args

let scheme f = match f.exp_desc with Texp_ident (_, _, vd) -> vd.val_type | _ -> f.exp_type

(* A call of the library beside the program: its Python is a runtime function, which does not keep an
   optional argument's place (a function of the program does) *)
let library_call f = match f.exp_desc with
  | Texp_ident (p, _, _) ->
    let rec first = function
      | Path.Pident i -> Ident.name i
      | Path.Pdot (q, _) | Path.Papply (q, _) | Path.Pextra_ty (q, _) -> first q in
    List.mem (first p) [ "Stdlib"; "Lexing"; "Unix" ]
  | _ -> false

(* The parameters and arguments of a call, less a library function's optional arguments that the call leaves
   out (Lexing.from_string "" is from_string ?with_positions:None ""): the typed tree may leave one out of
   the arguments, or give it as None. The runtime's function has no such parameter. *)
let library_params f args =
  let ps, _ = signature (scheme f) in
  if not (library_call f) then (ps, args)
  else begin
    let ps = let rec go ps args = match ps, args with
        | p :: ps, (l, _) :: args when l = p.lbl -> p :: go ps args
        | { lbl = Asttypes.Optional _; _ } :: ps, _ -> go ps args
        | ps, _ -> ps in
      go ps args in
    let left_out i = full args && (match List.nth_opt ps i, List.nth_opt args i with
        | Some { lbl = Asttypes.Optional _; _ }, Some (_, Some a) -> is_none a
        | _ -> false) in
    (List.filteri (fun i _ -> not (left_out i)) ps, List.filteri (fun i _ -> not (left_out i)) args)
  end

let line_of (l : Location.t) = l.loc_start.pos_lnum

type fpar = { pat : pattern option; id : Ident.t; default : expression option }
type fbody = Expr of expression | Cases of value case list * partial

let rec peel e : fpar list * fbody = match e.exp_desc with
  | Texp_function (ps, body) ->
    let ps = List.map (fun p -> match p.fp_kind with
        | Tparam_pat pat -> { pat = Some pat; id = p.fp_param; default = None }
        | Tparam_optional_default (pat, d) -> { pat = Some pat; id = p.fp_param; default = Some d }) ps in
    (match body with
     | Tfunction_body b -> let more, b' = peel b in (ps @ more, b')
     | Tfunction_cases c -> (ps @ [ { pat = None; id = c.param; default = None } ], Cases (c.cases, c.partial)))
  | _ -> ([], Expr e)

let rec is_never e = match (plain_call e).exp_desc with
  (* (what is done with the text raises) *)
  | Texp_apply (f, (_, Some k) :: (_, Some fmt) :: _) when std_ident f = Some "Printf.ksprintf" && (format_text fmt = None || not (is_arrow e.exp_type)) ->
    (match peel k with [ { pat = Some _; _ } ], Expr body -> is_never body | _ -> List.mem (std_ident k) [ Some "failwith"; Some "invalid_arg" ])
  | Texp_apply (f, args) -> List.mem (std_ident f) [ Some "raise"; Some "raise_notrace"; Some "failwith"; Some "invalid_arg"; Some "exit" ]
                            || (full args && std_ident f = None && never (scheme f))
  | Texp_assert ({ exp_desc = Texp_construct (_, { cstr_name = "false"; _ }, _); _ }, _) -> true
  | _ -> false

(* A function that does something between its parameters and the function it gives (let save () = let was = !x in
   fun () -> x := was) is one of its own parameters alone, whose result is a function: how many they are *)
let staged_function ?(calls = fun _ -> false) e =
  (* (if !on then report x else fun _ -> false. One whose result is of a type that only the result has is no value of a type that
     Python's Callable says: it is taken as one that is given all at once, which all of them are) *)
  let rec does e = match e.exp_desc with
    | Texp_let _ | Texp_sequence _ | Texp_letmodule _ | Texp_letexception _ -> true
    | (Texp_ifthenelse _ | Texp_match _ | Texp_try _) when tvars e.exp_type [] <> [] -> false
    | Texp_ifthenelse (_, a, b) -> does a || Option.fold ~none:false ~some:does b
    | Texp_match (_, cs, _, _) -> List.exists (fun c -> does c.c_rhs) cs
    | Texp_try (b, cs, _) -> does b || List.exists (fun c -> does c.c_rhs) cs
    | Texp_apply (g, _) -> calls g   (* (of another such function, [calls]: let f x = g x) *)
    | Texp_open (_, b) -> does b
    | _ -> false in
  match peel e with
  | (_ :: _ as ps), Expr b when is_arrow b.exp_type && does b -> Some (List.length ps)
  | ps, Cases (c :: _ as cs, _) when is_arrow c.c_rhs.exp_type && tvars c.c_rhs.exp_type [] = [] && List.exists (fun c -> does c.c_rhs) cs -> Some (List.length ps)
  | _ -> None

(* those of a module, by the idents and by the names of its values; 0: a function that is none. It is what a function is as
   the source has it that counts: what was a [let] in it may be written where it is used by the time it is translated *)
let staged_of_module : (string, (string, int) Hashtbl.t) Hashtbl.t = Hashtbl.create 64
let calls_staged t g = match g.exp_desc with
  | Texp_ident (Path.Pident i, _, _) -> (match Hashtbl.find_opt t (Ident.unique_name i) with Some n -> n > 0 | None -> false)
  | Texp_ident _ -> !is_staged g
  | _ -> false
let note_staged t vb = match vb.vb_pat.pat_desc with
  | Tpat_var (id, _, _) when not (Hashtbl.mem t (Ident.unique_name id)) ->
    Hashtbl.replace t (Ident.unique_name id) (Option.value (staged_function ~calls:(calls_staged t) vb.vb_expr) ~default:0)
  | _ -> ()
let staged_in m = match Hashtbl.find_opt staged_of_module m.mname with
  | Some t -> t
  | None ->
    let t = Hashtbl.create 8 in
    let it = { Tast_iterator.default_iterator with value_binding = (fun self vb ->
        note_staged t vb;
        (match vb.vb_pat.pat_desc, staged_function ~calls:(calls_staged t) vb.vb_expr with
         | Tpat_var (id, _, _), Some n -> Option.iter (fun py -> Hashtbl.replace t ("." ^ py) n) (Hashtbl.find_opt m.stamps (Ident.unique_name id))
         | _ -> ());
        Tast_iterator.default_iterator.value_binding self vb) } in
    it.structure it m.str;
    Hashtbl.replace staged_of_module m.mname t;
    t
(* the functions made since, copies of others *)
let staged_too m (str : structure) =
  let t = staged_in m in
  let it = { Tast_iterator.default_iterator with value_binding = (fun self vb -> note_staged t vb; Tast_iterator.default_iterator.value_binding self vb) } in
  it.structure it str
let staged_ident i = match Hashtbl.find_opt (staged_in !out_mod) (Ident.unique_name i) with Some 0 | None -> None | n -> n
let staged_binding vb = match vb.vb_pat.pat_desc with Tpat_var (id, _, _) -> staged_ident id | _ -> None
let staged f = match f.exp_desc with
  | Texp_ident (Path.Pident i, _, _) when Hashtbl.mem (staged_in !out_mod) (Ident.unique_name i) -> staged_ident i
  | Texp_ident (p, _, _) ->
    let of_value = function Some (m, py) -> Hashtbl.find_opt (staged_in m) ("." ^ py) | None -> None in
    (match vflat p with
     | "Stdlib" :: _ | [ _ ] -> None
     | l when value_of !out_mod (String.concat "." l) <> None -> of_value (value_of !out_mod (String.concat "." l))
     | m :: (_ :: _ as l) when Hashtbl.mem units m -> of_value (value_of (load m) (String.concat "." l))
     | _ -> None)
  | _ -> None
let () = is_staged := fun g -> staged g <> None

(* -- calls written as loops -- *)

(* A function of these that gets a function written there, one by name, or some of a function's arguments (List.iter (walk env) l),
   is written out as the loop that it is, with that function's body in it: no function object is made, what the body writes to
   is a variable of the function around it, and every call in it is one that Python and Snakehead see. How many parameters
   the function has, where it stands, and of how many arguments. *)
let as_loops = [ ("List.iter", (1, 0, 2)); ("List.iteri", (2, 0, 2)); ("List.exists", (1, 0, 2)); ("List.for_all", (1, 0, 2)); ("List.map", (1, 0, 2)); ("List.mapi", (2, 0, 2));
                 ("List.filter", (1, 0, 2)); ("List.filteri", (2, 0, 2)); ("List.filter_map", (1, 0, 2)); ("List.concat_map", (1, 0, 2)); ("List.fold_left", (2, 0, 3)); ("List.find_opt", (1, 0, 2));
                 ("List.find_map", (1, 0, 2)); ("List.find_index", (1, 0, 2)); ("List.partition", (1, 0, 2)); ("List.init", (1, 1, 2));
                 ("List.iter2", (2, 0, 3)); ("List.map2", (2, 0, 3)); ("Hashtbl.iter", (2, 0, 2)); ("Hashtbl.fold", (3, 0, 3));
                 ("Option.iter", (1, 0, 2)); ("Option.map", (1, 0, 2)); ("Option.bind", (1, 1, 2)) ]

(* What is the same at each turn, and costs nothing to ask for again *)
let stays a = match a.exp_desc with
  | Texp_ident _ | Texp_constant _ | Texp_construct (_, _, []) -> true
  | _ -> false

(* Some of the arguments of a function by name ([missing]: what it is still to be given) *)
let some_given g = match g.exp_desc with
  | Texp_apply (({ exp_desc = Texp_ident _; _ } as f), args) when is_arrow g.exp_type && staged f = None ->
    let ps, res = signature f.exp_type in
    let more = List.length ps - List.length args in
    if more < 0 || is_arrow res || List.exists (fun p -> p.fmt) ps then None
    else
      let args = args @ List.init more (fun _ -> (Asttypes.Nolabel, None)) in
      let missing = List.filter_map (fun (p, (_, a)) -> if a = None then Some p else None) (List.combine ps args) in
      if missing = [] then None else Some (f, ps, res, args, missing)
  | _ -> None

(* (not in a case's condition, where there is no place for a statement) *)
let opening = ref true

(* The function of such a call: its parameters and its body *)
let rec opened e = match e.exp_desc with
  | Texp_apply (f, args) when full args ->
    (match Option.bind (std_ident f) (fun n -> Option.map (fun x -> (n, x)) (List.assoc_opt n as_loops)) with
     | Some (n, (count, at, all)) when List.length args = all ->
       let g = plain_call (List.nth (the args) at) in
       let ps, res = signature g.exp_type in
       let of_table = String.starts_with ~prefix:"Hashtbl." n in
       (* (a table of units: its values are no parameter) *)
       let plain = List.length ps = count && not (is_arrow res)
                   && List.for_all Fun.id (List.mapi (fun i p -> p.lbl = Asttypes.Nolabel && not p.fmt && (not p.unit || of_table && i = 1 && (match g.exp_desc with Texp_function _ -> true | _ -> false))) ps) in
       let g = match g.exp_desc with
         | Texp_ident _ when plain && staged g = None ->
           make_function g.exp_loc g.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l -> { g with exp_desc = Texp_apply (g, List.map (fun a -> (Asttypes.Nolabel, Some a)) l) })
         | Texp_apply _ when plain ->
           (match some_given g with
            | Some (f, all, res, args, missing) when List.length missing = count && List.for_all (fun p -> p.lbl = Asttypes.Nolabel) missing && List.for_all stays (the args) ->
              make_function g.exp_loc g.exp_env (List.map (fun p -> (p.lbl, p.pty)) missing) res (fun l ->
                  let l = ref l in
                  let args = List.map2 (fun p (_, a) -> (p.lbl, Some (match a with Some a -> a | None -> let x = List.hd !l in l := List.tl !l; x))) all args in
                  { g with exp_desc = Texp_apply (f, args) })
            | _ -> g)
         | _ -> g in
       (match g.exp_desc, peel g with
        | Texp_function _, (fps, body) when plain && List.length fps = count && List.for_all (fun f -> f.default = None) fps && staged_function g = None
                                              && (not of_table || match (List.nth fps 1).pat with Some q -> not (is_unit q.pat_type) || var_of q = None | None -> true) ->
          let bound = List.map (fun f -> f.id) fps @ List.concat_map (fun f -> Option.fold ~none:[] ~some:pat_bound_idents f.pat) fps in
          let keeps = keeps_bound ~at_once:(fun e -> opened (plain_call e) <> None || match e.exp_desc with Texp_apply (f, args) -> full args && runs_at_once f && not (is_arrow e.exp_type) | _ -> false) ~named:false in
          let kept = match body with Expr b -> keeps bound b | Cases (cs, _) -> List.exists (fun c -> keeps (bound @ pat_bound_idents c.c_lhs) c.c_rhs || Option.fold ~none:false ~some:(keeps (bound @ pat_bound_idents c.c_lhs)) c.c_guard) cs in
          if kept then None else Some (n, g, fps, body, List.filteri (fun i _ -> i <> at) (the args))
        | _ -> None)
     | _ -> None)
  | _ -> None
let () = is_opened := fun e -> !opening && opened (plain_call e) <> None

(* What is between the parentheses of a call of [f] that is all of a text, apart at its commas *)
let call_parts f s =
  let p = f ^ "(" in
  let k = String.length p and n = String.length s in
  if not (String.starts_with ~prefix:p s && s.[n - 1] = ')') then None
  else begin
    let parts = ref [] and from = ref k and depth = ref 0 and quote = ref '\000' and i = ref k and ok = ref true in
    while !ok && !i < n - 1 do
      let c = s.[!i] in
      (if !quote <> '\000' then (if c = '\\' then incr i else if c = !quote then quote := '\000')
       else match c with
         | '"' | '\'' -> quote := c
         | '(' | '[' | '{' -> incr depth
         | ')' | ']' | '}' -> decr depth; if !depth < 0 then ok := false
         | ',' when !depth = 0 -> parts := String.sub s !from (!i - !from) :: !parts; from := !i + 1
         | _ -> ());
      incr i
    done;
    if !ok && !depth = 0 && !quote = '\000' then Some (List.rev_map String.trim (String.sub s !from (n - 1 - !from) :: !parts)) else None
  end

(* the type of what a function gives after [n] parameters *)
let rec after n t = if n = 0 then t else match desc t with T.Tarrow (_, _, r, _) -> after (n - 1) r | _ -> t
let first_params n t = List.filteri (fun i _ -> i < n) (fst (signature t))
(* (the function itself is asked for, for a call of its own parameters) *)
let raw_staged = ref false

(* [part]: the constructors that the name stands for here, which are its type to Snakehead *)
let bind_pattern ?(part = "") env id t =
  match Hashtbl.find_opt vars (Ident.unique_name id) with
  | Some v when SS.mem v.py !env.scope && v.owner == !env.f -> v.py       (* the other side of an | *)
  | _ -> let env', n = bind !env id (ty t ^ part) in env := env'; n

(* An irrefutable pattern *)
let rec destructure env (p : pattern) (v : pe) : env * block =
  let t = p.pat_type in
  let named () = if v.p = 14 && v.k <> Eff && not (String.contains v.t '(') then (env, [], v) else spill env "t" t v in
  match p.pat_desc with
  | Tpat_any -> (env, finish env Drop v)
  | Tpat_var (id, _, _) | Tpat_alias ({ pat_desc = Tpat_any; _ }, id, _, _) -> let s = ty t in let env', n = bind env id s in (env', [ L (assign_text env n s v.t ~note:false) ])
  | Tpat_construct (_, { cstr_name = "()"; _ }, _, _) -> (env, finish env Drop v)
  | Tpat_alias (q, id, _, _) ->
    let env', n = bind env id (ty t) in
    let env', b = destructure env' q (atom n) in
    (env', L (n ^ " = " ^ v.t) :: b)
  (* (a conditional's branches may each say less than the type: the whole is named with it) *)
  | Tpat_tuple _ when v.p = 1 ->
    let env, pre, v = (let env, pre, v = spill env "t" t v in (env, pre, v)) in
    let env', b = destructure env p v in (env', pre @ b)
  | Tpat_tuple ps ->
    let env', names, later = List.fold_left (fun (env', ns, later) q -> match q.pat_desc with
        | Tpat_var (id, _, _) | Tpat_alias ({ pat_desc = Tpat_any; _ }, id, _, _) -> let env', n = bind env' id (ty q.pat_type) in (env', ns @ [ n ], later)
        (* (_ is a variable of one type too, a parameter's or another tuple's) *)
        | Tpat_any -> (env', ns @ [ fresh env' "_" (ty q.pat_type) ], later)
        | _ -> let n = fresh env' "t" (ty q.pat_type) in (enter env' n, ns @ [ n ], later @ [ (q, n) ])) (env, [], []) ps in
    let env', b = List.fold_left (fun (env', b) (q, n) -> let env', b' = destructure env' q (atom n) in (env', b @ b')) (env', []) later in
    (env', L (String.concat ", " names ^ " = " ^ v.t) :: b)
  | Tpat_record (fs, _) ->
    let env, pre, v = named () in
    let env', b = List.fold_left (fun (env', b) (_, l, q) -> let env', b' = destructure env' q (atom (v.t ^ "." ^ field_name p.pat_loc l)) in (env', b @ b')) (env, []) fs in
    (env', pre @ b)
  (* (the one constructor of its type) *)
  | Tpat_construct (_, c, ps, _) when c.cstr_consts + c.cstr_nonconsts = 1 && (match desc t with T.Tconstr (q, _, _) -> (match type_of_path q with User (_, _, { kind = Union _; _ }) -> true | _ -> false) | _ -> false) ->
    let fields = match desc t with
      | T.Tconstr (q, _, _) -> (match type_of_path q with User (_, _, { kind = Union [ (_, (k : ctor)) ]; _ }) -> k.fields | _ -> [])
      | _ -> [] in
    let env, pre, v = named () in
    let env', b = List.fold_left2 (fun (env', b) n q -> let env', b' = destructure env' q (atom (v.t ^ "." ^ n)) in (env', b @ b')) (env, []) fields ps in
    (env', pre @ b)
  | _ -> unsupported p.pat_loc "this pattern in a let"

(* -- match ------------------------------------------------------------------------------------ *)

let rec irrefutable (p : pattern) = match p.pat_desc with
  | Tpat_any | Tpat_var _ -> true
  | Tpat_alias (q, _, _, _) -> irrefutable q
  | Tpat_tuple l -> List.for_all irrefutable l
  | Tpat_record (l, _) -> List.for_all (fun (_, _, q) -> irrefutable q) l
  | Tpat_construct (_, { cstr_name = "()"; _ }, _, _) -> true
  (* one side of an or-pattern that takes everything takes everything *)
  | Tpat_or (a, b, _) -> irrefutable a || irrefutable b
  | _ -> false

let nonlocal_line env inner =
  let own = SS.filter (fun _ -> true) inner.f.nonlocals in
  if SS.is_empty own then []
  else begin
    SS.iter (fun n -> let rec owner f = Hashtbl.mem f.used n && f == env.f in if not (owner env.f) then env.f.nonlocals <- SS.add n env.f.nonlocals) own;
    [ L ("nonlocal " ^ String.concat ", " (SS.elements own)) ]
  end

(* A pattern as Python writes it; binds its names in [env], and adds to [guards] what a pattern cannot say *)
let rec pattern env guards (p : pattern) : string =
  let sub = pattern env guards in
  let all_any l = List.for_all (fun (p : pattern) -> p.pat_desc = Tpat_any) l in
  match p.pat_desc with
  | Tpat_any -> "_"
  | Tpat_var (id, _, _) -> bind_pattern env id p.pat_type
  | Tpat_alias (q, id, _, _) -> let s = sub q in let n = bind_pattern ~part:(if s = "_" then "" else s) env id p.pat_type in if s = "_" then n else (match q.pat_desc with Tpat_or _ -> "(" ^ s ^ ")" | _ -> s) ^ " as " ^ n
  | Tpat_constant (Const_float _ as c) ->
    let e = const_expr p.pat_loc c in
    (* a float Python can write as a literal is one; nan and infinity are a test *)
    if py_float_literal e.t then e.t else begin
      let n = fresh !env "x" "float" in
      env := enter !env n;
      guards := !guards @ [ strf "%s == %s" n e.t ];
      n
    end
  | Tpat_constant c -> (const_expr p.pat_loc c).t
  | Tpat_tuple l -> "(" ^ String.concat ", " (List.map sub l) ^ ")"
  | Tpat_variant (tag, None, _) -> poly_class tag false ^ "()"
  | Tpat_variant (tag, Some q, _) -> poly_class tag true ^ "(" ^ (if all_any [ q ] then "" else sub q) ^ ")"
  | Tpat_record (fs, _) ->
    let c, _ = record_of p.pat_loc p.pat_type in
    c ^ "(" ^ String.concat ", " (List.filter_map (fun (_, l, (q : pattern)) -> if q.pat_desc = Tpat_any then None else Some (field_name p.pat_loc l ^ "=" ^ sub q)) fs) ^ ")"
  | Tpat_or (a, b, _) -> pattern_or env guards a b
  | Tpat_construct (_, c, l, _) ->
    let opt = fst (head p.pat_type) = "option" in
    (match c.cstr_name, l with
     | "()", _ -> "_"
     | "true", [] -> "True" | "false", [] -> "False"
     | "None", [] when opt -> "None"
     | "Some", [ q ] when opt -> rt "Some" ^ "(" ^ (if all_any [ q ] then "" else sub q) ^ ")"
     | "[]", [] -> "None"
     | "::", l -> rt "Cons" ^ "(" ^ (if all_any l then "" else String.concat ", " (List.map sub l)) ^ ")"
     | _ ->
       let cls, single = ctor_ref p.pat_loc c in
       if single = Some cls then cls
       else match l with
         | [ { pat_desc = Tpat_record (fs, _); _ } ] when c.cstr_inlined <> None ->
           cls ^ "(" ^ String.concat ", " (List.filter_map (fun (_, (l : T.label_description), (q : pattern)) -> if q.pat_desc = Tpat_any then None else Some (field l.lbl_name ^ "=" ^ sub q)) fs) ^ ")"
         (* an inline record bound whole (`FTry t`, t.exc) is no positional argument: it is the object *)
         | [ q ] when c.cstr_inlined <> None ->
           let s = sub q in
           cls ^ "()" ^ (if s = "_" then "" else " as " ^ (match q.pat_desc with Tpat_or _ -> "(" ^ s ^ ")" | _ -> s))
         (* (an exception's class is no dataclass: its values are taken by their names) *)
         | [ { pat_desc = Tpat_any; _ } ] when c.cstr_name = "Invalid_argument" -> cls ^ "() | IndexError()"
         | l when fst (head p.pat_type) = "exn" ->
           cls ^ "(" ^ String.concat ", " (List.concat (List.mapi (fun i (q : pattern) -> if q.pat_desc = Tpat_any then [] else [ strf "a%d=%s" i (sub q) ]) l)) ^ ")"
         | l -> cls ^ "(" ^ (if all_any l then "" else String.concat ", " (List.map sub l)) ^ ")")
  | _ -> unsupported p.pat_loc "this pattern"

(* an or-pattern: Python's alternatives, or a range test where it is a run of characters *)
and pattern_or env guards (a : pattern) (b : pattern) : string =
  let sub = pattern env guards in
  let rec flat (p : pattern) = match p.pat_desc with Tpat_or (a, b, _) -> flat a @ flat b | _ -> [ p ] in
  let l = flat a @ flat b in
  (* Python's alternatives bind the same names: the same OCaml name is the same Python name, whichever
     occurrence the typed tree gave it *)
  let rec vars_of (p : pattern) acc = match p.pat_desc with
    | Tpat_var (i, _, _) -> i :: acc
    | Tpat_alias (q, i, _, _) -> vars_of q (i :: acc)
    | Tpat_construct (_, _, ps, _) | Tpat_tuple ps | Tpat_array ps ->
      List.fold_left (fun acc (q : pattern) -> vars_of q acc) acc ps
    | Tpat_record (fs, _) -> List.fold_left (fun acc (_, _, (q : pattern)) -> vars_of q acc) acc fs
    | Tpat_variant (_, Some q, _) -> vars_of q acc
    | Tpat_or (p, q, _) -> vars_of q (vars_of p acc)
    | _ -> acc in
  let first = Hashtbl.create 8 in
  List.iter (fun p -> List.iter (fun i ->
      if not (Hashtbl.mem first (Ident.name i)) then Hashtbl.replace first (Ident.name i) i) (vars_of p [])) l;
  let share p =
    List.iter (fun i -> match Hashtbl.find_opt first (Ident.name i) with
        | Some f when not (Ident.same f i) ->
          (match Hashtbl.find_opt vars (Ident.unique_name f) with
           | Some v -> Hashtbl.replace vars (Ident.unique_name i) v
           | None -> ())
        | _ -> ()) (vars_of p []) in
  let codes = List.filter_map (fun (p : pattern) -> match p.pat_desc with Tpat_constant (Const_char c) -> Some (Char.code c) | _ -> None) l in
  if List.length codes = List.length l && List.length l > 5 then begin
    (* ranges of characters *)
    let rec runs = function
      | [] -> []
      | c :: r -> (match runs r with (a, b) :: more when a = c + 1 -> (c, b) :: more | more -> (c, c) :: more) in
    let n = fresh !env "c" "int" in
    env := enter !env n;
    let show c = char_code (Char.chr c) in
    let test (a, b) = if a = b then strf "%s == %s" n (show a) else strf "%s <= %s <= %s" (show a) n (show b) in
    let l = List.map test (runs (List.sort_uniq compare codes)) in
    guards := !guards @ [ (match l with [ x ] -> x | l -> "(" ^ String.concat " or " l ^ ")") ];
    n
  end
  else
    (* (an alternative with a name of its own is in parentheses) *)
    let named s =
      let depth = ref 0 and found = ref false in
      String.iteri (fun i c -> match c with
          | '(' | '[' -> incr depth | ')' | ']' -> decr depth
          | ' ' when !depth = 0 && i + 4 <= String.length s && String.sub s i 4 = " as " -> found := true
          | _ -> ()) s;
      !found in
    String.concat " | " (List.map (fun p -> share p; let s = sub p in if named s then "(" ^ s ^ ")" else s) l)

(* Does a case of its own take each constructor whole? Then Python's checkers see that none is left. *)
let plainly_all cs =
  let taken = Hashtbl.create 8 in
  let rec add (p : pattern) = match p.pat_desc with
    | Tpat_or (a, b, _) -> add a; add b
    | Tpat_alias (q, _, _, _) -> add q
    | Tpat_construct (_, c, l, _) when List.for_all (fun q -> var_of q <> None || q.pat_desc = Tpat_any) l -> Hashtbl.replace taken c.cstr_name ()
    | Tpat_variant (tag, q, _) when Option.fold ~none:true ~some:(fun q -> var_of q <> None || q.pat_desc = Tpat_any) q -> Hashtbl.replace taken tag ()
    | _ -> () in
  List.iter (fun (p, g, _) -> if g = None then add p) cs;
  let rec all (p : pattern) = match p.pat_desc with
    | Tpat_or (a, _, _) -> all a
    | Tpat_alias (q, _, _, _) -> all q
    | Tpat_construct (_, c, _, _) -> c.cstr_consts + c.cstr_nonconsts
    | Tpat_variant _ -> (match T.get_desc p.pat_type with T.Tvariant row -> List.length (List.filter (fun (_, f) -> T.row_field_repr f <> T.Rabsent) (T.row_fields row)) | _ -> max_int)
    | _ -> max_int in
  match cs with (p, _, _) :: _ -> Hashtbl.length taken >= all p | [] -> false

let std_function loc n =
  let n = match n with "@" | "List.append" -> "append" | "Int.compare" | "Char.compare" -> "compare_int" | "String.compare" -> "compare_bytes" | "Int.min" -> "min" | "Int.max" -> "max" | "**" -> "power" | n -> n in
  let py = String.lowercase_ascii (String.map (fun c -> if c = '.' then '_' else c) n) in
  match n with
  | "max_int" | "Int.max_int" -> "0x3FFFFFFFFFFFFFFF" | "min_int" | "Int.min_int" -> "-0x4000000000000000"
  | "Int64.min_int" -> "-0x8000000000000000" | "Int64.max_int" -> "0x7FFFFFFFFFFFFFFF"
  | "Int64.zero" -> "0" | "Int64.one" -> "1" | "Sys.int_size" -> "63"
  | "Sys.win32" -> strf "%s()" (rt "sys_win32") | "Filename.null" -> strf "%s()" (rt "filename_null")
  | "infinity" | "Float.infinity" -> "float(\"inf\")" | "neg_infinity" | "Float.neg_infinity" -> "float(\"-inf\")" | "nan" | "Float.nan" -> "float(\"nan\")"
  | "==" -> rt "physical_equal"
  | "Hashtbl.hash" -> rt "ocaml_hash"
  | "Filename.dir_sep" -> strf "%s()" (rt "filename_dir_sep")
  | "Seq.exists" -> rt "list_exists"
  | "Sys.executable_name" when Hashtbl.mem units "Host_unix" && Hashtbl.mem given "Host_unix" -> of_host "executable_name" ^ "()"
  | "Sys.executable_name" -> strf "%s()" (rt "sys_executable_name")
  | "Sys.argv" -> strf "%s()" (rt "sys_argv")
  (* Int.min and Int.max: Python's own *)
  | "min" | "max" -> n
  | _ ->
  if Hashtbl.mem rt_defs py then rt py else unsupported loc "the library's %s" n

(* A case of a computation: its value patterns, and its exception patterns (an or-pattern may hold both) *)
let rec split_pattern (p : computation general_pattern) : (pattern option * pattern option) list = match p.pat_desc with
  | Tpat_value v -> [ (Some (v :> pattern), None) ]
  | Tpat_exception q -> [ (None, Some q) ]
  | Tpat_or (a, b, _) ->
    (match split_pattern a, split_pattern b with
     | [ (Some a, None) ], [ (Some b, None) ] -> [ (Some { a with pat_desc = Tpat_or (a, b, None) }, None) ]
     | [ (None, Some a) ], [ (None, Some b) ] -> [ (None, Some { a with pat_desc = Tpat_or (a, b, None) }) ]
     | l, r -> l @ r)

let as_arg a = match a.exp_desc with
  | Texp_construct (l, ({ cstr_name = "()"; _ } as c), []) -> { a with exp_desc = Texp_construct (l, { c with cstr_name = "true" }, []) }
  | _ -> a

(* Cons or Some of a value that says less than its type (a constructor of several): the type is written *)
let of_union c t item = match snd (head t) with
  | [ a ] when narrow item -> generic (rt c) [ ty_arg a ]
  | _ -> rt c

(* What gives a function (function Some x -> f x | None -> null), given the other parameters, whose names are [extra] *)
let given_to env rest extra e =
  let rec idents rest extra = match rest, extra with
    | [], _ -> []
    | p :: rest, _ when p.unit -> (p, { py = "True"; owner = env.f; kind = Unit }) :: idents rest extra
    | p :: rest, x :: extra -> (p, { py = x.t; owner = env.f; kind = if p.fmt then Message else Plain }) :: idents rest extra
    | _ :: _, [] -> [] in
  let args = List.map (fun (p, v) ->
      let id = Ident.create_local "x" in
      Hashtbl.replace vars (Ident.unique_name id) v;
      (p.lbl, Some { e with exp_desc = Texp_ident (Path.Pident id, Location.mknoloc (Longident.Lident "x"),
                                                   { T.val_type = p.pty; val_kind = Types.Val_reg; val_loc = e.exp_loc; val_attributes = []; val_uid = Uid.internal_not_actually_unique });
                            exp_extra = []; exp_type = p.pty; exp_attributes = [] })) (idents rest extra) in
  let rec after n t = if n = 0 then t else match T.get_desc t with T.Tarrow (_, _, r, _) -> after (n - 1) r | _ -> t in
  let rec go e =
    if is_never e then e
    else
      let as_ d = { e with exp_desc = d; exp_type = after (List.length rest) e.exp_type } in
      match e.exp_desc with
      | Texp_let (r, bs, b) -> as_ (Texp_let (r, bs, go b))
      | Texp_sequence (a, b) -> as_ (Texp_sequence (a, go b))
      | Texp_ifthenelse (c, a, Some b) -> as_ (Texp_ifthenelse (c, go a, Some (go b)))
      | Texp_match (s, cs, [], p) -> as_ (Texp_match (s, List.map (fun c -> { c with c_rhs = go c.c_rhs }) cs, [], p))
      | Texp_apply (f, given) when full given -> as_ (Texp_apply (f, given @ args))
      | _ -> as_ (Texp_apply (e, args)) in
  go e

let message env fmt vals : pe = match format_text fmt with
  | Some s -> formatted fmt.exp_loc s vals
  | None -> (match fmt.exp_desc with
      | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = Message; _ } -> vals = [] | _ -> false) -> atom (Option.get (find_var env i)).py
      | _ -> unsupported fmt.exp_loc "a format that is not written out")

(* A list of integers or strings sorted by compare *)
let plainly_sorted n args = match n, args with
  | ("List.sort" | "List.stable_sort" | "List.fast_sort" | "List.sort_uniq"), [ c; l ] ->
    List.mem (std_ident c) [ Some "compare"; Some "Int.compare"; Some "String.compare" ]
    && (match desc l.exp_type with T.Tconstr (_, [ a ], _) -> List.mem (fst (head a)) [ "int"; "string" ] | _ -> false)
  | _ -> false

(* the values of a format read at run time, as a list of values of any type *)
let object_list env (vs : pe list) : block * pe =
  let b = fresh_temp env "args" "list[object]" in
  ([ L (strf "%s: list[object] = []" b) ] @ List.map (fun v -> L (strf "%s.append(%s)" b (paren 0 v))) vs, atom b)

(* Is [k] the length of [t]? *)
let whole_length k t = match k.exp_desc, t.exp_desc with
  | Texp_constant (Const_int n), Texp_constant (Const_string (s, _, _)) -> n = String.length s
  | Texp_apply (f, [ (_, Some { exp_desc = Texp_ident (Path.Pident a, _, _); _ }) ]), Texp_ident (Path.Pident b, _, _) -> std_ident f = Some "String.length" && Ident.same a b
  | Texp_ident (Path.Pident n, _, _), Texp_ident (Path.Pident b, _, _) -> (match Hashtbl.find_opt lengths (Ident.unique_name n) with Some a -> Ident.same a b | None -> false)
  | _ -> false

let rec calls_self t e = match e.exp_desc with
  | Texp_apply ({ exp_desc = Texp_ident (Path.Pident i, _, _); _ }, _) -> Ident.unique_name i = t.self
  | Texp_let (_, _, b) | Texp_sequence (_, b) | Texp_open (_, b) -> calls_self t b
  | Texp_ifthenelse (_, a, b) -> calls_self t a || Option.fold ~none:false ~some:(calls_self t) b
  | Texp_match (_, cs, _, _) -> List.exists (fun c -> calls_self t c.c_rhs) cs
  | Texp_apply (f, args) when full args && List.mem (std_ident f) [ Some "&&"; Some "||" ] -> List.exists (calls_self t) (the args)
  | _ -> false

(* The end of a body that was written as if in no loop (a `try`'s: a call there is not the last thing done): a function
   that returns nothing still has to leave its loop there *)
let leave env d body = if d = Done && not (exits body) then finish env d none else []

(* the classes of the exceptions a pattern takes *)
let rec exn_classes (p : pattern) : string list = match p.pat_desc with
  | Tpat_or (a, b, _) -> exn_classes a @ exn_classes b
  | Tpat_construct (_, k, _, _) ->
    let n = fst (ctor_ref p.pat_loc k) in if k.cstr_name = "Invalid_argument" then [ n; "IndexError" ] else [ n ]
  | Tpat_any | Tpat_var _ -> [ "Exception" ]
  | Tpat_alias (q, _, _, _) -> exn_classes q
  | _ -> unsupported p.pat_loc "this pattern of an exception"

let strip b = List.filter (function At _ -> false | _ -> true) b

let simple_ternary a b = match strip a, strip b with [ L _ ], [ L _ ] -> not (exits a) && not (exits b) | _ -> false

let strip_line b = match strip b with [ L s ] -> s | _ -> ""

let rec stmt env d e : block =
  let e = plain_call e in
  At (line_of e.exp_loc) :: stmt_ env d e

and stmt_ env d e : block = match e.exp_desc with
  | Texp_let (r, vbs, body) -> let env, b = bindings env r vbs body in b @ stmt env d body
  | Texp_letexception (c, body) ->
    incr local_exn_count;
    let n = strf "%s_%d" (class_name c.ext_name.txt) !local_exn_count in
    Hashtbl.replace local_exns c.ext_name.txt n;
    let ps = List.mapi (fun i _ -> strf "a%d" i) (tuple_args c.ext_type.ext_args) in
    let decl = if ps = [] then [ L "pass" ] else
        [ B (strf "def __init__(self, %s) -> None:" (String.concat ", " ps),
             L "super().__init__()" :: List.map (fun p -> L (strf "self.%s = %s" p p)) ps) ] in
    B (strf "class %s(Exception):" n, decl) :: stmt env d body
  | Texp_open (_, b) -> stmt env d b
  | Texp_sequence (a, b) -> stmt { env with tail = None } Drop a @ stmt env d b
  | Texp_ifthenelse (c, a, b) ->
    let pre, c = value { env with tail = None } c in
    (match b with
     (* (a function written where it is called with a constant: names = [], of []) *)
     | _ when c.t = "True" -> pre @ stmt env d a
     | Some b when c.t = "False" -> pre @ stmt env d b
     | _ ->
       let a' = stmt env d a in
       let b' = match b with Some b -> stmt env d b | None -> finish env d none in
       (match d, a', b' with
        | Set (n, t, _), _, _ when simple_ternary a' b' -> ignore t;
          let rhs l = let l = strip_line l in match String.index_opt l '=' with Some i -> String.sub l (i + 2) (String.length l - i - 2) | None -> l in
          let is_assign l = String.starts_with ~prefix:(n ^ " = ") (strip_line l) || String.starts_with ~prefix:(n ^ ": ") (strip_line l) in
          if is_assign a' && is_assign b' && String.length (strip_line a') + String.length (strip_line b') < 90 then
            let prefix = let l = strip_line a' in String.sub l 0 (String.index l '=') in
            pre @ [ L (strf "%s= %s if %s else %s" prefix (let a = rhs a' in if has_sub a " if " || has_sub a "lambda" then "(" ^ a ^ ")" else a) (paren 2 c) (rhs b')) ]
          else pre @ if_ c a' b'
        | _ -> pre @ if_ c a' b'))
  | Texp_match (s, cs, [], partial) -> match_ env d e.exp_loc s cs partial
  | Texp_try (b, cs, []) -> try_ env d b cs
  | Texp_while (c, b) ->
    let env' = { env with tail = None } in
    let pre, c' = value env' c in
    let body = loop_body env' [] b in
    (if nothing pre then [ B ("while " ^ c'.t ^ ":", body) ]
     else [ B ("while True:", pre @ if_ c' [] [ L "break" ] @ body) ]) @ finish env d none
  | Texp_for (id, _, a, b, dir, body) ->
    let env' = { env with tail = None } in
    let pre, vs = (let pa, a' = value env' a in let pb, b' = value env' b in (pa @ pb, (a', b'))) in
    let a', b' = vs in
    let plus v d = match int_of_string_opt v.t with
      | Some n -> atom (string_of_int (n + d))
      | None ->
        let suffix = if d > 0 then " - 1" else " + 1" in
        if v.p = 10 && String.ends_with ~suffix v.t then { v with t = String.sub v.t 0 (String.length v.t - 4) } else binary (if d > 0 then "+" else "-") 10 v (atom "1") in
    let env'', n = if String.starts_with ~prefix:"_" (Ident.name id) then (env', "_") else bind env' id "int" in
    let range = match dir with
      | Upto -> if a'.t = "0" then call "range" [ plus b' 1 ] else call "range" [ a'; plus b' 1 ]
      | Downto -> call "range" [ a'; plus b' (-1); atom "-1" ] in
    pre @ [ B (strf "for %s in %s:" n range.t, loop_body env'' [ id ] body) ] @ finish env d none
  | Texp_apply (f, [ (_, Some last); (_, Some body) ]) when std_ident f = Some "Fun.protect" ->
    let env' = { env with tail = None } in
    let run d f = match peel f with
      | [ _ ], Expr b -> stmt env' d b
      | _ -> let pre, f = value env' f in pre @ finish env' d (call (paren 14 f) []) in
    let b = run (if d = Done then Drop else d) body in
    [ B ("try:", b); B ("finally:", run Drop last) ] @ leave env d b
  | Texp_apply (f, args) when is_never e && std_ident f = Some "Printf.ksprintf" -> fst (apply env f args)
  | Texp_apply (f, args) when is_never e -> never_call env f args
  | Texp_assert (c, _) when is_never e -> ignore c; [ L ("raise " ^ rt "Unreachable" ^ "()") ]
  | Texp_apply _ when !opening && env.f.parent <> None && (match d with Drop | Done -> is_unit e.exp_type | Ret -> true | Set (n, t, _) -> t <> "" && not (String.contains n '.') | Leaf _ -> false)
                      && opened e <> None -> loop_of { env with tail = None } d (Option.get (opened e)) e @ (if d = Done then finish env d none else [])
  | Texp_apply (f, args) when full args && (match std_ident f, d with Some ("&&" | "||"), Ret -> true | _ -> false) ->
    (* the right side on lines of its own where it needs them, or is a call to the loop's head *)
    let a, b = (match the args with [ a; b ] -> (a, b) | _ -> assert false) in
    let loops = match env.tail with Some t -> calls_self t b | None -> false in
    if simple b && not loops then default env d e
    else
      let pre, a' = value { env with tail = None } a in
      if std_ident f = Some "&&" then pre @ if_ a' [] [ L "return False" ] @ stmt env d b
      else pre @ if_ a' [ L "return True" ] [] @ stmt env d b
  | Texp_apply ({ exp_desc = Texp_ident (Path.Pident i, _, _); _ }, args) when (match env.tail with Some t -> t.self = Ident.unique_name i && full args && (d = Ret || d = Done) | None -> false) ->
    let t = Option.get env.tail in
    let env' = { env with tail = None } in
    let ps, _ = signature (scheme (match e.exp_desc with Texp_apply (f, _) -> f | _ -> assert false)) in
    let given = List.filteri (fun k _ -> not (List.nth ps k).unit) (the args) in
    let pre, vs = arguments env' (List.map (fun a -> (a, false)) given) in
    t.used_ := true;
    let moved = List.filter (fun (n, v) -> n <> v.t) (List.combine t.names vs) in
    (* (None and [] on lines of their own, after the others: in a tuple they have no type) *)
    let empty, moved = List.partition (fun (_, v) -> v.t = "None") moved in
    pre @ (if moved = [] then [] else [ L (String.concat ", " (List.map fst moved) ^ " = " ^ String.concat ", " (List.map (fun (_, v) -> paren 1 v) moved)) ])
    @ List.map (fun (n, v) -> L (n ^ " = " ^ v.t)) empty @ [ L "continue" ]
  | Texp_apply (f, args) when full args && std_ident f = Some ":=" ->
    let env' = { env with tail = None } in
    (match the args with
     | [ r; v ] ->
       let target_env = env' in
       let pre, r' = value target_env r in
       (match r.exp_desc with
        | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = RefVar; _ } -> true | _ -> false) ->
          let x = Option.get (find_var env i) in
          if x.owner != env.f then env.f.nonlocals <- SS.add x.py env.f.nonlocals;
          stmt env' (Set (x.py, "", ref false)) v
        | _ -> pre @ stmt env' (Set (r'.t ^ ".v", stored_type v, ref false)) v)
       @ finish env d none
     | _ -> assert false)
  | Texp_setfield (r, _, l, v) ->
    let env' = { env with tail = None } in
    let pre, r' = value env' r in
    pre @ stmt env' (Set (paren 14 r' ^ "." ^ field_name e.exp_loc l, stored_type v, ref false)) v @ finish env d none
  | Texp_array [] -> finish env d (atom "[]")
  | Texp_function _ when (match d with Set (_, _, _) -> true | _ -> false) ->
    (match d with Set (n, _, note) when not (String.contains n '.') -> note := false; define env n None e e.exp_type | _ -> default env d e)
  | _ -> default env d e

(* The loop that such a call is ([opened]) *)
and loop_of env d (n, g, fps, body, rest) e : block =
  (* (the result grows while the body runs: no variable in there has its name) *)
  let env = match d with Set (r, _, _) -> enter env r | _ -> env in
  List.iter (fun (f : fpar) -> Option.iter (fun (q : pattern) -> List.iter (fun v -> Hashtbl.replace body_tvars (T.get_id v) ()) (tvars q.pat_type [])) f.pat) fps;
  let type_of (f : fpar) = match f.pat, body with
    | Some q, _ -> q.pat_type
    | None, Cases (c :: _, _) -> c.c_lhs.pat_type
    | None, _ -> assert false in
  (* a parameter given a value: what it is taken apart into *)
  let param env (f : fpar) v = match f.pat with
    | Some { pat_desc = Tpat_any; _ } -> (env, [])
    | Some q when is_unit q.pat_type -> (env, [])
    | Some ({ pat_desc = Tpat_tuple _; _ } as q) -> destructure env q v
    | Some q when var_of q <> None -> destructure env q v
    | _ ->
      let env, b, x = spill env "x" (type_of f) v in
      Hashtbl.replace vars (Ident.unique_name f.id) { py = x.t; owner = env.f; kind = Plain };
      (match f.pat with Some q -> let env, b' = destructure env q x in (env, b @ b') | None -> (env, b)) in
  (* the function's body, and where what it gives goes *)
  let does env d = match body with
    | Expr b -> stmt env d b
    | Cases (cs, partial) ->
      let x = (Hashtbl.find vars (Ident.unique_name (List.nth fps (List.length fps - 1)).id)).py in
      cases_ env d g.exp_loc (atom x) (List.map (fun c -> (c.c_lhs, c.c_guard, c.c_rhs)) cs) partial in
  let last = List.nth fps (List.length fps - 1) in
  let item_type = type_of last in
  (* [turn]: what a turn does with its item, which has a name of its own where [whole]. ([at] is on the next one by then.) *)
  let loop ?(whole = false) env l turn =
    let pre, l' = value env l in
    let at = fresh_temp env "at" (ty l.exp_type) in
    let env = enter env at in
    let start = pre @ [ L (assign_text env at (ty l.exp_type) l'.t ~note:true) ] in
    let head = atom (at ^ ".head") and next = [ L (strf "%s = %s.tail" at at) ] in
    (start, env, fun () ->
        let b =
          if whole then
            let env, b, x = spill env "item" item_type head in
            let env, b' = param env last x in b @ next @ b' @ turn env x
          else let env, b = param env last head in b @ next @ turn env none in
        [ B (strf "while %s is not None:" at, b) ]) in
  let result = ty e.exp_type in
  (* (one of a union's classes is said to be the union) *)
  let class_of t = match union_parts [ t ] |> List.filter (fun s -> s <> "None") with [ c ] -> c | _ -> unsupported e.exp_loc "the type of this list" in
  let whole ?(t = result) k = let c = class_of t in if String.contains c '|' then c else rt k in
  let some x = { t = strf "%s(%s)" (whole "Some") x; p = 14; k = Eff } in
  (* a list of the type [t], called [name], that grows at its end *)
  let grows env t name =
    let last = fresh_temp env "last" t in
    let env = enter env last in
    let cell = class_of t in
    let put x =
      let c = fresh env "c" cell in
      [ L (strf "%s: %s = %s(%s, None)" c cell (whole ~t "Cons") x); B (strf "if %s is None:" last, [ L (strf "%s = %s" name c) ]); B ("else:", [ L (strf "%s.tail = %s" last c) ]); L (strf "%s = %s" last c) ] in
    (env, [ L (strf "%s: %s = None" name t); L (strf "%s: %s = None" last t) ], put) in
  (* the result, one *)
  let growing env =
    let env, name = match d with
      | Set (r, _, _) -> (env, r)
      | _ -> let r = fresh_temp env "made" result in (enter env r, r) in
    let env, made, put = grows env result name in
    (env, made, put, (match d with Set _ -> [] | _ -> finish env d (atom name))) in
  let count env = let i = fresh_temp env "index" "int" in (enter env i, i, [ L (strf "%s = 0" i) ], [ L (strf "%s = %s + 1" i i) ]) in
  let again = match d with Set (r, t, _) -> Set (r, t, ref false) | d -> d in
  let found v = finish env again v @ (if d = Ret then [] else [ L "break" ]) in
  let first v = match d with Set _ -> finish env d v | _ -> [] in
  let at_last v = match d with Set _ -> [] | _ -> finish env d v in
  let yes = atom "True" and no = atom "False" in
  match n, rest with
  | "List.iter", [ l ] -> let start, env, loop = loop env l (fun env _ -> does env Drop) in start @ loop ()
  | "List.iteri", [ l ] ->
    let i = fresh_temp env "index" "int" in
    let start, env, loop = loop (enter env i) l (fun env _ ->
        let env, b = param env (List.hd fps) (atom i) in b @ [ L (strf "%s = %s + 1" i i) ] @ does env Drop) in
    start @ [ L (i ^ " = 0") ] @ loop ()
  | ("List.exists" | "List.for_all"), [ l ] ->
    let start, env, loop = loop env l (fun env _ -> does env (Leaf (fun v ->
        if n = "List.exists" then (match v.t with "True" -> found yes | "False" -> [] | _ -> if_ v (found yes) [])
        else match v.t with "False" -> found no | "True" -> [] | _ -> if_ v [] (found no)))) in
    let other = if n = "List.exists" then no else yes in
    start @ first other @ loop () @ at_last other
  | ("List.map" | "List.mapi" | "List.filter" | "List.filteri" | "List.filter_map" | "List.concat_map"), [ l ] ->
    let env, made, put, after = growing env in
    let i = if n = "List.mapi" || n = "List.filteri" then fresh_temp env "index" "int" else "" in
    let env = if i = "" then env else enter env i in
    let start, env, loop = loop ~whole:(n = "List.filter" || n = "List.filteri") env l (fun env x -> match n with
        | "List.map" -> does env (Leaf (fun v -> put v.t))
        | "List.mapi" -> let env, b = param env (List.hd fps) (atom i) in b @ [ L (strf "%s = %s + 1" i i) ] @ does env (Leaf (fun v -> put v.t))
        | "List.filter" | "List.filteri" ->
          let env, b = if i = "" then (env, []) else let env, b = param env (List.hd fps) (atom i) in (env, b @ [ L (strf "%s = %s + 1" i i) ]) in
          b @ does env (Leaf (fun v -> match v.t with "True" -> put x.t | "False" -> [] | _ -> if_ v (put x.t) []))
        | "List.filter_map" ->
          let given = ty (snd (signature g.exp_type)) in
          does env (Leaf (fun v -> if v.t = "None" then [] else match call_parts (rt "Some") v.t with
              | Some [ x ] -> put x
              | _ -> let o = fresh env "o" given in [ L (assign_text env o given v.t ~note:true); B (strf "if %s is not None:" o, put (o ^ ".v")) ]))
        | _ ->
          let rec items s = if s = "None" then Some [] else match call_parts (rt "Cons") s with
              | Some [ x; r ] -> Option.map (fun r -> x :: r) (items r)
              | _ -> None in
          does env (Leaf (fun v -> match items v.t with
              | Some l -> List.concat_map put l
              | None -> let m = fresh env "m" result in [ L (assign_text env m result v.t ~note:true); B (strf "while %s is not None:" m, put (m ^ ".head") @ [ L (strf "%s = %s.tail" m m) ]) ]))) in
    start @ made @ (if i = "" then [] else [ L (i ^ " = 0") ]) @ loop () @ after
  | "List.fold_left", [ init; l ] ->
    (* (the list is worked out before the first value, as all arguments are from the last) *)
    let f = List.hd fps in
    let acc = match Option.bind f.pat var_of with Some id -> python_name (Ident.name id) | None -> "acc" in
    let acc = fresh_temp env acc (ty (type_of f)) in
    let env = enter env acc in
    let start, env, loop = loop env l (fun env _ ->
        let env, b = match Option.bind f.pat var_of with
          | Some id -> Hashtbl.replace vars (Ident.unique_name id) { py = acc; owner = env.f; kind = Plain }; (env, [])
          | None -> param env f (atom acc) in
        b @ does env (Set (acc, "", ref false))) in
    start @ stmt env (Set (acc, ty (type_of f), ref true)) init @ loop () @ finish env d (atom acc)
  | "List.find_opt", [ l ] ->
    let start, env, loop = loop ~whole:true env l (fun env x -> does env (Leaf (fun v -> match v.t with "True" -> found (some x.t) | "False" -> [] | _ -> if_ v (found (some x.t)) []))) in
    start @ first none @ loop () @ at_last none
  | "List.find_map", [ l ] ->
    let start, env, loop = loop env l (fun env _ -> does env (Leaf (fun v -> if v.t = "None" then [] else match call_parts (rt "Some") v.t with
        | Some [ _ ] -> found v
        | _ -> let o = fresh env "o" result in [ L (assign_text env o result v.t ~note:true); B (strf "if %s is not None:" o, found (atom o)) ]))) in
    start @ first none @ loop () @ at_last none
  | "List.find_index", [ l ] ->
    let env, i, zero, next = count env in
    let start, env, loop = loop env l (fun env _ -> does env (Leaf (fun v -> match v.t with "True" -> found (some i) | "False" -> [] | _ -> if_ v (found (some i)) [])) @ next) in
    start @ zero @ first none @ loop () @ at_last none
  | "List.partition", [ l ] ->
    let t = ty l.exp_type in
    let named env name = let r = fresh_temp env name t in let env, made, put = grows (enter env r) t r in (env, r, made, put) in
    let env, yes, made, put = named env "chosen" in
    let env, no, made', put' = named env "others" in
    let start, env, loop = loop ~whole:true env l (fun env x -> does env (Leaf (fun v -> if_ v (put x.t) (put' x.t)))) in
    start @ made @ made' @ loop () @ finish env d { t = strf "(%s, %s)" yes no; p = 14; k = Read }
  | "List.init", [ size ] ->
    let env, made, put, after = growing env in
    let pre, size = value env size in
    let env, keep, size = if size.k = Const then (env, [], size) else spill env "size" Predef.type_int size in
    let env, i, zero, next = count env in
    let env', b = param env last (atom i) in
    pre @ keep @ made @ zero @ [ B (strf "while %s < %s:" i (paren 6 size), b @ next @ does env' (Leaf (fun v -> put v.t))) ] @ after
  | ("List.iter2" | "List.map2"), [ l; m ] ->
    let env, made, put, after = if n = "List.map2" then growing env else (env, [], (fun _ -> []), []) in
    let pre, vs = arguments env [ (l, false); (m, false) ] in
    let at env (l : expression) (v : pe) = let at = fresh_temp env "at" (ty l.exp_type) in (enter env at, at, [ L (assign_text env at (ty l.exp_type) v.t ~note:true) ]) in
    let env, a, keep = at env l (List.nth vs 0) in
    let env, b, keep' = at env m (List.nth vs 1) in
    let env', x = param env (List.hd fps) (atom (a ^ ".head")) in
    let env', y = param env' last (atom (b ^ ".head")) in
    let body = does env' (if n = "List.map2" then Leaf (fun v -> put v.t) else Drop) in
    pre @ keep @ keep' @ made
    @ [ B (strf "while %s is not None and %s is not None:" a b, x @ y @ [ L (strf "%s = %s.tail" a a); L (strf "%s = %s.tail" b b) ] @ body);
        B (strf "if %s is not None or %s is not None:" a b, [ L (strf "raise %s(b\"%s\")" (rt "InvalidArgument") n) ]) ] @ after
  (* (the walk that the runtime's function makes) *)
  | ("Hashtbl.iter" | "Hashtbl.fold"), table :: init ->
    let folds = init <> [] in
    let env, acc, start = if not folds then (env, "", []) else begin
        let f = last in
        let acc = match Option.bind f.pat var_of with Some id -> python_name (Ident.name id) | None -> "acc" in
        let acc = fresh_temp env acc (ty (type_of f)) in
        let env = enter env acc in
        (env, acc, stmt env (Set (acc, ty (type_of f), ref true)) (List.hd init))
      end in
    let t = ty table.exp_type in
    let binding = if String.starts_with ~prefix:"Hashtbl[" t then rt "Binding" ^ String.sub t 7 (String.length t - 7) ^ " | None" else unsupported e.exp_loc "the type of this table" in
    let pre, table = value env table in
    let t' = fresh_temp env "table" t in
    let keep = [ L (assign_text env t' t table.t ~note:true) ] in
    let env = enter env t' in
    let bucket = fresh_temp env "bucket" binding in
    let env = enter env bucket in
    let at = fresh_temp env "at" binding in
    let env = enter env at in
    let env', k = param env (List.hd fps) (atom (at ^ ".key")) in
    let env', v = param env' (List.nth fps 1) (atom (at ^ ".value")) in
    let b = if not folds then does env' Drop else
        let env', b = match Option.bind last.pat var_of with
          | Some id -> Hashtbl.replace vars (Ident.unique_name id) { py = acc; owner = env.f; kind = Plain }; (env', [])
          | None -> param env' last (atom acc) in
        b @ does env' (Set (acc, "", ref false)) in
    start @ pre @ keep
    @ [ L (strf "%s.walks += 1" t');
        B (strf "for %s in %s.buckets:" bucket t',
           [ L (strf "%s: %s = %s" at binding bucket);
             B (strf "while %s is not None:" at, k @ v @ [ L (strf "%s = %s.next" at at) ] @ b) ]);
        L (strf "%s.walks -= 1" t') ]
    @ (if folds then finish env d (atom acc) else [])
  | ("Option.iter" | "Option.map" | "Option.bind"), [ o ] ->
    let pre, o' = value env o in
    let env', keep, o' = spill env "o" o.exp_type o' in
    let env', b = param env' last (atom (o'.t ^ ".v")) in
    let given = { t = o'.t ^ " is not None"; p = 5; k = Read } in
    let b = b @ does env' (match n with "Option.iter" -> Drop | "Option.map" -> Leaf (fun v -> finish env again (some v.t)) | _ -> again) in
    let b = if nothing b then [ L "pass" ] else b in
    pre @ keep @ (if n = "Option.iter" then [ B ("if " ^ given.t ^ ":", b) ] else first none @ [ B ("if " ^ given.t ^ ":", b) ] @ at_last none)
  | _ -> assert false

and default env d e = let pre, v = value { env with tail = None } e in pre @ finish env d v

and never_call env f args =
  let env = { env with tail = None } in
  match std_ident f, the args with
  (* (one or another: two raises, for Python's exceptions have no type that both are of) *)
  | Some ("raise" | "raise_notrace"), [ ({ exp_desc = Texp_ifthenelse (c, a, Some b); _ } as x) ] ->
    let raising a = { x with exp_desc = Texp_apply (f, [ (Asttypes.Nolabel, Some a) ]) } in
    stmt env Drop { x with exp_desc = Texp_ifthenelse (c, raising a, Some (raising b)) }
  | Some ("raise" | "raise_notrace"), [ x ] -> let pre, v = value env x in pre @ [ L ("raise " ^ v.t) ]
  | Some (("failwith" | "invalid_arg") as n), [ x ] ->
    let pre, v = value env x in pre @ [ L (strf "raise %s(%s)" (rt (if n = "failwith" then "Failure" else "InvalidArgument")) v.t) ]
  | Some "exit", [ x ] -> let pre, v = value env x in pre @ [ L (strf "raise SystemExit(%s)" v.t) ]
  | _ ->
    let pre, v = apply env f args in
    (* (a function made in another says None: Snakehead takes NoReturn of a module's function alone) *)
    let local = match f.exp_desc with Texp_ident (Path.Pident i, _, _) -> find_var env i <> None | _ -> false in
    pre @ [ L v.t ] @ (if local then [ L ("raise " ^ rt "Unreachable" ^ "()") ] else [])

(* a loop's body: a function of its own where one made in it is kept *)
and loop_body env bound b =
  if keeps_bound bound b then begin
    let n = fresh_temp env "turn" "()" in
    let env' = { (enter env n) with f = new_scope (Some env.f) } in
    let b' = stmt env' Done b in
    [ B (strf "def %s() -> None:" n, nonlocal_line env env' @ b'); L (n ^ "()") ]
  end else stmt env Drop b

(* -- let ------------------------------------------------------------------------------------- *)

and bindings env r vbs body : env * block =
  match r, vbs with
  | Asttypes.Recursive, _ ->
    let env, names = List.fold_left (fun (env, l) vb -> match vb.vb_pat.pat_desc with
        | Tpat_var (id, _, _) -> let env, n = bind env id ("def " ^ ty vb.vb_pat.pat_type) in (env, l @ [ (id, n) ])
        | _ -> unsupported vb.vb_loc "let rec of a pattern") (env, []) vbs in
    (fun (env, b) -> if List.length vbs < 2 || env.f.parent = None || List.exists (fun vb -> staged_binding vb <> None) vbs then (env, b) else
        let l = List.map snd names and group = fresh_temp env "group" "def" in
        (enter env group, [ B (String.concat "\004" [ "\003"; group; String.concat ", " l; String.concat ", " (List.map (fun vb -> ty vb.vb_pat.pat_type) vbs) ], b) ])) @@
    (env, List.concat (List.map2 (fun vb (id, n) -> [ At (line_of vb.vb_loc) ] @ define ?own:(staged_binding vb) env n (Some id) vb.vb_expr vb.vb_pat.pat_type) vbs names))
  | Nonrecursive, _ ->
    let inner = { env with tail = None } in
    List.fold_left (fun (env', b) vb ->
        let env', b' = binding { inner with scope = SS.union inner.scope env'.scope } vb body in
        ({ env with scope = SS.union env.scope env'.scope }, b @ (At (line_of vb.vb_loc) :: b'))) (env, []) vbs

and binding env vb body : env * block =
  let e = plain_call vb.vb_expr in
  let desc = match vb.vb_pat.pat_desc with Tpat_alias ({ pat_desc = Tpat_any; _ }, id, s, u) -> Tpat_var (id, s, u) | d -> d in
  match desc, e.exp_desc with
  | Tpat_var (id, _, _), Texp_apply (f, [ (_, Some init) ]) when std_ident f = Some "ref" && env.f.parent <> None && only_read_and_written id body ->
    let t = ty init.exp_type in
    let env', n = bind ~kind:RefVar env id t in
    (env', stmt env (Set (n, t, ref true)) init)
  | Tpat_var (id, _, _), Texp_function _ ->
    let env', n = bind env id ("def " ^ ty vb.vb_pat.pat_type) in
    (env', define ?own:(staged_binding vb) env n None e vb.vb_pat.pat_type)
  | Tpat_any, _ -> (env, stmt env Drop e)
  | Tpat_var (id, _, _), _ when is_unit e.exp_type ->
    Hashtbl.replace vars (Ident.unique_name id) { py = "True"; owner = env.f; kind = Unit };
    (env, stmt env Drop e)
  | Tpat_var (id, _, _), _ ->
    (match e.exp_desc with
     | Texp_apply (f, [ (_, Some { exp_desc = Texp_ident (Path.Pident s, _, _); _ }) ]) when std_ident f = Some "String.length" -> Hashtbl.replace lengths (Ident.unique_name id) s
     | _ -> ());
    let t = ty e.exp_type in
    let env', n = bind env id t in
    (* (a call's result is named by its type too where it is a union: the port's checker needs it) *)
    let note = match e.exp_desc with
      | Texp_apply (f, _) -> (not (List.mem (std_ident f) [ Some "Hashtbl.create" ])) && String.contains (ty e.exp_type) '|'
      | Texp_ident _ | Texp_field _ -> false | _ -> true in
    (env', stmt env (Set (n, t, ref note)) e)
  | Tpat_construct (_, { cstr_name = "()"; _ }, _, _), _ -> (env, stmt env Drop e)
  | Tpat_tuple ps, Texp_tuple es when List.for_all (fun p -> match p.pat_desc with Tpat_var _ | Tpat_any -> true | _ -> false) ps ->
    let pre, vs = arguments env (List.map (fun e -> (e, false)) es) in
    let env', b = List.fold_left2 (fun (env', b) p (v, e) -> match p.pat_desc with
        | Tpat_var (id, _, _) -> let t = ty e.exp_type in let env', n = bind env' id t in (env', b @ [ L (assign_text env n t v.t ~note:true) ])
        | _ -> (env', b @ finish env Drop v)) (env, []) ps (List.combine vs es) in
    (env', pre @ b)
  | _ ->
    let pre, v = value env e in
    let env', b = destructure env vb.vb_pat v in
    (env', pre @ b)

(* -- functions ------------------------------------------------------------------------------- *)

(* ([own]: of how many parameters, where not of all its type has) *)
and define ?own env name self e t : block =
  let ps, res = match own with
    | Some n -> (first_params n t, after n t)
    | None -> signature t in
  if ps = [] then stmt env (Set (name, ty t, ref true)) e else
  let top = env.f.parent = None in
  let generics =
    if not top then []
    else begin
      let vs = List.fold_left (fun acc p -> if p.fmt then acc else tvars p.pty acc) [] ps in
      List.mapi (fun i v -> let n = if List.length vs = 1 then "T" else String.make 1 (Char.chr (65 + i)) in Hashtbl.replace tv (T.get_id v) n; n) vs
    end in
  (* the body's copies of the parameters' variables, which its calls are typed by (a format parameter's
     are left out: it may hold the variable of the result, which is what `never` looks for) *)
  let () =
    let rec go ps fps = match ps, fps with
      | p :: ps, f :: fps ->
        (if not p.fmt then match f.pat with
           | Some q ->
             List.iter (fun v -> Hashtbl.replace body_tvars (T.get_id v) ()) (tvars q.pat_type []);
             let l = ref [] in
             matches ~univ:true l p.pty q.pat_type;
             List.iter (fun (v, i) -> match T.get_desc i, Hashtbl.find_opt tv (T.get_id v) with
                 | (T.Tvar _ | Tunivar _), Some n when top && not (Hashtbl.mem tv (T.get_id i)) -> Hashtbl.replace tv (T.get_id i) n
                 | _ -> ()) !l
           | None -> ());
        go ps fps
      | _ -> () in
    go ps (fst (peel e)) in
  (* (before its body, whose own functions may have the variable of its result in their parameters) *)
  let gone = never t in
  let inner = { f = new_scope (Some env.f); scope = env.scope; tail = None } in
  let texts, result, body, _ = fn_body inner name self e t ps res in
  ignore result;
  let params = String.concat ", " (List.map (fun (n, t) -> n ^ ": " ^ t) texts) in
  [ B (strf "def %s%s(%s) -> %s:" name (if generics = [] then "" else "[" ^ String.concat ", " generics ^ "]") params (if gone then (if top then std "NoReturn" else "None") else ty res), nonlocal_line env inner @ body) ]

(* The parameters, with their types, and the body *)
(* ([alone]: the parameters, without the body) *)
and fn_body ?(alone = false) env name self e t ps res =
  ignore name;
  (* (a format's values are put in where the function is called: its result is then what the format makes of them) *)
  let rec of_format t = match desc t with
    | T.Tarrow (_, a, r, _) when is_format a -> (match snd (head a) with v :: _ -> T.get_id v = T.get_id r | [] -> false)
    | T.Tarrow (_, _, r, _) -> of_format r
    | _ -> true in
  if not (of_format t) then unsupported e.exp_loc "a function of a format whose values it gives itself";
  let fps, body = peel e in
  let rec params env ps fps = match ps, fps with
    | [], [] -> (env, [], [], [])
    | p :: ps, f :: fps ->
      let id_of = Option.bind f.pat var_of in
      if p.unit then begin
        Option.iter (fun id -> Hashtbl.replace vars (Ident.unique_name id) { py = "True"; owner = env.f; kind = Unit }) id_of;
        Hashtbl.replace vars (Ident.unique_name f.id) { py = "True"; owner = env.f; kind = Unit };
        params env ps fps
      end else begin
        let text = if p.fmt then "bytes" else ty p.pty in
        let kind = if p.fmt then Message else Plain in
        match id_of, f.default with
        | Some id, None ->
          let env, n = bind ~kind env id text in
          let env, more, late, ex = params env ps fps in (env, (n, text) :: more, late, ex)
        | _ ->
          let hint = match f.default, id_of, f.pat with Some _, Some id, _ -> Ident.name id ^ "_opt" | _, _, Some { pat_desc = Tpat_any; _ } -> "_" | _, _, Some { pat_desc = Tpat_alias (_, id, _, _); _ } -> Ident.name id | _ -> "x" in
          let n = fresh env hint text in
          let env = enter env n in
          Hashtbl.replace vars (Ident.unique_name f.id) { py = n; owner = env.f; kind };
          let env, more, late, ex = params env ps fps in
          (env, (n, text) :: more, (match f.pat with Some { pat_desc = Tpat_any; _ } -> late | Some q -> (n, q, f.default) :: late | None -> late), ex)
      end
    | p :: ps, [] ->
      if p.unit then params env ps []
      else
        let text = if p.fmt then "bytes" else ty p.pty in
        let n = fresh env "x" text in
        let env, more, late, ex = params (enter env n) ps [] in
        (env, (n, text) :: more, late, atom n :: ex)
    (* let rec f x () = ..: a sequence, which is worked out when f is called *)
    | [], { pat = Some { pat_desc = Tpat_construct (_, { cstr_name = "()"; _ }, _, _); _ }; default = None; id } :: fps when fst (head res) = "Stdlib.Seq.t" ->
      Hashtbl.replace vars (Ident.unique_name id) { py = "True"; owner = env.f; kind = Unit };
      params env [] fps
    | [], _ :: _ -> unsupported e.exp_loc "a function with more parameters than its type" in
  let env, texts, late, extra = params env ps fps in
  let short = List.length fps < List.length ps in
  let used_ = ref false in
  let given = List.map (fun f -> f.id) fps @ List.concat_map (fun f -> Option.fold ~none:[] ~some:pat_bound_idents f.pat) fps in
  let loops = match self, body with
    | Some id, Expr b when not short && tail_calls id b && not (keeps_bound given b) -> true
    | Some id, Cases (cs, _) when not short && List.exists (fun c -> tail_calls id c.c_rhs) cs && not (List.exists (fun c -> keeps_bound given c.c_rhs) cs) -> true
    | _ -> false in
  let env = if loops then { env with tail = Some { self = Ident.unique_name (Option.get self); names = List.map fst texts; used_ } } else env in
  let env, pro = List.fold_left (fun (env, b) (n, q, default) ->
      match default with
      | None -> let env, b' = destructure env q (atom n) in (env, b @ b')
      | Some d ->
        let pre, d' = value { env with tail = None } d in
        let one = { t = strf "%s.v if %s is not None else %s" n n (paren 1 d'); p = 1; k = Read } in
        let env, b' = destructure env q one in (env, b @ pre @ b')) (env, []) late in
  let d = if is_unit res || never t then Done else Ret in
  let body = match body with
    | _ when alone -> []
    | Expr b when short ->
      let pre, f = value env b in pre @ finish env d (call (paren 14 f) extra)
    | Expr b -> stmt env d b
    | Cases (cs, partial) ->
      let n = List.nth texts (List.length texts - List.length extra - 1) |> fst in
      let rest = List.filteri (fun i _ -> i >= List.length fps) ps in
      let rhs = if short then given_to env rest extra else Fun.id in
      cases_ env d e.exp_loc (atom n) (List.map (fun c -> (c.c_lhs, c.c_guard, rhs c.c_rhs)) cs) partial in
  (* (what a parameter is taken apart into, and what a default gives, is worked out again at every turn) *)
  let body = if !used_ then [ B ("while True:", pro @ body) ] else pro @ body in
  (texts, d, body, env)

(* A function as a value: a lambda where one will do *)
and closure env ~lam hint e t : block * pe =
  (* (what it does before it gives a function would be done when that is called) *)
  if staged_function e <> None then unsupported e.exp_loc "a function value that does something before it gives a function";
  let ps, res = signature t in
  let try_lambda () =
    if not lam then None
    else
      let inner = { f = new_scope (Some env.f); scope = env.scope; tail = None } in
      match peel e with
      (* (a lambda whose result is a union, an option, is a def: only a type written there makes the port's
         checker see what the function it is given to expects) *)
      | fps, Expr b when simple b && not (has_union (ty res)) && List.length fps = List.length ps && List.for_all (fun f -> f.default = None && match f.pat with
          | Some { pat_desc = Tpat_any | Tpat_construct (_, { cstr_name = "()"; _ }, _, _); _ } -> true | Some p -> var_of p <> None | None -> false) fps && not (is_never b) ->
        let texts, _, _, inner = fn_body ~alone:true inner "" None e t ps res in
        let pre, v = value inner b in
        if nothing pre && v.k <> Eff && SS.is_empty inner.f.nonlocals then Some ([], { t = strf "lambda%s: %s" (match texts with [] -> "" | l -> " " ^ String.concat ", " (List.map fst l)) v.t; p = 0; k = Const }) else None
      | _ -> None in
  match try_lambda () with
  | Some r -> r
  | None ->
    let n = fresh_temp env hint "def" in
    (define env n None e t, atom n)

(* -- calls ----------------------------------------------------------------------------------- *)

(* What a match looks at. OCaml makes no tuple of the items of one written there, and works them out from the first to the last
   (unless a case takes an exception), where all else goes from the last to the first *)
and scrutinee env s = match s.exp_desc with
  | Texp_tuple l ->
    let pre, vs = arguments ~forward:true env (List.map (fun a -> (a, false)) l) in
    (pre, { t = "(" ^ String.concat ", " (List.map (paren 0) vs) ^ ")"; p = 14; k = kinds vs })
  | _ -> value env s

(* Arguments, worked out from the last to the first ([forward]: from the first); [lam]: whether a lambda will do *)
and arguments ?perm ?(forward = false) env (es : (expression * bool) list) : block * pe list =
  let n = List.length es in
  let place i = match perm with Some p -> List.nth p i | None -> i in
  let env = ref env in
  let items = (let l = List.mapi (fun i x -> (i, x)) es in if forward then l else List.rev l) |> List.map (fun (i, (e, lam)) ->
      let union_start = List.memq e !starts || (match e.exp_desc with
          | Texp_ifthenelse (_, _, Some _) -> String.contains (ty e.exp_type) '|'
          (* (ref None: Ref(None) alone says no type) *)
          | Texp_apply (f, [ (_, Some { exp_desc = Texp_construct (_, _, []); exp_type; _ }) ]) when std_ident f = Some "ref" -> String.contains (ty exp_type) '|'
          | _ -> false) in
      let e = plain_call e in
      let pre, v = match e.exp_desc with
        | Texp_function _ -> closure !env ~lam "fn" e e.exp_type
        | _ -> value !env e in
      (* (nothing, where a value of any type is: Some (f fd), f giving nothing) *)
      let pre, v = if is_unit e.exp_type && v.k = Eff then (pre @ [ L v.t ], atom "True") else (pre, v) in
      let pre, v = if union_start then let env', keep, v = spill !env "t" e.exp_type v in env := env'; (pre @ keep, v) else (pre, v) in
      List.iter (function
          | L s when String.contains s '=' ->
            (* the names this line gives, which a value computed before it must not write again *)
            let left = List.hd (String.split_on_char '=' s) in
            List.iter (fun part ->
                let n = List.hd (String.split_on_char ':' part) |> String.trim in
                if n <> "" && not (String.contains n ' ') && not (String.contains n '.') then env := enter !env n)
              (String.split_on_char ',' left)
          | B (h, _) when String.starts_with ~prefix:"def " h -> env := enter !env (List.hd (String.split_on_char '(' (String.sub h 4 (String.length h - 4))))
          | _ -> ()) pre;
      (place i, pre, v, e.exp_type)) in
  ignore n;
  arrange !env items

and apply ?result env f args : block * pe =
  match f.exp_desc with
  | Texp_ident (p, _, _) when (match List.rev (flat p) with _ :: "Tree_bytes" :: _ -> true | _ -> false) && full args -> tree_bytes env f (List.hd (List.rev (flat p))) (the args)
  | _ ->
  let args = keep_units (scheme f) args in
  (* (what one constructor gives a parameter of any type is named with the union's: the other arguments' types are to be it) *)
  if std_ident f = None then begin
    let open_params = List.map (fun p -> match T.get_desc p.pty with T.Tvar _ -> true | _ -> false) (fst (signature (scheme f))) in
    List.iteri (fun i (_, a) -> match a, List.nth_opt open_params i with
        | Some ({ exp_desc = Texp_construct _ | Texp_tuple _; _ } as a), Some true when narrow a && several_classes a.exp_type && not (List.memq a !starts) -> starts := a :: !starts
        | _ -> ()) args
  end;
  let ps0, args = library_params f args in
  note_start f args;
  match std_ident f with
  | _ when full args && (match staged f with Some n -> List.length args >= n | None -> false) ->
    let n = Option.get (staged f) in
    let own = first_params n f.exp_type and later = first_params (List.length args - n) (after n f.exp_type) in
    if List.length args > n && List.length later < List.length (fst (signature (after n f.exp_type))) then unsupported f.exp_loc "some of the arguments of what a call gives";
    let kept = List.filter (fun (_, p) -> not p.unit) (List.combine (the args) (own @ later)) in
    let pre, vs = arguments env (List.map (fun (a, p) -> (a, tvars p.pty [] = [])) kept) in
    raw_staged := true;
    let pf, f' = value env f in
    let k = List.length (List.filter (fun p -> not p.unit) own) in
    let c = call (paren 14 f') (List.filteri (fun i _ -> i < k) vs) in
    (pf @ pre, if List.length args = n then c else call c.t (List.filteri (fun i _ -> i >= k) vs))
  (* what the library gives is a function, which is called: (Lazy.force f) x *)
  | Some _ when full args && ps0 <> [] && List.length args > List.length ps0 && not (List.exists (fun p -> p.fmt) ps0) ->
    let np = List.length ps0 in
    let first = List.filteri (fun i _ -> i < np) args and rest = List.filteri (fun i _ -> i >= np) (the args) in
    let given = List.filter (fun a -> not (is_unit a.exp_type)) rest in
    let pre', vs = arguments env (List.map (fun a -> (a, false)) given) in
    let t = after np f.exp_type in
    let pre, g = apply ~result:t env f first in
    let _, keep, g = spill env "f" t g in
    (pre' @ pre @ keep, call g.t vs)
  | Some n when full args -> stdcall ?result ~params:ps0 env n f (the args)
  | _ when full args && (match f.exp_desc with Texp_ident (p, _, _) -> functor_of_path p <> None | _ -> false) ->
    (match f.exp_desc with
     | Texp_ident (p, _, _) ->
       (match functor_of_path p with Some (m, fa, op) -> functor_call ?result env m fa op f (the args) | None -> assert false)
     | _ -> assert false)
  | _ ->
    let ps = ps0 in
    let np = List.length ps in
    let has_format = List.exists (fun p -> p.fmt) ps in
    let nargs = List.length args in
    if has_format && nargs >= np && full args then begin
      let given = the args in
      let before = List.filteri (fun i _ -> i < np - 1) given and rest = List.filteri (fun i _ -> i >= np) given in
      let fmt = List.nth given (np - 1) in
      let keep = List.filteri (fun i _ -> not (List.nth ps i).unit) before in
      let pre, vs = arguments env (List.map (fun a -> (a, false)) (keep @ rest)) in
      let k = List.length keep in
      let first = List.filteri (fun i _ -> i < k) vs and vals = List.filteri (fun i _ -> i >= k) vs in
      let pm, msg = match format_bytes env fmt with
        | (p, Some fmt') ->
          (p, match vals with
             | [ a ] -> call ~k:Eff (rt "printf_one") [ fmt'; a ]
             | _ -> call ~k:Eff (rt "printf_bytes") [ fmt'; { t = "[" ^ String.concat ", " (List.map (paren 0) vals) ^ "]"; p = 14; k = kinds vals } ])
        | _ -> ([], message env fmt vals) in
      let pf, f' = value env f in
      (pf @ pre @ pm, call f'.t (first @ [ msg ]))
    end
    else if nargs > np && full args then begin
      let first = List.filteri (fun i _ -> i < np) args and rest = List.filteri (fun i _ -> i >= np) args in
      if np = 0 then unsupported f.exp_loc "a call of what has no function's type";
      let pre, g = apply env f first in
      let pre', vs = arguments env (List.map (fun a -> (a, false)) (the rest)) in
      if not (nothing pre') then unsupported f.exp_loc "a call of a call's result";
      (pre @ pre', call (paren 14 g) vs)
    end
    else if nargs < np || not (full args) then partial env f args ps
    else begin
      let given = List.filteri (fun i _ -> not (List.nth ps i).unit) (the args) in
      let kept = List.filter (fun p -> not p.unit) ps in
      List.iteri (fun i a -> if (List.nth ps i).unit then match (plain_call a).exp_desc with Texp_construct _ | Texp_ident _ -> () | _ -> unsupported a.exp_loc "a unit argument that does something") (the args);
      let items = List.map2 (fun a p -> (a, tvars p.pty [] = [])) given kept in
      let pre, vs = arguments env items in
      (* (a list or an option that a given module takes as a value of any type: Snakehead widens no `C | None` to a
         union of more classes, so its None and its class go one by one) *)
      let vs = match f.exp_desc with
        | Texp_ident (path, _, _) when List.exists (Hashtbl.mem given_modules) (flat path) ->
          List.map2 (fun v ((a, _), p) ->
              let text = ty a.exp_type in
              if (match T.get_desc p.pty with T.Tvar _ -> true | _ -> false) && text <> "None" && List.mem "None" (split_union text) then
                call ~k:v.k (registered ("any of " ^ text) "any_of" (fun n ->
                    [ B (strf "def %s(v: %s) -> %s:" n text (builtin "Obj.t" []), [ B ("if v is None:", [ L "return None" ]); L "return v" ]) ])) [ v ]
              else v) vs (List.combine items kept)
        | _ -> vs in
      let pf, f' = value env f in
      (* (a field that holds a function is no method: called by a name of its own) *)
      let pf, f' = match f.exp_desc with
        | Texp_ident _ -> (pf, f')
        | _ when f'.p = 14 && String.contains f'.t '.' -> let _, keep, g = spill env "f" f.exp_type f' in (pf @ keep, g)
        | _ -> (pf, f') in
      (pf @ pre, call (paren 14 f') vs)
    end

(* A call of Driver.Tree_bytes' *)
and tree_bytes env f name args : block * pe =
  codec_loc := f.exp_loc;
  let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in
  match name, vs with
  | "to_bytes", [ at; v ] -> (pre, call ~k:Eff (bytes_writer (List.nth args 1).exp_type) [ at; v ])
  | "digest", [ at; v ] -> (pre, call ~k:Eff (rt "digest_to_hex") [ call ~k:Eff (rt "digest_string") [ call ~k:Eff (bytes_writer (List.nth args 1).exp_type) [ at; v ] ] ])
  | "of_bytes", [ at; s; from ] -> (pre, call ~k:Eff (rt "Some") [ call ~k:Eff (bytes_reader (List.hd (snd (head (snd (signature f.exp_type)))))) [ at; s; from ] ])
  | "moved", _ -> (pre, none)   (* (what of_bytes gave has the reader's paths) *)
  | _ -> unsupported f.exp_loc "Tree_bytes.%s" name

(* some of the arguments: a function of the others *)
and partial env f args ps =
  let args = args @ List.init (List.length ps - List.length args) (fun _ -> (Asttypes.Nolabel, None)) in
  let inst, res = signature f.exp_type in
  let given = List.filter (fun (_, a) -> match (plain_call a).exp_desc with Texp_function _ -> false | _ -> not (is_unit a.exp_type)) (List.mapi (fun i a -> (i, a)) (the args)) in
  let given = List.map snd given in
  let pre, vs = arguments env (List.map (fun a -> (a, false)) given) in
  let env, pre, vs = List.fold_left2 (fun (env, pre, l) v a -> if v.k = Const then (env, pre, l @ [ v ]) else let env, b, v = spill env "t" a.exp_type v in (env, pre @ b, l @ [ v ])) (env, pre, []) vs given in
  let kept = List.map2 (fun v a ->
      let id = Ident.create_local "given" in
      Hashtbl.replace vars (Ident.unique_name id) { py = paren 14 v; owner = env.f; kind = Plain };
      (a, { a with exp_desc = Texp_ident (Path.Pident id, Location.mknoloc (Longident.Lident "given"), { T.val_type = a.exp_type; val_kind = Types.Val_reg; val_loc = a.exp_loc; val_attributes = []; val_uid = Uid.internal_not_actually_unique }) })) vs given in
  let missing = List.concat (List.map2 (fun (_, a) p -> if a = None then [ (p.lbl, p.pty) ] else []) args inst) in
  let e = make_function f.exp_loc f.exp_env missing res (fun l ->
      let l = ref l in
      { f with exp_desc = Texp_apply (f, List.map2 (fun (_, a) p -> match a with
            | Some a -> (p.lbl, Some (match List.assq_opt a kept with Some v -> v | None -> a))
            | None -> let x = List.hd !l in l := List.tl !l; (p.lbl, Some x)) args inst) }) in
  let pre', v = closure env ~lam:true "fn" e e.exp_type in
  (pre @ pre', v)

(* -- the standard library's functors ------------------------------------------------------------ *)

(* The argument module's hash or equal, when a Hashtbl.Make needs it as a function *)
and functor_fun env (fa : functor_app) name ~params ~res : block * pe =
  let items = match (unconstraint fa.farg).mod_desc with Tmod_structure s -> s.str_items | _ -> [] in
  let binding = List.find_map (fun it -> match it.str_desc with
      | Tstr_value (_, vbs) -> List.find_map (fun vb -> match vb.vb_pat.pat_desc with
            | Tpat_var (id, _, _) when Ident.name id = name -> Some vb | _ -> None) vbs
      | _ -> None) items in
  match binding with
  | Some vb ->
    (* what the signature of the functor gave the type (Hashtbl.hash, ( == )): the types are those here *)
    (match vb.vb_expr.exp_desc with
     | Texp_ident _ when tvars vb.vb_expr.exp_type [] <> [] ->
       let e = vb.vb_expr in
       let f = make_function e.exp_loc e.exp_env (List.map (fun t -> (Asttypes.Nolabel, t)) params) res (fun l ->
           { e with exp_desc = Texp_apply (e, List.map2 (fun t a -> (Asttypes.Nolabel, Some a)) params l) }) in
       value env f
     | _ -> value env (plain_call vb.vb_expr))
  | None ->
    (match (unconstraint fa.farg).mod_desc with
     | Tmod_ident (p, _) ->
       (match flat p with
        | [ u ] when Hashtbl.mem units u ->
          let i = load u in
          (match Hashtbl.find_opt i.values name with Some py -> ([], atom (qualify i py)) | None -> unsupported Location.none "the functor's %s" name)
        | _ -> unsupported Location.none "the functor's %s" name)
     | _ -> unsupported Location.none "the functor's %s" name)

and functor_call ?result env (m : modinfo) (fa : functor_app) op f args : block * pe =
  let loc = f.exp_loc in
  let fail () = unsupported loc "%s.%s with these arguments" (String.capitalize_ascii m.mname) op in
  let simple k g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in let v = g vs in (pre, { v with k = worse k v.k }) in
  let one g = simple Const (function [ a ] -> g a | _ -> fail ()) in
  let two g = simple Const (function [ a; b ] -> g a b | _ -> fail ()) in
  let three g = simple Const (function [ a; b; c ] -> g a b c | _ -> fail ()) in
  let act g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in (pre @ [ L (g vs) ], none) in
  let cmp () =
    (* (another module's functor: the comparison is written here too, whatever that module calls its own) *)
    match (if m.mname = !out_mod.mname then fa.fcmp else List.assq_opt fa !functor_compares) with
    | Some n -> n
    | None ->
      let t, home = match functor_elt m fa with Some x -> x | None -> unsupported loc "the type of a functor's argument" in
      (* (the comparison the argument module gives: its order may be another than the type's) *)
      (try
         let pre, v = Fun.protect ~finally:(fun () -> naming_helper := false) (fun () ->
             naming_helper := true;
             functor_fun { env with f = Option.value !module_frame ~default:env.f } fa "compare" ~params:[ t; t ] ~res:Predef.type_int) in
         if pre <> [] then functor_defs := pre :: !functor_defs;
         (if m.mname = !out_mod.mname then fa.fcmp <- Some v.t else functor_compares := (fa, v.t) :: !functor_compares);
         v.t
       with Unsupported _ -> within home (fun () -> comparer loc t)) in
  match fa.fkind with
  | FSet -> (match op with
      | "empty" -> ([], atom "[]")
      | "singleton" -> one (fun x -> call ~k:Const (rt "set_singleton") [ x ])
      (* (the set is first, for Snakehead takes the items' type from it: the item may be one constructor alone) *)
      | ("add" | "remove" | "mem") when List.length args = 2 ->
        let pre, vs = arguments ~perm:[ 1; 0 ] env (List.map (fun a -> (a, false)) args) in
        (match vs with
         | [ s; x ] -> let v = call ~k:Const (rt ("set_" ^ op)) [ s; x; atom (cmp ()) ] in (pre, { v with k = worse Const v.k })
         | _ -> fail ())
      | ("union" | "inter" | "diff" | "equal" | "compare" | "subset" | "disjoint") ->
        two (fun a b -> call ~k:Const (rt ("set_" ^ op)) [ a; b; atom (cmp ()) ])
      | ("is_empty" | "cardinal" | "min_elt" | "min_elt_opt" | "max_elt" | "max_elt_opt" | "choose") ->
        one (fun s -> call ~k:Const (rt ("set_" ^ op)) [ s ])
      | ("elements" | "to_list") -> one (fun s -> call ~k:Const (rt "set_elements") [ s ])
      | ("of_list" | "of_seq") -> one (fun l -> call ~k:Const (rt "set_of_list") [ l; atom (cmp ()) ])
      | "iter" -> act (function [ fn; s ] -> strf "%s(%s, %s, %s)" (rt "set_iter") s.t fn.t (cmp ()) | _ -> fail ())
      | "fold" -> simple Eff (function [ fn; s; a ] -> call ~k:Eff (rt "set_fold") [ s; a; fn; atom (cmp ()) ] | _ -> fail ())
      | ("filter" | "for_all" | "exists" | "find_first" | "find_first_opt" | "find_last" | "find_last_opt") ->
        simple Eff (function [ fn; s ] -> call ~k:Eff (rt ("set_" ^ op)) [ s; fn; atom (cmp ()) ] | _ -> fail ())
      | "partition" -> simple Eff (function [ fn; s ] -> call ~k:Eff (rt "set_partition") [ s; fn; atom (cmp ()) ] | _ -> fail ())
      | "split" -> two (fun x s -> call ~k:Const (rt "set_split") [ x; s; atom (cmp ()) ])
      | ("map" | "mapi" | "filter_map") -> simple Eff (function [ fn; s ] -> call ~k:Eff (rt ("set_" ^ op)) [ s; fn; atom (cmp ()) ] | _ -> fail ())
      | "concat" -> one (fun l -> call ~k:Const (rt "set_concat") [ l; atom (cmp ()) ])
      | _ -> unsupported loc "Set.%s" op)
  | FMap -> (match op with
      | "empty" -> ([], atom "[]")
      | "singleton" -> two (fun k v -> call ~k:Const (rt "map_singleton") [ k; v ])
      | "add" -> three (fun k v mm -> call ~k:Const (rt "map_add") [ k; v; mm; atom (cmp ()) ])
      | ("find" | "find_opt" | "mem" | "remove") -> two (fun k mm -> call ~k:Const (rt ("map_" ^ op)) [ k; mm; atom (cmp ()) ])
      | ("is_empty" | "cardinal" | "bindings" | "to_list" | "keys" | "values"
        | "min_binding" | "min_binding_opt" | "max_binding" | "max_binding_opt" | "choose" | "choose_opt") ->
        one (fun mm -> call ~k:Const (rt ("map_" ^ op)) [ mm ])
      | "of_list" -> one (fun l -> call ~k:Const (rt "map_of_list") [ l; atom (cmp ()) ])
      | "iter" -> act (function [ fn; mm ] -> strf "%s(%s, %s, %s)" (rt "map_iter") mm.t fn.t (cmp ()) | _ -> fail ())
      | "fold" -> simple Eff (function [ fn; mm; a ] -> call ~k:Eff (rt "map_fold") [ a; mm; fn; atom (cmp ()) ] | _ -> fail ())
      | ("filter" | "filter_map" | "map" | "mapi" | "for_all" | "exists"
        | "find_first" | "find_first_opt" | "find_last" | "find_last_opt" | "partition") ->
        simple Eff (function [ fn; mm ] -> call ~k:Eff (rt ("map_" ^ op)) [ mm; fn; atom (cmp ()) ] | _ -> fail ())
      | ("merge" | "union") -> simple Eff (function [ fn; a; b ] -> call ~k:Eff (rt ("map_" ^ op)) [ a; b; fn; atom (cmp ()) ] | _ -> fail ())
      | "update" -> simple Eff (function [ k; fn; mm ] -> call ~k:Eff (rt "map_update") [ k; mm; fn; atom (cmp ()) ] | _ -> fail ())
      | "split" -> two (fun k mm -> call ~k:Const (rt "map_split") [ k; mm; atom (cmp ()) ])
      | "equal" -> simple Eff (function [ eq; a; b ] -> call ~k:Eff (rt "map_equal") [ a; b; eq; atom (cmp ()) ] | _ -> fail ())
      | "compare" -> simple Eff (function [ c; a; b ] -> call ~k:Eff (rt "map_compare") [ a; b; c; atom (cmp ()) ] | _ -> fail ())
      | _ -> unsupported loc "Map.%s" op)
  | FHt -> (match op with
      | "create" ->
        let t, home = match functor_elt m fa with Some x -> x | None -> unsupported loc "the type of a functor's argument" in
        let ph, h = functor_fun env fa "hash" ~params:[ t ] ~res:Predef.type_int in
        let pe, e = functor_fun env fa "equal" ~params:[ t; t ] ~res:Predef.type_bool in
        let pre, _ = arguments env (List.map (fun a -> (a, false)) args) in
        (* (the table names the types of its keys and values: only a type written here tells the port's checker) *)
        let key = within home (fun () -> ty_arg t) in
        let value = match result with
          | Some r -> (match desc r with
              | T.Tconstr (p, l, _) when (match type_of_path p with Fun (_, g, "t") -> g == fa | _ -> false) ->
                (match List.rev l with v :: _ -> ty_arg v | [] -> "object")
              | _ -> "object")
          | None -> "object" in
        (pre @ ph @ pe, call ~k:Eff (generic (rt "Ht") [ key; value ]) [ h; e ])
      | ("add" | "replace") -> 
        let pre, vs = arguments env (List.map (fun a -> (as_arg a, false)) args) in
        (pre, call ~k:Eff (rt ("ht_" ^ op)) vs)
      | "remove" -> simple Eff (function [ t; k ] -> call ~k:Eff (rt "ht_remove") [ t; k ] | _ -> fail ())
      | ("find" | "find_opt" | "mem") -> two (fun t k -> call ~k:Const (rt ("ht_" ^ op)) [ t; k ])
      | "length" -> one (fun t -> call ~k:Const (rt "ht_length") [ t ])
      | "clear" | "reset" -> act (function [ t ] -> strf "%s(%s)" (rt ("ht_" ^ op)) t.t | _ -> fail ())
      | "copy" -> one (fun t -> call ~k:Eff (rt "ht_copy") [ t ])
      | "iter" -> act (function [ fn; t ] -> strf "%s(%s, %s)" (rt "ht_iter") t.t fn.t | _ -> fail ())
      | "fold" -> simple Eff (function [ fn; t; a ] -> call ~k:Eff (rt "ht_fold") [ t; a; fn ] | _ -> fail ())
      | ("replace_seq" | "add_seq") -> two (fun t seq -> call ~k:Eff (rt ("ht_" ^ op)) [ t; seq ])
      | _ -> unsupported loc "Hashtbl.%s" op)

(* a format written in a variable, as bytes: a literal, or one of two written out *)
and format_bytes env e : block * pe option =
  match format_text e with
  | Some s -> ([], Some (atom (bytes_literal s)))
  | None ->
    (match e.exp_desc with
     | Texp_ifthenelse (c, a, Some b) ->
       (match format_bytes env a, format_bytes env b with
        | (pa, Some a'), (pb, Some b') ->
          let pc, c' = value env c in
          (pc @ pa @ pb, Some { t = strf "%s if %s else %s" (paren 2 a') (paren 2 c') (paren 1 b'); p = 1; k = kinds [ c'; a'; b' ] })
        | _ -> ([], None))
     | _ -> ([], None))

(* a format written in a variable: the runtime reads it *)
and dynamic_message env fmt vals : block * pe = match fmt.exp_desc with
  (* (a function's own format, [let p fmt = bprintf b fmt]: its callers give the text made of it and its arguments) *)
  | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = Message; _ } -> true | _ -> false) ->
    if vals <> [] then unsupported fmt.exp_loc "arguments beside a function's own format";
    ([], atom (Option.get (find_var env i)).py)
  | _ ->
  let pf, f = match format_bytes env fmt with
    | (p, Some f) -> (p, f)
    | (_, None) -> value env fmt in
  match vals with
  | [ a ] -> (pf, call ~k:Eff (rt "printf_one") [ f; a ])
  | _ -> (pf, call ~k:Eff (rt "printf_bytes") [ f; { t = "[" ^ String.concat ", " (List.map (paren 0) vals) ^ "]"; p = 14; k = kinds vals } ])

(* The library: what Python writes itself, else a function of ocaml_rt.py, which takes functions last *)
and stdcall ?result ~params env n f args : block * pe =
  let loc = f.exp_loc in
  let args = if List.mem n [ "Hashtbl.add"; "Hashtbl.replace"; "ref"; "Array.make" ] then List.map as_arg args else args in
  let keyed = List.mem n [ "Hashtbl.add"; "Hashtbl.replace"; "Hashtbl.remove"; "Hashtbl.mem"; "Hashtbl.find"; "Hashtbl.find_opt"; "Hashtbl.find_all" ] in
  let simple k g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in let v = g vs in (pre, { v with k = worse k v.k }) in
  let two g = simple Const (function [ a; b ] -> g a b | _ -> unsupported loc "%s with other arguments" n) in
  let one g = simple Const (function [ a ] -> g a | _ -> unsupported loc "%s with other arguments" n) in
  let act g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in (pre @ [ L (g vs) ], none) in
  let first_type () = class_of (List.hd args).exp_type in
  let ps = params in
  let printf_names = [ "Printf.sprintf"; "Printf.eprintf"; "Printf.bprintf"; "Printf.ksprintf"; "Printf.printf";
                       "Format.asprintf"; "Format.printf"; "Format.eprintf"; "Format.fprintf" ] in
  let collection_names = [ "Queue.create"; "Stack.create"; "Hashtbl.create"; "Array.make";
                           "Buffer.create"; "Buffer.add_char"; "Buffer.add_string"; "Buffer.contents"; "Buffer.clear";
                           "List.mem"; "List.memq"; "List.assoc_opt"; "List.assq_opt"; "List.assoc"; "List.assq";
                           "List.mem_assoc"; "List.mem_assq"; "List.remove_assoc";
                           "Result.is_ok"; "Result.is_error"; "Result.map"; "Result.map_error"; "Result.bind";
                           "Array.mem"; "Hashtbl.hash" ] in
  if List.length args < List.length ps && not (String.starts_with ~prefix:"Printf." n) then partial env f (List.map (fun a -> (Asttypes.Nolabel, Some a)) args) ps
  else if List.mem n printf_names then std_printf env loc n args
  else if plainly_sorted n args then std_collections ?result env loc n f args
  else if List.mem n collection_names then std_collections ?result env loc n f args
  else
  let whole = { f with exp_desc = Texp_apply (f, List.map (fun a -> (Asttypes.Nolabel, Some a)) args) } in
  match n, args with
  (* (OCaml's int is 63 bits: every operation wraps, as it does there, but where it is known to have no need) *)
  | ("+" | "-" | "*"), [ a; b ] when wraps_nowhere whole -> two (binary n (if n = "*" then 11 else 10))
  | ("succ" | "pred"), [ a ] when wraps_nowhere whole -> one (fun a -> binary (if n = "succ" then "+" else "-") 10 a (atom "1"))
  | "+", _ -> two (fun a b -> call ~k:Const (rt "int_add") [ a; b ])
  | "-", _ -> two (fun a b -> call ~k:Const (rt "int_sub") [ a; b ])
  | "*", _ -> two (fun a b -> call ~k:Const (rt "int_mul") [ a; b ])
  | "/", _ -> two (fun a b -> call ~k:Read (rt "int_div") [ a; b ]) | "mod", _ -> two (fun a b -> call ~k:Read (rt "int_mod") [ a; b ])
  | "land", _ -> two (binary "&" 8) | "lor", _ -> two (binary "|" 6) | "lxor", _ -> two (binary "^" 7)
  | "lsl", [ a; b ] when wraps_nowhere whole && const_int b <> None -> ignore a; two (binary "<<" 9)
  | "lsl", _ -> two (fun a b -> call ~k:Const (rt "int_lsl") [ a; b ])
  | "asr", [ _; b ] when (match const_int b with Some k -> k >= 0 && k < 63 | None -> false) -> two (binary ">>" 9)
  | "lsr", [ _; b ] when (match const_int b with Some k -> k > 0 && k < 63 | None -> false) ->
    two (fun a b -> binary ">>" 9 (binary "&" 8 a (atom "0x7FFFFFFFFFFFFFFF")) b)
  | "asr", _ -> two (fun a b -> call ~k:Const (rt "int_asr") [ a; b ])
  | "lsr", _ -> two (fun a b -> call ~k:Const (rt "int_lsr") [ a; b ])
  | "/.", [ _; b ] when not (match b.exp_desc with Texp_constant (Const_float f) -> float_of_string f <> 0. | _ -> false) ->
    two (fun a b -> call ~k:Const (rt "float_div") [ a; b ])   (* (Python's raises ZeroDivisionError) *)
  | ("+." | "-." | "*." | "/."), _ -> two (binary (String.sub n 0 1) (if n = "+." || n = "-." then 10 else 11))
  | "~-", _ -> one (fun a -> call ~k:Const (rt "int_neg") [ a ])
  | "lnot", _ -> one (fun a -> { a with t = "~" ^ paren 12 a; p = 12 })
  | "succ", _ -> one (fun a -> call ~k:Const (rt "int_succ") [ a ])
  | "pred", _ -> one (fun a -> call ~k:Const (rt "int_pred") [ a ])
  | "abs", _ -> one (fun a -> call ~k:Const (rt "int_abs") [ a ])
  | "^", _ -> two (fun a b -> { t = paren 10 a ^ " + " ^ paren 10 b; p = 10; k = worse a.k b.k })
  | "not", _ ->
    one (fun a -> { a with t = "not " ^ paren 5 a; p = 4 })
  | ("&&" | "||"), [ a; b ] ->
    let word, p = if n = "&&" then ("and", 3) else ("or", 2) in
    let pa, a' = value env a in
    (* (the name is chosen before it is known to be needed: [b] is worked out once, for it may hold as much again) *)
    let t = fresh_temp env "ok" "bool" in
    let pb, b' = value (enter env t) b in
    if nothing pb then (Hashtbl.remove env.f.used t; (pa, { t = paren p a' ^ " " ^ word ^ " " ^ paren p b'; p; k = worse a'.k b'.k }))
    else begin
      (pa @ [ L (t ^ " = " ^ a'.t) ] @ if_ (if n = "&&" then atom t else { t = "not " ^ t; p = 4; k = Const }) (pb @ [ L (t ^ " = " ^ b'.t) ]) [], atom t)
    end
  | "=", [ a; b ] when is_none b -> let pre, a' = value env a in (pre, binary "is" 5 a' none)
  | "<>", [ a; b ] when is_none b -> let pre, a' = value env a in (pre, binary "is not" 5 a' none)
  | ("=" | "<>"), [ { exp_desc = Texp_apply (g, [ (_, Some s); (_, Some i); (_, Some k) ]); _ }; t ] when std_ident g = Some "String.sub" && whole_length k t ->
    (* the part is not made, to be compared alone *)
    let pre, vs = arguments env (List.map (fun a -> (a, false)) [ s; i; t ]) in
    (match vs with
     | [ s; i; t ] ->
       let c = call ~k:(worse s.k (worse i.k t.k)) (paren 14 s ^ ".startswith") (if i.t = "0" then [ t ] else [ t; i ]) in
       (pre, if n = "=" then c else { c with t = "not " ^ c.t; p = 4 })
     | _ -> assert false)
  (* (whether a list is empty needs no comparison of its items) *)
  | ("=" | "<>"), [ a; { exp_desc = Texp_construct (_, { cstr_name = "[]"; _ }, []); _ } ] when (match a.exp_desc with Texp_construct (_, { cstr_name = "::"; _ }, _) -> false | _ -> true) ->
    let pre, v = value env a in
    (match a.exp_desc with
     | Texp_construct (_, { cstr_name = "[]"; _ }, _) -> (pre, atom (if n = "=" then "True" else "False"))
     | _ -> (pre, binary (if n = "=" then "is" else "is not") 5 v none))
  (* (an option against None, or against one just made) *)
  | ("=" | "<>"), ([ a; { exp_desc = Texp_construct (_, { cstr_name = "None"; _ }, []); _ } ] | [ { exp_desc = Texp_construct (_, { cstr_name = "None"; _ }, []); _ }; a ])
    when fst (head (List.hd args).exp_type) = "option" ->
    let pre, v = value env a in
    (match a.exp_desc with
     | Texp_construct (_, { cstr_name = "Some"; _ }, _) when v.k <> Eff -> (pre, atom (if n = "=" then "False" else "True"))
     | Texp_construct _ -> (pre, atom (if n = "=" then "True" else "False"))
     | _ -> (pre, binary (if n = "=" then "is" else "is not") 5 v none))
  (* an exception is no other of its class to Python *)
  | ("=" | "<>"), [ a; { exp_desc = Texp_construct (_, ({ cstr_tag = Cstr_extension _; _ } as c), []); _ } ] ->
    let pre, v = value env a in
    let is = call ~k:v.k "isinstance" [ v; atom (fst (ctor_ref loc c)) ] in
    (pre, if n = "=" then is else { t = "not " ^ is.t; p = 4; k = is.k })
  | "=", _ -> if first_type () = Unknown then unsupported loc "= of values of any type"; two (binary "==" 5)
  | "<>", _ -> if first_type () = Unknown then unsupported loc "<> of values of any type"; two (binary "!=" 5)
  | "!=", _ when same_object (List.hd args).exp_type <> None ->
    two (fun a b -> { t = "not " ^ (call (Option.get (same_object (List.hd args).exp_type)) [ a; b ]).t; p = 4; k = Read })
  | "==", _ when same_object (List.hd args).exp_type <> None ->
    two (fun a b -> call ~k:Read (Option.get (same_object (List.hd args).exp_type)) [ a; b ])
  | "String.equal", _ -> two (binary "==" 5)
  | "List.length", [ { exp_desc = Texp_construct (_, { cstr_name = "[]"; _ }, []); _ } ] -> ([], atom "0")
  (* (a variable that was just emptied is None to Snakehead, which says no type of items: it goes through a function that does) *)
  | ("List.rev" | "List.length"), [ { exp_desc = Texp_field (_, _, { lbl_mut = Mutable; _ }); _ } as a ]
  | ("List.rev" | "List.length"), [ { exp_desc = Texp_apply ({ exp_desc = Texp_ident (Path.Pdot (_, "!"), _, _); _ }, _); _ } as a ]
    when tvars a.exp_type [] = [] ->
    let text = ty a.exp_type in
    let whole = whole_of text in
    one (fun a -> call ~k:Const (std_function loc n) [ call ~k:Read whole [ a ] ])
  (* a value of any type that a module which is given holds, as one of the type it is known to have *)
  | "Obj.obj", [ _ ] when Hashtbl.length given > 0 && result <> None ->
    let t = Option.get result in
    let text = ty t and any = builtin "Obj.t" [] in
    let whole = match desc t with
      | T.Tconstr (p, args, _) -> (match type_of_path p with User (m, _, ({ kind = Union cs; _ } as i)) -> union_text m i cs args | _ -> text)
      | _ -> text in
    let cls s = match String.index_opt s '[' with Some i -> String.sub s 0 i | None -> s in
    let f = registered ("cast " ^ text) "cast" (fun n ->
        [ B (strf "def %s(v: %s) -> %s:" n any text,
             (if List.mem "None" (split_union whole) then [ B ("if v is None:", [ L "return None" ]) ] else [])
             @ [ B (strf "if isinstance(v, %s):"
                    (match List.filter (( <> ) "None") (split_union whole) with [ c ] -> cls c | l -> "(" ^ String.concat ", " (List.map cls l) ^ ")"), [ L "return v" ]);
               L ("raise " ^ rt "Unreachable" ^ "()") ]) ]) in
    one (fun v -> call ~k:Const f [ v ])
  | "==", _ -> two (binary (if first_type () = Pointer then "is" else "==") 5)
  | "!=", _ -> two (binary (if first_type () = Pointer then "is not" else "!=") 5)
  | ("<" | "<=" | ">" | ">="), _ ->
    if first_type () = Number || first_type () = Bytes then two (binary n 5)
    else let c = comparer loc (List.hd args).exp_type in two (fun a b -> binary n 5 (call ~k:Const c [ a; b ]) (atom "0"))
  | ("compare" | "String.compare" | "Int.compare" | "Char.compare"), _ ->
    (match first_type () with
     | Number when fst (head (List.hd args).exp_type) = "float" -> two (fun a b -> call ~k:Const (rt "compare_float") [ a; b ])
     | Number -> two (fun a b -> call ~k:Const (rt "compare_int") [ a; b ])
     | Bytes -> two (fun a b -> call ~k:Const (rt "compare_bytes") [ a; b ])
     | _ -> let c = comparer loc (List.hd args).exp_type in two (fun a b -> call ~k:Const c [ a; b ]))
  | ("min" | "max"), _ when first_type () = Number -> two (fun a b -> call ~k:Const n [ a; b ])
  | ("Option.is_some" | "Option.is_none"), [ { exp_desc = Texp_construct (_, { cstr_name = "None"; _ }, _); _ } ] -> ([], atom (if n = "Option.is_none" then "True" else "False"))
  | ("min" | "max"), _ when first_type () = Bytes || first_type () = Pointer ->
    let c = comparer loc (List.hd args).exp_type in two (fun a b -> call ~k:Const (rt (n ^ "_of")) [ a; b; atom c ])
  | "!", [ r ] ->
    (match r.exp_desc with
     | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = RefVar; _ } -> true | _ -> false) -> ([], atom ~k:Read (Option.get (find_var env i)).py)
     | _ -> let pre, r = value env r in (pre, atom ~k:(worse Read r.k) (paren 14 r ^ ".v")))
  | ":=", _ -> (stmt env Drop { f with exp_desc = Texp_apply (f, List.map (fun a -> (Asttypes.Nolabel, Some a)) args); exp_type = f.exp_type }, none)
  | ("incr" | "decr"), [ r ] ->
    (match r.exp_desc with
     | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = RefVar; _ } -> true | _ -> false) ->
       let x = Option.get (find_var env i) in
       if x.owner != env.f then env.f.nonlocals <- SS.add x.py env.f.nonlocals;
       if Hashtbl.mem small (Ident.unique_name i) then ([ L (x.py ^ if n = "incr" then " += 1" else " -= 1") ], none)
       else ([ L (strf "%s = %s(%s)" x.py (rt (if n = "incr" then "int_succ" else "int_pred")) x.py) ], none)
     | _ -> let pre, r = value env r in (pre @ [ L (strf "%s.v = %s(%s.v)" (paren 14 r) (rt (if n = "incr" then "int_succ" else "int_pred")) (paren 14 r)) ], none))
  | "ref", _ -> one (fun a -> call ~k:Const (rt "Ref") [ a ])
  | ("float_of_int" | "Int64.to_float" | "float"), _ -> one (fun a -> call ~k:Const "float" [ a ])
  | ("int_of_float" | "truncate"), _ -> one (fun a -> call ~k:Read "int" [ a ])
  | ("fabs" | "abs_float" | "Float.abs" | "Int64.abs"), _ -> one (fun a -> call ~k:Const "abs" [ a ])
  | ("~-." | "Float.neg"), _ -> one (fun a -> { a with t = "-" ^ paren 12 a; p = 12 })
  | "ignore", [ a ] -> (stmt env Drop a, none)
  | ("Char.code" | "Char.unsafe_chr" | "Uchar.of_char" | "Uchar.to_int" | "Int64.of_int" | "Int64.to_int" | "Fun.id"), _ -> one (fun a -> a)
  | ("fst" | "snd"), _ -> one (fun a -> atom ~k:a.k (paren 14 a ^ (if n = "fst" then "[0]" else "[1]")))
  | ("String.length" | "Array.length" | "Buffer.length" | "Bytes.length"), _ -> simple (if n = "Buffer.length" then Read else Const) (function [ a ] -> call ~k:Const "len" [ a ] | _ -> assert false)
  | ("String.get" | "String.unsafe_get" | "Array.get" | "Array.unsafe_get" | "Bytes.get" | "Bytes.unsafe_get"), _ ->
    simple Read (function [ a; i ] -> atom ~k:(worse a.k i.k) (paren 14 a ^ "[" ^ i.t ^ "]") | _ -> assert false)
  | ("Array.set" | "Array.unsafe_set" | "Bytes.set" | "Bytes.unsafe_set"), _ -> act (function [ a; i; v ] -> strf "%s[%s] = %s" (paren 14 a) i.t v.t | _ -> assert false)
  | "String.sub", [ _; _; _ ] ->
    simple Const (function
        | [ s; a; n ] when a.k <> Eff && a.p = 14 || int_of_string_opt a.t <> None ->
          let suffix = " - " ^ a.t in
          let stop = if a.t = "0" then n
            else if n.p = 10 && String.ends_with ~suffix n.t then { n with t = String.sub n.t 0 (String.length n.t - String.length suffix); p = 14 }
            else binary "+" 10 a n in
          atom ~k:(kinds [ s; a; n ]) (strf "%s[%s:%s]" (paren 14 s) (if a.t = "0" then "" else a.t) stop.t)
        | l -> call ~k:Const (rt "string_sub") l)
  | "String.contains", _ -> two (fun s c -> binary "in" 5 c s)
  | "In_channel.with_open_bin", [ p; g ] when std_ident g = Some "In_channel.input_all" ->
    let pre, p = value env p in (pre, call (rt "read_file") [ p ])
  | "Out_channel.with_open_bin", [ p; g ] ->
    let pre, p' = value env p in
    (match peel g with
     | [ _ ], Expr body ->
       (match body.exp_desc with
        | Texp_apply (f, [ (_, Some _); (_, Some data) ]) when std_ident f = Some "output_string" ->
          let pd, d = value env data in (pre @ pd, call ~k:Eff (rt "write_file") [ p'; d ])
        | Texp_apply (f, [ (_, Some _); (_, Some data) ]) when std_ident f = Some "Buffer.output_buffer" ->
          let pd, d = value env data in (pre @ pd, call ~k:Eff (rt "write_file") [ p'; call "bytes" [ d ] ])
        | _ -> unsupported loc "Out_channel.with_open_bin with this function")
     | _ -> unsupported loc "Out_channel.with_open_bin with this function")
  (* (the program's own input and output are Python's) *)
  | "flush", [ a ] when List.mem (std_ident a) [ Some "stdout"; Some "stderr" ] -> ([ L (rt "flush_std" ^ "()") ], none)
  | "set_binary_mode_out", [ a; _ ] when List.mem (std_ident a) [ Some "stdout"; Some "stderr" ] -> ([], none)
  (* (by the module that stands for Host_unix, where there is one: a signal's function runs while it waits) *)
  | "In_channel.input_all", [ a ] when std_ident a = Some "stdin" -> ([], call ~k:Eff (of_host "stdin_all") [])
  | "In_channel.input_line", [ a ] when std_ident a = Some "stdin" -> ([], call ~k:Eff (of_host "stdin_line") [])
  (* (a character is its code here; a constant one is written as it is, any other is Char.chr's check) *)
  | "Char.chr", [ { exp_desc = Texp_constant _; _ } ] -> one (fun a -> a)
  | ("string_of_int" | "Int.to_string"), _ -> one (fun a -> call ~k:Const (rt "string_of_int") [ a ])
  | _ ->
    (* functions last, so that the values before them give a lambda its types *)
    (* (what the library declares a function: a function given as a value of any type, Queue.push f q, is a value) *)
    let declared = fst (signature (scheme f)) in
    let last = List.mapi (fun i a -> is_arrow a.exp_type && (List.length declared <> List.length args || is_arrow (List.nth declared i).pty)) args in
    let k = List.length (List.filter not last) in
    let perm = List.mapi (fun i fn -> let before = List.filteri (fun j x -> j < i && x = fn) last in if fn then k + List.length before else List.length before) last in
    let g = std_function loc n in
    let key_ty = match args with _ :: k :: _ -> k.exp_type | _ -> Predef.type_int in
    let args = List.map (fun a -> match a.exp_desc with
        | Texp_construct (_, { cstr_name = "()"; _ }, _) -> None
        (* (Sys.getcwd as a value: fun x -> Sys.getcwd x) *)
        | Texp_ident (Path.Pident i, _, _) when (match Hashtbl.find_opt vars (Ident.unique_name i) with Some { kind = Unit; _ } -> true | _ -> false) -> None
        | _ -> Some a) args in
    if List.mem None args then (let pre, vs = arguments env (List.map (fun a -> (a, false)) (List.filter_map Fun.id args)) in (pre, call g vs))
    else
      let pre, vs = arguments ~perm env (List.map (fun a -> (Option.get a, true)) args) in
      (* (a table's key stays as it is, for the keys it gives back; the text it is bucketed by comes beside it) *)
      let g, pre, vs = if keyed then match vs with
        | tbl :: k :: r ->
          let env, pre, k = if k.k = Const then (env, pre, k) else let env, b, k = spill env "k" key_ty k in (env, pre @ b, k) in
          (* (the OCaml hash of the key, or its text where its type is only known at run time; the text says
             whether two keys are the same, the key itself is what iteration gives back) *)
          (* (a string is its own text: nothing is made to look it up) *)
          (* (an integer is in the hash, above OCaml's bits, and has no text but where it is too long for that) *)
          let whole = class_of key_ty = Number && fst (head key_ty) <> "float" in
          let same = if (not whole) && class_of key_ty = Pointer && hashable [] key_ty then same_key loc key_ty else None in
          let kt = if same <> None then "b\"\"" else if class_of key_ty = Bytes then k.t else if whole then strf "%s(%s)" (rt "int_key_text") k.t
            else try key_text loc key_ty k.t with Unsupported _ -> try part_key_text loc key_ty k.t with Unsupported _ -> strf "%s(%s)" (rt "any_key_text") k.t in
          let h = if whole then call ~k:Const (rt "int_key") [ k ] else match hasher loc key_ty with
            | Some n -> call ~k:Const n [ k ]
            | None -> call ~k:Const (rt "hash_bytes") [ atom kt ] in
          (match same with
           | Some same when n <> "Hashtbl.add" -> (rt ("hashtbl_" ^ String.sub n 8 (String.length n - 8) ^ "_by"), pre, tbl :: k :: h :: atom same :: r)
           | _ -> (g, pre, tbl :: k :: h :: atom kt :: r))
        | _ -> (g, pre, vs) else (g, pre, vs) in
      let quiet = List.exists (fun p -> String.starts_with ~prefix:p n) [ "String."; "Char."; "Uchar."; "Int64."; "List.length"; "List.rev"; "List.mem"; "Filename." ] && not (List.mem true last) in
      (pre, call ~k:(if quiet then Const else Eff) g vs)

(* formats: Printf's and Format's, whose text is read where it is written or at run time *)
and std_printf env loc n args : block * pe =
  match n, args with
  | "Printf.sprintf", fmt :: rest ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let pm, msg = match format_text fmt with Some _ -> ([], message env fmt vs) | None -> dynamic_message env fmt vs in
    (pre @ pm, msg)
  | "Printf.eprintf", fmt :: rest ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let pm, msg = match format_text fmt with Some _ -> ([], message env fmt vs) | None -> dynamic_message env fmt vs in
    (pre @ pm, { t = strf "%s(%s)" (rt "eprintf_bytes") msg.t; p = 14; k = Eff })
  | "Printf.bprintf", buf :: fmt :: rest ->
    let pb, b = value env buf in
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let pm, msg = match format_text fmt with Some _ -> ([], message env fmt vs) | None -> dynamic_message env fmt vs in
    (pb @ pre @ pm, { t = strf "%s.extend(%s)" (paren 14 b) msg.t; p = 14; k = Eff })
  | "Printf.ksprintf", k :: fmt :: rest ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let msg = message env fmt vs in
    (match peel k with
     | [ { pat = Some p; _ } ], Expr body ->
       let env, b = destructure env p msg in
       if is_never body then (pre @ b @ stmt env Drop body, none) else let pre', v = value env body in (pre @ b @ pre', v)
     | _ when List.mem (std_ident k) [ Some "failwith"; Some "invalid_arg" ] ->
       (pre @ [ L (strf "raise %s(%s)" (rt (if std_ident k = Some "failwith" then "Failure" else "InvalidArgument")) msg.t) ], none)
     | _ -> let pk, k = value env k in (pk @ pre, call (paren 14 k) [ msg ]))
  | "Printf.printf", fmt :: rest ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let pm, msg = match format_text fmt with Some _ -> ([], message env fmt vs) | None -> dynamic_message env fmt vs in
    (pre @ pm, call ~k:Eff (rt "print_bytes") [ msg ])
  (* Format's own formats: boxes and breaks are directives in the text, read at run time *)
  | ("Format.asprintf" | "Format.printf" | "Format.eprintf" | "Format.fprintf"), _ ->
    let out, fmt, rest = match n, args with
      | "Format.fprintf", out :: fmt :: rest -> (Some out, fmt, rest)
      | _, fmt :: rest -> (None, fmt, rest)
      | _ -> unsupported loc "%s without a format" n in
    (match format_text fmt with
     | None -> unsupported loc "%s with a format that is not written out" n
     | Some text ->
       let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
       let pl, l = object_list env vs in
       let f = atom (bytes_literal text) in
       (match out with
        | Some out ->
          let po, o = value env out in
          (po @ pre @ pl, call ~k:Eff (rt "format_fprintf") [ o; f; l ])
        | None ->
          let g = match n with "Format.asprintf" -> rt "format_asprintf" | "Format.printf" -> rt "format_printf" | _ -> rt "format_eprintf" in
          (pre @ pl, call ~k:Eff g [ f; l ])))
  | _ -> unsupported loc "%s with this format" n

(* the collections: lists, arrays, buffers, queues, stacks, results, and a table's hash *)
and std_collections ?result env loc n f args : block * pe =
  let simple k g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in let v = g vs in (pre, { v with k = worse k v.k }) in
  let one g = simple Const (function [ a ] -> g a | _ -> unsupported loc "%s with other arguments" n) in
  let act g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in (pre @ [ L (g vs) ], none) in
  match n, args with
  | "Queue.create", _ ->
    let t = match result with Some r -> (match desc r with T.Tconstr (_, [ a ], _) -> ty_arg a | _ -> "object") | None -> "object" in
    ([], call ~k:Eff (generic (rt "Queue") [ t ]) [ atom "[]" ])
  | "Stack.create", _ ->
    let t = match result with Some r -> (match desc r with T.Tconstr (_, [ a ], _) -> ty_arg a | _ -> "object") | None -> "object" in
    ([], call ~k:Eff (generic (rt "Stack") [ t ]) [ atom "[]" ])
  | "Hashtbl.create", _ ->
    (* (the table is made where its types are written: the bucket array of OCaml's size; the size is the last
       argument, a ?random: before it) *)
    let n = List.hd (List.rev args) in
    let k = match desc (snd (signature f.exp_type)) with T.Tconstr (_, l, _) -> l | _ -> [] in
    let ky, vy = match k with [ a; b ] -> (ty_arg a, ty_arg b) | _ -> ("object", "object") in
    let pre, v = value env n in
    let s = fresh_temp env "size" "int" in
    let b = fresh_temp env "buckets" (strf "list[%s[%s, %s] | None]" (rt "Binding") ky vy) in
    (pre @ [ L (strf "%s = %s(%s)" s (rt "hashtbl_size") v.t);
             L (strf "%s: list[%s[%s, %s] | None] = [None] * %s" b (rt "Binding") ky vy s) ],
     call ~k:Eff (generic (rt "Hashtbl") [ ky; vy ]) [ atom "0"; atom b; atom s ])
  | "Array.make", _ -> simple Read (function [ n; x ] -> binary "*" 11 (atom ("[" ^ x.t ^ "]")) n | _ -> assert false)
  | "Buffer.create", _ -> ([], { (call "bytearray" []) with k = Eff })
  | "Buffer.add_char", _ -> act (function [ b; c ] -> strf "%s.append(%s)" (paren 14 b) c.t | _ -> assert false)
  | ("Buffer.add_string" | "Buffer.add_buffer"), _ -> act (function [ b; s ] -> strf "%s.extend(%s)" (paren 14 b) s.t | _ -> assert false)
  | "Buffer.contents", _ -> simple Read (function [ b ] -> call ~k:Const "bytes" [ b ] | _ -> assert false)
  | "Buffer.clear", _ -> act (function [ b ] -> strf "%s.clear()" (paren 14 b) | _ -> assert false)
  (* (integers and strings by OCaml's own order: Python's) *)
  | ("List.sort" | "List.stable_sort" | "List.fast_sort" | "List.sort_uniq"), [ _; l ] ->
    let pre, l = value env l in
    let of_type = (match desc (List.nth args 1).exp_type with T.Tconstr (_, [ a ], _) when fst (head a) = "int" -> "_int" | _ -> "_text") in
    (pre, call ~k:Read (rt ((if n = "List.sort_uniq" then "list_sort_uniq" else "list_sort") ^ of_type)) [ l ])
  (* (of the list with nothing in it, which has no items' type: a function's argument, where it is written at its call) *)
  | ("List.mem" | "List.memq"), [ x; { exp_desc = Texp_construct (_, { cstr_name = "[]"; _ }, []); _ } ] ->
    let pre, v = value env x in
    ((if v.k = Const then pre else pre @ [ L v.t ]), atom "False")
  | ("List.mem" | "List.memq" | "List.assoc_opt" | "List.assq_opt" | "List.assoc" | "List.assq" | "List.mem_assoc" | "List.mem_assq" | "List.remove_assoc"), [ x; _ ] ->
    let t = x.exp_type in
    let same = String.ends_with ~suffix:"q" n || String.starts_with ~prefix:"List.assq" n in
    let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in
    let x', l = match vs with [ x; l ] -> (x, l) | _ -> assert false in
    let env, keep, x' = if x'.k = Const && not (String.contains x'.t '(') then (env, [], x') else spill env "x" t x' in
    let name = if x'.t = "y" then "z" else "y" in
    let test = if same && class_of t = Pointer && same_object t <> None then call ~k:Read (Option.get (same_object t)) [ atom name; x' ]
      else if x'.t = "None" || (same && class_of t = Pointer) then binary "is" 5 (atom name) x' else binary "==" 5 (atom name) x' in
    let of_type = match fst (head t) with "int" -> Some "_int" | "string" -> Some "_text" | _ -> None in
    if of_type <> None then
      (* (of integers and strings: no function to ask) *)
      let g = match n with "List.mem" | "List.memq" -> "list_mem" | "List.assoc_opt" | "List.assq_opt" -> "list_assoc_opt" | "List.assoc" | "List.assq" -> "list_assoc" | "List.remove_assoc" -> "list_remove_assoc" | _ -> "list_mem_assoc" in
      (pre @ keep, call ~k:Read (rt (g ^ Option.get of_type)) [ l; x' ])
    else
    let g = match n with "List.mem" | "List.memq" -> "list_exists" | "List.assoc_opt" | "List.assq_opt" -> "list_assoc_opt" | "List.assoc" | "List.assq" -> "list_assoc" | "List.remove_assoc" -> "list_remove_assoc" | _ -> "list_mem_assoc" in
    (pre @ keep, call ~k:Read (rt g) [ l; { t = strf "lambda %s: %s" name test.t; p = 0; k = Const } ])
  | ("Result.is_ok" | "Result.is_error"), [ r ] ->
    let t = r.exp_type in
    let pre, v = value env r in
    let env, keep, v = spill env "r" t v in
    (pre @ keep, { t = strf "isinstance(%s, %s)" (paren 0 v) (rt (if n = "Result.is_ok" then "Ok" else "Error")); p = 14; k = Read })
  | ("Result.map" | "Result.map_error" | "Result.bind"), [ fn; r ] ->
    (* (the result is named, with its union's type: that is where the error's type is known from) *)
    let t = r.exp_type in
    let pre, vs = arguments env [ (r, false); (fn, true) ] in
    (match vs with
     | [ r; fn ] ->
       let env, keep, r = spill env "r" t r in
       let g = match n with "Result.map" -> "result_map" | "Result.map_error" -> "result_map_error" | _ -> "result_bind" in
       (pre @ keep, call ~k:Eff (rt g) [ r; fn ])
     | _ -> assert false)
  | "Array.mem", [ x; _ ] ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in
    let x', l = match vs with [ x; l ] -> (x, l) | _ -> assert false in
    (pre, call ~k:Read (rt "array_mem") [ x'; l; { t = "lambda e, x: e == x"; p = 0; k = Const } ])
  | "Hashtbl.hash", [ x ] ->
    let pre, v = value env x in
    (match hasher loc x.exp_type with
     | Some n -> (pre, call ~k:Const n [ v ])
     | None ->
       let kt = try key_text loc x.exp_type v.t with Unsupported _ -> "" in
       (* (a value that may hold itself: as OCaml, only so much of it is looked at) *)
       let kt = if kt <> "" then kt else Option.value (brief_text loc 3 x.exp_type v.t) ~default:"" in
       (pre, if kt = "" then call ~k:Const (rt "hash_any") [ v ] else call ~k:Const (rt "hash_bytes") [ atom kt ]))
  | _ -> unsupported loc "%s with these arguments" n

(* a constructor's value: a class, a list's cons, an option's Some *)
and value_construct env e (c : T.constructor_description) args : block * pe =
  let loc = e.exp_loc in
  match c.cstr_name, args with
     | "()", [] -> ([], none)
     | "true", [] -> ([], atom "True") | "false", [] -> ([], atom "False")
     | "None", [] when fst (head e.exp_type) = "option" -> ([], none)
     | "[]", [] -> ([], none)
     | "Some", [ a ] when fst (head e.exp_type) = "option" -> let pre, vs = arguments env [ (as_arg a, false) ] in (pre, call ~k:Const (of_union "Some" e.exp_type a) vs)
     | "::", _ when (match items e with Some (_ :: _ :: _) -> true | _ -> false) ->
       let l = Option.get (items e) in
       let pre, vs = arguments env (List.map (fun a -> (a, false)) l) in
       if List.length l <= 8 && not (List.exists narrow l) then
         (pre, List.fold_right (fun v rest -> call ~k:Const (rt "Cons") [ v; rest ]) vs none)
       else
       let whole = { t = "[" ^ String.concat ", " (List.map (paren 0) vs) ^ "]"; p = 14; k = kinds vs } in
       if List.exists narrow l then
         let n = fresh_temp env "items" "list" in
         (pre @ [ L (strf "%s: list[%s] = %s" n (ty_arg (List.hd l).exp_type) whole.t) ], call ~k:Const (rt "of_array") [ atom n ])
       else (pre, call ~k:Const (rt "of_array") [ whole ])
     | "Nil", [] when fst (head e.exp_type) = "Stdlib.Seq.node" -> ([], none)
     | "Cons", [ a; _ ] when fst (head e.exp_type) = "Stdlib.Seq.node" ->
       let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in (pre, call ~k:Const (of_union "Cons" e.exp_type a) vs)
     | "::", l -> let pre, vs = arguments env (List.map (fun a -> (a, false)) l) in (pre, call ~k:Const (of_union "Cons" e.exp_type (List.hd l)) vs)
     | _, [] when (match c.cstr_tag with Cstr_extension _ -> false | _ -> true) -> let _, s = ctor_ref loc c in ([], atom (Option.get s))
     (* (C { r with f = x }, r being an inline record of the same constructor: its object with what changes) *)
     | _, [ { exp_desc = Texp_record { fields; extended_expression = Some r; _ }; _ } ] when c.cstr_inlined <> None ->
       let l = Array.to_list fields |> List.filter_map (fun ((l : T.label_description), d) -> match d with Overridden (_, e) -> Some (field l.lbl_name, e) | Kept _ -> None) in
       let pr, r' = value env r in
       let env, keep, r' = if String.contains r'.t '.' || String.contains r'.t '(' then spill env "r" e.exp_type r' else (env, [], r') in
       let pre, vs = arguments env (List.map (fun (_, a) -> (a, false)) l) in
       (pr @ keep @ pre, call ~k:Const (std "replace") (r' :: List.map2 (fun (n, _) v -> { v with t = n ^ "=" ^ v.t }) l vs))
     | _ ->
       let args = match args with [ { exp_desc = Texp_record { fields; extended_expression = None; _ }; _ } ] when c.cstr_inlined <> None ->
         Array.to_list fields |> List.map (fun (_, d) -> match d with Overridden (_, e) -> e | Kept _ -> assert false) | l -> l in
       let args = if List.mem c.cstr_name [ "Ok"; "Error"; "Left"; "Right" ] && List.length (snd (head e.exp_type)) = 2 then List.map as_arg args else args in
       let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in
       let cls = match snd (head e.exp_type), args with
         | [ t; _ ], [ a ] when c.cstr_name = "Ok" && narrow a -> generic (rt "Ok") [ ty_arg t ]
         | [ _; t ], [ a ] when c.cstr_name = "Error" && narrow a -> generic (rt "Error") [ ty_arg t ]
         (* (one of a union's classes where the type's variable is the union: Finished (Text s)) *)
         | _ when List.exists narrow args -> generic (fst (ctor_ref loc c)) (ctor_types e.exp_type c)
         | _ -> fst (ctor_ref loc c) in
       (pre, call ~k:Const cls vs)

(* a record's value, over the fields given and (`{ r with .. }`) the record it starts from *)
and value_record env e fields extended : block * pe =
  let loc = e.exp_loc in
  match extended with
  | None ->
    let c, names = record_of loc e.exp_type in
    let l = Array.to_list fields |> List.map (fun ((l : T.label_description), d) -> match d with Overridden (_, e) -> (List.assoc l.lbl_name names, e) | Kept _ -> assert false) in
    let pre, vs = arguments env (List.map (fun (_, a) -> (a, false)) l) in
    (pre, call ~k:Const c (List.map2 (fun (n, _) v -> { v with t = n ^ "=" ^ v.t }) l vs))
  | Some r ->
    let _, names = record_of loc e.exp_type in
    let l = Array.to_list fields |> List.filter_map (fun ((l : T.label_description), d) -> match d with Overridden (_, e) -> Some (List.assoc l.lbl_name names, e) | Kept _ -> None) in
    let pr, r' = value env r in
    let env, pr, r' = if String.contains r'.t '.' || String.contains r'.t '(' then let env, b, r' = spill env "r" r.exp_type r' in (env, pr @ b, r') else (env, pr, r') in
    let pre, vs = arguments env (List.map (fun (_, a) -> (a, false)) l) in
    (pr @ pre, call ~k:Const (std "replace") (r' :: List.map2 (fun (n, _) v -> { v with t = n ^ "=" ^ v.t }) l vs))

(* -- values ---------------------------------------------------------------------------------- *)

and value env e : block * pe =
  let e = plain_call e in
  let env = { env with tail = None } in
  let loc = e.exp_loc in
  let through hint =
    (* statements that leave the value in a variable *)
    let t = ty e.exp_type in
    let n = fresh_temp env hint t in
    (stmt (enter env n) (Set (n, t, ref true)) e, atom n) in
  let raw = !raw_staged in
  raw_staged := false;
  match e.exp_desc with
  | _ when is_never e -> (stmt env Drop e, none)
  (* handed on as a value: a function of all the parameters, as its type says. That is one that does what it does later, so it is
     for what writes to a buffer alone, which is given with the rest *)
  | Texp_ident _ when not raw && staged e <> None ->
    (match desc (after (Option.get (staged e)) e.exp_type) with
     | T.Tarrow (_, b, r, _) when fst (head b) = "Stdlib.Buffer.t" && is_unit r -> ()
     | _ -> unsupported loc "a function as a value that does something before it gives a function");
    let ps, res = signature e.exp_type in
    closure env ~lam:true "fn" (make_function loc e.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l -> { e with exp_desc = Texp_apply (e, List.map2 (fun p x -> (p.lbl, Some x)) ps l) })) e.exp_type
  | Texp_ident (Path.Pident i, _, _) when Hashtbl.mem vars (Ident.unique_name i) ->
    let v = Option.get (find_var env i) in ([], atom v.py)
  | Texp_ident (Path.Pident i, _, _) ->
    (match Hashtbl.find_opt !out_mod.stamps (Ident.unique_name i) with
     | Some n -> ([], atom (variant !out_mod n e.exp_type))
     | None ->
       if Hashtbl.mem !out_mod.valiases (Ident.unique_name i) then named env loc e (vflat (Path.Pident i))
       else match Hashtbl.find_opt !out_mod.included_values (Ident.name i) with
         | Some (oi, py) -> ([], atom (qualify oi py))
         | None -> unsupported loc "the name %s" (Ident.name i))
  | Texp_ident (p, _, _) ->
    (match functor_of_path p with
     | Some (_, fa, "empty") when fa.fkind <> FHt ->
       (* (an empty list written out, with its type: the port's checker has nothing else to infer it from) *)
       let tt = ty e.exp_type in
       if String.contains tt '[' then
         let n = fresh_temp env "empty" tt in
         ([ L (strf "%s: %s = []" n tt) ], atom n)
       else ([], atom "[]")
     | Some _ when is_arrow e.exp_type -> value env (eta_functor e)
     | Some (_, _, op) -> unsupported loc "the functor's %s" op
     | None -> named env loc e (vflat p))
  | Texp_constant c -> ([], const_expr loc c)
  | Texp_construct (_, c, args) -> value_construct env e c args
  | Texp_variant (tag, None) -> ([], atom (poly_class tag false ^ "_"))
  | Texp_variant (tag, Some a) -> let pre, vs = arguments env [ (a, false) ] in (pre, call ~k:Const (if narrow a then generic (poly_class tag true) [ ty_arg a.exp_type ] else poly_class tag true) vs)
  | Texp_tuple l ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) l) in
    (pre, { t = "(" ^ String.concat ", " (List.map (paren 0) vs) ^ ")"; p = 14; k = kinds vs })
  | Texp_array [] -> let n = fresh_temp env "empty" "list" in ([ L (strf "%s: %s = []" n (ty e.exp_type)) ], atom n)
  | Texp_array l -> let pre, vs = arguments env (List.map (fun a -> (a, false)) l) in (pre, atom ~k:(worse Read (kinds vs)) ("[" ^ String.concat ", " (List.map (paren 0) vs) ^ "]"))
  | Texp_record { fields; extended_expression; _ } -> value_record env e fields extended_expression
  | Texp_field (r, _, l) ->
    let pre, r' = value env r in
    (pre, atom ~k:(if l.lbl_mut = Mutable then worse Read r'.k else r'.k) (paren 14 r' ^ "." ^ field_name loc l))
  | Texp_ifthenelse (_, a, Some b) when not (is_never a || is_never b || is_unit e.exp_type || (simple a && simple b)) -> through "t"
  | Texp_ifthenelse (c, a, Some b) when not (is_never a || is_never b) ->
    let pc, c' = value env c in
    let pa, a' = value env a in
    let pb, b' = value env b in
    if nothing pa && nothing pb && not (is_unit e.exp_type) then (pc, { t = strf "%s if %s else %s" (paren 2 a') (paren 2 c') (paren 1 b'); p = 1; k = kinds [ c'; a'; b' ] })
    else through "t"
  | Texp_function _ -> closure env ~lam:false "fn" e e.exp_type
  | Texp_apply _ when !opening && env.f.parent <> None && opened e <> None -> if is_unit e.exp_type then (stmt env Drop e, none) else through "t"
  | Texp_apply (f, args) when not (std_ident f = Some "Fun.protect" && List.length args = 2) -> apply ~result:e.exp_type env f args
  | Texp_let (r, vbs, b) -> let env, pre = bindings env r vbs b in let pre', v = value env b in (pre @ pre', v)
  | Texp_letmodule (Some id, _, _, m, b) ->
    (* let module B = Syntax.Bigint in ..: B is another name, as a module at the top is; a functor's too *)
    (match (unconstraint m).mod_desc with
     | Tmod_ident (p, _) ->
       Hashtbl.replace !out_mod.aliases (Ident.unique_name id) p;
       Hashtbl.replace !out_mod.aliases (Ident.name id) p;
       value env b
     | _ ->
       (match fkind_of m, functor_arg m with
        | Some fk, Some farg ->
          let f = { fkind = fk; farg; fcmp = None } in
          Hashtbl.replace !out_mod.functors (Ident.unique_name id) f;
          Hashtbl.replace !out_mod.functors (Ident.name id) f;
          List.iter (fun (d : Typedtree.type_declaration) -> Hashtbl.replace !out_mod.locals (Ident.unique_name d.typ_id) d.typ_type) (argument_types farg);
          value env b
        | _ -> unsupported loc "a local module"))
  | Texp_open (_, b) -> value env b
  | Texp_sequence (a, b) -> let pre = stmt env Drop a in let pre', v = value env b in (pre @ pre', v)
  | Texp_match (s, [ c ], [], Total) when c.c_guard = None && (match split_pattern c.c_lhs with
      (* an or-pattern is Python's, for each alternative binds what it matched *)
      [ (Some p, None) ] -> (match p.pat_desc with Tpat_or _ -> false | _ -> irrefutable p) | _ -> false) ->
    let pre, s' = scrutinee env s in
    let p = match split_pattern c.c_lhs with [ (Some p, None) ] -> p | _ -> assert false in
    let env, b = destructure env p s' in
    let pre', v = value env c.c_rhs in (pre @ b @ pre', v)
  | Texp_lazy a ->
    let t = fresh_temp env "make" "def" in
    let inner = { env with f = new_scope (Some env.f) } in
    let b = stmt inner Ret a in
    ([ B (strf "def %s() -> %s:" t (ty a.exp_type), nonlocal_line env inner @ b) ], call ~k:Const (rt "Lazy") [ atom t; none ])
  | Texp_apply (f, args) when full args && std_ident f = Some "Fun.protect" ->
    if is_unit e.exp_type then (stmt env Drop e, none) else through "t"
  | (Texp_while _ | Texp_for _ | Texp_setfield _) -> (stmt env Drop e, none)
  | _ when is_unit e.exp_type && (match e.exp_desc with Texp_match _ | Texp_try _ | Texp_ifthenelse _ -> true | _ -> false) -> (stmt env Drop e, none)
  | Texp_match _ | Texp_try _ | Texp_ifthenelse _ -> through "t"
  | Texp_assert (c, _) -> let pre, c = value env c in (pre @ [ L ("assert " ^ c.t) ], none)
  | _ -> unsupported loc "this expression"

and named env loc e path = match path with
     | "Stdlib" :: _ when is_arrow e.exp_type && (match e.exp_desc with Texp_ident _ -> not (std_defined (Option.get (std_ident e))) | _ -> false) -> value env (eta e)
     | "Stdlib" :: l -> ([], atom (std_function loc (String.concat "." l)))
     (* Unix and Lexing are libraries beside the standard one; their functions are named as the others *)
     | (("Unix" | "Lexing") as lib) :: (_ :: _ as l) -> ([], atom (std_function loc (lib ^ "." ^ String.concat "." l)))
     | l when value_of !out_mod (String.concat "." l) <> None ->
       let m, py = Option.get (value_of !out_mod (String.concat "." l)) in
       ([], atom (qualify m (variant m py e.exp_type)))
     | m :: (_ :: _ as l) when Hashtbl.mem units m ->
       let i = load m and n = String.concat "." l in
       (match value_of i n with Some (oi, py) -> ([], atom (qualify oi (variant oi py e.exp_type))) | None -> unsupported loc "the name %s.%s" m n)
     | l -> unsupported loc "the name %s" (String.concat "." l)

and match_ env d loc s cs partial =
  let parts = List.concat_map (fun c -> List.map (fun (v, x) -> (v, x, c)) (split_pattern c.c_lhs)) cs in
  let vals = List.filter_map (fun (v, _, c) -> Option.map (fun v -> (v, c.c_guard, c.c_rhs)) v) parts in
  let excs = List.filter_map (fun (_, x, c) -> Option.map (fun x -> { c_lhs = x; c_cont = None; c_guard = c.c_guard; c_rhs = c.c_rhs }) x) parts in
  if excs = [] then
    let pre, s' = scrutinee { env with tail = None } s in
    (* a union's value is named, with its type: a check of one constructor is not a check of the other *)
    let pre, s', env' = if String.contains (ty s.exp_type) '|' then
        let env', keep, v = spill { env with tail = None } "t" s.exp_type s' in (pre @ keep, v, { env' with tail = env.tail })
      else (pre, s', env) in
    let env = env' in
    (* a call's value whose items the patterns look into: named, for its type to be seen *)
    let nested = List.exists (fun ((p : pattern), _, _) -> match p.pat_desc with
        | Tpat_construct (_, _, l, _) -> List.exists (fun (q : pattern) -> match q.pat_desc with Tpat_construct _ | Tpat_variant _ | Tpat_record _ -> true | _ -> false) l
        | _ -> false) vals in
    if nested && snd (head s.exp_type) <> [] && String.contains s'.t '(' && not (String.starts_with ~prefix:"(" s'.t) then
      let env', keep, s' = spill { env with tail = None } "t" s.exp_type s' in
      pre @ keep @ cases_ { env' with tail = env.tail } d loc s' vals partial
    else pre @ cases_ env d loc s' vals partial
  else begin
    let t = ty s.exp_type in
    let n = fresh_temp env "t" t in
    let env' = { (enter env n) with tail = None } in
    let env_t = enter env n in
    let set, v = if is_unit s.exp_type then (Drop, none) else (Set (n, t, ref true), atom n) in
    [ B ("try:", stmt env' set s) ] @ handlers env_t d excs @ [ B ("else:", cases_ env_t d loc v vals partial) ]
  end

and try_ env d b cs =
  let body = stmt { env with tail = None } d b in
  B ("try:", body) :: handlers env d cs @ leave env d body

and handlers env d cs : block =
  (* (Failure m | Sys_error m: a clause for each, for each reads what it holds by its own class) *)
  let rec apart (p : pattern) = match p.pat_desc with
    | Tpat_or (a, b, _) when pat_bound_idents p <> [] -> apart a @ apart b
    | _ -> [ p ] in
  let cs = List.concat_map (fun c -> List.map (fun p -> { c with c_lhs = p }) (apart c.c_lhs)) cs in
  let rec tests (p : pattern) = match p.pat_desc with
    | Tpat_construct (_, _, l, _) -> not (List.for_all irrefutable l)
    | Tpat_or (a, b, _) -> tests a || tests b
    | Tpat_alias (q, _, _, _) -> tests q
    | _ -> false in
  let takes c c' = let l = exn_classes c.c_lhs and l' = exn_classes c'.c_lhs in List.mem "Exception" l || List.exists (fun k -> k = "Exception" || List.mem k l) l' in
  let rec goes_on = function c :: later -> ((c.c_guard <> None || tests c.c_lhs) && List.exists (takes c) later) || goes_on later | [] -> false in
  if goes_on cs then begin
    (* where a case's condition does not hold, or its pattern, OCaml goes on to the later ones, which another `except` would
       not be: all of them in one, as the cases of a match *)
    let l = List.sort_uniq compare (List.concat_map (fun c -> exn_classes c.c_lhs) cs) in
    let hd = if List.mem "Exception" l then "Exception" else match l with [ x ] -> x | l -> "(" ^ String.concat ", " l ^ ")" in
    let n = fresh env "e" "exn" in
    let env = enter env n in
    [ B (strf "except %s as %s:" hd n, cases_ ~otherwise:[ L "raise" ] env d (List.hd cs).c_lhs.pat_loc (atom n) (List.map (fun c -> (c.c_lhs, c.c_guard, c.c_rhs)) cs) Partial) ]
  end else
  match cs with
  | [] -> []
  | c :: later ->
      let classes = exn_classes in
      let l = classes c.c_lhs in
      let hd = match l with [ x ] -> x | l -> "(" ^ String.concat ", " l ^ ")" in
      let plain = match c.c_lhs.pat_desc with
        | Tpat_any -> true
        | Tpat_construct (_, _, ps, _) -> List.for_all (fun p -> p.pat_desc = Tpat_any) ps
        | Tpat_or _ -> true | _ -> false in
      (if plain && c.c_guard = None then [ B ("except " ^ hd ^ ":", stmt env d c.c_rhs) ]
      else begin
        (* (a pattern that not every value is of: looked at in a match, whose other way is the later cases') *)
        let tried = ref [] in
        let payload env n ps =
          let env, b = List.fold_left (fun (env, (b, i)) p -> let env, b' = if p.pat_desc = Tpat_any then (env, []) else
              if irrefutable p then destructure env p (atom (strf "%s.a%d" n i)) else (tried := !tried @ [ (p, strf "%s.a%d" n i) ]; (env, [])) in (env, (b @ b', i + 1))) (enter env n, ([], 0)) ps in
          (env, fst b) in
        let env, n, b = match c.c_lhs.pat_desc with
          | Tpat_var (id, _, _) -> let env, n = bind env id "exn" in (env, n, [])
          | Tpat_construct (_, _, ps, _) -> let n = fresh env "e" "exn" in let env, b = payload env n ps in (env, n, b)
          (* E _ as e: the name is the exception itself, and its arguments are read too *)
          | Tpat_alias (q, id, _, _) ->
            let n = fresh env "e" "exn" in
            Hashtbl.replace vars (Ident.unique_name id) { py = n; owner = env.f; kind = Plain };
            let env, b = match q.pat_desc with
              | Tpat_construct (_, _, ps, _) -> payload (enter env n) n ps
              | _ -> (enter env n, []) in
            (env, n, b)
          (* E _ | F _: no alternative binds anything, so the exception itself is enough *)
          | Tpat_or _ when pat_bound_idents c.c_lhs = [] -> let n = fresh env "e" "exn" in (enter env n, n, [])
          | _ -> unsupported c.c_lhs.pat_loc "this pattern of an exception" in
        (* (no later case takes it) *)
        let otherwise _ = [ L "raise" ] in
        let guarded env = match c.c_guard with
          | None -> stmt env d c.c_rhs
          | Some g -> let pre, g = value { env with tail = None } g in pre @ if_ g (stmt env d c.c_rhs) (otherwise env) in
        let body = List.fold_left (fun body (p, v) env ->
            let env' = ref env and guards = ref [] in
            let text = pattern env' guards p in
            let guard = if !guards = [] then "" else " if " ^ String.concat " and " !guards in
            [ B ("match " ^ v ^ ":", [ B (strf "case %s%s:" text guard, body !env'); B ("case _:", otherwise env) ]) ]) guarded (List.rev !tried) env in
        [ B (strf "except %s as %s:" hd n, b @ body) ]
      end) @ handlers env d later

and cases_ ?otherwise env d loc (s : pe) (cs : (pattern * expression option * expression) list) partial : block =
  (* (a name in two tuples of an or-pattern has a type of its own in each to Snakehead: two cases, where the body is small) *)
  let few e = let n = ref 0 in iter_exprs (fun _ -> incr n; true) e; !n <= 100 in
  let rec apart ((p : pattern), g, e) = match p.pat_desc with
    | Tpat_or (({ pat_desc = Tpat_tuple _ | Tpat_or _; _ } as a), ({ pat_desc = Tpat_tuple _ | Tpat_or _; _ } as b), _) when pat_bound_idents p <> [] && few e -> apart (a, g, e) @ apart (b, g, e)
    (* (nor does it read a field of two exceptions' classes in one case) *)
    | Tpat_or (a, b, _) when fst (head p.pat_type) = "exn" && pat_bound_idents p <> [] -> apart (a, g, e) @ apart (b, g, e)
    | _ -> [ (p, g, e) ] in
  let cs = List.concat_map apart cs in
  let bool_match = List.for_all (fun ((p : pattern), g, _) -> g = None && match p.pat_desc with Tpat_construct (_, { cstr_name = "true" | "false"; _ }, _, _) | Tpat_any -> true | _ -> false) cs in
  match cs with
  | [ (p, None, e) ] when irrefutable p && (match p.pat_desc with Tpat_or _ -> false | _ -> true) ->
    let env', b = destructure { env with tail = None } p s in b @ stmt { env' with tail = env.tail } d e
  | [ (p, _, a); (_, _, b) ] when bool_match ->
    let yes = match p.pat_desc with Tpat_construct (_, { cstr_name = "true"; _ }, _, _) -> true | _ -> false in
    let a = stmt env d a and b = stmt env d b in
    if yes then if_ s a b else if_ s b a
  | _ ->
    let before = ref [] in
    let n = List.length cs in
    let one i ((p : pattern), g, e) =
      let env' = ref env and guards = ref [] in
      (* (what the cases above leave of a union is a type of its own to Snakehead, and so is the name for it) *)
      let text = match p.pat_desc with
        | Tpat_var (id, _, _) when i > 0 && has_union (ty p.pat_type) -> bind_pattern ~part:(incr count; strf " but %d" !count) env' id p.pat_type
        | _ -> pattern env' guards p in
      let own, g' = match g with
        | None -> ([], [])
        | Some g ->
          let was = !opening in
          opening := false;
          let pre, v = Fun.protect ~finally:(fun () -> opening := was) (fun () -> value { !env' with tail = None } g) in
          if nothing pre then ([], [ v ])
          else begin
            (* a condition that needs lines of its own: a function of what the pattern binds *)
            let bound = pat_bound_idents p in
            let name = fresh_temp env "guard" "def" in
            env' := enter !env' name;
            let inner = { !env' with f = new_scope (Some env.f); tail = None } in
            let ps = List.filter_map (fun id -> Option.map (fun v -> (id, v)) (Hashtbl.find_opt vars (Ident.unique_name id))) bound in
            List.iter (fun (id, v) -> Hashtbl.replace vars (Ident.unique_name id) { v with owner = inner.f }) ps;
            let body = stmt inner Ret g in
            List.iter (fun (id, v) -> Hashtbl.replace vars (Ident.unique_name id) v) ps;
            let types = List.map (fun (id, _) -> let t = ref "object" in
                                   let it = { Tast_iterator.default_iterator with pat = (fun (type k) self (q : k general_pattern) -> (match q.pat_desc with Tpat_var (i, _, _) when Ident.same i id -> t := ty q.pat_type | Tpat_alias (_, i, _, _) when Ident.same i id -> t := ty q.pat_type | _ -> ()); Tast_iterator.default_iterator.pat self q) } in
                                   it.pat it p; !t) ps in
            ([ B (strf "def %s(%s) -> bool:" name (String.concat ", " (List.map2 (fun (_, v) t -> v.py ^ ": " ^ t) ps types)), nonlocal_line env inner @ body) ],
             [ atom (strf "%s(%s)" name (String.concat ", " (List.map (fun (_, v) -> v.py) ps))) ])
          end in
      before := !before @ own;
      let guards = List.map atom !guards @ g' in
      let text = if i = n - 1 && partial = Total && guards = [] && pat_bound_idents p = [] then "_" else text in
      let guard = if guards = [] then "" else " if " ^ (match guards with [ g ] -> g.t | l -> String.concat " and " (List.map (paren 3) l)) in
      let sure = text = "_" || irrefutable p in
      ((sure && guards = []), [ At (line_of p.pat_loc); B (strf "case %s%s:" text guard, stmt !env' d e) ]) in
    let l = List.mapi one cs in
    (* what a case that takes everything leaves after it is a case Python cannot see: OCaml warns of it too *)
    let l = let rec upto acc = function
        | ((sure, _) as x) :: _ when sure -> List.rev (x :: acc)
        | x :: r -> upto (x :: acc) r
        | [] -> List.rev acc in
      upto [] l in
    let closed = List.exists fst l || (partial = Total && plainly_all cs) in
    ignore loc;
    (* (a unit has no type to Snakehead where it is looked at: only the cases' conditions say anything) *)
    let s = match cs with (p, _, _) :: _ when is_unit p.pat_type -> atom "True" | _ -> s in
    !before @ [ B ("match " ^ s.t ^ ":", List.concat_map snd l @ (if closed then [] else [ B ("case _:", Option.value otherwise ~default:[ L ("raise " ^ rt "MatchFailure" ^ "()") ]) ])) ]

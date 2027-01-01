(* SPDX-License-Identifier: MIT *)
(* literals: a list, a set or a dict of constants that is written where it is looked into is not made.

     x in {1, 3}    x in ["a", "b"]    x in {"a": 1}        x compared with each
     {"a": 1, "b": 2}[x]    {...}.get(x)    {...}.get(x, y)      x compared with each key, then the value of that one

   Lemma. Nothing but the look-up has the container: it is an operand of it, no name stands for it, and what comes out is a
   constant that was in it. So whether there is one object, or one for each round, or none is not to be seen, and neither is its
   order. The keys are ints or strs that differ, and x is an int, a str or a float of the same type: equal is what the hashes and
   __eq__ of those say, and none of the program's code runs. (A nan equals no key, and no key here is one.) x is evaluated
   where it was, once; the constants have no evaluation to be seen. A key that is not there is the dict's KeyError, of x.

   In dynamic code x is an Any: where it is a str, an int or None as it runs, the same; where it is anything else (a class of the
   program's with a __hash__, a list, whose TypeError it is) the function called makes the container and looks into it, as was
   written (runtime: snakehead::dyn::in_literals and those beside it).

   It is C++ alone but for `in`, which the VM has for a tuple. *)

open Hir
open Rewrite
module A = Syntax.Ast
module B = Semantic.Builtins

let for_vm = ref false

(* More of them than a chain of tests should have in the code: a function compares them all the same, each where it stands *)
let most = 64

(* A constant whose C++ is one, of no memory: a str is a literal's object, found by its address *)
let constant (x : expr) =
  match x.e with
  | Int _ | Bool _ | None_ -> true
  | Float _ -> true
  | Str s -> not (String.contains s '\000')
  | _ -> false

let unboxed (x : expr) = match x.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> y | _ -> x

(* The keys: ints and strs, each once *)
let keys_ok ks =
  if ks = [] then refuse "it is empty";
  if List.length ks > most then refuse "it has more than %d elements" most;
  List.iter (fun (k : expr) -> match k.e with
      | Int _ | Str _ when constant k -> ()
      | Float _ when k.ty = TFloat -> ()
      | _ -> refuse "an element is no int, str or float constant") ks

let distinct ks =
  let seen = Hashtbl.create 16 in
  List.iter (fun (k : expr) ->
      let key = match k.e with Int n -> `I n | Str s -> `S s | _ -> refuse "a key is no int or str constant" in
      if Hashtbl.mem seen key then refuse "a key is written twice";
      Hashtbl.replace seen key ()) ks

let values_ok vs = if not (List.for_all constant vs) then refuse "a value is no constant"

let rec pairs = function k :: v :: rest -> let ks, vs = pairs rest in (k :: ks, v :: vs) | _ -> ([], [])

let quick name ?(fails = false) ty at x constants = B.call_rt (B.runtime ~fails ~allocates:B.nothing (CFunc ("snakehead::" ^ name))) ty at (x :: constants)

(* ... of an Any, which may be anything *)
let any name ty at xs =
  B.call_rt (B.runtime ~fails:true ~allocates:(Some "looks into a container of constants, which may run a __hash__ or an __eq__") ~level:Heap ~writes:true
               (CFunc ("snakehead::dyn::" ^ name))) ty at xs

let not_ neg (x : expr) = if neg then mk (Not x) TBool x.loc else x

let looked_up_by (t : ty) = match t with TInt | TStr -> true | _ -> false

(* The container's constants and what it is *)
let display (c : expr) =
  match c.e with
  | ListLit (_ :: _ as xs) -> Some ("list", xs, [])
  | Call (Builtin { bk = SetLit | Dyn ("builtin:set_of" | "builtin:set_ofc"); _ }, (_ :: _ as xs), _) -> Some ("set", xs, [])
  | Call (Builtin { bk = DictLit | Dyn "builtin:dict_of"; _ }, (_ :: _ as xs), _) -> let ks, vs = pairs xs in Some ("dict", ks, vs)
  | _ -> None

(* x in {...} *)
let is_in ~at ~neg (c : expr) (x : expr) (kind, ks, vs) =
  let ks = List.map unboxed ks and vs = List.map unboxed vs in
  keys_ok ks;
  values_ok vs;
  if x.ty = TAny then begin
    if !for_vm then refuse "the VM makes it";
    List.iter (fun (k : expr) -> match k.e with Int _ | Str _ -> () | _ -> refuse "an element is no int or str constant") ks;
    not_ neg (any ("in_literal_" ^ kind) TBool at (x :: ks))
  end else begin
    let elt = match c.ty with TList t | TSet t | TDict (t, _) -> t | _ -> refuse "it is no list, set or dict" in
    if not (equal_ty x.ty elt && (looked_up_by elt || elt = TFloat)) then refuse "looking for a %s in it is not only a comparison" (ty_name x.ty);
    if not (List.for_all (fun (k : expr) -> equal_ty k.ty elt) ks) then refuse "an element is of another type";
    match x.e with
    | Local v when plain v ->   (* (a variable that others may store into is read once) *)
      let each k = mk (Compare (A.Eq, x, k)) TBool at in
      not_ neg (match ks with [ k ] -> each k | _ -> mk (Or (List.map each ks)) TBool at)
    | _ when !for_vm -> refuse "the VM makes it"
    | _ -> not_ neg (quick "in_literals" TBool at x ks)
  end

(* {...}[x], {...}.get(x), {...}.get(x, y) *)
let value ~at ty (d : expr) (x : expr) how =
  let ks, vs = match display d with Some ("dict", ks, vs) -> (ks, vs) | _ -> refuse "it is no dict" in
  if !for_vm then refuse "the VM makes it";
  let ks = List.map unboxed ks and vs = List.map unboxed vs in
  distinct ks;
  keys_ok ks;
  values_ok vs;
  let entries = List.concat (List.map2 (fun k v -> [ k; v ]) ks vs) in
  match d.ty with
  | TDict (k, v) ->
    if not (looked_up_by k && equal_ty x.ty k && List.for_all (fun (y : expr) -> equal_ty y.ty k) ks) then refuse "looking for a %s in it is not only a comparison" (ty_name x.ty);
    if not (List.mem v [ TInt; TStr; TBool; TFloat ] && List.for_all (fun (y : expr) -> equal_ty y.ty v) vs) then refuse "its values are not ints, strs, bools or floats";
    (match how with
     | `Item -> quick "literal_item" ~fails:true ty at x entries
     | `Get None -> quick "literal_get_or_none" ty at x entries
     | `Get (Some y) ->
       if not (equal_ty y.ty v) then refuse "the other value is of another type";
       quick "literal_get" ty at x (y :: entries))
  | TAny ->
    if x.ty <> TAny then refuse "its key is no Any";
    (match how with
     | `Item -> any "literal_item" ty at (x :: entries)
     | `Get None -> any "literal_get_or_none" ty at (x :: entries)
     | `Get (Some y) -> any "literal_get" ty at (x :: y :: entries))
  | _ -> refuse "it is no dict"

let body cx (b : stmt list) =
  let rec expr x =
    let x = map_children expr block x in
    let try_ what f = candidate cx ~at:x.loc ~what ~keep:x f in
    let look c y neg = match display (unboxed c) with
      | Some ((kind, _, _) as found) -> try_ (Printf.sprintf "a %s of constants that `in` looks into" kind) (fun () -> is_in ~at:x.loc ~neg (unboxed c) y found)
      | None -> x in
    let is_dict (d : expr) = match display d with Some ("dict", _, _) -> true | _ -> false in
    let what = "a dict of constants that a key is looked up in" in
    match x.e with
    | Call (Builtin { bk = Contains neg; _ }, [ c; y ], _) -> look c y neg
    | Call (Builtin { bk = Dyn ("contains" | "notcontains" as op); _ }, [ y; c ], _) -> look c y (op = "notcontains")
    | Index (d, y) when is_dict d -> try_ what (fun () -> value ~at:x.loc x.ty d y `Item)
    | Call (Builtin { bk = Runtime; info = { bcall = CMethod "get_or_none"; _ } }, [ d; y ], _) when is_dict d -> try_ what (fun () -> value ~at:x.loc x.ty d y (`Get None))
    | Call (Builtin { bk = Runtime; info = { bcall = CMethod "get"; _ } }, [ d; y; z ], _) when is_dict d -> try_ what (fun () -> value ~at:x.loc x.ty d y (`Get (Some z)))
    | Call (Builtin { bk = Dyn "getitem"; _ }, [ d; y ], _) when is_dict d -> try_ what (fun () -> value ~at:x.loc x.ty d y `Item)
    | Call (Builtin { bk = Dyn "callmethod:get"; _ }, [ d; y ], _) when is_dict d -> try_ what (fun () -> value ~at:x.loc x.ty d y (`Get None))
    | Call (Builtin { bk = Dyn "callmethod:get"; _ }, [ d; y; z ], _) when is_dict d -> try_ what (fun () -> value ~at:x.loc x.ty d y (`Get (Some z)))
    | _ -> x
  and block b = List.map (fun s -> map_stmt expr block s) b in
  block b

let rewrite = { name = "literals"; body }

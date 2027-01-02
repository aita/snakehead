(* SPDX-License-Identifier: MIT *)
(* The classes of the program given for a type parameter bound by snakehead.types.Ordered.

   A body is checked once, with T as it is, and compares two T by a call that each instance resolves
   (snakehead::param_lt, core.hpp). A sort, min() and max() of T take that comparison as a function, which
   goes again where the program gives T no class: they are the built-in types' own there. What a body does
   otherwise with the order of T, or its text, is C++ of the built-in types: an order of lists of T,
   printing one. So is a standard
   module's function but for those that only compare. Where such a body is given a class, in one step or
   through other generics, it is an error at the call that names the class; and the rules of an
   order of objects (Dunders.check_order) are asked of each class there. *)

open Hir

let error = Syntax.Diag.error

type owner = OFunc of func | OMeth of meth | OClass of cls

let same a b = match a, b with
  | OFunc f, OFunc g -> f == g
  | OMeth m, OMeth n -> m == n
  | OClass c, OClass d -> c == d
  | (OFunc _ | OMeth _ | OClass _), _ -> false

let params = function
  | OFunc f -> (f.fmod, f.fast.type_params)
  | OMeth m -> (m.mcls.cmod, m.mast.type_params)
  | OClass c -> (c.cmod, c.tparams)

(* Those of an owner's type parameters that Ordered bounds, by place *)
let ordered_params o =
  let home, tps = params o in
  let globals = Hashtbl.find_opt Context.pctx.module_globals home in
  List.concat (List.mapi (fun i (p : Syntax.Ast.type_param) -> match p.tbound, globals with
      | Some b, Some g when (Types.traits_of g b).ordered -> [ (i, p.tname) ]
      | _ -> []) tps)

(* The classes a type parameter [n] of an owner may be by its own bound or list of types (`T: (V, W)`, `T: Base`), which
   Ordered admits as it admits them *)
let classes_of_bound o n =
  let home, tps = params o in
  match List.find_opt (fun (p : Syntax.Ast.type_param) -> p.tname = n) tps, Hashtbl.find_opt Context.pctx.module_globals home with
  | Some p, Some globals ->
    (match Types.type_param_bounds { Context.globals } [ p ] with
     | [ (_, Context.TBound (TClass c)) ] -> [ c ]
     | [ (_, Context.TConstraints ts) ] -> List.filter_map (function TClass c -> Some c | _ -> None) ts
     | _ -> [])
  | _ -> []

let py_name m = if String.ends_with ~suffix:"_" m then String.sub m 0 (String.length m - 1) else m   (* (operator_ in C++) *)
let name_of = function
  | OFunc f -> if Stdmods.is_std_module f.fmod then py_name f.fmod ^ "." ^ f.name else f.name
  | OMeth m -> m.mcls.cname ^ "." ^ m.mname
  | OClass c -> c.cname

(* A standard module's functions that compare and nothing else *)
let compares_only (f : func) = f.fmod = "bisect" || (py_name f.fmod = "operator" && List.mem f.name [ "lt"; "le"; "gt"; "ge"; "eq"; "ne" ])

(* Every expression of a body: its comprehensions', and its closures' *)
let rec iter_all g (b : stmt list) =
  let seen (x : expr) = g x; match x.e with Closure f -> iter_all g f.body | _ -> () in
  List.iter (iter_expr seen) (block_exprs b)

let bodies = function OFunc f -> [ f.body ] | OMeth m -> [ m.mbody ] | OClass c -> List.map (fun (m : meth) -> m.mbody) c.methods

(* The generics an expression gives type arguments *)
let given (x : expr) =
  let classes = match x.ty with TClass ({ targs = _ :: _; _ } as c) -> [ (OClass (generic_of c), c.targs) ] | _ -> [] in
  (match x.e with
   | Call (Generic (f, tys), _, _) | GenericRef (f, tys) -> [ (OFunc f, tys) ]
   | Call (GenericMethod (m, tys), _, _) -> [ (OMeth m, tys) ]
   | _ -> []) @ classes

(* and a class its base *)
let above (c : cls) = match c.base with Some b when b.targs <> [] -> [ (OClass (generic_of b), b.targs) ] | _ -> []
let given_above = function OClass c -> above c | OFunc _ | OMeth _ -> []

let rec names n = function
  | TVar m -> m = n
  | TList t | TTupleOf t | TOptional t | TSet t | TFrozenSet t | TIter t -> names n t
  | TDict (k, v) | TDictView (_, k, v) -> names n k || names n v
  | TTuple ts | TUnion ts -> List.exists (names n) ts
  | _ -> false

(* What a body does with its [n] that is written for the built-in types only *)
let builtin_use n (x : expr) =
  let mine (y : expr) = names n y.ty in
  let gives (y : expr) = match y.ty with TFunc (_, r) | TOptional (TFunc (_, r)) -> names n r | _ -> false in
  let contains s w =
    let n = String.length w in
    let rec at i = i + n <= String.length s && (String.sub s i n = w || at (i + 1)) in
    at 0 in
  let of_name f =
    if String.ends_with ~suffix:"_less" f then None else   (* (it takes the comparison) *)
    List.find_opt (contains f) [ "sort"; "list_min"; "list_max"; "min_of"; "max_of" ] in
  match x.e with
  | Call (Builtin { bk = Sorted; _ }, xs, _) when List.exists mine xs -> Some "sorted()"
  | Call (Builtin { bk = Print _ | StrOf | ReprOf; _ }, xs, _) when List.exists mine xs -> Some "the text of one"
  | Format ps when List.exists (function FValue y | FFixed (y, _) -> mine y | FLit _ -> false) ps -> Some "the text of one"
  | Call (Builtin { info = { bcall = CFunc f | CMethod f; _ }; _ }, xs, _) when List.exists mine xs && of_name f <> None ->
    Some (match of_name f with Some "sort" -> "a sort" | _ -> "min() or max()")
  | Call (Builtin { info = { bcall = CFunc f | CMethod f; _ }; _ }, xs, _)
    when List.exists gives xs && List.exists (contains f) [ "sort"; "min_by"; "max_by" ] -> Some "a key"
  | Compare ((Lt | LtE | Gt | GtE), a, _) when mine a && a.ty <> TVar n -> Some (Printf.sprintf "the order of a %s" (ty_name a.ty))
  | Chain (y :: _, _) when mine y -> Some "a chained comparison"
  | _ -> None

(* What to write for it, which a class can have *)
let instead what n = match what with
  | "the text of one" -> Printf.sprintf "take the text as a function there: text: Callable[[%s], str]" n
  | "sorted()" -> "sort a list of a set's: sorted(list(xs))"
  | "a sort" | "min() or max()" -> "pass key= there"
  | "a key" -> "a key is an int, a float, a str, a bool or a tuple of those; sort the objects themselves by their <"
  | "a chained comparison" -> "write it there as two comparisons joined by and"
  | _ -> "compare the items there, two of them with <"

let uses : ((owner * string) * string option) list ref = ref []

let rec use_of (o : owner) n : string option =
  match List.find_opt (fun ((p, m), _) -> m = n && same p o) !uses with
  | Some (_, u) -> u
  | None ->
    uses := ((o, n), None) :: !uses;   (* (one met again on a cycle adds nothing) *)
    let found = ref None in
    let set u = if !found = None then found := u in
    (match o with
     | OFunc f when Stdmods.is_std_module f.fmod && not (compares_only f) -> set (Some (name_of o ^ "()"))
     | OClass c when Stdmods.is_std_module c.cmod -> set (Some (name_of o))
     | _ ->
       let from = List.iter (fun (q, tys) ->
           List.iter (fun (i, m) -> match List.nth_opt tys i with
               | Some (TVar k) when k = n && not (same q o && m = n) -> set (use_of q m)
               | _ -> ()) (ordered_params q)) in
       from (given_above o);
       List.iter (iter_all (fun x -> set (builtin_use n x); from (given x))) (bodies o));
    uses := ((o, n), !found) :: List.filter (fun ((p, m), _) -> not (m = n && same p o)) !uses;
    !found

(* The type parameters that a class may come to, given by the program or by another generic's *)
let reached : (owner * string) list ref = ref []
let is_reached o n = List.exists (fun (p, m) -> m = n && same p o) !reached
let rec reach o n =
  if not (is_reached o n) then begin
    reached := (o, n) :: !reached;
    let from = List.iter (fun (q, tys) ->
        List.iter (fun (i, m) -> match List.nth_opt tys i with Some (TVar k) when k = n -> reach q m | _ -> ()) (ordered_params q)) in
    from (given_above o);
    List.iter (iter_all (fun x -> from (given x))) (bodies o)
  end

(* A sort, min() or max() of a type parameter no class comes to: the built-in types' *)
let builtin_order (x : expr) =
  let open Builtin_facts in
  match x.e with
  | Call (Builtin { info = { bcall = CFunc "snakehead::sorted_less"; _ }; _ }, [ xs; _; reverse ], _) ->
    call_rt (runtime ~allocates:(Some "allocates a list") (CFunc "snakehead::sorted")) x.ty x.loc [ xs; reverse ]
  | Call (Builtin { info = { bcall = CMethod "sort_less"; _ }; _ }, [ xs; _; reverse ], _) ->
    call_rt (method_fact ~allocates:(Some "sorts a list, which can allocate (the merge area)") ~writes:true ~fails:false "sort") x.ty x.loc [ xs; reverse ]
  | Call (Builtin { info = { bcall = CFunc ("snakehead::list_min_less" | "snakehead::list_max_less" as f); _ }; _ }, xs :: _ :: default, _) ->
    let f = String.sub f 0 (String.length f - String.length "_less") in
    (match default with
     | [] -> call_rt (runtime ~allocates:nothing ~fails:true (CFunc f)) x.ty x.loc [ xs ]
     | _ -> call_rt (runtime ~allocates:nothing (CFunc (f ^ "_or"))) x.ty x.loc (xs :: default))
  | _ -> x

(* The bodies with those, the comparisons they took no closures any more. [owners]: whose type parameters a body reads *)
let take_builtin_orders (p : program) =
  let gone : func list ref = ref [] in
  let rewrite owners b =
    let asks n = List.exists (fun o -> List.exists (fun (_, m) -> m = n) (ordered_params o) && is_reached o n) owners in
    let rec change (x : expr) = match x.e with
      | Call (Builtin { info = { bcall = CFunc ("snakehead::sorted_less" | "snakehead::list_min_less" | "snakehead::list_max_less") | CMethod "sort_less"; _ }; _ },
              { ty = TList (TVar n); _ } :: { e = Closure less; _ } :: _, _) when not (asks n) ->
        gone := less :: !gone;
        builtin_order x
      | Closure f -> f.body <- block f.body; x
      | _ -> x
    and block b = fst (Guards.guard_block ~change ~need:(fun _ -> []) b) in
    block b in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f when ordered_params (OFunc f) <> [] -> f.body <- rewrite [ OFunc f ] f.body
          | IClass c -> List.iter (fun (me : meth) ->
              if ordered_params (OMeth me) <> [] || ordered_params (OClass c) <> [] then
                me.mbody <- rewrite [ OMeth me; OClass c ] me.mbody) c.methods
          | IFunc _ | IConst _ | IEnum _ -> ()) m.items) p.modules;
  if !gone <> [] then
    List.iter (fun (m : module_) ->
        m.closures <- List.filter (fun (f, _) -> not (List.memq f !gone)) m.closures;
        m.method_closures <- List.filter (fun (f, _) -> not (List.memq f !gone)) m.method_closures) p.modules

(* [order_check]: Check_comparisons.order_check, of the fields of an ordered dataclass *)
let program ~order_check (p : program) =
  uses := [];
  reached := [];
  if Types.ordered_classes () <> [] then begin
    let class_given loc o n (c : cls) =
      (match use_of o n with
       | Some what ->
         if what = name_of o ^ "()" || what = name_of o then
           error loc "%s with objects of %s is not supported yet: of a standard module's functions only bisect's and operator's take a class for a type parameter bound by Ordered (sort the list, or compare two of them with <)"
             (name_of o) c.cname
         else
           error loc "%s with objects of %s is not supported yet: its body uses %s of its %s, which only the built-in types have here (%s)"
             (name_of o) c.cname what n (instead what n)
       | None -> ());
      Type_args.compared := true;
      if is_namedtuple c then begin
        if not (nt_ordered (generic_of c)) then
          error loc "ordering %s is supported when its fields are ints, floats, strs or bools yet" c.cname;
        List.iter (fun m -> Hashtbl.replace nt_order_used (c.cmod, c.cname, m) ()) [ "lt_"; "le_"; "gt_"; "ge_" ]
      end
      else if c.dorder then order_check loc c
      else List.iter (fun op -> Dunders.check_order loc c (TClass c) op ~swapped:true) Syntax.Ast.[ Lt; LtE; Gt; GtE ] in
    let from owners loc = List.iter (fun (o, tys) ->
        List.iter (fun (i, n) ->
            let give c = class_given loc o n c; reach o n in
            match List.nth_opt tys i with
            | Some (TClass c) -> give c
            | Some (TVar k) -> List.iter give (List.concat_map (fun q -> classes_of_bound q k) owners)
            | _ -> ()) (ordered_params o)) in
    let body owners b = iter_all (fun x -> from owners x.loc (given x)) b in
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        List.iter (function
            | IFunc f -> body [ OFunc f ] f.body
            | IClass c ->
              from [ OClass c ] c.cloc (above c);
              List.iter (fun (me : meth) -> body [ OMeth me; OClass c ] me.mbody) c.methods
            | IConst _ | IEnum _ -> ()) m.items;
        Option.iter (fun (f : func) -> body [] f.body) m.main) p.modules
  end;
  take_builtin_orders p

(* SPDX-License-Identifier: MIT *)
(* The classes of the program given for a type parameter bound by snakehead.types.Ordered.

   A body is checked once, with T as it is, and compares two T by a call that each instance resolves
   (snakehead::param_lt, core.hpp). What it does otherwise with the order of T, or its text, is C++ of the
   built-in types: sorted(), sort(), min(), max(), an order of lists of T, printing one. So is a standard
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
  List.concat (List.mapi (fun i (p : Syntax.Ast.type_param) -> match p.tbound with
      | Some { desc = Name n; _ } when Option.bind (Hashtbl.find_opt Context.pctx.module_globals home) (fun g -> Hashtbl.find_opt g n) = Some (Context.GTyping "Ordered") ->
        [ (i, p.tname) ]
      | _ -> []) tps)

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

let rec names n = function
  | TVar m -> m = n
  | TList t | TTupleOf t | TOptional t | TSet t | TFrozenSet t | TIter t -> names n t
  | TDict (k, v) | TDictView (_, k, v) -> names n k || names n v
  | TTuple ts | TUnion ts -> List.exists (names n) ts
  | _ -> false

(* What a body does with its [n] that is written for the built-in types only *)
let builtin_use n (x : expr) =
  let mine (y : expr) = names n y.ty in
  let contains s w =
    let n = String.length w in
    let rec at i = i + n <= String.length s && (String.sub s i n = w || at (i + 1)) in
    at 0 in
  let of_name f =
    List.find_opt (contains f) [ "sort"; "list_min"; "list_max"; "min_of"; "max_of" ] in
  match x.e with
  | Call (Builtin { bk = Sorted; _ }, xs, _) when List.exists mine xs -> Some "sorted()"
  | Call (Builtin { bk = Print _ | StrOf | ReprOf; _ }, xs, _) when List.exists mine xs -> Some "the text of one"
  | Format ps when List.exists (function FValue y | FFixed (y, _) -> mine y | FLit _ -> false) ps -> Some "the text of one"
  | Call (Builtin { info = { bcall = CFunc f | CMethod f; _ }; _ }, xs, _) when List.exists mine xs && of_name f <> None ->
    Some (match of_name f with Some "sort" -> "a sort" | _ -> "min() or max()")
  | Compare ((Lt | LtE | Gt | GtE), a, _) when mine a && a.ty <> TVar n -> Some (Printf.sprintf "the order of a %s" (ty_name a.ty))
  | Chain (y :: _, _) when mine y -> Some "a chained comparison"
  | _ -> None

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
       List.iter (iter_all (fun x ->
           set (builtin_use n x);
           List.iter (fun (q, tys) ->
               List.iter (fun (i, m) -> match List.nth_opt tys i with
                   | Some (TVar k) when k = n && not (same q o && m = n) -> set (use_of q m)
                   | _ -> ()) (ordered_params q)) (given x))) (bodies o));
    uses := ((o, n), !found) :: List.filter (fun ((p, m), _) -> not (m = n && same p o)) !uses;
    !found

(* [order_check]: Check.order_check, of the fields of an ordered dataclass *)
let program ~order_check (p : program) =
  uses := [];
  if Types.ordered_classes () <> [] then begin
    let class_given loc o n (c : cls) =
      (match use_of o n with
       | Some what ->
         if what = name_of o ^ "()" || what = name_of o then
           error loc "%s with objects of %s is not supported yet: of a standard module's functions only bisect's and operator's take a class for a type parameter bound by Ordered"
             (name_of o) c.cname
         else
           error loc "%s with objects of %s is not supported yet: its body uses %s of its %s, which only the built-in types have here (compare two of them with < there)"
             (name_of o) c.cname what n
       | None -> ());
      Type_args.compared := true;
      if is_namedtuple c then begin
        if not (nt_ordered (generic_of c)) then
          error loc "ordering %s is supported when its fields are ints, floats, strs or bools yet" c.cname;
        List.iter (fun m -> Hashtbl.replace nt_order_used (c.cmod, c.cname, m) ()) [ "lt_"; "le_"; "gt_"; "ge_" ]
      end
      else if c.dorder then order_check loc c
      else List.iter (fun op -> Dunders.check_order loc c (TClass c) op ~swapped:true) Syntax.Ast.[ Lt; LtE; Gt; GtE ] in
    let body b =
      iter_all (fun x ->
          List.iter (fun (o, tys) ->
              List.iter (fun (i, n) -> match List.nth_opt tys i with
                  | Some (TClass c) -> class_given x.loc o n c
                  | _ -> ()) (ordered_params o)) (given x)) b in
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        List.iter (function
            | IFunc f -> body f.body
            | IClass c -> List.iter (fun (me : meth) -> body me.mbody) c.methods
            | IConst _ | IEnum _ -> ()) m.items;
        Option.iter (fun (f : func) -> body f.body) m.main) p.modules
  end

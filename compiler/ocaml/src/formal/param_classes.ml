(* SPDX-License-Identifier: MIT *)
(* Which classes a type parameter stands for: what the compiler keeps of them, held to the program.

   The checker looks at a generic body once, whatever its parameters stand for. What depends on that it keeps for the
   whole program: the classes given as type arguments (Type_args.classes), by which the effects, the escape analysis and
   the lowering know the methods x < y of a T may run, and which generated methods the C++ needs (a dataclass's ==,
   order, text and key: compared, ordered, printed, hashed). A class missed there is no error anywhere: the C++
   compares two objects by their addresses.

   Here the instances are found again, from the program alone. From the functions that are not generic, each call of a
   generic function or method, each generic function used as a value and each instance of a generic class gives a body
   its type arguments; that body is walked with them put in, and so on. At each instance the classes in its arguments
   must be in Type_args.classes; at each operation on a value whose type names a parameter, the generated methods it
   runs must be marked.

   Nothing of this is proved in Rocq: it is a walk of the compiler's tree beside the compiler's own. It says that a
   class is known, not that the C++ then takes the right method. *)

open Hir
module T = Semantic.Types

(* Type arguments that nest deeper than this, or more instances of a body than this, are not followed (a function that
   calls itself with ever larger types has no end of them) *)
let deepest = 8
let most = 400

(* The classes in a type, itself and inside, each its generic class: by map_ty, which goes into every type there is *)
let classes_of (t : ty) =
  let found = ref [] in
  let rec go t =
    (match[@warning "-4"] t with
     | TClass c when not (generic_of c).cbuiltin -> if not (List.memq (generic_of c) !found) then found := generic_of c :: !found
     | _ -> ());
    match[@warning "-4"] t with
    | TClass { origin = Some _; targs; _ } -> List.iter (fun t -> ignore (go t)) targs; t
    | TClass _ -> t
    | t -> T.map_ty go t in
  ignore (go t);
  !found

let rec depth (t : ty) =
  let d = ref 0 in
  let sub t = d := max !d (depth t); t in
  (match[@warning "-4"] t with TClass { origin = Some _; targs; _ } -> List.iter (fun t -> ignore (sub t)) targs | TClass _ -> () | t -> ignore (T.map_ty sub t));
  1 + !d

(* No type parameter in it, nor a generic class as its own body names it *)
let open_ (t : ty) =
  let found = ref false in
  let rec go t =
    (match[@warning "-4"] t with
     | TVar _ -> found := true
     | TClass c when c.origin = None && c.tparams <> [] -> found := true
     | TClass { origin = Some _; targs; _ } -> List.iter (fun t -> ignore (go t)) targs
     | _ -> ());
    match[@warning "-4"] t with TClass _ -> t | t -> T.map_ty go t in
  ignore (go t);
  !found

type binding = (string * ty) list

let rec put (b : binding) (t : ty) : ty =
  match[@warning "-4"] t with
  | TVar n -> Option.value (List.assoc_opt n b) ~default:t
  | TClass c when c.origin = None && c.tparams <> [] && List.for_all (fun (p : Syntax.Ast.type_param) -> List.mem_assoc p.tname b) c.tparams ->
    TClass (T.instantiate c (List.map (fun (p : Syntax.Ast.type_param) -> List.assoc p.tname b) c.tparams))
  | t -> T.map_ty (put b) t

let bind (ps : Syntax.Ast.type_param list) tys : binding =
  if List.length ps = List.length tys then List.map2 (fun (p : Syntax.Ast.type_param) t -> (p.tname, t)) ps tys else []

type state = {
  known : cls list;   (* Type_args.classes, as the compiler left it *)
  mutable seen : (stmt list * binding) list;
  mutable todo : (string * stmt list * param list * binding) list;
  mutable instances : int;
  mutable places : int;
  mutable beyond : int;
  mutable faults : string list;
  mutable leant : (string * cls) list;   (* what an instance needed and found: the kind, the class *)
}

let fault st fmt = Printf.ksprintf (fun s -> if not (List.mem s st.faults) then st.faults <- s :: st.faults) fmt

(* [c] has what [kind] says it needs, or that is a fault *)
let need st kind has where what (c : cls) =
  if not has then fault st "%s: %s: %s" where what c.cname
  else if not (List.exists (fun (k, d) -> k = kind && d == c) st.leant) then st.leant <- (kind, c) :: st.leant

let same_binding (a : binding) (b : binding) = List.length a = List.length b && List.for_all2 (fun (m, t) (n, u) -> m = n && equal_ty t u) a b

let push st name body params (b : binding) =
  let others = List.filter (fun (body', _) -> body' == body) st.seen in
  if body <> [] && not (List.exists (fun (_, b') -> same_binding b b') others) then
    if List.length others >= most || List.exists (fun (_, t) -> depth t > deepest) b then st.beyond <- st.beyond + 1
    else begin
      st.seen <- (body, b) :: st.seen;
      if b <> [] then st.instances <- st.instances + 1;
      st.todo <- (name, body, params, b) :: st.todo
    end

(* The type arguments of an instance *)
let given st what tys =
  List.iter (fun t ->
      List.iter (fun (c : cls) ->
          need st "known" (List.memq c st.known) what "A CLASS OF A TYPE PARAMETER IS NOT KNOWN" c) (classes_of t)) tys

let shown_args tys = "[" ^ String.concat ", " (List.map ty_name tys) ^ "]"

let push_method st (c : cls) b (m : meth) = push st (ty_name (TClass c) ^ "." ^ m.mname) m.mbody m.msig.params b

(* What makes an object's text: walked where an operation asks for the text of one *)
let texts = [ "__repr__"; "__str__"; "__format__" ]

(* An instance of a generic class: its methods, and its bases' *)
let rec made_class st (c : cls) =
  match c.origin with
  | Some g when not (List.exists open_ c.targs) ->
    given st (ty_name (TClass c)) c.targs;
    let b = bind g.tparams c.targs in
    List.iter (fun (m : meth) -> if m.mast.type_params = [] && not (List.mem m.mname texts) then push_method st c b m) g.methods;
    (match c.base with Some k -> made_class st k | None -> ())
  | Some _ | None -> ()

let rec made_ty st (t : ty) =
  match[@warning "-4"] t with
  | TClass c -> made_class st c; List.iter (made_ty st) c.targs
  | t -> ignore (T.map_ty (fun u -> made_ty st u; u) t)

(* -- what an operation on a value of type [t] needs written --------------------------- *)

(* [t]'s classes as an operation reaches them: [inside] says which fields of a dataclass it goes into *)
let reached inside (t : ty) (f : cls -> unit) =
  let seen = ref [] in
  let rec go t =
    match[@warning "-4"] t with
    | TClass c ->
      if not (List.memq c !seen) then begin
        seen := c :: !seen;
        f c;
        if c.dataclass then List.iter (fun fd -> if inside c fd then go (T.member_ty c fd.fty)) (dc_fields c)
      end
    (* (a function, a generator, a job and a type are the same object or not) *)
    | TFunc _ | TIter _ | TGen _ | TCoro _ | TJob _ | TType _ -> ()
    | t -> ignore (T.map_ty (fun u -> go u; u) t) in
  go t

let own (c : cls) name = find_method c name <> None

let compared st where t =
  if Semantic.Builtins.eq_comparable t then
    reached (fun c fd -> fd.fopts.fcompare && not (own c "__eq__")) t (fun c ->
        if T.has_gen_eq c then
          List.iter (fun (d : cls) ->
              if T.gen_eq d then need st "compared" (generic_of d).compared where "THE == OF A TYPE PARAMETER'S CLASS IS NOT WRITTEN" (generic_of d))
            (T.subtree (T.eq_root c)))

let hashed st where t =
  reached (fun c fd -> hash_field fd && not (own c "__hash__")) t (fun c ->
      let g = generic_of c in
      if g.dhash && not (is_namedtuple g) then need st "hashed" g.hashed where "THE HASH OF A TYPE PARAMETER'S CLASS IS NOT WRITTEN" g)

(* The methods that make the text of a [c]: the class's or the ones it inherits, and those of the classes below it *)
let rec inherited_text st (k : cls) =
  if k.origin <> None && not (List.exists open_ k.targs) then
    List.iter (fun (m : meth) -> if List.mem m.mname texts then push_method st k (bind (generic_of k).tparams k.targs) m) (generic_of k).methods;
  if not (List.exists (fun (m : meth) -> m.mname = "__repr__") (generic_of k).methods) then Option.iter (inherited_text st) k.base

let text_methods st (c : cls) =
  let rec is_one (d : cls) =
    (generic_of d == generic_of c && List.length d.targs = List.length c.targs && List.for_all2 equal_ty d.targs c.targs)
    || (match d.base with Some b -> is_one b | None -> false) in
  List.iter (inherited_text st) (c :: List.filter is_one (List.tl (T.subtree c)))

let printed ?(repr = false) st where t =
  reached (fun c fd -> fd.fopts.frepr && not (own c "__repr__")) t (text_methods st);
  (* (str() of an object with a __str__ is that, and repr() inside a container) *)
  let by_str = match[@warning "-4"] t with TClass c | TOptional (TClass c) -> (not repr) && own c "__str__" | _ -> false in
  if not by_str then reached (fun c fd -> fd.fopts.frepr && not (own c "__repr__")) t (fun c ->
      let g = generic_of c in
      if g.dataclass && g.drepr && not (own c "__repr__") then
        need st "printed" g.printed where "THE TEXT OF A TYPE PARAMETER'S CLASS IS NOT WRITTEN" g)

let ordered st where ops t =
  let rec go t =
    match[@warning "-4"] t with
    | TClass c when is_namedtuple c ->
      List.iter (fun m -> need st m (Hashtbl.mem nt_order_used (c.cmod, c.cname, m)) where "THE ORDER OF A TYPE PARAMETER'S CLASS IS NOT WRITTEN" c) ops
    | TClass c when c.dorder -> need st "ordered" (generic_of c).ordered where "THE ORDER OF A TYPE PARAMETER'S CLASS IS NOT WRITTEN" (generic_of c)
    | TList t | TTupleOf t -> go t
    | TTuple ts -> List.iter go ts
    | _ -> () in
  go t

let order_method : Syntax.Ast.cmpop -> string option = function
  | Lt -> Some "lt_" | LtE -> Some "le_" | Gt -> Some "gt_" | GtE -> Some "ge_"
  | Eq | NotEq | Is | IsNot | In | NotIn -> None

let contains_sub s sub =
  let n = String.length sub in
  let rec at i = i + n <= String.length s && (String.sub s i n = sub || at (i + 1)) in
  at 0

(* -- the walk ------------------------------------------------------------------------- *)

let expr st name (b : binding) (x : expr) =
  let ty (t : ty) = if b = [] then t else put b t in
  let where (x : expr) = Printf.sprintf "%s:%d" name x.loc.line in
  (* an operation on [y], where its type names a parameter *)
  let on f (y : expr) = if b <> [] && open_ y.ty then begin st.places <- st.places + 1; f st (where x) (ty y.ty) end in
  (* (the text of any object may be that of an instance: `print(ranks)`) *)
  let shown ?(repr = false) (y : expr) = if b <> [] && open_ y.ty then on (printed ~repr) y else printed ~repr st (where x) (ty y.ty) in
  made_ty st (ty x.ty);
  if b <> [] && open_ x.ty then begin
    let rec keys t =
      (match[@warning "-4"] t with TDict (k, _) | TSet k | TFrozenSet k when open_ k -> hashed st (where x) (ty k); compared st (where x) (ty k) | _ -> ());
      match[@warning "-4"] t with TClass _ -> t | t -> T.map_ty keys t in
    ignore (keys x.ty)
  end;
  let func (f : func) tys =
    let tys = List.map ty tys in
    let what = f.name ^ shown_args tys in
    if List.exists open_ tys then st.beyond <- st.beyond + 1
    else begin
      List.iter (made_ty st) tys;
      given st what tys;
      push st what f.body f.fsig.params (bind f.fast.type_params tys)
    end in
  match[@warning "-4"] x.e with
  | Call (Generic (f, tys), _, _) | GenericRef (f, tys) -> func f tys
  | Call (GenericMethod (m, tys), xs, _) ->
    let tys = List.map ty tys in
    let g = generic_of m.mcls in
    let rec at (c : cls) = if generic_of c == g then Some c else Option.bind c.base at in
    let of_class = match xs with
      | r :: _ when g.tparams <> [] -> (match[@warning "-4"] ty r.ty with TClass c | TOptional (TClass c) -> Option.map (fun (c : cls) -> bind g.tparams c.targs) (at c) | _ -> None)
      | _ -> Some [] in
    let what = m.mcls.cname ^ "." ^ m.mname ^ shown_args tys in
    if List.exists open_ tys || of_class = None then st.beyond <- st.beyond + 1
    else begin
      List.iter (made_ty st) tys;
      given st what tys;
      push st what m.mbody m.msig.params (Option.get of_class @ bind m.mast.type_params tys)
    end
  | Closure f -> push st (name ^ "." ^ f.name) f.body f.fsig.params b
  | Compare ((Eq | NotEq), p, q) -> on compared p; on compared q
  | Compare ((In | NotIn), p, q) -> on compared p; on compared q
  | Compare (op, p, q) when order_method op <> None ->
    let m = Option.get (order_method op) in
    List.iter (fun (y : expr) -> on (fun st w t -> ordered st w [ m ] t; match[@warning "-4"] t with TClass _ -> () | t -> compared st w t) y) [ p; q ]
  | Chain (xs, ops) ->
    let ms = List.filter_map order_method ops in
    List.iter (on (fun st w t -> if ms <> [] then ordered st w ms t; if ms = [] then compared st w t)) xs
  | Call (Builtin { bk = Contains _; _ }, xs, _) -> List.iter (on compared) xs
  | Call (Builtin { bk = Print _ | StrOf | ReprOf as k; _ }, xs, _) -> List.iter (shown ~repr:(k = ReprOf)) xs
  (* (str(x) of an object: its method, an object's __str__ among them, which calls its __repr__) *)
  | Call (Method m, y :: _, _) when List.mem m.mname texts -> printed st (where x) (ty y.ty)
  | Call (Super m, y :: _, _) when List.mem m.mname texts -> (
      match[@warning "-4"] ty y.ty with TClass c -> Option.iter (inherited_text st) c.base | _ -> ())
  | Call (Builtin { info = { bcall = CMethod ("contains" | "index" | "count" | "remove"); _ }; _ }, xs, _) -> List.iter (on compared) xs
  | Call (Builtin { info = { bcall = CFunc n; _ }; _ }, xs, _) when List.exists (contains_sub n) [ "contains"; "tuple_index"; "py_index"; "py_count"; "py_remove" ] -> List.iter (on compared) xs
  | Call (Builtin { bk = Sorted; _ }, xs, _) -> List.iter (on (fun st w -> ordered st w [ "lt_" ])) xs
  | Call (Builtin { info = { bcall = CFunc n | CMethod n; _ }; _ }, [ y ], _) when List.exists (contains_sub n) [ "sort"; "_min"; "_max" ] ->
    on (fun st w -> ordered st w [ "lt_" ]) y
  (* sorted(xs, key=k), min() and max() by a key: the C++ orders the keys as the built-in types' *)
  | Call (Builtin { info = { bcall = CFunc n | CMethod n; _ }; _ }, xs, _) when List.exists (contains_sub n) [ "sort"; "min_by"; "max_by" ] ->
    List.iter (fun (y : expr) -> match[@warning "-4"] y.ty with
        | (TFunc (_, r) | TOptional (TFunc (_, r))) when b <> [] && open_ r ->
          st.places <- st.places + 1;
          List.iter (fun (c : cls) -> fault st "%s: THE ORDER OF A TYPE PARAMETER'S CLASS IS NOT ASKED, AS A KEY: %s" (where x) c.cname) (classes_of (ty r))
        | _ -> ()) xs
  | Format ps -> List.iter (function FValue y | FFixed (y, _) -> shown y | FLit _ -> ()) ps
  | _ -> ()

let body st (name, stmts, (params : param list), b) =
  let var (v : var) = made_ty st (if b = [] then v.vty else put b v.vty) in
  List.iter (fun (p : param) -> var p.pvar; Option.iter (iter_expr (expr st name b)) p.pdefault) params;
  List.iter (iter_stmt (fun s ->
      List.iter var (binds s);
      List.iter (iter_expr (expr st name b)) (stmt_exprs s))) stmts

let run ?without (p : program) : state =
  (* (the compiler's list is read first and put back: instantiate adds to it) *)
  let before = !Semantic.Type_args.classes in
  Fun.protect ~finally:(fun () -> Semantic.Type_args.classes := before) @@ fun () ->
  let known = match without with Some (w : cls) -> List.filter (fun c -> c != w) before | None -> before in
  let st = { known; seen = []; todo = []; instances = 0; places = 0; beyond = 0; faults = []; leant = [] } in
  let closures = List.concat_map (fun m -> List.map fst m.closures @ List.map fst m.method_closures) p.modules in
  List.iter (fun (f : func) ->
      if f.extern = None && f.fast.type_params = [] && not (List.memq f closures) then push st f.name f.body f.fsig.params []) (program_funcs p);
  List.iter (fun (c : cls) ->
      if c.tparams = [] then begin
        Option.iter (made_class st) c.base;
        List.iter (fun fd -> made_ty st fd.fty) (c.fields @ c.dfields);
        List.iter (fun (m : meth) -> if m.mhost = None && m.mast.type_params = [] then push st (c.cname ^ "." ^ m.mname) m.mbody m.msig.params []) c.methods
      end) (program_classes p);
  let rec go () = match st.todo with
    | [] -> ()
    | u :: rest -> st.todo <- rest; body st u; go () in
  go ();
  st

let report (p : program) : string list * bool =
  let st = run p in
  let s n = if n = 1 then "" else "s" in
  ((if st.instances = 0 then []
    else [ Printf.sprintf "type parameters: %d instance%s of generic code%s, %d operation%s on their values" st.instances (s st.instances)
             (if st.beyond = 0 then "" else Printf.sprintf " (%d not followed)" st.beyond) st.places (s st.places) ])
   @ List.rev st.faults, st.faults = [])

(* The control: each thing an instance leans on taken away, one at a time (a class out of the compiler's list, the mark
   of a generated method); the check must refuse each. Each is said by its kind and class. *)
let control (p : program) : string list =
  let leant = List.rev (run p).leant in
  let refused (kind, (c : cls)) =
    let gone set back = set (); Fun.protect ~finally:back (fun () -> (run p).faults <> []) in
    match kind with
    | "known" -> (run ~without:c p).faults <> []
    | "compared" -> gone (fun () -> c.compared <- false) (fun () -> c.compared <- true)
    | "hashed" -> gone (fun () -> c.hashed <- false) (fun () -> c.hashed <- true)
    | "printed" -> gone (fun () -> c.printed <- false) (fun () -> c.printed <- true)
    | "ordered" -> gone (fun () -> c.ordered <- false) (fun () -> c.ordered <- true)
    | m -> let k = (c.cmod, c.cname, m) in gone (fun () -> Hashtbl.remove nt_order_used k) (fun () -> Hashtbl.replace nt_order_used k ()) in
  List.map (fun ((kind, (c : cls)) as l) -> Printf.sprintf "%s %s: %s" kind c.cname (if refused l then "refused" else "PASSES")) leant

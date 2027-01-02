(* SPDX-License-Identifier: MIT *)
(* The functions, the methods and the classes with a type parameter bound by snakehead.types.Numeric.

   Their bodies are checked once for each of its types (Check_bodies.monomorphise), and the program keeps the instances its
   calls ask for. One whose body does not check for its type (a fixed width where an int is wanted, say) is an
   error only at a call that gives that type. *)

open Hir

let error = Syntax.Diag.error

type owner = OFunc of func | OMeth of meth
let same a b = match a, b with OFunc f, OFunc g -> f == g | OMeth m, OMeth n -> m == n | _ -> false
let params = function OFunc f -> f.fast.type_params | OMeth m -> m.mast.type_params
let name_of = function OFunc f -> f.name | OMeth m -> m.mcls.cname ^ "." ^ m.mname

(* The functions with such a type parameter, with the names of all that are constrained; and the instances whose
   body has an error *)
let owners : (owner * string list) list ref = ref []
let failed : (owner * ty list * (Syntax.Ast.loc * string)) list ref = ref []

let reset () = owners := []; failed := []; Types.numeric := Types.numbers

(* [f] of each combination [cs] gives, but of those with an error where one of them is Numeric's *)
let each (cs : (string * ty list) list) o f =
  let rec combos = function
    | [] -> [ [] ]
    | (n, ts) :: rest -> List.concat_map (fun t -> List.map (fun c -> (n, t) :: c) (combos rest)) ts in
  if not (List.exists (fun (_, ts) -> Types.is_numeric ts) cs) then List.map f (combos cs)
  else begin
    owners := (o, List.map fst cs) :: List.filter (fun (p, _) -> not (same p o)) !owners;
    failed := List.filter (fun (p, _, _) -> not (same p o)) !failed;
    let made = List.filter_map (fun binding ->
        let closures = Context.mctx.closures and method_closures = Context.mctx.method_closures in
        try Some (f binding)
        with Syntax.Diag.Error (l, why) ->
          Context.mctx.closures <- closures; Context.mctx.method_closures <- method_closures;
          failed := (o, List.map snd binding, (l, why)) :: !failed;
          None) (combos cs) in
    if made = [] then (match List.rev !failed with (_, _, (l, why)) :: _ -> error l "%s" why | [] -> ());
    made
  end

(* The body of one checked so: the instances' one after the other, each starting from the parameters *)
let joined loc (ps : param list) (instances : (param list * stmt list) list) =
  List.concat_map (fun (qs, body) ->
      List.map2 (fun p (q : param) -> Guards.mk_stmt (Assign (q.pvar, mk (Local p.pvar) p.pty loc)) loc) ps qs @ body) instances
let func_body (f : func) = joined f.floc_ f.fsig.params (List.map (fun (_, (g : func)) -> (g.fsig.params, g.body)) f.mono)
let meth_body (m : meth) = joined m.mloc m.msig.params (List.map (fun (_, (g : meth)) -> (g.msig.params, g.mbody)) m.mmono)

let rec iter_all g (b : stmt list) =
  let seen (x : expr) = g x; match x.e with Closure f -> iter_all g f.body | _ -> () in
  List.iter (iter_expr seen) (block_exprs b)

(* The instances of generic classes a type names *)
let rec class_instances (t : ty) : cls list =
  let inner = ref [] in
  ignore (Types.map_ty (fun u -> inner := class_instances u @ !inner; u) t);
  match t with TClass c when c.targs <> [] && not c.cself -> c :: !inner | _ -> !inner

(* The types an owner's type parameter [n], left as it is in a body checked once, may be by its list of types *)
let listed (owner : (string * Syntax.Ast.type_param list) list) n =
  Option.value ~default:[] (List.find_map (fun (home, tps) ->
      match List.find_opt (fun (p : Syntax.Ast.type_param) -> p.tname = n) tps, Hashtbl.find_opt Context.pctx.module_globals home with
      | Some p, Some globals ->
        (match Types.type_param_bounds { Context.globals } [ p ] with [ (_, Context.TConstraints ts) ] -> Some ts | _ -> None)
      | _ -> None) owner)

let program (p : program) =
  if !owners <> [] then begin
    let equal a b = List.length a = List.length b && List.for_all2 equal_ty a b in
    let wanted : (owner * ty list) list ref = ref [] and classes : cls list ref = ref [] in
    let class_params = function OMeth m -> (generic_of m.mcls).tparams | OFunc _ -> [] in
    let within = ref [] in
    let rec body b =
      iter_all (fun (x : expr) ->
          typed x.loc x.ty;
          match x.e with
          | Call (Generic (f, tys), _, _) | GenericRef (f, tys) -> given x.loc (OFunc f) tys
          | Call (GenericMethod (m, tys), recv :: _, _) ->
            given x.loc (OMeth m) ((match recv.ty with TClass c when (generic_of m.mcls).tparams <> [] -> c.targs | _ -> []) @ tys)
          | _ -> ()) b
    (* a class's instance: each of its methods, of its type arguments (one with type parameters of its own where it is called) *)
    and typed loc t =
      List.iter (fun (c : cls) ->
          let known = function TVar n -> listed !within n <> [] | t -> not (has_type_var t) in
          (* (of the type parameters of the body it is in: asked in each such body) *)
          let open_ = List.exists (function TVar _ -> true | _ -> false) c.targs in
          if List.for_all known c.targs && (open_ || not (List.memq c !classes)) then begin
            if not open_ then classes := c :: !classes;
            List.iter (fun (m : meth) -> if m.mast.type_params = [] then given loc (OMeth m) c.targs) (generic_of c).methods;
            Option.iter (fun b -> typed loc (TClass b)) c.base
          end) (class_instances t)
    and given loc o tys =
      match List.find_opt (fun (q, _) -> same q o) !owners with
      | None -> ()
      | Some (_, names) ->
        let named = List.combine (List.map (fun (t : Syntax.Ast.type_param) -> t.tname) (class_params o @ params o)) tys in
        let tys = List.map (fun n -> List.assoc n named) names in
        let rec each = function
          | [] -> [ [] ]
          | t :: rest ->
            let ts = match t with TVar n -> (match listed !within n with [] -> [ t ] | ts -> ts) | _ -> [ t ] in
            let more = each rest in
            List.concat_map (fun t -> List.map (fun r -> t :: r) more) ts in
        List.iter (fun tys ->
        if not (List.exists (fun (q, us) -> same q o && equal us tys) !wanted) then begin
          (match List.find_opt (fun (q, us, _) -> same q o && equal us tys) !failed with
           | Some (_, _, (l, why)) ->
             error loc "%s does not take %s: with it its line %d is an error: %s" (name_of o) (String.concat ", " (List.map ty_name tys)) l.line why
           | None -> ());
          wanted := (o, tys) :: !wanted;
          match o with
          | OFunc f -> List.iter (fun (us, (g : func)) -> if equal us tys then body g.body) f.mono
          | OMeth m -> List.iter (fun (us, (g : meth)) -> if equal us tys then body g.mbody) m.mmono
        end) (each tys) in
    let plain o = not (List.exists (fun (q, _) -> same q o) !owners) in
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        List.iter (function
            | IFunc f -> within := [ (f.fmod, f.fast.type_params) ]; if plain (OFunc f) then begin List.iter (fun q -> typed f.floc_ q.pty) f.fsig.params; body f.body end
            | IClass c ->
              Option.iter (fun b -> typed c.cloc (TClass b)) c.base;
              List.iter (fun (f : field) -> typed f.floc f.fty) c.fields;
              List.iter (fun (me : meth) ->
                  within := [ (c.cmod, me.mast.type_params); (c.cmod, c.tparams) ];
                  if plain (OMeth me) then body me.mbody) c.methods;
              within := []
            | IConst _ | IEnum _ -> ()) m.items;
        Option.iter (fun (f : func) -> body f.body) m.main) p.modules;
    let gone : func list ref = ref [] in
    let drop b = iter_all (fun (x : expr) -> match x.e with Closure f -> gone := f :: !gone | _ -> ()) b in
    (* (of one that no call reaches, its first) *)
    let kept o all =
      let asked = List.filter (fun (us, _) -> List.exists (fun (q, tys) -> same q o && equal us tys) !wanted) all in
      if asked = [] then [ List.hd all ] else asked in
    List.iter (fun (o, _) -> match o with
        | OFunc f ->
          let k = kept o f.mono in
          List.iter (fun ((_, (g : func)) as i) -> if not (List.memq i k) then drop g.body) f.mono;
          f.mono <- k;
          f.body <- func_body f
        | OMeth m ->
          let k = kept o m.mmono in
          List.iter (fun ((_, (g : meth)) as i) -> if not (List.memq i k) then drop g.mbody) m.mmono;
          m.mmono <- k;
          m.mbody <- meth_body m) !owners;
    if !gone <> [] then
      List.iter (fun (m : module_) ->
          m.closures <- List.filter (fun (f, _) -> not (List.memq f !gone)) m.closures;
          m.method_closures <- List.filter (fun (f, _) -> not (List.memq f !gone)) m.method_closures) p.modules
  end

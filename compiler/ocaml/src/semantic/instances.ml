(* SPDX-License-Identifier: MIT *)
(* Generic functions and methods whose instances have no end: one that, on a cycle of calls,
   passes on a type made from its own type parameter (def f[T](x: T): f([x])) needs f[int],
   f[list[int]], f[list[list[int]]]... CPython runs it, having no instances; each is a C++ function
   of its own here, so it is an error.

   An edge goes from a type parameter to the callee's whose type argument names it, and it grows
   when that argument is more than the parameter itself. The instances have no end just when a
   cycle has an edge that grows, in code that is instantiated at all: reached by calls from code
   with no type parameters (a template no call instantiates makes nothing). *)

open Hir

type owner = OFunc of func | OMeth of meth

let same a b = match a, b with
  | OFunc f, OFunc g -> f == g
  | OMeth m, OMeth n -> m == n
  | (OFunc _ | OMeth _), (OFunc _ | OMeth _) -> false

type edge = { src : owner * string; dst : owner * string; grows : bool; at : string * loc }

let names ps = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) ps

(* The type parameters a type names *)
let params_in (t : ty) =
  let l = ref [] in
  let rec go t = (match[@warning "-4"] t with TVar n -> if not (List.mem n !l) then l := n :: !l | _ -> ()); Types.map_ty go t in
  ignore (go t);
  !l

let check (p : program) =
  let edges = ref [] and calls = ref [] in
  (* [scope]: the type parameters in sight, each with the function or method it is of *)
  let rec body who scope (b : stmt list) = List.iter (iter_expr (expr who scope)) (block_exprs b)
  and expr who scope (x : expr) =
    let call callee args =
      calls := (who, callee) :: !calls;
      List.iter (fun (n, t) ->
          List.iter (fun v -> match List.assoc_opt v scope with
              | Some o ->
                let grows = (match[@warning "-4"] t with TVar _ -> false | _ -> true) in
                edges := { src = (o, v); dst = (callee, n); grows; at = (!Syntax.Diag.file, x.loc) } :: !edges
              | None -> ()) (params_in t)) args in
    let bind ps tys = if List.length ps = List.length tys then List.combine (names ps) tys else [] in
    (* the class's own type parameters, as the object's type gives them (in the class itself, they are its own) *)
    let of_class (m : meth) (args : expr list) =
      let g = generic_of m.mcls in
      match[@warning "-4"] args with
      | { ty = TClass c; _ } :: _ when generic_of c == g ->
        if c.origin = None then List.map (fun n -> (n, TVar n)) (names g.tparams) else bind g.tparams c.targs
      | _ -> [] in
    let its (m : meth) = Option.value (List.find_opt (fun (k : meth) -> k.mname = m.mname) (generic_of m.mcls).methods) ~default:m in
    match[@warning "-4"] x.e with
    | Call (Func f, _, _) | FuncRef f -> call (OFunc f) []
    | Call (Generic (f, tys), _, _) | GenericRef (f, tys) -> call (OFunc f) (bind f.fast.type_params tys)
    | Call (Method m, args, _) -> call (OMeth (its m)) (of_class m args)
    | Call (GenericMethod (m, tys), args, _) -> call (OMeth (its m)) (of_class m args @ bind m.mast.type_params tys)
    | Call (Ctor (c, _), _, _) ->
      (match List.find_opt (fun (m : meth) -> m.mname = "__init__") (generic_of c).methods, x.ty with
       | Some m, TClass k when k.origin <> None -> call (OMeth m) (bind (generic_of c).tparams k.targs)
       | Some m, _ -> call (OMeth m) []
       | None, _ -> ())
    (* its body reads the type parameters around it, and runs for the same instance *)
    | Closure f -> body who (List.map (fun n -> (n, OFunc f)) (names f.fast.type_params) @ scope) f.body
    | _ -> () in
  let own o ps = List.map (fun n -> (n, o)) (names ps) in
  let roots = ref [] in
  let start o scope b =
    if scope = [] then roots := o :: !roots;
    body o scope b in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> start (OFunc f) (own (OFunc f) f.fast.type_params) f.body
          | IClass c -> List.iter (fun (k : meth) -> start (OMeth k) (own (OMeth k) (k.mast.type_params @ c.tparams)) k.mbody) c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      (* a nested function called by its name: its own type parameters, then those around it *)
      List.iter (fun ((f : func), (o : func)) -> body (OFunc f) (own (OFunc f) f.fast.type_params @ own (OFunc o) o.fast.type_params) f.body) m.closures) p.modules;
  if List.exists (fun e -> e.grows) !edges then begin
    let key = function OFunc f -> func_key f | OMeth m -> meth_key m in
    let from = Hashtbl.create 1024 in
    List.iter (fun (a, b) -> Hashtbl.add from (key a) (a, b)) !calls;
    let reached = Hashtbl.create 1024 and work = ref !roots in
    let is_reached o = List.exists (same o) (Hashtbl.find_all reached (key o)) in
    while !work <> [] do
      let o = List.hd !work in
      work := List.tl !work;
      if not (is_reached o) then begin
        Hashtbl.add reached (key o) o;
        List.iter (fun (a, b) -> if same a o then work := b :: !work) (Hashtbl.find_all from (key o))
      end
    done;
    let same_param (a, n) (b, m) = same a b && n = m in
    let param (o, n) = (key o, n) in
    let out = Hashtbl.create 1024 in
    List.iter (fun e -> Hashtbl.add out (param e.src) e) !edges;
    let rec leads seen from target =
      same_param from target
      || (not (List.exists (same_param from) (Hashtbl.find_all seen (param from)))
          && begin
            Hashtbl.add seen (param from) from;
            List.exists (fun e -> same_param e.src from && leads seen e.dst target) (Hashtbl.find_all out (param from))
          end) in
    List.iter (fun e ->
        if e.grows && is_reached (fst e.src) && leads (Hashtbl.create 16) e.dst e.src then begin
          Syntax.Diag.file := fst e.at;
          Syntax.Diag.error (snd e.at)
            "this call, on a cycle of calls, passes %s a type made from its own type parameter %s: each type is a function of its own when compiled, and there is no end of them"
            (match fst e.dst with OFunc f -> f.name | OMeth m -> (generic_of m.mcls).cname ^ "." ^ m.mname) (snd e.src)
        end) (List.rev !edges)
  end

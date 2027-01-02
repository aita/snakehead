(* SPDX-License-Identifier: MIT *)
(* The HIR for the proofs (Bridge): a program's functions translated, checked by the verified checker, and the report
   of it. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Bridge_base
open Bridge_stmt
module F = Formal_hir

let unit_fn env (u : unit_) : F.func =
  let bounded_of (ps : Syntax.Ast.type_param list) = List.filter_map (fun (p : Syntax.Ast.type_param) -> if p.tbound <> None then Some p.tname else None) ps in
  bounded := (match u with
      | UFunc f | UVal (FClo f | FRef f) -> bounded_of f.fast.type_params
      | UMeth m | UInit (m, _) -> bounded_of m.mast.type_params @ bounded_of (base_cls m.mcls).tparams);
  tsubst := (match u with UFunc f | UVal (FRef f) -> Option.value (List.assq_opt f !mono_binding) ~default:[]
                      | UMeth m | UInit (m, _) -> Option.value (List.assq_opt m !meth_binding) ~default:[] | UVal (FClo _) -> []);
  cur_unit := unit_name u;
  yields := (match[@warning "-4"] u with
      | UFunc { generator = Some _; fsig = { ret = TGen (y, _, _) | TIter y; _ }; _ } -> Some y
      | _ -> None);
  match u with
  | UFunc f ->
    let f = if !tsubst = [] then f else { f with body = List.map sub_stmt f.body } in
    if !tsubst <> [] && compares_functions f.body then outside "a comparison of functions, in an instance no program can call";
    if f.generator <> None && env.opq = 0 then outside "a generator";
    if f.extern <> None then outside "a host function";
    if f.captures <> [] || f.captures_self <> None then outside "a closure";
    if f.mono <> [] then outside "a generic function";
    let ls = new_locals false in
    let ps = params env ls f.fsig in
    let ret = match[@warning "-4"] f.fsig.ret with
      | t when f.generator = None || env.opq = 3 -> ty env t
      | TGen (_, _, r) | TCoro r -> ty env r
      | _ -> F.TNone in
    finish env ls ps ret (if f.generator <> None && env.opq = 3 then gen_body env ls f.fsig.ret f.body else in_ranges f.fsig.params f.body (block env ls))
  | UMeth m ->
    if m.mmono <> [] then outside "a generic method";
    let body = if !tsubst = [] then m.mbody else List.map sub_stmt m.mbody in
    if !tsubst <> [] && compares_functions body then outside "a comparison of functions, in an instance no program can call";
    let ls = new_locals false in
    let self_ty = TClass m.mcls in
    let s = fresh_local ls self_ty in
    ls.self <- Some s;
    let ps = ty env self_ty :: params env ls m.msig in
    let ret = ty env m.msig.ret in
    finish env ls ps ret (in_ranges m.msig.params body (block env ls))
  | UInit (m, _) when env.opq = 3 && (match init_fn env heap_site { m with mbody = m.mbody } with _ -> false | exception Outside _ -> true) ->
    (* inference, an __init__ of another shape: an object, the __init__'s statements on it (a
       store of a field seen as any other's), the object *)
    let ls = new_locals true in
    let ps = params env ls m.msig in
    let t = TClass m.mcls in
    let s = fresh_local ls t in
    ls.self <- Some s;
    let body = block env ls (if !tsubst = [] then m.mbody else List.map sub_stmt m.mbody) in
    finish env ls ps (ty env t) (F.Assign (s, F.X (F.XOpaque (ty env t, [], [], []), [])) :: body @ [ F.Return (Some (F.Local s)) ])
  | UInit (m, site) -> in_ranges m.msig.params m.mbody (fun _ -> init_fn env site m)
  | UVal kind ->
    (* a function value's function: its object first (the captured values its fields) *)
    let i = match index_of same_fv kind (List.map fst !fv_list) with Some i -> i | None -> outside "a function value the slice did not find" in
    let k = List.length env.classes + i in
    let ls = new_locals false in
    let s = fresh_local ls TNone in
    (match kind with
     | FClo f ->
       if f.generator <> None && env.opq <> 3 then outside "a generator";
       let ps = params env ls f.fsig in
       let own = match f.captures_self with
         | None -> []
         | Some c ->
           let o = fresh_flocal ls (ty env (TClass c)) in
           ls.self <- Some o;
           [ F.Assign (o, F.Field (F.Local s, k, 0)) ] in
       let caps = own @ List.mapi (fun j (v : var) ->
           let j = j + List.length own in
           if v.boxed then begin
             let c = fresh_flocal ls (F.TClass (cell_index env v)) in
             ls.cells <- (v.vid, c) :: ls.cells;
             F.Assign (c, F.Field (F.Local s, k, j))
           end else F.Assign (local env ls v, F.Field (F.Local s, k, j))) f.captures in
       ignore (fv_fields env kind);
       finish env ls (F.TClass k :: ps) (ty env f.fsig.ret) (caps @ (if f.generator <> None then gen_body env ls f.fsig.ret f.body else in_ranges f.fsig.params f.body (block env ls)))
     | FRef g ->
       let ps = params env ls g.fsig in
       let args = List.map (fun (p : param) -> F.Local (local env ls p.pvar)) g.fsig.params in
       if env.opq <> 3 && g.generator <> None then outside "a generator made";
       let gi = match unit_index env (UFunc g) with Some gi -> gi | None -> outside "a function value of a function outside the slice" in
       finish env ls (F.TClass k :: ps) (ty env g.fsig.ret) [ F.Return (Some (F.Call (F.Func gi, args))) ])

let rec exc_name (x : F.exc) = match[@warning "-4"] x with
  | F.XUser i | F.XObj (i :: _, _, _) | F.XClass (i :: _, _) -> (match List.nth_opt !user_excs i with Some c -> c.cname | None -> "?")
  | F.XObj ([], b, _) | F.XMsg (b, _) | F.XClass ([], b) -> exc_name b
  | x -> match List.find_opt (fun (_, y, _) -> y = x) excs with Some (n, _, _) -> n | None -> "?"

(* The allocation sites of a translated body. *)
let rec sites_e acc (e : F.expr) =
  match e with
  | F.Call (F.Ctor (_, s), args) -> List.fold_left sites_e (s :: acc) args
  | F.Call ((F.Func _ | F.Virt _), args) -> List.fold_left sites_e acc args
  | F.Arith (_, a, b) | F.Compare (_, a, b) | F.And (a, b) | F.Or (a, b) -> sites_e (sites_e acc a) b
  | F.Concat (a, b) | F.StrCompare (_, a, b) -> sites_e (sites_e acc a) b
  | F.Neg a | F.Not a | F.Field (a, _, _) | F.IsNone (a, _) | F.NotNone a | F.Len a -> sites_e acc a
  | F.IfExp (c, a, b) -> sites_e (sites_e (sites_e acc c) a) b
  | F.Format parts | F.ListLit (_, parts) -> List.fold_left sites_e acc parts
  | F.Index (a, b) | F.Append (a, b) -> sites_e (sites_e acc a) b
  | F.X (_, args) -> List.fold_left sites_e acc args
  | F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Str _ | F.Global _ -> acc

let rec sites_s acc (s : F.stmt) =
  let block = List.fold_left sites_s in
  match s with
  | F.Assign (_, e) | F.ExprStmt e | F.Return (Some e) -> sites_e acc e
  | F.SetField (o, _, _, e) -> sites_e (sites_e acc o) e
  | F.If (c, a, b) -> block (block (sites_e acc c) a) b
  | F.While (c, b) -> block (sites_e acc c) b
  | F.ForRange (_, a, b, _, body) -> block (sites_e (sites_e acc a) b) body
  | F.SetIndex (a, b, e) -> sites_e (sites_e (sites_e acc a) b) e
  | F.ListLoop (_, _, _, body) -> block acc body
  | F.Print args -> List.fold_left sites_e acc args
  | F.Try (b, hs, o, f) -> block (block (List.fold_left (fun acc (_, h) -> block acc h) (block acc b) hs) o) f
  | F.SetGlobal (_, e) -> sites_e acc e
  | F.Return None | F.Raise _ | F.Break | F.Continue | F.Pass -> acc

(* The kind a tag of inference's encodings is of (see [tagged]), "" for another type *)
let tag_name i = Hashtbl.fold (fun n (j, _) acc -> if j + abstract_from = i && String.starts_with ~prefix:"\000tag " n then String.sub n 5 (String.length n - 5) else acc) tvar_names ""

(* The nodes of a translated body that [here] counts *)
let rec count_e here (e : F.expr) =
  let kids = match e with
    | F.Call (_, args) | F.Format args | F.ListLit (_, args) | F.X (_, args) -> args
    | F.Arith (_, a, b) | F.Compare (_, a, b) | F.And (a, b) | F.Or (a, b) | F.Concat (a, b) | F.StrCompare (_, a, b)
    | F.Index (a, b) | F.Append (a, b) -> [ a; b ]
    | F.Neg a | F.Not a | F.Field (a, _, _) | F.IsNone (a, _) | F.NotNone a | F.Len a -> [ a ]
    | F.IfExp (c, a, b) -> [ c; a; b ]
    | F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Str _ | F.Global _ -> [] in
  List.fold_left (fun n a -> n + count_e here a) (if here e then 1 else 0) kids

let rec count_s here (s : F.stmt) =
  let e = count_e here in
  let block = List.fold_left (fun n s -> n + count_s here s) 0 in
  match s with
  | F.Assign (_, a) | F.ExprStmt a | F.Return (Some a) | F.SetGlobal (_, a) -> e a
  | F.SetField (o, _, _, a) -> e o + e a
  | F.If (c, a, b) -> e c + block a + block b
  | F.While (c, b) -> e c + block b
  | F.ForRange (_, a, b, _, body) -> e a + e b + block body
  | F.SetIndex (a, b, c) -> e a + e b + e c
  | F.ListLoop (_, _, _, body) -> block body
  | F.Print args -> List.fold_left (fun n a -> n + e a) 0 args
  | F.Try (b, hs, o, f) -> block b + List.fold_left (fun n (_, h) -> n + block h) 0 hs + block o + block f
  | F.Return None | F.Raise _ | F.Break | F.Continue | F.Pass -> 0

let opaques_s = count_s (fun e -> match[@warning "-4"] e with F.X (F.XOpaque _, _) -> true | _ -> false)

(* The parts of a body whose types the translation takes from the compiler (inference's report:
   what its types rest on): an opaque part, but for the ones that stand for a choice or a kind's
   tag, and a virtual call, whose result is of the overridden method's (the Callable's) type *)
let given_types_s = count_s (fun e -> match[@warning "-4"] e with
    | F.X (F.XOpaque ((F.TBool | F.TParam _) as t, _, _, _), []) -> (match[@warning "-4"] t with F.TParam i -> tag_name i = "" | _ -> false)
    | F.X (F.XOpaque _, _) | F.Call (F.Virt _, _) -> true
    | _ -> false)

(* The frame sites a translated body makes objects of in a loop: a constructor's own, or a
   maker's ([makers]: each maker's function, with its site) *)
let loop_sites makers (fn : F.func) =
  let site (e : F.expr) = match[@warning "-4"] e with
    | F.Call (F.Ctor (_, s), _) when Semantic.Escape.is_frame s -> Some s
    | F.Call (F.Func f, _) -> List.assoc_opt f makers
    | _ -> None in
  let found = ref [] in
  let rec go in_loop (s : F.stmt) =
    let block = List.iter (go in_loop) and loop = List.iter (go true) in
    let note e = ignore (count_e (fun e -> (match site e with Some s when not (List.mem s !found) -> found := s :: !found | _ -> ()); false) e) in
    match s with
    | F.If (c, a, b) -> (if in_loop then note c); block a; block b
    | F.While (c, b) -> note c; loop b
    | F.ForRange (_, _, _, _, b) | F.ListLoop (_, _, _, b) -> loop b
    | F.Try (b, hs, o, f) -> block b; List.iter (fun (_, h) -> block h) hs; block o; block f
    | F.Assign (_, e) | F.ExprStmt e | F.Return (Some e) | F.SetGlobal (_, e) -> if in_loop then note e
    | F.SetField (o, _, _, e) -> if in_loop then (note o; note e)
    | F.SetIndex (a, b, e) -> if in_loop then (note a; note b; note e)
    | F.Print es -> if in_loop then List.iter note es
    | F.Return None | F.Raise _ | F.Break | F.Continue | F.Pass -> () in
  List.iter (go false) fn.fbody;
  List.rev !found

(* How a claim of the compiler's about an accepted function fares: verified, whatever the opaque
   parts of the program do; verified given the compiler's summaries (raise sets, escapes) for
   them; or not verified. A theorem is about a whole program, so a function whose claim is not
   verified is taken at its worst by its callers (any exception, every argument kept): the claim
   of a function verified here rests on no other function's that is not. *)
type partial = Worst | Trusted | Unverified

(* An accepted function's raise set (Raises.v) and frame placement (Escape.v). Beyond, or an
   escape: what the function's own statements do, its opaque parts taken to raise and keep nothing and
   the functions it calls to keep to the compiler's word: a bug of the compiler. *)
type raises = Raises of partial | Raises_beyond of string list
type frame = Frame of partial | Frame_escapes

(* How the reuse of a frame object's storage at each iteration of a loop fares (Reuse.v), over the
   function's sites in loops, how many: verified; verified given the compiler's summaries for
   opaque parts of the program; not verified, because of what another function may do with such
   an object; or the function itself may read an object whose storage is reused *)
type reuse = No_loop | Reuse_verified of int | Reuse_trusted of int | Reuse_unverified of int | Reuse_read

(* Accepted by the verified checker, with how many constructs outside the slice taken as opaque
   parts. A function rejected for its opaque parts alone (the worst case may be what the checker
   cannot type) is left out: its callers take a call of it as an opaque part. *)
type verdict = Accepted of int * raises * frame * reuse | Rejected | Left_out of string

(* What the compiler says a function leaves as it was, where it says so, and how that fares
   (Effects.v): its side-effect level below Heap, and that it allocates nothing. [breaks]: the
   claims its own statements break, whatever the functions it calls do: a bug of the compiler *)
type effects = { level : (level * partial) option; no_alloc : partial option; breaks : string list }

(* The program in the slice: the classes and functions inside it, and the translation. *)
type sliced = { all : unit_ list; env : env; inside : unit_ list; fp : F.program }

(* The instantiations of generic functions, classes and methods the program makes,
   transitively: those its functions name, then those of each instantiation's body (its type
   parameters read as its types). At most 64 functions and classes, and no types that nest more than
   four deep, so that they end: every method of a class's instance is one, called or not, and a
   method may name an instance of a larger type (def wrap(self) -> Box[list[T]]) *)
let find_insts (bodies : ((string * ty) list * stmt list) list) =
  let found = ref [] and work = Queue.create () in
  let count = ref 0 in
  let rec depth (t : ty) =
    let d = ref 0 in
    ignore (Semantic.Types.map_ty (fun u -> d := max !d (1 + depth u); u) t);
    !d in
  let deep tys = List.exists (fun t -> depth t > 4) tys in
  let names ps = List.map (fun (p : Syntax.Ast.type_param) -> p.tname) ps in
  let push binding body = Queue.add (binding, body) work in
  let limit tys = !count >= 64 || deep tys in
  let add f tys =
    if f.fast.type_params <> [] && not_constrained f && f.mono = [] && List.length tys = List.length f.fast.type_params && List.for_all concrete tys
       && not (List.exists (fun (h, k) -> h == f && List.for_all2 equal_ty k tys) !found) then
      if limit tys then beyond f.name tys
      else begin
        incr count;
        found := (f, tys) :: !found;
        push (List.combine (names f.fast.type_params) tys) f.body
      end in
  let add_meth c (m : meth) binding =
    if not (List.exists (fun ((m' : meth), (b, k)) -> b == m && m'.mcls == c && same_tys k (List.map snd binding)) !meth_copies) then begin
      push binding (copy_meth c m binding).mbody
    end in
  let add_class (g : cls) tys =
    if generic_fits g && List.length tys = List.length g.tparams && List.for_all concrete tys && class_copy g tys = None then
      if limit tys then beyond g.cname tys else begin
      incr count;
      let binding = List.combine (names g.tparams) tys in
      let saved = !tsubst in
      tsubst := binding;
      (* the class named in itself (next: Node[T] | None) is the instance too *)
      let self_inst = { g with origin = Some g; targs = tys; tparams = [] } in
      let rec inst (t : ty) = match[@warning "-4"] t with TClass c when c == g -> TClass self_inst | t -> Semantic.Types.map_ty inst t in
      let fields = List.map (fun (f : field) -> (f, { f with fty = sub_ty (inst f.fty) })) g.fields in
      tsubst := saved;
      let of_ (f : field) = match List.assq_opt f fields with Some f' -> f' | None -> f in
      let c = { g with targs = []; tparams = []; origin = None; fields = List.map snd fields; dfields = List.map of_ g.dfields; methods = [] } in
      class_copies := !class_copies @ [ (c, (g, tys)) ];
      c.methods <- List.filter_map (fun (m : meth) ->
          if m.mast.type_params <> [] then None
          else begin
            add_meth c m binding;
            Some (copy_meth c m binding)
          end) g.methods
    end in
  let rec in_ty (t : ty) =
    (match[@warning "-4"] t with TClass { origin = Some g; targs; _ } -> add_class g targs | _ -> ());
    ignore (Semantic.Types.map_ty (fun t -> in_ty t; t) t) in
  let scan binding body =
    let saved = !tsubst in
    tsubst := binding;
    List.iter (fun x ->
        iter_expr (fun (e : expr) ->
            in_ty (sub_ty e.ty);
            match[@warning "-4"] e.e with
            | Call (Generic (g, tys), _, _) | GenericRef (g, tys) -> add g (List.map sub_ty tys)
            | Call (GenericMethod (m, tys), o :: _, _) when not (deep (List.map sub_ty tys)) && List.for_all (fun t -> concrete (sub_ty t)) tys ->
              let g = generic_of m.mcls in
              let c = recv_cls o m.mcls in
              let cb = match List.assq_opt c !class_copies with Some (_, k) -> List.combine (names g.tparams) k | None -> [] in
              if (g.tparams = [] || cb <> []) && List.length tys = List.length (own_tparams m) then
                add_meth c (match own_method g m.mname with Some m -> m | None -> m) (cb @ List.combine (own_tparams m) (List.map sub_ty tys))
            | _ -> ()) x) (block_exprs body);
    tsubst := saved in
  List.iter (fun (binding, body) -> scan binding body) bodies;
  while not (Queue.is_empty work) do
    let binding, body = Queue.pop work in
    scan binding body
  done;
  List.rev !found

(* The program's classes in the slice, each instance of a generic class one *)
let slice_classes (p : program) = List.filter class_fits (program_classes p @ List.map fst !class_copies)

(* The functions of a class's methods: a generic method's are its copies' *)
let class_meths (c : cls) =
  let copies (m : meth) = List.filter_map (fun ((m' : meth), (b, _)) -> if m'.mcls == c && b == m then Some m' else None) !meth_copies |> List.rev in
  match List.assq_opt c !class_copies with
  | Some (g, _) -> c.methods @ List.concat_map (fun (m : meth) -> if m.mast.type_params = [] then [] else copies m) g.methods
  | None -> List.concat_map (fun (m : meth) -> match if m.mast.type_params = [] then [] else copies m with [] -> [ m ] | ms -> ms) c.methods

let program_units ~opq (p : program) =
  if not !insts_found then begin
    insts_found := true;
    insts := find_insts (List.concat_map (fun (f : func) ->
        if f.fast.type_params = [] || not_constrained f then [ ([], f.body) ]
        else match mono_of f with
          | Some ms -> List.map (fun (_, (g : func)) -> (Option.value (List.assq_opt g !mono_binding) ~default:[], g.body)) ms
          | None -> [ ([], f.body) ]) (program_funcs p)
                         @ List.concat_map (fun (c : cls) -> List.map (fun (m : meth) -> ([], m.mbody)) c.methods) (program_classes p))
  end;
  let classes = slice_classes p in
  List.concat_map (fun f ->
      match mono_of f with
      | Some ms ->
        List.map (fun (tys, g) ->
            if not (List.mem_assq g !mono_copies) then mono_copies := (g, (f, tys)) :: !mono_copies;
            UFunc g) ms
      | None -> [ UFunc f ]) (program_funcs p)
  @ List.concat_map (fun (c : cls) ->
      (match inherited_init c with Some m -> [ UInit (m, heap_site) ] | None -> [])
      @ List.map (fun (m : meth) -> if m.mname = "__init__" then UInit (m, heap_site) else UMeth m) (class_meths c)) classes
  (* the methods of the classes outside the slice (an __init__ among them): functions of an
     object of an abstract type *)
  @ List.concat_map (fun (c : cls) ->
      if List.memq c classes || protocol_class c <> None || c.tparams <> [] || c.cbuiltin || c.chost <> None then []
      else List.filter_map (fun (m : meth) -> if m.mast.type_params <> [] || m.mhost <> None then None else Some (UMeth m)) c.methods) (program_classes p)
  |> fun units ->
  (* the program's function values, each kind with its type, and a unit for each kind *)
  List.iter (fun u ->
      let body, binding = match u with
        | UFunc f -> (f.body, Option.value (List.assq_opt f !mono_binding) ~default:[])
        | UMeth m | UInit (m, _) -> (m.mbody, Option.value (List.assq_opt m !meth_binding) ~default:[])
        | UVal _ -> ([], []) in
      tsubst := binding;
      let add k t = if not (List.exists (fun (k', _) -> same_fv k k') !fv_list) then fv_list := !fv_list @ [ (k, t) ] in
      List.iter (iter_expr (fun (e : expr) -> match[@warning "-4"] e.e with
          (* one kind per function: not a closure in a generic function, whose type each
             instantiation reads with its own types *)
          | Closure f when concrete e.ty && List.for_all (fun (v : var) -> concrete v.vty) f.captures -> add (FClo f) e.ty
          | FuncRef g when concrete e.ty -> add (FRef g) e.ty
          | GenericRef (g, tys) -> (match mono_copy g (List.map sub_ty tys) with Some g' -> add (FRef g') (sub_ty e.ty) | None -> ())
          | _ -> ())) (block_exprs body);
      tsubst := []) units;
  (* a closure is only a value: its function is the kind's *)
  List.filter (fun u -> match u with
      | UFunc f -> not (List.exists (fun (k, _) -> same_fv k (FClo f)) !fv_list)
      | UMeth _ | UInit _ | UVal _ -> true) units
  @ List.map (fun (k, _) -> UVal k) !fv_list
  |> fun units ->
  (* a maker for each site in a frame whose class has an __init__ *)
  if opq <> 1 && opq <> 2 then units
  else begin
    let makers = ref [] in
    List.iter (fun u ->
        tsubst := (match u with
            | UFunc f -> Option.value (List.assq_opt f !mono_binding) ~default:[]
            | UMeth m | UInit (m, _) -> Option.value (List.assq_opt m !meth_binding) ~default:[]
            | UVal _ -> []);
        let body = match u with UFunc f | UVal (FClo f) -> f.body | UMeth m | UInit (m, _) -> m.mbody | UVal (FRef _) -> [] in
        List.iter (iter_expr (fun (e : expr) -> match[@warning "-4"] e.e with
            | Call (Ctor (c, site), _, _) when Semantic.Escape.is_frame site ->
              (match init_of (made_cls e c) with
               | Some m when not (List.exists (fun x -> same_unit x (UInit (m, site))) !makers) -> makers := UInit (m, site) :: !makers
               | _ -> ())
            | _ -> ())) (block_exprs body);
        tsubst := []) units;
    units @ List.rev !makers
  end

(* One claim of the compiler's about the function numbered so in the slice, made wrong: a class left
   out of its raise set, another type for its result or for a parameter, a parameter lent
   (snakehead-formal mutate) *)
type mutation = No_raise of int * int | Other_return of int | Other_param of int * int | Lent of int * int
let mutation : mutation option ref = ref None

let another (t : F.ty) = if t = F.TStr then F.TInt else F.TStr
(* (nothing asks for a number without a mutation) *)
let number_in all u = if !mutation = None then -1 else Option.value (index_of same_unit u all) ~default:(-1)
let mutated_func i (fn : F.func) = match !mutation with
  | Some (Other_return j) when i = j -> { fn with F.fret = another fn.fret }
  | Some (Other_param (j, k)) when i = j -> { fn with F.fparams = List.mapi (fun n t -> if n = k then another t else t) fn.fparams }
  | Some (No_raise _ | Other_return _ | Other_param _ | Lent _) | None -> fn

let slice ?(run = false) ?(opq = 0) ?(without = []) (p : program) : sliced =
  let all = program_units ~opq p in
  (* the classes whose fields' types are inside the slice, given the classes kept *)
  let rec settle_classes cs =
    let env = { classes = cs; funcs = []; run; globals = Hashtbl.create 8; opq } in
    (* a class of a hierarchy only with its base and its subclasses (else a value of its type
       could be an object of a class the slice does not know) *)
    let kept (d : cls) = List.memq d cs in
    let ok (c : cls) = List.for_all (fun (f : field) -> match ty env f.fty with _ -> true | exception Outside _ -> false) c.fields
                       && (match c.base with Some b -> kept b | None -> true) && List.for_all kept c.subclasses in
    let cs' = List.filter ok cs in
    if List.length cs' = List.length cs then cs else settle_classes cs'
  in
  let classes = settle_classes (slice_classes p) in
  (* drop the functions outside the slice until the rest only call each other *)
  let rec settle funcs =
    let env = { classes; funcs; run; globals = Hashtbl.create 8; opq } in
    let bad = List.filter (fun u -> match unit_fn env u with _ -> false | exception Outside _ -> true) funcs in
    if bad = [] then (env, funcs) else settle (List.filter (fun u -> not (List.memq u bad)) funcs)
  in
  let env, inside = settle (List.filter (fun u -> not (List.exists (same_unit u) without)) all) in
  (* (by its number among all, which leaving a function out does not change) *)
  let translated = List.map (fun u -> mutated_func (number_in all u) (unit_fn env u)) inside in
  let fp = { F.classes = List.map (fun (c : cls) -> List.map (fun (f : field) -> ty env f.fty) (layout c)) classes
                         @ List.map (fun (k, _) -> try fv_fields env k with Outside _ -> []) !fv_list
                         @ List.map (fun (v : var) -> [ (try ty env v.vty with Outside _ -> F.TAny) ]) !cell_list;
             funcs = translated; meta = []; rt = Runtime.runtime } in
  { all; env; inside; fp }

let unit_body = function UFunc f | UVal (FClo f) -> f.body | UMeth m | UInit (m, _) -> m.mbody | UVal (FRef _) -> []

(* The checks' own controls (snakehead-formal check --forget-raise, --lend-all): the compiler's word made
   wrong, which the checks must refuse: a class left out of every raise set, every parameter lent *)
let forget_raise : string option ref = ref None
let lend_all = ref false

(* The compiler's raise set of a function of the slice: an __init__'s is its C(...)'s. *)
let unit_raises = function
  (* (a StopIteration that leaves a generator's body becomes a RuntimeError, PEP 479) *)
  | UFunc f when f.generator <> None && List.memq Semantic.Exceptions.runtime_error (base_func f).raises ->
    Semantic.Exceptions.stop_iteration :: (base_func f).raises
  | UFunc f | UVal (FRef f) -> (base_func f).raises | UMeth m | UInit (m, _) -> m.mraises | UVal (FClo f) -> f.raises

(* Its parameters the compiler lets borrow (Escape): a method's object is the first. *)
let unit_borrowed u =
  let open Semantic.Escape in
  (* a parameter whose values hold no object is taken as kept: no frame object can be one. A
     tuple too: the compiler's word is of the tuple, not of what is in it, and it puts no object
     stored in one in a frame (the callers are checked to pass none) *)
  (* (a type parameter: what the instance has for it) *)
  let binding = match u with
    | UFunc f | UVal (FRef f) -> List.assq_opt f !mono_binding
    | UMeth m | UInit (m, _) -> List.assq_opt m !meth_binding
    | UVal (FClo _) -> None in
  let rec no_refs (t : ty) = match[@warning "-4"] t with
    | TVar n -> (match Option.bind binding (List.assoc_opt n) with Some (TVar _) | None -> false | Some t -> no_refs t)
    | TMaybe t -> no_refs t
    | TInt | TBool | TNone | TStr | TFloat | TBytes | TEnum _ | TFixed _ | TLiteral _ | TTuple _ -> true
    | TUnion ts -> List.for_all no_refs ts
    | _ -> false in
  let b (p : param) e = e && not (no_refs p.pty) in
  match u with
  | UFunc { name = "lambda"; fsig; _ } -> List.map (fun _ -> false) fsig.params   (* only called as a value: below *)
  | UFunc f -> List.mapi (fun i p -> b p (not (arg_escapes (Func (base_func f)) i))) f.fsig.params
  | UMeth m -> not (arg_escapes (Method (base_meth m)) 0)
               :: List.mapi (fun i p -> b p (not (arg_escapes (Method (base_meth m)) (i + 1)))) m.msig.params
  | UInit (m, _) -> List.mapi (fun i p -> b p (not (arg_escapes (Ctor (base_cls m.mcls, 0)) i))) m.msig.params
  (* a function value's: its object only lent (its body reads its fields first; the escape check
     verifies it) *)
  (* a call of a function value takes every argument for one that escapes (SPEC.md 5.1), so that
     its parameters are the caller's to give away *)
  | UVal (FClo f | FRef f) -> true :: List.map (fun _ -> false) f.fsig.params

(* The compiler's side-effect level of a unit (Semantic.Levels) *)
let unit_level u =
  let of_key k = Option.value (Hashtbl.find_opt Semantic.Levels.func_levels k) ~default:Heap in
  match u with
  | UFunc f -> of_key (Semantic.Levels.key_func f)
  | UMeth m | UInit (m, _) ->
    (* a class's own, or (an inherited __init__) that of the nearest class above that has it *)
    let rec find (k : cls) =
      match Hashtbl.find_opt Semantic.Levels.func_levels (Semantic.Levels.key_meth { m with mcls = k }), k.base with
      | Some l, _ -> l
      | None, Some b -> find (generic_of b)
      | None, None -> Heap in
    find m.mcls
  | UVal _ -> Heap

(* Whether the compiler says a unit allocates nothing (an __init__: the one that makes its
   object at a site in a frame) *)
let unit_no_alloc = function
  | UFunc f -> f.generator = None && (base_func f).unsafe = None   (* a combination of a constrained generic function: its own *)
  | UMeth m -> m.munsafe = None
  | UInit (m, s) -> s <> heap_site && m.munsafe = None
  | UVal _ -> false

(* The compiler's word on what each function changes and allocates, checked (Effects.v) for the
   functions of [inside]: the largest set of those it makes the claim for whose bodies keep it,
   calling only one another. With [calm], the claim is taken from the compiler for opaque parts.
   For each: whether the level holds, whether it allocates nothing, and the claims its own
   statements break. *)
let side_effects (sl : sliced) frame ~calm =
  let units = Array.of_list sl.inside in
  let hold ?(funcs = Array.of_list sl.fp.funcs) ok allow claimed =
    (* the locals only ever given a new object: an __init__'s own *)
    let fresh i (fn : F.func) =
      if not (allow F.OFresh) then []
      else
        match units.(i) with
        | UInit _ ->
          let ass = List.concat_map F.assigns fn.fbody in
          List.sort_uniq compare (List.filter_map (fun (x, e) -> match[@warning "-4"] e with F.Call (F.Ctor _, _) -> Some x | _ -> None) ass)
          |> List.filter (fun x -> x >= List.length fn.fparams
                                   && List.for_all (fun (y, e) -> y <> x || match[@warning "-4"] e with F.Call (F.Ctor _, _) -> true | _ -> false) ass)
        | UFunc _ | UMeth _ | UVal _ -> [] in
    let cs = Array.mapi (fun i u -> if claimed u then Some (fresh i funcs.(i)) else None) units in
    let any = List.map (fun _ -> Some []) sl.inside in   (* every call taken as keeping the claim *)
    let own = List.mapi (fun i c -> match c with
        | Some fr -> List.for_all (F.eff_s allow any fr) funcs.(i).fbody
        | None -> true) (Array.to_list cs) in
    let again = ref true in
    while !again do
      again := false;
      let l = Array.to_list cs in
      Array.iteri (fun i c -> match c with
          | Some fr when not (List.for_all (F.eff_s allow l fr) funcs.(i).fbody) -> cs.(i) <- None; again := true
          | Some _ | None -> ()) cs
    done;
    let l = Array.to_list cs in
    let held = ok l in
    List.map2 (fun c own -> (held && c <> None, own)) l own in
  let fp = sl.fp in
  let pure = hold (F.pure_ok fp calm) (F.allow_pure calm) (fun u -> unit_level u = Pure) in
  let ordered = hold (F.ordered_ok fp calm) (F.allow_ordered calm) (fun u -> unit_level u <> Heap) in
  (* (what a raise evaluates for its exception does not count: a path that raises may allocate) *)
  let rec quiet (l : F.stmt list) = match[@warning "-4"] l with
    | F.ExprStmt (F.X (F.XOpaque (F.TNone, _, _, _), _)) :: (F.Raise _ as r) :: rest -> r :: quiet rest
    | s :: rest -> deep s :: quiet rest
    | [] -> []
  and deep (s : F.stmt) = match s with
    | F.If (c, a, b) -> F.If (c, quiet a, quiet b)
    | F.While (c, b) -> F.While (c, quiet b)
    | F.ForRange (x, a, b, k, body) -> F.ForRange (x, a, b, k, quiet body)
    | F.ListLoop (x, t, k, body) -> F.ListLoop (x, t, k, quiet body)
    | F.Try (b, hs, o, f) -> F.Try (quiet b, List.map (fun (c, h) -> (c, quiet h)) hs, quiet o, quiet f)
    | (F.Assign _ | F.SetField _ | F.ExprStmt _ | F.SetIndex _ | F.SetGlobal _ | F.Print _ | F.Return _ | F.Raise _
      | F.Break | F.Continue | F.Pass) as s -> s in
  let raising = { fp with F.funcs = List.map (fun (f : F.func) -> { f with F.fbody = quiet f.fbody }) fp.funcs } in
  let noalloc = hold ~funcs:(Array.of_list raising.funcs) (F.noalloc_ok raising calm frame) (F.allow_noalloc calm frame) unit_no_alloc in
  let level = List.map2 (fun u (p, o) -> match unit_level u with Pure -> p | Ordered -> o | Heap -> (false, true)) sl.inside (List.combine pure ordered) in
  List.map2 (fun (l, lown) (a, aown) ->
      (l, a, (if lown then [] else [ "CHANGES AN OBJECT OR PRINTS" ]) @ if aown then [] else [ "ALLOCATES" ])) level noalloc

(* A translated body with [e] in place of each opaque part, and [s] of each simple statement *)
let rec map_e f (e : F.expr) : F.expr =
  let g = map_e f in
  let l = List.map g in
  f (match e with
    | F.Call (c, args) -> F.Call (c, l args)
    | F.Format args -> F.Format (l args)
    | F.ListLit (t, args) -> F.ListLit (t, l args)
    | F.X (op, args) -> F.X (op, l args)
    | F.Arith (op, a, b) -> F.Arith (op, g a, g b)
    | F.Compare (op, a, b) -> F.Compare (op, g a, g b)
    | F.And (a, b) -> F.And (g a, g b)
    | F.Or (a, b) -> F.Or (g a, g b)
    | F.Concat (a, b) -> F.Concat (g a, g b)
    | F.StrCompare (op, a, b) -> F.StrCompare (op, g a, g b)
    | F.Index (a, b) -> F.Index (g a, g b)
    | F.Append (a, b) -> F.Append (g a, g b)
    | F.Neg a -> F.Neg (g a)
    | F.Not a -> F.Not (g a)
    | F.Field (a, c, i) -> F.Field (g a, c, i)
    | F.IsNone (a, b) -> F.IsNone (g a, b)
    | F.NotNone a -> F.NotNone (g a)
    | F.Len a -> F.Len (g a)
    | F.IfExp (c, a, b) -> F.IfExp (g c, g a, g b)
    | (F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Str _ | F.Global _) as e -> e)

(* [cond]: a condition; [int]: a range's bound; [simple]: a statement with no block in it *)
let rec map_s ~cond ~int ~simple (s : F.stmt) : F.stmt =
  let b = List.map (map_s ~cond ~int ~simple) in
  match s with
  | F.If (c, x, y) -> F.If (cond c, b x, b y)
  | F.While (c, x) -> F.While (cond c, b x)
  | F.ForRange (i, x, y, k, body) -> F.ForRange (i, int x, int y, k, b body)
  | F.ListLoop (x, t, k, body) -> F.ListLoop (x, t, k, b body)
  | F.Try (x, hs, o, f) -> F.Try (b x, List.map (fun (c, h) -> (c, b h)) hs, b o, b f)
  | F.Assign _ | F.ExprStmt _ | F.Return _ | F.SetField _ | F.SetIndex _ | F.Print _ | F.SetGlobal _
  | F.Raise _ | F.Break | F.Continue | F.Pass -> simple s

let has_opaque (e : F.expr) = count_e (fun e -> match[@warning "-4"] e with F.X (F.XOpaque _, _) -> true | _ -> false) e > 0

(* [fn] with [f] of each of its expressions *)
let with_exprs f (fn : F.func) : F.func =
  let e = map_e f in
  let simple (s : F.stmt) = match s with
    | F.Assign (x, a) -> F.Assign (x, e a)
    | F.ExprStmt a -> F.ExprStmt (e a)
    | F.Return a -> F.Return (Option.map e a)
    | F.SetField (o, c, i, a) -> F.SetField (e o, c, i, e a)
    | F.SetIndex (l, i, a) -> F.SetIndex (e l, e i, e a)
    | F.Print args -> F.Print (List.map e args)
    | F.SetGlobal (g, a) -> F.SetGlobal (g, e a)
    | (F.If _ | F.While _ | F.ForRange _ | F.ListLoop _ | F.Try _ | F.Raise _ | F.Break | F.Continue | F.Pass) as s -> s in
  { fn with fbody = List.map (map_s ~cond:e ~int:e ~simple) fn.fbody }

(* [fn] as the escape check reads it: a value read as another type is that value ([same]) *)
let same_values = with_exprs (fun e -> match[@warning "-4"] e with
    | F.X (F.XOpaque (_, [ _ ], [], bs), [ a ]) when bs = same -> a
    (* (one that may raise: the local read, then an error or not, and it) *)
    | F.X (F.XOpaque (_, [ t ], rs, bs), [ (F.Local _ as a) ]) when bs = same ->
      F.IfExp (F.X (F.XOpaque (F.TBool, [ t ], rs, [ true ]), [ a ]), a, a)
    | e -> e)

(* ... and an argument of a parameter that is an int, a bool or a str is an expression of its value that no object comes from
   (the escape check, whose theorem knows no types, follows locals: the int of a `T | int` that holds a borrowed T, where a test
   says that it is the int). The call was accepted, so its argument is of the parameter's type. *)
let scalar_arguments (funcs : F.func list) =
  let params = Array.of_list (List.map (fun (fn : F.func) -> Array.of_list fn.fparams) funcs) in
  let param f i = if f < Array.length params && i < Array.length params.(f) then Some params.(f).(i) else None in
  let value (t : F.ty option) (a : F.expr) = match[@warning "-4"] t, a with
    | Some F.TInt, F.Local _ -> F.Arith (F.Add, a, F.Int Z.zero)
    | Some F.TBool, F.Local _ -> F.Not (F.Not a)
    | Some F.TStr, F.Local _ -> F.Concat (a, F.Str [])
    | _ -> a in
  with_exprs (fun e -> match[@warning "-4"] e with
      | F.Call (F.Func f, args) -> F.Call (F.Func f, List.mapi (fun i a -> value (param f i) a) args)
      | F.Call (F.Virt ((((_, f) :: _) as tbl), s), args) ->
        let at i = let t = param f i in if List.for_all (fun (_, g) -> param g i = t) tbl then t else None in
        F.Call (F.Virt (tbl, s), List.mapi (fun i a -> value (at i) a) args)
      | e -> e)

(* The same with opaque parts that keep none of their arguments, but for those of the translation's
   own (which raise nothing even in the worst case): a store into a module variable keeps its value *)
let lending fn = with_exprs (fun e -> match[@warning "-4"] e with
    | F.X (F.XOpaque (t, ts, (_ :: _ as rs), bs), args) -> F.X (F.XOpaque (t, ts, rs, List.map (fun _ -> true) bs), args)
    | e -> e) (same_values fn)

let opaques_of (fn : F.func) = List.fold_left (fun n s -> n + opaques_s s) 0 fn.fbody

(* Why the checker rejects [fn], where it is one of two things it cannot see: that a match which
   covers every value (the compiler marks the place) or a `while True` has no way past it, or that a
   type the slice has no rules for passes for another (a Generator for an Iterator). None: anything
   else. [again]: the function translated once more *)
let unseen ~again classes sg (fn : F.func) =
  let given flag =
    Fun.protect ~finally:(fun () -> flag := false) (fun () -> flag := true; again ()) in
  let one i = F.TParam (if i >= abstract_from then abstract_from else i) in
  let classes' = List.map (List.map (F.inst one Fun.id)) classes and sg' = List.map (F.inst_sig one Fun.id) sg in
  if F.check_func classes sg (given no_way_past) then Some "a match or a while True with no way past it"
  else if F.check_func classes' sg' (F.inst_func one Fun.id Fun.id fn) then Some "a type outside the slice passes for another"
  else None

(* The program's functions the verified checker accepts, with those it rejects: a function it
   rejects for its opaque parts, or for what it cannot see, is left out, and a call of it an opaque part,
   until all that is left passes; one it rejects for its own statements stays, and is reported *)
let checked_slice (p : program) : sliced * (unit_ * string option) list =
  let rec go without =
    let sl = slice ~opq:1 ~without:(List.map fst without) p in
    let sg = F.sigs sl.fp in
    let bad = List.concat (List.map2 (fun u (fn : F.func) ->
        if F.check_func sl.fp.classes sg fn then []
        else
          match unseen ~again:(fun () -> mutated_func (number_in sl.all u) (unit_fn sl.env u)) sl.fp.classes sg fn with
          | None when opaques_of fn = 0 -> []
          | why -> [ (u, why) ]) sl.inside sl.fp.funcs) in
    if bad = [] then (sl, without) else go (bad @ without) in
  go []

(* The compiler's raise sets over the whole program: those that hold where a function whose set
   does not is taken to raise anything (then raises_sound is about the program), with the sets
   so taken *)
let settle_raises claims (funcs : F.func list) =
  let claimed = Array.of_list claims in
  let held = Array.map (fun _ -> true) claimed in
  let again = ref true in
  while !again do
    again := false;
    let l = Array.to_list claimed in
    List.iteri (fun i fn ->
        if held.(i) && not (F.func_raises_ok l i fn) then begin
          held.(i) <- false;
          claimed.(i) <- [ exc_of Semantic.Exceptions.base_exc ];
          again := true
        end) funcs
  done;
  let l = Array.to_list claimed in
  if not (List.for_all Fun.id (List.mapi (F.func_raises_ok l) funcs)) then Array.fill held 0 (Array.length held) false;
  (held, l)

(* The compiler's frame placement likewise: a function that may let go of an object it is lent, or
   of one it places, is taken to keep every argument, and its objects as placed on the heap
   (then escape_sound is about the program, with the sites left). [makers]: each function that
   makes the object of a site, with it *)
let settle_frames frame borrowed makers (funcs : F.func list) =
  let lent = Array.of_list borrowed in
  let held = Array.map (fun _ -> true) lent in
  let frame = ref frame in
  let sites_of (fn : F.func) =
    let calls = ref [] in
    let note (e : F.expr) =
      (match[@warning "-4"] e with
       | F.Call (F.Func g, _) -> calls := g :: !calls
       | F.Call (F.Virt (tbl, _), _) -> calls := List.map snd tbl @ !calls
       | _ -> ());
      false in
    List.iter (fun s -> ignore (count_s note s)) fn.fbody;
    List.fold_left sites_s [] fn.fbody @ List.concat_map (fun g -> List.filter_map (fun (m, s) -> if m = g then Some s else None) makers) !calls in
  let sites = List.map sites_of funcs in
  let mk () = List.filter_map (fun (i, s) -> if List.mem s !frame then Some i else None) makers in
  let ok i fn = F.func_esc_ok !frame (Array.to_list lent) (mk ()) i fn in
  let again = ref true in
  while !again do
    again := false;
    List.iteri (fun i fn ->
        if held.(i) && not (ok i fn) then begin
          held.(i) <- false;
          lent.(i) <- List.map (fun _ -> false) lent.(i);
          let mine = List.nth sites i in
          frame := List.filter (fun s -> not (List.mem s mine)) !frame;
          again := true
        end) funcs
  done;
  let all = List.for_all Fun.id (List.mapi ok funcs) in
  List.iteri (fun i mine ->
      if not all || List.exists (fun s -> Semantic.Escape.is_frame s && not (List.mem s !frame)) mine then held.(i) <- false) sites;
  (held, !frame, Array.to_list lent)

(* Each function of the program with its verdict, in the program's order: a construct outside
   the slice is taken as opaque (once with its worst case, once with the compiler's summaries
   of it), so only what the slice cannot express at all leaves a function out. *)
let check (p : program) : (unit_ * verdict * effects) list =
  let worst, without = checked_slice p in
  let trusted = slice ~opq:2 ~without:(List.map fst without) p in
  let { all; env; inside; fp } = worst in
  let sg = F.sigs fp in
  let same = List.length trusted.inside = List.length inside && List.for_all2 same_unit trusted.inside inside in
  let trusted = if same then trusted else worst in
  let mild = { worst with fp = { fp with funcs = List.map lending fp.funcs } } in
  let forgotten x = !forget_raise <> Some (exc_name x) in
  let number u = number_in all u in
  let unit_raises u = match[@warning "-4"] !mutation with
    | Some (No_raise (i, k)) when number u = i -> List.filteri (fun n _ -> n <> k) (unit_raises u)
    | Some _ | None -> unit_raises u in
  let claims = List.map (fun u -> List.filter forgotten (List.map class_exc (unit_raises u))) inside in
  let borrowed = List.map (fun u -> let l = unit_borrowed u in if !lend_all then List.map (fun _ -> true) l
      else match[@warning "-4"] !mutation with
        | Some (Lent (i, k)) when number u = i -> List.mapi (fun n b -> b || n = k) l
        | Some _ | None -> l) inside in
  (* the compiler's placement: the sites it puts in a frame, the parameters it lets borrow *)
  let frame_of (fp : F.program) = List.filter Semantic.Escape.is_frame
      (List.sort_uniq compare (List.fold_left (fun acc (fn : F.func) -> List.fold_left sites_s acc fn.fbody) [] fp.funcs)) in
  let frame = frame_of fp in
  let makers = List.concat (List.mapi (fun i u -> match u with
      | UInit (_, s) when s <> heap_site -> [ (i, s) ]
      | UInit _ | UFunc _ | UMeth _ | UVal _ -> []) inside) in
  let mk = List.map fst makers in
  (* the raise sets, of the program where what relations between values keep from raising does not: what the verified walk
     proves of that, and with the compiler's word for the rest *)
  let related opq (sl : sliced) f =
    let r = safely f (fun () -> slice ~opq ~without:(List.map fst without) p) in
    if List.compare_lengths r.inside inside = 0 && List.for_all2 same_unit r.inside inside then r else sl in
  let raising_worst, raising_given =
    if not (Range_bridge.any_place ()) then (worst, trusted)
    else (related 1 worst Range_bridge.place_proven, if same then related 2 trusted (fun _ -> true) else trusted) in
  let raises_worst, claims_worst = settle_raises claims raising_worst.fp.funcs in
  let raises_given, claims_given = settle_raises claims raising_given.fp.funcs in
  let flowing (sl : sliced) = { sl with fp = { sl.fp with funcs = List.map (fun fn -> scalar_arguments sl.fp.funcs (same_values fn)) sl.fp.funcs } } in
  let worst_flow = flowing worst and trusted_flow = flowing trusted in
  let frames_worst, _, lent_worst = settle_frames frame borrowed makers worst_flow.fp.funcs in
  let frames_given, _, lent_given = settle_frames (frame_of trusted.fp) borrowed makers trusted_flow.fp.funcs in
  let how worst given i = if worst.(i) then Worst else if given.(i) then Trusted else Unverified in
  (* what the function does itself: with the compiler's own raise sets for the opaque parts *)
  let raises i =
    let fn = List.nth raising_given.fp.funcs i in
    if F.func_raises_ok claims i fn then Raises (how raises_worst raises_given i)
    else
      let own = snd (F.rss claims (List.init (List.length fn.fparams) Fun.id) fn.fbody) in
      let beyond = List.filter (fun x -> not (F.handles (List.nth claims i) x)) own in
      Raises_beyond (List.sort_uniq compare (List.map exc_name beyond)) in
  (* what the function does itself likewise: its opaque parts keeping what the compiler says they do *)
  let frames i =
    if F.func_esc_ok (frame_of trusted.fp) borrowed mk i (List.nth trusted_flow.fp.funcs i) then Frame (how frames_worst frames_given i) else Frame_escapes in
  let reuse i =
    let judge (sl : sliced) claims borrowed s =
      let mk = List.filter_map (fun (j, s') -> if s' = s then Some j else None) makers in
      let fn = List.nth sl.fp.funcs i in
      (* no caller lends the function an object of the site: checked with the rest *)
      let bs = List.mapi (fun j l -> if j = i then List.map (fun _ -> false) l else l) borrowed in
      let making = List.filter (fun (_, e) -> F.makes s mk e) (List.concat_map F.assigns fn.fbody) in
      let x = match making with (x, _) :: _ -> x | [] -> 0 in
      (* by the verified analysis of raises, with the makers' sets (each checked): making the
         object raises nothing, so that a try around it does not matter *)
      let every = List.init (List.length (F.flocals fn)) Fun.id in
      let calm = List.for_all (fun (_, e) -> snd (F.rss claims every [ F.ExprStmt e ]) = []) making in
      if F.reuse_ok sl.fp s bs mk calm i x then `Ok
      else
        let kept = F.kept [ s ] bs mk i fn in
        if List.for_all (( = ) x) kept && List.for_all (F.reuse_stmt s mk calm kept x false) fn.fbody then `Elsewhere else `Read in
    match loop_sites makers (List.nth fp.funcs i) with
    | [] -> No_loop
    | ss ->
      let n = List.length ss in
      let worst = List.map (judge worst_flow claims_worst lent_worst) ss in
      if List.for_all (( = ) `Ok) worst then Reuse_verified n
      else if List.mem `Read (List.map (judge mild claims borrowed) ss) then Reuse_read
      else
        let given = List.map (judge trusted_flow claims_given lent_given) ss in
        if List.for_all2 (fun a b -> a = `Ok || b = `Ok) worst given then Reuse_trusted n
        else Reuse_unverified n in
  let eff_worst = side_effects worst frame ~calm:false in
  let eff_given = side_effects trusted (frame_of trusted.fp) ~calm:same in
  let effects i u =
    let of_pair claimed get =
      if not claimed then None
      else Some (if get (List.nth eff_worst i) then Worst else if get (List.nth eff_given i) then Trusted else Unverified) in
    { level = Option.map (fun v -> (unit_level u, v)) (of_pair (unit_level u <> Heap) (fun (l, _, _) -> l));
      no_alloc = of_pair (unit_no_alloc u) (fun (_, a, _) -> a);
      breaks = (let _, _, b = List.nth eff_given i in b) } in
  let nothing = { level = None; no_alloc = None; breaks = [] } in
  List.map (fun u ->
      match index_of ( == ) u inside, List.find_opt (fun (w, _) -> same_unit u w) without with
      | Some i, _ ->
        let fn = List.nth fp.funcs i in
        if not (F.check_func fp.classes sg fn) then (u, Rejected, nothing)
        else (u, Accepted (opaques_of fn, raises i, frames i, reuse i), effects i u)
      | None, Some (_, why) -> (u, (match why with None -> Rejected | Some why -> Left_out ("rejected by the verified checker: " ^ why)), nothing)
      | None, None -> (u, Left_out (match unit_fn env u with _ -> "?" | exception Outside why -> why), nothing)) all

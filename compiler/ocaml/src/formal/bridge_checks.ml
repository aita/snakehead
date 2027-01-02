(* SPDX-License-Identifier: MIT *)
(* The HIR for the proofs (Bridge): generic functions (Generic.v), fields read before they are set (Unset.v), and
   integers given back early (Owner.v). *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Bridge_base
open Bridge_expr
open Bridge_program
module F = Formal_hir

(* -- generic functions, each checked once (Generic.v) ----------------------------------- *)

type generic_verdict =
  | Once of int * int * int
      (* well typed whatever its type parameters are: its instances, how many of them the slice leaves
         out by themselves (whose signature is then compared with nothing), its opaque parts *)
  | Once_rejected
  | Per_instance of string  (* why not: its instances are checked, each as a function of its own *)

(* The program's generic functions of type parameters any type may fill, the methods of its
   generic classes among them, each translated once, its parameters abstract, and checked once
   (gen_ok); and the hypotheses of generics_sound for the whole program: the functions beside
   them checked where a call of a generic function is one of its instance, whose signature is the
   generic one's with the type arguments put in, each instance's classes those its body takes
   them for, and each instance a body calls among the program's. A generic function that breaks one is
   left out of those checked once, and the rest checked again without it. The flag: all hold. *)
let generics (sl : sliced) (p : program) : (unit_ * generic_verdict) list * bool =
  let base = abstract_from in
  let classes = sl.fp.classes in
  (* (not constrained to a list of types: each combination is then a function of its own) *)
  let any (ps : Syntax.Ast.type_param list) = ps <> [] && List.for_all (fun (p : Syntax.Ast.type_param) ->
      match[@warning "-4"] p.tbound with Some { desc = Tuple _; _ } -> false | _ -> true) ps in
  let all =
    List.filter_map (fun (f : func) -> if f.mono = [] && f.extern = None && any f.fast.type_params then Some (UFunc f) else None) (program_funcs p)
    @ List.concat_map (fun (c : cls) ->
        if c.cbuiltin || c.chost <> None || (c.tparams <> [] && not (generic_fits c)) then []
        else List.filter_map (fun (m : meth) ->
            let u = if m.mname = "__init__" then UInit (m, heap_site) else UMeth m in
            if m.mmono = [] && m.mhost = None && m.moverrides = [] && not m.mvirtual && any (unit_tparams u) then Some u else None) c.methods)
      (program_classes p) in
  (* the generic function an instance is of, and its type arguments *)
  let instance_of u = match u with
    | UFunc g -> Option.map (fun (f, k) -> (UFunc f, k)) (List.assq_opt g !mono_copies)
    | UMeth m -> Option.map (fun (b, k) -> (UMeth b, k)) (List.assq_opt m !meth_copies)
    | UInit (m, s) when s = heap_site -> Option.map (fun (b, k) -> (UInit (b, s), k)) (List.assq_opt m !meth_copies)
    | UInit _ | UVal _ -> None in
  (* a function still generic (one no call instantiates, bounded or left out) is none of the program's *)
  let template u = match u with
    | UFunc f -> f.fast.type_params <> [] && not (List.mem_assq f !mono_binding) && f.mono = []
    | UMeth m | UInit (m, _) -> unit_tparams u <> [] && not (List.mem_assq m !meth_binding)
    | UVal _ -> false in
  let find u l = List.find_map (fun (v, x) -> if same_unit u v then Some x else None) l in
  let rec settle ?(whole = []) (gens : unit_ list) out =
    let of_gens u = Option.bind (instance_of u) (fun (g, k) -> Option.map (fun i -> (i, g, k, u)) (index_of same_unit g gens)) in
    let mono = List.filter (fun u -> of_gens u = None && not (template u)) sl.inside in
    let before = List.length mono in
    let insts = List.filter_map of_gens sl.all in
    let env = { sl.env with funcs = mono @ List.map (fun (_, _, _, u) -> u) insts } in
    let one known u =
      let e = { gens; before; before_classes = List.length classes; known; whole = List.exists (same_unit u) whole; calls = []; own = { derived = []; rows = [] } } in
      entries := Some e;
      let r = match
          let env = { env with funcs = mono } in
          let fn = unit_fn env u in
          (* its own classes' fields, which may name more of them *)
          let rec rows k =
            match List.nth_opt e.own.rows k with
            | None -> []
            | Some (g, tys) ->
              let c = Semantic.Types.instantiate g tys in
              let fs = List.map (fun (f : field) -> ty env (Semantic.Types.member_ty c f.fty)) g.fields in
              fs :: rows (k + 1) in
          let gcls = rows 0 in
          { F.gbody = fn; gcls; gcalls = e.calls }
        with
        | g -> Ok g
        | exception Outside why -> Error why in
      entries := None;
      (r, e.own) in
    (* a call's type arguments give the caller more derived types and classes, until there are no
       more (a function that calls itself with ever larger types has no end of them: its instances
       are not all there either, below) *)
    let rec translate k known =
      let l = List.map (fun u -> (u, one known u)) gens in
      let known' = List.map (fun (u, (_, own)) -> (u, own)) l in
      let size = List.fold_left (fun n (_, o) -> n + List.length o.derived + List.length o.rows) 0 in
      if size known' = size known || k = 0 then (List.map (fun (u, (r, _)) -> (u, r)) l, known) else translate (k - 1) known' in
    let bodies, known = translate 8 [] in
    let drop l = settle ~whole (List.filter (fun u -> find u l = None) gens) (l @ out) in
    match List.filter_map (fun (u, r) -> match r with Error why -> Some (u, Per_instance why) | Ok _ -> None) bodies with
    | _ :: _ as l -> drop l
    | [] ->
      let gs = List.map (fun (_, r) -> Result.get_ok r) bodies in
      let opaques (g : F.gen) = List.fold_left (fun n s -> n + opaques_s s) 0 g.gbody.fbody in
      let monos = List.map (fun u -> List.nth sl.fp.funcs (Option.get (index_of ( == ) u sl.inside))) mono in
      (* where some are translated whole, one that fails is tried so with those it calls: the two
         may read a union differently *)
      let retry =
        if whole = [] then []
        else List.concat (List.map2 (fun u (g : F.gen) ->
            if F.gen_ok base classes monos gs g then [] else u :: List.map (fun (h, _) -> List.nth gens h) g.gcalls) gens gs)
             |> List.filter (fun u -> not (List.exists (same_unit u) whole)) in
      if retry <> [] then settle ~whole:(retry @ whole) gens out else
      match List.filter_map (fun (u, g) ->
          if F.gen_ok base classes monos gs g then None
          else
            let why = match F.all_some (List.map (F.entry_sig base classes gs) g.F.gcalls) with
              | Some es when opaques g > 0 ->
                let again () = match fst (one known u) with Ok h -> h.F.gbody | Error _ -> g.F.gbody in
                unseen ~again (classes @ g.F.gcls) (List.map F.fsig monos @ es) g.gbody
              | Some _ | None -> None in
            Some (u, match why with None -> Once_rejected | Some why -> Per_instance ("rejected by the verified checker: " ^ why))) (List.combine gens gs) with
      | _ :: _ as l -> drop l
      | [] ->
        (match List.map (fun (i, g, k, u) ->
             match type_args env (known_own known g) g k with
             | a -> Ok (i, g, u, a)
             | exception Outside why -> Error (g, Per_instance ("an instance: " ^ why))) insts
               |> List.partition_map (function Ok x -> Left x | Error x -> Right x) with
        | _, (_ :: _ as l) -> drop l
        | insts, [] ->
          let is = List.map (fun (i, _, _, a) -> (i, a)) insts in
          let expanded = F.expanded classes monos gs is in
          (* an instance: its classes', the signature its callers were translated with, and its calls' instances *)
          let wrong = List.concat (List.mapi (fun k (i, f, u, (b, ks)) ->
              let g = List.nth gs i in
              let same = match unit_fn env u with
                | fn -> F.fsig fn = F.fsig (List.nth expanded (before + k))
                | exception Outside _ -> true in
              if not (F.rows_ok classes (b, ks) g.F.gcls ks) then [ (f, Per_instance "an instance's class has not the generic one's fields with its types") ]
              else if not same then [ (f, Per_instance "an instance's signature is not the generic one's with its types") ]
              else if not (List.for_all (fun (h, a) -> List.mem (h, F.apply_to (F.look b) (F.cnum classes ks) a) is) g.F.gcalls)
              then [ (f, Per_instance "an instance it calls is not among the program's") ]
              else []) insts) in
          let wrong = List.fold_left (fun l (u, v) -> if find u l <> None then l else (u, v) :: l) [] wrong in
          (* once more with its unions whole, and only then left out *)
          let again = List.filter (fun u -> not (List.exists (same_unit u) whole)) (List.map fst wrong) in
          if again <> [] then settle ~whole:(again @ whole) gens out
          else if wrong <> [] then drop wrong
          else
            let monos' = List.map (unit_fn env) mono in
            let sigs = List.map F.fsig (F.expanded classes monos' gs is) in
            let ok = F.closed_ok base classes monos' && List.for_all (F.gen_ok base classes monos' gs) gs && F.insts_closed base classes gs is
                     && List.for_all (F.check_func classes sigs) monos' in
            let n i = List.length (List.filter (fun (j, _) -> j = i) is) in
            let alone i = List.length (List.filter (fun (j, _, u, _) ->
                j = i && match unit_fn env u with _ -> false | exception Outside _ -> true) insts) in
            (List.mapi (fun i (u, g) -> (u, Once (n i, alone i, opaques g))) (List.combine gens gs) @ out, ok)) in
  let vs, ok = settle all [] in
  (List.map (fun u -> (u, Option.get (find u vs))) all, ok)

let generic_report (p : program) : string list * bool =
  if not (List.exists (fun (f : func) -> f.fast.type_params <> []) (program_funcs p)
          || List.exists (fun (c : cls) -> c.tparams <> [] || List.exists (fun (m : meth) -> m.mast.type_params <> []) c.methods) (program_classes p)) then ([], true)
  else
    let vs, ok = generics (fst (checked_slice p)) p in
    let plural n = if n = 1 then "" else "s" in
    ( List.map (fun (u, v) ->
          "generic " ^ unit_name u ^ ": "
          ^ match v with
          | Once (n, a, k) -> Printf.sprintf "checked once for every type%s, %d instance%s%s" (if k = 0 then "" else Printf.sprintf " with %d opaque part%s" k (plural k)) n (plural n)
            (if a = 0 then "" else Printf.sprintf " (%d outside the slice by %s)" a (if a = 1 then "itself" else "themselves"))
          | Once_rejected -> "REJECTED by the verified checker"
          | Per_instance why -> "checked per instance (" ^ why ^ ")") vs
      @ (if ok then [] else [ "generic functions: REJECTED, the program's functions with the instances" ]),
      ok && List.for_all (fun (_, v) -> v <> Once_rejected) vs )

(* -- fields read before they are set (Unset.v) --------------------------------------- *)

(* What making an object of [c] does to its fields: the __init__ of its class (its bases' inside
   it), or a dataclass's generated one and its __post_init__. An expression that uses `self`
   but to read a field of it lets other code have the object (`x = self` too). A function that
   captures `self`, stored in a field of `self`, has it only once that field is read. *)
let construction (c : cls) (number : string -> int) : F.cmd =
  let seq l = List.fold_right (fun a b -> match[@warning "-4"] a, b with F.Skip, x | x, F.Skip -> x | _ -> F.Seq (a, b)) l F.Skip in
  let script (b : cls option) = match b with Some b when not b.cbuiltin && b.chost = None -> Some (generic_of b) | _ -> None in
  let own_function (x : expr) = match[@warning "-4"] x.e with Closure f -> f.captures_self <> None | _ -> false in
  let holders =
    List.concat_map (fun (k : cls) -> match Semantic.Unset.own_init k with
        | None -> []
        | Some m ->
          let l = ref [] in
          List.iter (iter_stmt (fun (s : stmt) -> match[@warning "-4"] s.s with
              | SetField ({ e = Self; _ }, _, f, x) when own_function x -> l := f.fname :: !l
              | _ -> ())) m.mbody;
          !l) (Semantic.Unset.chain c) in
  (* an attribute that the class has too (`x = 0` in its body): the object's is read where it is
     set, so that this read is none of an unset field *)
  let rec plain (x : expr) = match[@warning "-4"] own_attribute_read x with
    | Some { e = Field ({ e = Self; _ }, _, _); _ } -> { x with e = None_ }
    | Some _ | None -> map_children plain x in
  let expr (x : expr) =
    let x = plain x in
    let reads = ref [] in
    iter_expr (fun (y : expr) -> match[@warning "-4"] y.e with
        | Field ({ e = Self; _ }, _, f) ->
          if List.mem f.fname holders then reads := F.See :: !reads;
          reads := F.Read (number f.fname) :: !reads
        | _ -> ()) x;
    seq (List.rev !reads @ [ (if Semantic.Unset.sees_self x then F.See else F.Skip); F.Fail ]) in
  let rec init (k : cls) =
    match Semantic.Unset.own_init k with
    | Some m -> block k m.mbody
    | None when k.dataclass ->
      let fields = List.filter (fun (f : field) -> not f.fopts.finitvar) (dc_fields k) in
      let post, given = List.partition by_post_init fields in
      seq (List.map (fun (f : field) -> F.Set_ (number f.fname)) given
           @ F.Fail :: (match find_method k "__post_init__" with
               | Some m when post <> [] -> [ block k m.mbody; F.See ]
               | Some _ -> [ F.See ]
               | None -> []))
    | None -> base k
  and base k =
    match k.base with
    (* a host class's C++ constructor cannot reach the object's overrides; its method init, which
       super().__init__() calls, is below *)
    | Some b when b.chost <> None -> F.Fail
    | b -> (match script b with Some b -> F.Base (init b) | None -> F.Fail)
  and block k l = seq (List.map (stmt k) l)
  and stmt k (s : stmt) =
    let xs = List.map expr (stmt_exprs s) in
    match[@warning "-4"] s.s with
    | SetField ({ e = Self; _ }, _, f, x) when own_function x -> F.Set_ (number f.fname)
    (* `self.next = self`: a store in the object, which reads none of its fields *)
    | SetField ({ e = Self; _ }, _, f, { e = Self; _ }) -> F.Set_ (number f.fname)
    | SetField ({ e = Self; _ }, _, f, x) -> F.Seq (expr x, F.Set_ (number f.fname))
    | AugField ({ e = Self; _ }, _, f, _, x) -> seq [ F.Read (number f.fname); expr x; F.Set_ (number f.fname) ]
    | BaseInit (m, args, _) -> seq (List.map expr args @ [ F.Fail; F.Base (init (generic_of m.mcls)) ])
    | ExprStmt { e = Call (Method ({ mname = "__init__"; _ } as m), { e = Self; _ } :: args, _); _ } ->
      seq (List.map expr args @ [ F.Fail; F.Base (init (generic_of m.mcls)) ])
    | ExprStmt { e = Call (Super ({ mname = "__post_init__"; _ } as m), { e = Self; _ } :: args, _); _ } when m.mcls.dataclass ->
      seq (List.map expr args @ [ block k m.mbody ])
    | SuperInit -> base k
    (* a host method cannot re-enter script code (SPEC.md 5.2 B19) *)
    | ExprStmt { e = Call (Method { mhost = Some _; mname = "init"; _ }, { e = Self; _ } :: args, _); _ } ->
      seq (List.map expr args @ [ F.Fail ])
    (* BaseException.__init__, and a store to what an exception holds itself (args, code, value): they store the arguments *)
    | ExprStmt { e = Call (Builtin { info = { bcall = CFunc f; _ }; _ }, { e = Self; _ } :: args, _); _ }
      when f = "snakehead::set_exception_args" || String.starts_with ~prefix:"snakehead::exception_set_" f ->
      seq (List.map expr args @ [ F.Fail ])
    (* the same by name, in dynamic code: no property of the program has such a name in such a class *)
    | ExprStmt { e = Call (Builtin { bk = Dyn op; _ }, { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Self; _ } ], _); _ } :: args, _); _ }
      when String.starts_with ~prefix:"setattr:" op && Semantic.Decl.held_by_exception k (String.sub op 8 (String.length op - 8))
           && find_method k (String.sub op 8 (String.length op - 8)) = None ->
      seq (List.map expr args @ [ F.Fail ])
    | If (_, a, b) -> seq (xs @ [ F.Choose (block k a, block k b) ])
    | While (_, b) -> seq (xs @ [ F.Loop (seq (block k b :: xs)) ])
    | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> seq (xs @ [ F.Loop (F.Seq (F.Fail, block k b)) ])
    | Try (b, hs, o, f) ->
      let handler = List.fold_right (fun (h : handler) rest -> F.Choose (block k h.hbody, rest)) hs F.Throw in
      F.Guard (block k b, handler, block k o, block k f)
    (* (an __exit__ that gives None lets the exception out) *)
    | With (m, _, _, exit, b) ->
      seq (xs @ [ F.Fail; F.Guard (block k b, (if exit_may_swallow m exit then F.Skip else F.Throw), F.Skip, F.Fail) ])
    | Return _ -> seq (xs @ [ F.Leave ])
    | Raise _ -> seq (xs @ [ F.Throw ])
    | Break | Continue -> F.Jump
    | Pass -> F.Skip
    | Yield _ | YieldFrom _ | Await _ -> F.See
    | SetField _ | Assign _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ ->
      seq (xs @ [ F.Fail ]) in
  init c

(* Each class of the program whose objects its own code makes: whether every field the compiler
   reads without a test is set before anything can read it, and how many it tests. *)
let unset (p : program) : (cls * (int, string list) result) list =
  List.filter_map (fun (c : cls) ->
      let fields = List.sort_uniq compare (List.concat_map (fun (k : cls) -> List.map (fun (f : field) -> f.fname) k.fields) (Semantic.Unset.chain c)) in
      if c.cbuiltin || c.chost <> None || c.origin <> None || c.ckind <> CKPlain || fields = [] then None
      else begin
        enter_mod c.cmod;
        let number n = match List.find_index (( = ) n) fields with Some i -> i | None -> List.length fields in
        (* a field that serves its class default is never read before it is set *)
        let tested n = bit_field c n <> None in
        let named = List.filter (fun n -> tested n || Semantic.Unset.class_attribute_only c n) fields in
        let com = construction c number in
        let ok named = F.unset_ok (List.map number named) (List.map number fields) com in
        if ok named then Some (c, Ok (List.length (List.filter tested fields)))
        else
          (* the fields that settle it when named one by one *)
          let missing = List.filter (fun n -> not (List.mem n named)) fields in
          let needed = List.filter (fun n -> not (ok (List.filter (( <> ) n) fields))) missing in
          Some (c, Error needed)
      end) (program_classes p)

let unset_report p =
  let vs = unset p in
  ( List.map (fun ((c : cls), v) ->
        "class " ^ c.cname ^ ": " ^ match v with
          | Ok 0 -> "every field set before it is read, verified"
          | Ok n -> Printf.sprintf "every field set before it is read but the %d the compiler tests, verified" n
          | Error l -> "A FIELD MAY BE READ BEFORE IT IS SET (" ^ String.concat ", " l ^ ")") vs,
    List.for_all (fun (_, v) -> Result.is_ok v) vs )

(* -- integers given back early (Owner.v) ---------------------------------------------- *)

module Eager = Lowering.Eager

(* What a function does with the integers its exclusive locals hold, and the strs that grow in
   place (Eager), as a command. The decisions are the compiler's: the exclusive locals, the moves,
   the parallel assignments; the locals with a room, the reads that leave it and the statements
   that set it to 0. What the statements do is read from the HIR here: a read lends the object
   where it is an operand of an int operation or of a str's + or *, a comparison, a truth test, an
   index, a slice, or an argument of a built-in of plain values, and keeps it anywhere else.
   A known limit (formal/README.md): each operand's loan ends here once the operand is evaluated, not
   where the operation reads them all. What a later operand does to an earlier one's object (only a `:=`
   can, `f"{s}{(s := s + t)}"`) is not checked: the compiler lets no such str grow. *)
let ownership (params : param list) (body : stmt list) : F.ocmd * int list * int list * int list =
  let ids = Hashtbl.create 16 and count = ref 0 in
  let hidden () = incr count; !count - 1 in
  let id (v : var) = match Hashtbl.find_opt ids v.vid with
    | Some i -> i
    | None -> let i = hidden () in Hashtbl.replace ids v.vid i; i in
  let excl = ref [] and movable = ref [] and grown = ref [] in
  let grows (v : var) =
    let t = Eager.room v <> None in
    if t && not (List.mem (id v) !grown) then grown := id v :: !grown;
    t in
  let seq l = List.fold_right (fun a b -> match[@warning "-4"] a, b with F.OSkip, x | x, F.OSkip -> x | _ -> F.OSeq (a, b)) l F.OSkip in
  let tracked (v : var) =
    let t = Eager.exclusive v in
    if t && not (List.mem (id v) !excl) then excl := id v :: !excl;
    t in
  let operand t = t = TInt || t = TBool || t = TFloat || t = TStr in
  (* what evaluating [x] does before its value, and its value *)
  let rec value (x : expr) : F.ocmd list * F.iexp =
    let op a b =
      let pa, a = value a in
      let pb, b = match b with Some b -> value b | None -> ([], F.Zero) in
      (pa @ pb, F.Op (a, b)) in
    let test a b = let pre, e = op a b in (pre @ [ F.OEval e ], F.Zero) in
    match[@warning "-4"] x.e with
    | Int _ | BigInt _ | Bool _ -> ([], F.Zero)   (* a constant is no object of the heap *)
    | _ when x.ty = TInt && Semantic.Types.int_folded x -> ([], F.Zero)
    | Local v when tracked v -> ([], F.Look (id v))
    (* a read the compiler does not take for a loan is a share (own::share) *)
    | Local v when grows v -> if Eager.lends v x then ([], F.Look (id v)) else ([ F.OShare (id v) ], F.Far)
    | Arith ((Add | Mult), a, b) when x.ty = TStr && operand a.ty && operand b.ty -> op a (Some b)
    | Index (a, i) when a.ty = TStr -> (lent a @ lent i @ [ F.OFail ], F.Far)
    | Call (Builtin { bk = StrSlice; _ }, xs, _) -> (List.concat_map lent xs @ [ F.OFail ], F.Far)
    | Call (Builtin _, xs, _) when x.ty <> TStr && operand x.ty && x.ty <> TInt && List.for_all (fun (y : expr) -> operand y.ty) xs ->
      (List.concat_map lent xs @ [ F.OFail ], F.Far)
    | Call (Builtin _, xs, _) when x.ty = TInt && List.exists (fun (y : expr) -> y.ty = TStr) xs && List.for_all (fun (y : expr) -> operand y.ty) xs ->
      (List.concat_map (fun (y : expr) -> if y.ty = TStr then lent y else kept y) xs @ [ F.OFail ], F.Far)
    (* an f-string of strs and numbers: its pieces' text is copied into one new str *)
    | Format _ when List.for_all (fun (y : expr) -> operand y.ty) (children x) ->
      (List.concat_map (fun (y : expr) -> if y.ty = TStr then lent y else kept y) (children x) @ [ F.OFail ], F.Far)
    | Arith (_, a, b) when a.ty = TInt && b.ty = TInt -> if x.ty = TInt then op a (Some b) else test a (Some b)
    | Neg a when a.ty = TInt -> op a None
    | Compare (_, a, b) when operand a.ty && operand b.ty -> test a (Some b)
    | Truth a -> test a None
    | Call (Builtin { info = { bcall = CFunc "snakehead::int_bit_length"; _ }; _ }, [ a ], _) -> test a None
    | Closure f -> (List.map (fun v -> F.OKeep (id v)) (List.filter (fun v -> tracked v || grows v) f.captures), F.Far)
    | Comp (b, _) -> ([ F.OLoop (block b) ], F.Far)
    | _ -> (List.concat_map kept (children x) @ [ F.OFail ], F.Far)
  and lent x = let pre, e = value x in pre @ [ F.OEval e ]
  and kept x = match[@warning "-4"] value x with pre, F.Look v -> pre @ [ F.OKeep v ] | pre, e -> pre @ [ F.OEval e ]
  and block b = seq (List.map stmt b)
  and unknown vs = List.map (fun v -> F.OLet (id v, F.Far)) (List.filter tracked vs)
             @ List.map (fun v -> F.OKeep (id v)) (List.filter grows vs)   (* refused: such a store resets no room *)
  and stmt (s : stmt) : F.ocmd =
    match[@warning "-4"] s.s with
    (* a move resets its source only where the target is a C++ variable of its own (lstmt) *)
    | Assign (v, { e = Local w; _ }) when Eager.is_move s && (not v.boxed) && v.vglobal = None && v.vforward = None ->
      ignore (tracked w);
      movable := id w :: !movable;
      if tracked v then F.OMove (id v, id w) else F.OSend (id w)
    | (Assign (v, _) | AugLocal (v, _, _)) when grows v -> (
      match Eager.appended s with
      | Some (_, xs) ->
        let values = List.map value xs in
        seq (List.concat_map fst values @ [ F.OGrow (id v, List.fold_right (fun (_, e) rest -> F.Op (e, rest)) values F.Zero) ])
      | None ->
        let own, x = match[@warning "-4"] s.s with AugLocal (_, _, x) -> (F.Look (id v), x) | Assign (_, x) -> (F.Zero, x) | _ -> assert false in
        let pre, e = value x in
        let e = match[@warning "-4"] s.s with AugLocal _ -> F.Op (own, e) | _ -> e in
        seq (pre @ (if Eager.resets s = None then [ F.OKeep (id v) ] else []) @ [ F.OLet (id v, e) ]))
    | Assign (v, x) when tracked v -> let pre, e = value x in seq (pre @ [ F.OSwap (id v, e) ])
    | AugLocal (v, _, x) when tracked v -> let pre, e = value x in seq (pre @ [ F.OSwap (id v, F.Op (F.Look (id v), e)) ])
    | AugLocal (v, _, x) when operand v.vty -> seq (lent x)
    | Unpack (vs, x) when Eager.is_parallel s ->
      (* the new integers first, into hidden locals, then the moves *)
      let items = List.map2 (fun (v : var) (x : expr) ->
          ignore (tracked v);
          let t = hidden () in
          excl := t :: !excl;
          movable := t :: !movable;
          match[@warning "-4"] x.e with
          | Local w when tracked w -> movable := id w :: !movable; (v, t, `Move (id w))
          | _ -> (v, t, `New (value x))) vs (Option.get (Eager.parallel_items vs x)) in
      seq (List.concat_map (function (_, t, `New (pre, e)) -> pre @ [ F.OLet (t, e) ] | (_, _, `Move _) -> []) items
           @ List.filter_map (function (_, t, `Move w) -> Some (F.OMove (t, w)) | (_, _, `New _) -> None) items
           @ List.map (fun (v, t, _) -> F.OMove (id v, t)) items)
    | Unpack (vs, x) -> seq (kept x @ unknown vs)
    | If (c, a, b) -> seq (lent c @ [ F.OChoose (block a, block b) ])
    | While (c, b) -> seq (lent c @ [ F.OLoop (seq (block b :: lent c)) ])
    | ForRange (v, a, b, _, l) -> seq (lent a @ lent b @ [ F.OLoop (seq (unknown [ v ] @ [ block l ])) ])
    | ForList (v, x, l) | ForIter (v, x, l) -> seq (kept x @ [ F.OLoop (seq (F.OFail :: unknown [ v ] @ [ block l ])) ])
    | Return (Some { e = Local v; _ }) when tracked v -> F.ORet (id v)
    | Return x -> seq ((match x with Some x -> kept x | None -> []) @ [ F.OLeave ])
    | Raise (x, v) -> seq ((match x with Some x -> kept x | None -> []) @ unknown (Option.to_list v) @ [ F.OThrow ])
    | Break | Continue -> F.OJump
    | Pass | SuperInit -> F.OSkip
    | Try (b, hs, o, f) ->
      F.OGuard (block b, List.fold_right (fun (h : handler) rest -> F.OChoose (seq (unknown (Option.to_list h.hvar) @ [ block h.hbody ]), rest)) hs F.OThrow,
                block o, block f)
    | With (m, v, _, _, b) -> seq (kept m @ unknown (Option.to_list v) @ [ F.OFail; F.OGuard (block b, F.OSkip, F.OSkip, F.OFail) ])
    | Yield (x, v) | YieldFrom (x, v) | Await (x, v) -> seq (kept x @ [ F.OFail ] @ unknown (Option.to_list v))
    | _ -> seq (List.concat_map kept (stmt_exprs s) @ [ F.OFail ]) in
  (* a parameter's object is the caller's too, and its room is 0 *)
  let given = List.filter_map (fun (p : param) -> if tracked p.pvar || grows p.pvar then Some (F.OLet (id p.pvar, F.Far)) else None) params in
  let c = seq (given @ [ block body ]) in
  (c, !excl, !grown, !movable)

(* Each function with such locals: how many, and whether the rules hold in it *)
let owners (p : program) : (string * int * int * bool) list =
  let go name cmod params generator body =
    enter_mod cmod;
    Eager.compute ~params:(List.map (fun (p : param) -> p.pvar) params) ~generator body;
    Eager.grow ~generator ~name:(fun v -> v.cname_) body;
    if generator then None
    else
      let c, excl, grown, movable = ownership params body in
      if excl = [] && grown = [] then None else Some (name, List.length excl, List.length grown, F.owner_ok excl grown movable c) in
  List.filter_map (fun (f : func) -> if f.extern <> None then None else go f.name f.fmod f.fsig.params (f.generator <> None) f.body) (program_funcs p)
  @ List.concat_map (fun (f : func) -> List.filter_map (fun (_, (g : func)) -> go f.name f.fmod g.fsig.params (g.generator <> None) g.body) f.mono) (program_funcs p)
  @ List.filter_map (fun (m : meth) -> if m.mhost <> None then None else go (m.mcls.cname ^ "." ^ m.mname) m.mcls.cmod m.msig.params false m.mbody) (program_meths p)

let owner_report p =
  let vs = owners p in
  let locals k = Printf.sprintf "%d local%s" k (if k = 1 then "" else "s") in
  ( List.map (fun (n, k, g, ok) ->
        let what = String.concat " and " ((if k > 0 then [ "integers given back early (" ^ locals k ^ ")" ] else [])
                                          @ if g > 0 then [ "strs that grow in place (" ^ locals g ^ ")" ] else []) in
        n ^ ": " ^ what ^ if ok then ", verified" else ": AN OBJECT MAY BE CHANGED OR GIVEN BACK WHILE IT IS IN USE") vs,
    List.for_all (fun (_, _, _, ok) -> ok) vs )

let report (p : program) : string list * bool =
  let vs = check p in
  let owned, owned_ok = owner_report p in
  let fields, fields_ok = unset_report p in
  let generic, generic_ok = generic_report p in
  (* a maker (an __init__'s function once more for a site in a frame) only where it fails *)
  let vs = List.filter (fun (u, v, _) -> match u with
      | UInit (_, s) when s <> heap_site -> (match v with
          | Accepted (_, Raises _, Frame _, _) | Left_out _ -> false
          | Accepted (_, (Raises _ | Raises_beyond _), (Frame _ | Frame_escapes), _) | Rejected -> true)
      | UInit _ | UFunc _ | UMeth _ | UVal _ -> true) vs in
  let part what = function
    | Worst -> ", " ^ what ^ " verified"
    | Trusted -> ", " ^ what ^ " verified given the compiler's for opaque parts"
    | Unverified -> ", " ^ what ^ " not verified" in
  let in_loop = function
    | No_loop -> ""
    | Reuse_verified n -> Printf.sprintf ", storage reused in a loop verified (%d site%s)" n (if n = 1 then "" else "s")
    | Reuse_trusted n -> Printf.sprintf ", storage reused in a loop verified given the compiler's for opaque parts (%d site%s)" n (if n = 1 then "" else "s")
    | Reuse_unverified n -> Printf.sprintf ", storage reused in a loop not verified (%d site%s)" n (if n = 1 then "" else "s")
    | Reuse_read -> ", and a FRAME OBJECT MAY BE READ AFTER ITS STORAGE IS REUSED (in a loop)" in
  let effects { level; no_alloc; breaks } =
    String.concat "" (List.map (fun b -> ", but " ^ b ^ " beyond the compiler's word") breaks)
    ^ (match level with
     | None -> ""
     | Some (l, v) -> part (match l with Pure -> "pure" | Ordered -> "changing no object" | Heap -> "?") v)
    ^ (match no_alloc with None -> "" | Some v -> part "allocating nothing" v) in
  let line (u, v, e) = match v with
    | Accepted (k, r, frame, reuse) ->
      unit_name u ^ ": accepted" ^ (if k = 0 then "" else Printf.sprintf " with %d opaque part%s" k (if k = 1 then "" else "s"))
      ^ (match r with
          | Raises v -> part "raise set" v
          | Raises_beyond xs -> ", but RAISES " ^ String.concat ", " xs ^ " beyond the compiler's raise set")
      ^ (match frame with
          | Frame v -> part "frame placement" v
          | Frame_escapes -> ", and a FRAME OBJECT MAY ESCAPE (the compiler's placement)")
      ^ in_loop reuse ^ effects e
    | Rejected -> unit_name u ^ ": REJECTED by the verified checker"
    | Left_out why -> unit_name u ^ ": outside the slice (" ^ why ^ ")" in
  let n k = List.length (List.filter (fun (_, v, _) -> k v) vs) in
  let bad = n (function
      | Accepted (_, Raises_beyond _, _, _) | Accepted (_, _, Frame_escapes, _) | Accepted (_, _, _, Reuse_read) | Rejected -> true
      | Accepted (_, Raises _, Frame _, (No_loop | Reuse_verified _ | Reuse_trusted _ | Reuse_unverified _)) | Left_out _ -> false) in
  let accepted k = n (function Accepted (n, r, f, _) -> k n r f | Rejected | Left_out _ -> false) in
  let summary = Printf.sprintf
      "formal: %d accepted (%d with opaque parts), %d rejected, %d outside the slice; raise sets: %d verified, %d given the compiler's for opaque parts; frame placements: %d verified, %d given the compiler's"
      (accepted (fun _ _ _ -> true)) (accepted (fun k _ _ -> k > 0)) (n (( = ) Rejected)) (n (function Left_out _ -> true | Accepted _ | Rejected -> false))
      (accepted (fun _ r _ -> r = Raises Worst)) (accepted (fun _ r _ -> r = Raises Trusted))
      (accepted (fun _ _ f -> f = Frame Worst)) (accepted (fun _ _ f -> f = Frame Trusted)) in
  let broken = List.exists (fun (_, _, e) -> e.breaks <> []) vs in
  let limits = match !insts_beyond with
    | [] -> []
    | l -> [ Printf.sprintf "beyond the limits of instances (calls of them are opaque parts): at least %d, %s" (List.length l) (List.hd (List.rev l)) ] in
  (List.map line vs @ generic @ limits @ fields @ owned @ [ summary ], bad = 0 && not broken && fields_ok && owned_ok && generic_ok)

(* The control of the checks: each claim of the compiler's about a function of the slice made wrong,
   one at a time. How many of each kind the check refuses; how many only change its report (exit 0);
   and how many change nothing (a class the function does not raise, a parameter with no object).
   The two classes no statement of the slice raises are not tried. *)
let mutate (p : program) : string list =
  let never = Semantic.Exceptions.[ recursion_error; keyboard_interrupt ] in
  let sl, _ = checked_slice p in
  let before, _ = report p in
  let number u = Option.get (index_of same_unit u sl.all) in
  let claims = List.concat (List.map2 (fun u (fn : F.func) ->
      let i = number u in
      let params f = List.mapi f fn.fparams in
      List.concat (List.mapi (fun k c -> if List.memq c never then [] else [ No_raise (i, k) ]) (unit_raises u)) @ [ Other_return i ] @ params (fun k _ -> Other_param (i, k))
      @ List.concat (List.mapi (fun k b -> if b then [] else [ Lent (i, k) ]) (unit_borrowed u))) sl.inside sl.fp.funcs) in
  let kind = function No_raise _ -> "a raise left out" | Other_return _ -> "another return type" | Other_param _ -> "another parameter type" | Lent _ -> "a parameter lent" in
  let results = List.map (fun m ->
      mutation := Some m;
      let r = Fun.protect ~finally:(fun () -> mutation := None) (fun () ->
          let lines, ok = report p in
          if not ok then `Refused
          else match List.find_opt (fun l -> not (List.mem l before)) lines with
            | Some now -> `Silent (m, now)
            | None -> `Same m) in
      (kind m, r)) claims in
  List.map (fun k ->
      let n f = List.length (List.filter (fun (k', r) -> k = k' && f r) results) in
      Printf.sprintf "%s: %d refused, %d silent, %d of no effect" k
        (n (function `Refused -> true | `Silent _ | `Same _ -> false)) (n (function `Silent _ -> true | `Refused | `Same _ -> false)) (n (function `Same _ -> true | `Refused | `Silent _ -> false)))
    [ "a raise left out"; "another return type"; "another parameter type"; "a parameter lent" ]
  @ List.filter_map (fun (k, r) -> match r with
      | `Silent ((No_raise (i, _) | Other_return i | Other_param (i, _) | Lent (i, _)), now) ->
        Some (Printf.sprintf "silent: %s of %s: %s" k (unit_name (List.nth sl.all i)) now)
      | `Same m ->
        let of_unit i = unit_name (List.nth sl.all i) in
        Some ("no effect: " ^ (match m with
            | No_raise (i, j) -> Printf.sprintf "%s: %s of %s" k (List.nth (unit_raises (List.nth sl.all i)) j).cname (of_unit i)
            | Other_return i -> Printf.sprintf "%s of %s" k (of_unit i)
            | Other_param (i, j) | Lent (i, j) -> Printf.sprintf "%s, number %d, of %s" k (j + 1) (of_unit i)))
      | `Refused -> None) results

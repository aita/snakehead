(* SPDX-License-Identifier: MIT *)
(* What running a piece of the program may change of what other code holds
   (docs/design/relations.md, section 3): the lengths of containers, their elements, the fields
   of some names, the module variables some function rebinds, or anything. For each function and
   method of the program the union over what it calls, found once over the call graph, callees
   first. Relations reads it at each call; whatever is not known here is [all]. *)

open Hir
module Names = Set.Make (String)

type t = {
  all : bool;  (** code nothing is known of: everything below, and more *)
  lens : bool;  (** the length of a list, bytearray, dict or set *)
  elems : bool;  (** an element of a container *)
  fields : Names.t;  (** the fields of these names, of any object *)
  globals : bool;  (** a module variable that a function rebinds (Hir.is_rebound) *)
}

let none = { all = false; lens = false; elems = false; fields = Names.empty; globals = false }
let all = { all = true; lens = true; elems = true; fields = Names.empty; globals = true }
let resized = { none with lens = true; elems = true }

let union a b =
  if a.all || b.all then all
  else { all = false; lens = a.lens || b.lens; elems = a.elems || b.elems; fields = Names.union a.fields b.fields; globals = a.globals || b.globals }

let is_none t = not (t.all || t.lens || t.elems || t.globals) && Names.is_empty t.fields

(* -- types ---------------------------------------------------------------------------- *)

(* values whose printing, formatting, comparing, hashing or truth runs no code of the program *)
let rec plain (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TFixed _ -> true
  | TEnum en -> en.estr = None && en.erepr = None && en.emethods = []
  | TLiteral (t, _) | TList t | TSet t | TFrozenSet t | TTupleOf t -> plain t
  | TTuple ts | TUnion ts -> List.for_all plain ts
  | TDict (k, v) | TDictView (_, k, v) -> plain k && plain v
  | _ -> false

(* a value the runtime calls or resumes when it is given it *)
let rec runs_when_used (t : ty) =
  match t with
  | TFunc _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TAny | TVar _ -> true
  | TUnion ts | TTuple ts -> List.exists runs_when_used ts
  | TOptional t -> runs_when_used t
  | _ -> false

(* a container whose length can change, or a value that may be one *)
let rec resizable (t : ty) =
  match t with
  | TList _ | TByteArray | TArray _ | TDict _ | TSet _ | TDictView _ | TAny | TVar _ -> true
  | TOptional t -> resizable t
  | TUnion ts -> List.exists resizable ts
  | _ -> false

let rec has_method (c : cls) names =
  List.exists (fun n -> find_method c n <> None) names || List.exists (fun k -> has_method k names) (generic_of c).subclasses

(* the truth of a value runs an object's __bool__ or __len__, nothing of a container's *)
let truth (t : ty) =
  match t with
  | TClass c | TOptional (TClass c) -> if has_method c [ "__bool__"; "__len__" ] then all else none
  | TList _ | TTuple _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> none
  | t -> if plain t then none else all

(* -- one operation ---------------------------------------------------------------------- *)

(* the methods of a list that compare, print and call nothing *)
let list_moves = [ "append"; "insert"; "pop"; "extend"; "clear"; "reverse"; "copy"; "slice"; "set_slice"; "erase_slice"; "erase" ]

let builtin (b : builtin) (args : expr list) : t =
  let plain_all () = List.for_all (fun (x : expr) -> plain x.ty) args in
  match b.bk with
  | Len -> (
    match args with
    | [ { ty = TList _ | TStr | TBytes | TByteArray | TArray _ | TTuple _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _; _ } ] -> none
    | _ -> all)
  | GenOp _ | Dyn _ | DynTo _ | Reflect _ | JobOp _ | JobSubmit | ExecutorNew -> all
  (* boxes and tests of a type; an iterator made runs nothing until it is resumed *)
  | AnyBox | AnyIs _ | AnyGet _ | Narrow _ | IterOp _ | DictView _ -> none
  | Append -> resized
  | _ ->
    let name = match b.info.bcall with CFunc n | CMethod n -> n | CForm -> "" in
    let quiet =
      match args with
      | { ty = TList _; _ } :: rest when List.mem name list_moves || b.bk = DelItem -> not (List.exists (fun (x : expr) -> runs_when_used x.ty) rest)
      (* a dict hashes and compares its keys, never its values *)
      | { ty = TDict (k, _); _ } :: _ when b.bk = DictSet || b.bk = DelItem || List.mem name [ "get"; "get_or_none"; "pop"; "pop_or_none"; "setdefault"; "clear"; "copy" ] -> plain k
      | _ -> plain_all () in
    if not quiet then all
    else if b.info.writes_receiver then resized
    else if b.info.level = Heap then all
    else none

(* A field whose stores the compiler does not all see: a host class's, also one a script class
   inherits, or a TypedDict's key, which a method of dict may store *)
let foreign (c : cls) (f : field) =
  let c = generic_of c in
  is_typeddict c || List.exists (fun (k : cls) -> k.chost <> None && List.exists (fun (g : field) -> g.fname = f.fname) k.fields) (c :: strict_ancestors c)

let store_field (c : cls) (f : field) =
  if foreign c f then all
  else { none with fields = Names.singleton f.fname; lens = false }

(* -- a body ------------------------------------------------------------------------------ *)

(* what the functions and methods of the program may change, by Hir.func_key and
   Hir.meth_key. Lifetime: one program (compute). *)
let table : (string, t) Hashtbl.t = Hashtbl.create 64

let rec overrides (m : meth) = List.concat_map (fun o -> o :: overrides o) m.moverrides   (* (Formal.Relations_bridge) *)
(* A call through a method that others override may run any of them: what it may change has a key of its own, as if it were a function that
   calls each, so that each such call asks one thing (compute) *)
let virtual_key (m : meth) = if m.moverrides = [] then meth_key m else "v" ^ meth_key m

(* What a block may change, its calls answered by [known]. [own]: seen by the function the
   block is in, for which a yield runs whoever resumed it; without, by who resumes it. *)
let block ~(known : string -> t) ~own (body : stmt list) : t =
  let acc = ref none in
  let add t = if not !acc.all then acc := union !acc t in
  let func (f : func) =
    if f.extern <> None then add all else if f.generator = None then add (known (func_key f)) in
  let meth ?(virt = true) (m : meth) =
    if m.mhost <> None || is_default_text m then add all
    else add (known (if virt then virtual_key m else meth_key m)) in
  let base_init (m : meth) =
    if is_dinit m then begin
      add { none with fields = Names.of_list (List.map (fun (f : field) -> f.fname) (dc_fields m.mcls)) };
      Option.iter meth (find_method m.mcls "__post_init__")
    end
    else meth ~virt:false m in
  let resumed (g : expr) =
    match g.e with
    | Call (Func ({ generator = Some _; extern = None; _ } as f), _, _) -> add (known (func_key f))
    | _ -> add all in
  let compared (x : expr) = if not (plain x.ty) then add all in
  let rec e (x : expr) =
    if not !acc.all then begin
      (match x.e with
       | Call (Builtin b, xs, _) -> add (builtin b xs)
       | Call ((Func f | Generic (f, _)), _, _) -> func f
       | Call (Method m, _, _) -> meth m
       | Call ((GenericMethod (m, _) | Super m), _, _) -> meth ~virt:false m
       | Call (Ctor (c, _), _, _) when List.exists (fun (k : cls) -> k.chost <> None) (generic_of c :: strict_ancestors (generic_of c)) -> add all
       | Call (Ctor (c, _), _, _) ->
         Option.iter (meth ~virt:false) (ctor_meth c);
         let rec factories (c : cls) =
           List.iter (fun (f : field) -> Option.iter e f.fopts.ffactory_x) (generic_of c).fields;
           Option.iter factories (generic_of c).base in
         factories c
       | CallValue _ -> add all
       | Operator (_, _, m, _, _) -> meth m
       | Format ps -> List.iter (function FValue y | FFixed (y, _) -> compared y | FLit _ -> ()) ps
       | Compare ((Syntax.Ast.Is | IsNot), _, _) -> ()
       | Compare (_, a, b) -> compared a; compared b
       | Chain (xs, _) -> List.iter compared xs
       | Truth y -> add (truth y.ty)
       | Index ({ ty = TDict (k, _); _ }, _) -> if not (plain k) then add all
       | Arith (_, { ty = TSet t | TFrozenSet t; _ }, _) when not (plain t) -> add all
       | Comp (b, _) -> List.iter st b
       | _ -> ());
      List.iter e (children x)
    end
  and st (s : stmt) =
    if not !acc.all then begin
      if List.exists (fun (v : var) -> v.vglobal <> None && is_rebound v) (binds s) then add { none with globals = true };
      (match s.s with
       | AugLocal (v, _, _) ->
         (match v.vty with TClass _ | TVar _ | TAny | TUnion _ | TOptional _ -> add all | t -> if resizable t then add resized)
       | SetField (_, c, f, _) -> add (store_field c f)
       | AugField (_, c, f, _, _) ->
         add (store_field c f);
         (match f.fty with TClass _ | TVar _ | TAny | TUnion _ | TOptional _ -> add all | t -> if resizable t then add resized)
       | SetIndex (l, _, _) -> (
         match l.ty with
         | TList _ | TByteArray | TArray _ -> add { none with elems = true }
         | TDict (k, _) when plain k -> add resized
         | _ -> add all)
       | AugIndex (l, _, _, _) -> (
         match l.ty with
         | TList t | TDict (_, t) when (match l.ty with TDict (k, _) -> plain k | _ -> true) ->
           (match t with
            | TClass _ | TVar _ | TAny | TUnion _ | TOptional _ -> add all
            | t -> add (if resizable t then resized else { none with elems = true }))
         | TByteArray | TArray _ -> add { none with elems = true }
         | _ -> add all)
       | ForIter (_, g, _) -> resumed g
       | YieldFrom (g, _) -> if own then add all else resumed g
       | Await _ -> add all
       | Yield _ -> if own then add all
       | With (_, _, enter, exit, _) -> meth enter; meth exit
       | BaseInit (m, _, _) -> base_init m
       | _ -> ());
      List.iter e (stmt_exprs s);
      List.iter (List.iter st) (stmt_blocks s)
    end
  in
  List.iter st body;
  !acc

(* -- the program --------------------------------------------------------------------------- *)

(* The answers given since it was emptied, for who keeps what they led to (Relations.walked) *)
let given : (string * t) list ref = ref []
let same a b = a.all = b.all && a.lens = b.lens && a.elems = b.elems && a.globals = b.globals && Names.equal a.fields b.fields

let answer k = Option.value (Hashtbl.find_opt table k) ~default:all
let known k = let t = answer k in given := (k, t) :: !given; t

(* what a block of a function may change, as the function sees it *)
let of_block body = block ~known ~own:true body

(* what evaluating an expression may change *)
let of_expr (x : expr) = block ~known ~own:true [ { s = ExprStmt x; id = 0; sloc = x.loc } ]

(* what the call alone may change, its arguments evaluated *)
let of_call (c : callee) (args : expr list) =
  let blank (x : expr) = { x with e = None_ } in
  of_expr { e = Call (c, List.map blank args, []); ty = TNone; loc = Syntax.Ast.no_loc }

let of_method (m : meth) = of_call (Method m) []

(* what resuming [g] once may change *)
let of_resumption (g : expr) =
  match g.e with Call (Func ({ generator = Some _; extern = None; _ } as f), _, _) -> known (func_key f) | _ -> all

(* The table, for a whole program: a function's own changes and those of what it calls, the
   callees first; the functions of a cycle share one answer. *)
let compute (p : program) =
  Hashtbl.reset table;
  let bodies =
    Array.of_list
      (List.map (fun f -> (func_key f, `Body f.body)) (program_funcs p)
       @ List.concat_map (fun (m : meth) ->
           (meth_key m, `Body m.mbody) :: (if m.moverrides = [] then [] else [ (virtual_key m, `Any_of (meth_key m :: List.map virtual_key m.moverrides)) ]))
         (program_meths p)) in
  let ids = Hashtbl.create 64 in
  Array.iteri (fun i (k, _) -> Hashtbl.add ids k i) bodies;
  let reads = Array.make (Array.length bodies) [||] in
  let own = Array.mapi (fun i (_, b) ->
      let seen = ref [] in
      let known k =
        match Hashtbl.find_all ids k with
        | [] -> all
        | js -> seen := js @ !seen; none in
      let t = match b with
        | `Body b -> block ~own:false ~known b
        | `Any_of ks -> List.fold_left (fun t k -> union t (known k)) none ks in
      reads.(i) <- Array.of_list (List.sort_uniq compare !seen);
      t) bodies in
  List.iter (fun comp ->
      let t = List.fold_left (fun acc i ->
          Array.fold_left (fun acc j -> if List.mem j comp then acc else union acc (answer (fst bodies.(j)))) (union acc own.(i)) reads.(i)) none comp in
      List.iter (fun i ->
          let k = fst bodies.(i) in
          (* two bodies of one key are one function to its callers *)
          Hashtbl.replace table k (match Hashtbl.find_opt table k with Some u -> union t u | None -> t)) comp)
    (Callgraph.sccs_of reads)

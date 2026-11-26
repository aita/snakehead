(* Implicit templates (type inference, COMPILER.md "Inference"; revision 2): the state of
   an inference run of the checker. In such a run an unannotated function is a template the
   checker checks once per tuple of its argument types, from the roots (main, functions whose
   parameters are all written), memoised on the tuple; its result type is what its returns give.
   What a run cannot settle at once (a recursive call before any return is known, a local or a
   field bound to [] or None, typed by its first use) it records here and the run starts over:
   the records live across runs, the instances do not.

   This module holds that state and the joins (T | None, and a nominal base class: never
   numbers, never container elements); Check does the checking, Infer turns the instances into
   hints. *)

open Hir
module A = Syntax.Ast

(* An inference run is going on: the checker accepts unannotated functions as templates. *)
let active = ref false

(* A run must start over: a record changed. *)
exception Restart

(* A recursive call of an instance whose result is not known yet. *)
exception Pending of string

(* One instance of an implicit template: its function, its argument types (by parameter), its
   result once checked. *)
type inst = {
  key : string;  (** function key | argument types *)
  fkey : string;  (** the function: module.name, module.Class.name, or a nested one's place *)
  args : (string * ty) list;
  call_line : int;
  mutable binding : ty option;  (** what its returns gave so far *)
  mutable ret : ty option;  (** its result, once checked *)
  mutable done_ : bool;
  mutable skipped : bool;  (** a statement was left out (a pending call, an unresolved partial type) *)
  mutable yields : ty option;  (** a generator's element type so far *)
  partials : (string, ty) Hashtbl.t;  (** the hints its locals need: "line:col name" -> type *)
}

(* -- records that live across runs ------------------------------------------------------- *)

(* A recursive instance's result, from its returns that did not wait on it: key -> type text *)
let ret_guess : (string, string) Hashtbl.t = Hashtbl.create 8

(* A local's or a field's partial type, settled by its first use: key -> type text *)
let partial_res : (string, string) Hashtbl.t = Hashtbl.create 8

(* -- state of one run ------------------------------------------------------------------- *)

let instances : (string, inst) Hashtbl.t = Hashtbl.create 32
let order : inst list ref = ref []  (* newest first *)

(* The instances being checked, innermost first. *)
let stack : inst list ref = ref []

(* Placeholder type variables: a result being inferred, a partial type, a function value. *)
type placeholder =
  | PRet of inst
  | PYield of inst
  | PPartial of string * string  (** its record's key, and what it is (an element, a key, None) *)
  | PFunc of string  (** a function value: the function's key *)

let placeholders : (string, placeholder) Hashtbl.t = Hashtbl.create 16
let next = ref 0

(* Function values by key: what calling one does (set by the checker). *)
type fvalue = { fv_call : A.loc -> ty list -> ty; fv_sig : unit -> ty option; fv_name : string }

let fvalues : (string, fvalue) Hashtbl.t = Hashtbl.create 8

(* The unannotated functions called at least once (their keys), and those warned about. *)
let called : (string, unit) Hashtbl.t = Hashtbl.create 16

(* Partial types not settled yet in this run, and the first error a statement left out while
   any was (reported if the run ends without settling them). *)
let unresolved = ref 0
let swallowed : (A.loc * string * string) option ref = ref None

(* The hints of locals and fields the run settled: (module, statement, target text, type). *)
let hints : (string * A.loc * string * ty * string) list ref = ref []  (* ..., the instance key ("" outside one) *)

(* Empty containers passed to an implicit template's parameter, waiting for a call that gives
   the parameter a type: (function key, parameter index) -> record key. *)
let wanted : (string * int, string) Hashtbl.t = Hashtbl.create 4

let reset_run () =
  Hashtbl.reset wanted;
  Hashtbl.reset instances; order := []; stack := []; Hashtbl.reset placeholders; next := 0; Hashtbl.reset fvalues;
  Hashtbl.reset called; unresolved := 0; swallowed := None; hints := []

let reset_all () = reset_run (); Hashtbl.reset ret_guess; Hashtbl.reset partial_res

let fresh_var kind p =
  incr next;
  let n = Printf.sprintf "?%s%d" kind !next in
  Hashtbl.replace placeholders n p;
  TVar n

let is_placeholder = function TVar n -> String.length n > 0 && n.[0] = '?' | _ -> false

let rec mentions_placeholder (t : ty) =
  match t with
  | TVar n -> String.length n > 0 && n.[0] = '?'
  | TList t | TSet t | TFrozenSet t | TOptional t | TIter t | TTupleOf t | TCoro t | TType t -> mentions_placeholder t
  | TDict (a, b) -> mentions_placeholder a || mentions_placeholder b
  | TTuple ts | TUnion ts -> List.exists mentions_placeholder ts
  | TFunc (ps, r) -> List.exists mentions_placeholder (r :: ps)
  | TGen (a, b, c) -> List.exists mentions_placeholder [ a; b; c ]
  | _ -> false

(* The parameter placeholder an unannotated parameter is declared with, outside an instance. *)
let param_placeholder = TVar "?param"

(* -- joins ------------------------------------------------------------------------------- *)

let equal_hook : (ty -> ty -> bool) ref = ref ( = )
let union_hook : (ty list -> ty) ref = ref (fun ts -> TUnion ts)

let rec bases (c : cls) = c :: (match c.base with Some b -> bases b | None -> [])

(* The joins of the revised design: T | None, and the nearest common user base class. Numbers
   and container elements never join. *)
let join (a : ty) (b : ty) : ty option =
  let eq = !equal_hook in
  if eq a b then Some a
  else
    let strip = function TOptional t -> (t, true) | TUnion ts when List.exists (( = ) TNone) ts ->
      (match List.filter (( <> ) TNone) ts with [ t ] -> (t, true) | ts -> (!union_hook ts, true)) | t -> (t, false) in
    let (a', an), (b', bn) = (strip a, strip b) in
    let opt t n = if n then !union_hook [ t; TNone ] else t in
    match (a', b') with
    | TNone, t | t, TNone -> Some (opt t true)
    | _ when eq a' b' -> Some (opt a' (an || bn))
    | TClass c, TClass d when c.cbuiltin = false && d.cbuiltin = false && c.tparams = [] && d.tparams = [] -> (
      match List.find_opt (fun k -> List.memq k (bases d)) (bases c) with
      | Some k when not k.cbuiltin -> Some (opt (TClass k) (an || bn))
      | _ -> None)
    | _ -> None

(* A function key as messages name it: without its module. *)
let short k =
  if String.length k > 4 && (String.sub k 0 4 = "def@" || String.sub k 0 4 = "lamb") then k
  else match String.index_opt k '.' with Some i -> String.sub k (i + 1) (String.length k - i - 1) | None -> k

(* The instance innermost on the stack. *)
let current () = match !stack with i :: _ -> Some i | [] -> None

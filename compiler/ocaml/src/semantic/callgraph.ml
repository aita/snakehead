(* SPDX-License-Identifier: MIT *)
(* The call graph of a program's functions and methods, its strongly connected components
   (Tarjan) and a worklist over it: the frame of the whole-program analyses (Effects, Escape),
   each built once instead of walking every body again on every round (COMPILER.md "Build
   speed", S6a). An analysis gives the edges, what a body calls or what its result reads,
   collected once per function; the graph does not know what they mean.

   - [build]: the nodes, numbered in the order given, and the edges between them; [dispatch]:
     the same with each virtual call standing for the method and its overrides.
   - [sccs]: the components, callees' before callers'. A fact that is a union over the
     callees (what a function may resize, P4) is final for a component once the
     components it calls are: one pass in this order, a fixed point only inside a component.
   - [on_cycle]: the nodes on a cycle (the recursive functions).
   - [Worklist] with [readers]: a fixed point that evaluates again only the nodes whose inputs
     changed, in the order the rounds of a global fixed point would, so that it finds what
     they found (in the same order, where the order of a result shows). *)

open Hir

(* A function, a method, or a virtual call of a method: what a call of [m] may run, [m] or an
   override, which the analysis gives as the edges of [V m]. A method with hundreds of
   overrides called from as many functions is then hundreds of edges, not their product.
   [S k]: a callee that is not one function, numbered by the analysis, which gives its edges
   as it does a virtual call's: what a call of a function value may run (any function of its
   type), what resuming a generator known only by its type may run, what the host may call
   back (Effects.calls_of). *)
type node = F of func | M of meth | V of meth | S of int

(* A node's identity: the fields of Hir.func_key and Hir.meth_key, without formatting them. *)
type key = KF of string * string * int * int | KM of string * string * string | KV of string * string * string | KS of int

let key_of = function
  | F f -> KF (f.fmod, f.name, f.floc_.line, f.floc_.col)
  | M m -> KM (m.mcls.cmod, m.mcls.cname, m.mname)
  | V m -> KV (m.mcls.cmod, m.mcls.cname, m.mname)
  | S k -> KS k

(* Hir.func_key or Hir.meth_key of a node (formatted: for the tables keyed by them). *)
let key_string = function F f -> func_key f | M m -> meth_key m | V m -> "v" ^ meth_key m | S k -> "s" ^ string_of_int k

type t = {
  nodes : node array;
  roots : int;   (* nodes.(0) .. nodes.(roots - 1) are the nodes given, in their order *)
  succ : int array array;   (* each node's edges, to the nodes of the callees' keys *)
  index : (key, int list) Hashtbl.t;   (* the nodes of a key, in increasing order *)
}

let size g = Array.length g.nodes

(* The nodes of a function or method (by its key; none when it is not in the graph). *)
let find g n = Option.value (Hashtbl.find_opt g.index (key_of n)) ~default:[]

(* The graph of [roots], with an edge from each node to the nodes of each of [callees i n].
   Nodes of one key are one function: an edge to it goes to each of them. With [~reach], a
   callee that is not among the roots is a node too (after them, in the order found), whose
   own callees are followed; without, an edge to it is dropped. Each node's [callees] is
   asked once. *)
let build ?(reach = false) (roots : node list) (callees : int -> node -> node list) : t =
  let index = Hashtbl.create (2 * List.length roots + 1) in
  let found = ref [] and count = ref 0 in
  let add n =
    let i = !count in
    incr count;
    found := n :: !found;
    let k = key_of n in
    Hashtbl.replace index k (i :: Option.value (Hashtbl.find_opt index k) ~default:[]);
    i
  in
  List.iter (fun n -> ignore (add n)) roots;
  let nroots = !count in
  let succ = Hashtbl.create (2 * nroots + 1) in
  let pending = Queue.create () in
  List.iteri (fun i n -> Queue.add (i, n) pending) roots;
  while not (Queue.is_empty pending) do
    let i, n = Queue.pop pending in
    let targets = List.concat_map (fun c ->
        match Hashtbl.find_opt index (key_of c) with
        | Some is -> is
        | None when reach -> let j = add c in Queue.add (j, c) pending; [ j ]
        | None -> []) (callees i n) in
    Hashtbl.replace succ i (Array.of_list (List.sort_uniq Int.compare targets))
  done;
  Hashtbl.filter_map_inplace (fun _ is -> Some (List.rev is)) index;
  let nodes = Array.of_list (List.rev !found) in
  { nodes; roots = nroots; index;
    succ = Array.init (Array.length nodes) (fun i -> Option.value (Hashtbl.find_opt succ i) ~default:[||]) }

(* The graph of what [roots]' bodies read, by root ([reads i n] for the root [n] numbered
   [i]): a virtual call is the method and every override's virtual call, so every override,
   directly or not. The fixed points over results that a call reads of what it may run (raise
   sets, escaping parameters, unsafe sites) evaluate a function again when one of these
   changed; its readers: [readers]. [group]: the edges of an [S], a node for several. *)
let dispatch ?(group = fun (_ : int) -> []) (roots : node list) (reads : int -> node -> node list) =
  let nroots = List.length roots in
  build ~reach:true roots (fun i n ->
      match n with
      | V m -> M m :: List.map (fun o -> V o) m.moverrides
      | F _ | M _ when i < nroots -> reads i n
      | S k -> group k
      | F _ | M _ -> [])

(* The reverse edges: for each node, the nodes with an edge to it, in increasing order. *)
let preds g =
  let p = Array.make (size g) [] in
  for i = size g - 1 downto 0 do Array.iter (fun j -> p.(j) <- i :: p.(j)) g.succ.(i) done;
  p

(* [readers g] is a function calling [f] on each of the given nodes (the roots) with an edge
   to node [i], directly or through nodes that were not given (the virtual calls): the
   functions to evaluate again when [i]'s result changes. The returned function is not
   re-entrant: its visit stamps are shared by all its calls, so [f] must not call it again
   (the worklists' [dirty] does not). *)
let readers g =
  let preds = preds g in
  let stamp = Array.make (size g) 0 and visit = ref 0 in
  fun i (f : int -> unit) ->
    incr visit;
    let rec go j =
      List.iter (fun p ->
          if stamp.(p) <> !visit then begin
            stamp.(p) <- !visit;
            if p < g.roots then f p else go p
          end) preds.(j) in
    go i

(* The strongly connected components (Tarjan's algorithm, without recursion): each a list of
   nodes, and each after every component it has an edge to (callees first). [succ]: each
   node's edges, as in [t]. *)
let sccs_of (succ : int array array) : int list list =
  let n = Array.length succ in
  let index = Array.make n (-1) and low = Array.make n 0 and on_stack = Array.make n false in
  let stack = ref [] and next = ref 0 and out = ref [] in
  (* the depth-first walk's frames: a node and the position of its next edge *)
  let frames = Stack.create () in
  let enter v =
    index.(v) <- !next; low.(v) <- !next; incr next;
    stack := v :: !stack; on_stack.(v) <- true;
    Stack.push (v, ref 0) frames
  in
  for root = 0 to n - 1 do
    if index.(root) < 0 then begin
      enter root;
      while not (Stack.is_empty frames) do
        let v, e = Stack.top frames in
        if !e < Array.length succ.(v) then begin
          let w = succ.(v).(!e) in
          incr e;
          if index.(w) < 0 then enter w
          else if on_stack.(w) then low.(v) <- min low.(v) index.(w)
        end else begin
          ignore (Stack.pop frames);
          (match Stack.top_opt frames with Some (u, _) -> low.(u) <- min low.(u) low.(v) | None -> ());
          if low.(v) = index.(v) then begin
            let rec pop acc = match !stack with
              | w :: rest -> stack := rest; on_stack.(w) <- false; if w = v then w :: acc else pop (w :: acc)
              | [] -> acc in
            out := pop [] :: !out
          end
        end
      done
    end
  done;
  List.rev !out

let sccs g = sccs_of g.succ

(* Whether each node is on a cycle: in a component of several nodes, or with an edge to
   itself. *)
let on_cycle_of (succ : int array array) =
  let cyc = Array.make (Array.length succ) false in
  List.iter (function
      | [ v ] -> if Array.mem v succ.(v) then cyc.(v) <- true
      | vs -> List.iter (fun v -> cyc.(v) <- true) vs) (sccs_of succ);
  cyc

let on_cycle g = on_cycle_of g.succ

(* A fixed point over numbered nodes, evaluated as a global one would be: in rounds, each in
   increasing order, until a round changes nothing. Only the nodes marked dirty are evaluated
   again: an evaluation whose inputs have not changed since the last one gives what that gave,
   so the results (and the order they are found in) are those of evaluating every node on
   every round. The analysis marks the readers of what an evaluation changed: one after the
   node being evaluated is evaluated in this round, one at or before it in the next. *)
module Worklist = struct
  (* [cur] and [next]: the nodes to do in this round, and in the next, by their numbers *)
  type t = { mutable cur : Bytes.t; mutable next : Bytes.t; mutable some_next : bool; mutable at : int; mutable again : bool }

  (* [only]: the nodes to begin with, where not all [n] *)
  let create ?only n =
    let next = Bytes.make n (match only with Some _ -> '0' | None -> '1') in
    List.iter (fun i -> Bytes.set next i '1') (Option.value only ~default:[]);
    { cur = Bytes.make n '0'; next; some_next = (match only with Some l -> l <> [] | None -> n > 0); at = -1; again = false }

  let dirty w i = if i > w.at then Bytes.set w.cur i '1' else begin Bytes.set w.next i '1'; w.some_next <- true end

  (* Another round, though no node is dirty: for what [round] evaluates itself. *)
  let again w = w.again <- true

  (* [round ()] runs at the start of each round, before its nodes (it may mark them); then
     [eval i] for each dirty node, in increasing order. *)
  let run w ~(round : unit -> unit) ~(eval : int -> unit) =
    let n = Bytes.length w.cur in
    while w.some_next || w.again do
      (* (nothing of the round before is left in [cur]) *)
      let done_ = w.cur in
      w.cur <- w.next;
      w.next <- done_;
      w.some_next <- false;
      w.again <- false;
      w.at <- -1;
      round ();
      for i = 0 to n - 1 do
        if Bytes.get w.cur i = '1' then begin
          Bytes.set w.cur i '0';
          w.at <- i;
          eval i
        end
      done;
      w.at <- n
    done
end

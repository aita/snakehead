(* SPDX-License-Identifier: MIT *)
(* Callgraph (compiler/ocaml/src/semantic/callgraph.ml) on small graphs given by their edges: Tarjan's
   components in callee-first order, the nodes on a cycle, a deep chain (no recursion in the
   walk), and the worklist giving what rounds over every node give. *)

open Semantic

let failures = ref 0

let check name cond =
  if not cond then begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let graph edges n = Array.init n (fun i -> Array.of_list (List.sort_uniq compare (List.assoc_opt i edges |> Option.value ~default:[])))

(* each component sorted, in the order found *)
let comps succ = List.map (List.sort compare) (Callgraph.sccs_of succ)

(* the position of the component holding [v] *)
let comp_pos cs v =
  let rec go i = function c :: rest -> if List.mem v c then i else go (i + 1) rest | [] -> -1 in
  go 0 cs

let () =
  (* 0 -> 1 -> 2 -> 1 (a mutual cycle), 3 -> 3 (self), 4 -> 0, 5 alone *)
  let g = graph [ (0, [ 1 ]); (1, [ 2 ]); (2, [ 1 ]); (3, [ 3 ]); (4, [ 0; 3 ]) ] 6 in
  let cs = comps g in
  check "components" (List.sort compare cs = [ [ 0 ]; [ 1; 2 ]; [ 3 ]; [ 4 ]; [ 5 ] ]);
  (* callees first: a component comes after every component it has an edge to *)
  Array.iteri (fun v ws -> Array.iter (fun w ->
      check (Printf.sprintf "order %d -> %d" v w) (comp_pos cs w <= comp_pos cs v)) ws) g;
  let cyc = Callgraph.on_cycle_of g in
  check "on cycle" (Array.to_list cyc = [ false; true; true; true; false; false ])

let () =
  (* a cycle through several components' worth of nodes: 0 -> 1 -> ... -> 9 -> 0, and 10 -> 5 *)
  let g = graph ((10, [ 5 ]) :: List.init 10 (fun i -> (i, [ (i + 1) mod 10 ]))) 11 in
  let cs = comps g in
  check "big cycle" (List.length cs = 2 && List.mem (List.init 10 Fun.id) cs);
  let cyc = Callgraph.on_cycle_of g in
  check "big cycle flags" (Array.for_all Fun.id (Array.sub cyc 0 10) && not cyc.(10))

let () =
  (* a chain far deeper than a recursive walk's stack would like *)
  let n = 1_000_000 in
  let g = Array.init n (fun i -> if i + 1 < n then [| i + 1 |] else [||]) in
  let cs = Callgraph.sccs_of g in
  check "deep chain" (List.length cs = n && List.hd cs = [ n - 1 ]);
  check "deep chain acyclic" (not (Array.exists Fun.id (Callgraph.on_cycle_of g)))

(* The worklist against rounds over every node, on a fixed point whose result depends on the
   order of evaluation: each node holds a list, made of its own items then its callees' lists
   in order (a union keeping the first occurrence), replaced only when its length changes, as
   Effects replaces a raise set. *)
let union a b = List.fold_left (fun acc c -> if List.mem c acc then acc else acc @ [ c ]) a b

let eval_node g own vals i = List.fold_left (fun acc j -> union acc vals.(j)) own.(i) (Array.to_list g.(i))

let by_rounds g own =
  let n = Array.length g in
  let vals = Array.make n [] and evals = ref 0 and changed = ref true in
  while !changed do
    changed := false;
    for i = 0 to n - 1 do
      incr evals;
      let r = eval_node g own vals i in
      if List.length r <> List.length vals.(i) then (vals.(i) <- r; changed := true)
    done
  done;
  (vals, !evals)

let by_worklist g own =
  let n = Array.length g in
  let vals = Array.make n [] and evals = ref 0 in
  let readers = Array.make n [] in
  Array.iteri (fun i ws -> Array.iter (fun j -> readers.(j) <- i :: readers.(j)) ws) g;
  let w = Callgraph.Worklist.create n in
  Callgraph.Worklist.run w ~round:ignore ~eval:(fun i ->
      incr evals;
      let r = eval_node g own vals i in
      if List.length r <> List.length vals.(i) then begin
        vals.(i) <- r;
        List.iter (Callgraph.Worklist.dirty w) readers.(i)
      end);
  (vals, !evals)

let () =
  Random.init 549;
  for t = 1 to 300 do
    let n = 1 + Random.int 12 in
    let g = Array.init n (fun _ -> Array.of_list (List.sort_uniq compare (List.init (Random.int 4) (fun _ -> Random.int n)))) in
    let own = Array.init n (fun _ -> if Random.bool () then [ Random.int 6 ] else []) in
    let a, _ = by_rounds g own and b, _ = by_worklist g own in
    check (Printf.sprintf "worklist = rounds (graph %d)" t) (a = b)
  done;
  (* a chain whose callers come first, its last node's item travelling up: rounds take a round
     per node, each evaluating every node; the worklist evaluates each node once or twice *)
  let n = 300 in
  let g = Array.init n (fun i -> if i + 1 < n then [| i + 1 |] else [||]) in
  let own = Array.init n (fun i -> if i = n - 1 then [ 7 ] else []) in
  let a, ra = by_rounds g own and b, rb = by_worklist g own in
  check "chain: same lists" (a = b);
  check (Printf.sprintf "chain: %d evaluations, not %d" rb ra) (rb < 3 * n && ra > n * n / 2)

let () =
  if !failures > 0 then (Printf.printf "%d failure(s)\n" !failures; exit 1)
  else print_endline "callgraph: ok"

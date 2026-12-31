(* SPDX-License-Identifier: MIT *)
(* A large program's C++ is made by several processes (Build.generate): once the analyses are done, what each module's
   lowering and printing reads no longer changes, and neither leaves anything that another module's reads. So this process
   forks workers, each with the whole program in its memory and some of the modules to do. A worker says what the others
   must know of its modules (the first message), is told what all said, and sends what it made (the second).

   Not where there is no fork (Windows), and nothing depends on it: whatever goes wrong in a worker, an error in the program
   that the lowering finds too, ends in [Failed], and the caller does the work itself. *)

exception Failed

type t =
  | Alone
  | Parent of { pids : int list; from_ : in_channel list; to_ : out_channel list }
  | Worker of { mine : int -> bool; from_parent : in_channel; to_parent : out_channel }

(* This process is one: nothing that goes wrong in it may be taken for the parent's *)
let in_worker = ref false

(* From how many bytes of source it pays (the tests lower it) *)
let from = Option.value (Option.bind (Sys.getenv_opt "SNAKEHEAD_WORKERS_FROM") int_of_string_opt) ~default:1_000_000

(* [weights]: of each module, how long it is likely to take. The heaviest go first, each to the worker with the least. *)
let share ~count weights =
  let load = Array.make count 0 and owner = Array.make (Array.length weights) 0 in
  let order = List.stable_sort (fun a b -> Int.compare weights.(b) weights.(a)) (List.init (Array.length weights) Fun.id) in
  List.iter (fun i ->
      let least = ref 0 in
      Array.iteri (fun k l -> if l < load.(!least) then least := k) load;
      owner.(i) <- !least;
      load.(!least) <- load.(!least) + weights.(i)) order;
  owner

(* How many the memory has room for. A worker collects nothing (below), and comes to three quarters of what this process had when
   it was forked: 2 GB each for a program of 140 MB of C++, on whose machine of 16 GB four of them left 3. So all of
   them together may take six tenths of what is free. Where the system does not say (it is Linux that does), any number. *)
let room () =
  let said file name =
    match In_channel.with_open_bin file In_channel.input_all with
    | exception Sys_error _ -> None
    | text -> List.find_map (fun l ->
        if not (String.starts_with ~prefix:name l) then None
        else List.find_map int_of_string_opt (String.split_on_char ' ' (String.map (fun c -> if c = '\t' then ' ' else c) l)))
        (String.split_on_char '\n' text) in
  match said "/proc/meminfo" "MemAvailable:", said "/proc/self/status" "VmRSS:" with
  | Some free, Some mine when mine > 0 -> free * 6 / 10 / (mine * 3 / 4 + 1)
  | _ -> max_int

(* [weights] as above; [alone]: no workers, whatever there is to do *)
let start ~alone ~count (weights : int array) =
  let count = if alone then 1 else min (min count (Array.length weights)) (room ()) in
  if Sys.win32 || count < 2 || Array.fold_left ( + ) 0 weights < from then Alone
  else begin
    let owner = share ~count weights in
    flush_all ();
    let rec go k pids from_ to_ =
      if k = count then Parent { pids; from_ = List.rev from_; to_ = List.rev to_ }
      else begin
        let up_r, up_w = Unix.pipe ~cloexec:true () and down_r, down_w = Unix.pipe ~cloexec:true () in
        match Unix.fork () with
        | 0 ->
          in_worker := true;
          Unix.close up_r; Unix.close down_w;
          List.iter close_in_noerr from_; List.iter close_out_noerr to_;
          (* (its memory is the parent's until it is written to, as a collection would do to all of it) *)
          Gc.set { (Gc.get ()) with space_overhead = 1000 };
          Worker { mine = (fun i -> owner.(i) = k); from_parent = Unix.in_channel_of_descr down_r; to_parent = Unix.out_channel_of_descr up_w }
        | pid ->
          Unix.close up_w; Unix.close down_r;
          go (k + 1) (pid :: pids) (Unix.in_channel_of_descr up_r :: from_) (Unix.out_channel_of_descr down_w :: to_)
      end in
    (* (Failure: OCaml forks no process that has begun another domain) *)
    try go 0 [] [] [] with Failure _ | Unix.Unix_error _ -> Alone
  end

let send oc x = Marshal.to_channel oc x []; flush oc

(* The parent, once it needs its workers no more or one has failed *)
let finish = function
  | Parent { pids; from_; to_ } ->
    List.iter close_out_noerr to_;
    List.iter close_in_noerr from_;
    List.iter (fun pid -> try ignore (Unix.waitpid [] pid) with Unix.Unix_error _ -> ()) pids
  | Alone | Worker _ -> ()

(* What every worker sent; [Failed] where one did not *)
let gather t : (int * 'b) list = match t with
  | Parent { from_; _ } ->
    (try List.concat_map (fun ic -> (Marshal.from_channel ic : (int * 'b) list)) from_
     with End_of_file | Failure _ | Sys_error _ -> finish t; raise Failed)
  | Alone | Worker _ -> invalid_arg "Workers.gather"

(* [x i] of each of [n] modules: each worker sends that of its own, and all come back to each; the parent passes them on *)
let in_order all = List.map snd (List.sort (fun (a, _) (b, _) -> Int.compare a b) all)
let exchange t (n : int) (x : int -> 'b) : 'b list = match t with
  | Worker { mine; from_parent; to_parent } ->
    send to_parent (List.filter_map (fun i -> if mine i then Some (i, x i) else None) (List.init n Fun.id));
    in_order (Marshal.from_channel from_parent : (int * 'b) list)
  | Parent { to_; _ } ->
    let all = gather t in
    (try List.iter (fun oc -> send oc all) to_ with Sys_error _ -> finish t; raise Failed);
    in_order all
  | Alone -> List.init n x

(* [x i] of each of [n] modules, from the workers, whose work ends here: a worker does not come back, and ends without what
   this process would do at its end. *)
let results t (n : int) (x : int -> 'b) : 'b list = match t with
  | Alone -> List.init n x
  | Worker { mine; to_parent; _ } ->
    (try send to_parent (List.filter_map (fun i -> if mine i then Some (i, x i) else None) (List.init n Fun.id)); flush_all (); Unix._exit 0
     with _ -> Unix._exit 1)
  | Parent _ ->
    let all = gather t in
    finish t;
    in_order all

(* [f], which starts workers unless it is told to be alone; and again, alone, where one of them failed *)
let or_alone f =
  try f ~alone:false with
  | _ when !in_worker -> Unix._exit 1
  | Failed -> f ~alone:true

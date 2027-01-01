(* SPDX-License-Identifier: MIT *)
(* threading's names the compiler knows (SPEC.md 5.3), and the mode of a program that imports
   threading.

   Rewritten on each module right after it is parsed, before its imports are resolved: a call
   Thread(target=f, args=(a, b)) (from threading import Thread, or threading.Thread) becomes

     Thread(target=_call2(f, a, b), _target_name="f")

   stdlib/threading.py's _call2, imported at the top of the module under a hidden name, is
   generic in the arguments' types, so that they are checked against f's parameters: typeshed
   types args= as an Iterable[Any], which would check nothing. _target_name is what CPython takes
   from the target's __name__ for the thread's default name. args= must be a tuple written at the
   call. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

(* Whether the program imports threading, set once its modules are loaded (Front.load_program):
   its units and the runtime are then built with SNAKEHEAD_THREADS, its fields are read and
   stored as atomics (T7), and what the analyses prove of an object holds only for one that no
   other thread can reach. Lifetime: one program. *)
let on = ref false

(* threads = "racy" (T2): no lock and no atomic read, for a program that synchronises its shared use
   itself. Lifetime: the process. *)
let racy = ref false

(* -X threads-always: every program built as one that imports threading, a test of the runtime
   (tests/corpus_test.py --all-threads). Lifetime: the process. *)
let always = ref false

(* Whether what is compiled is a stand-alone program, no host's part: `snakehead build` and `run` without one
   (Driver.Build). What `snakehead emit cpp` writes may go anywhere. *)
let whole = ref false

(* Whether such a program never makes a second thread (Semantic.Thread_vars.find_alone, before the lowering): its one thread needs none of T7.
   It is built as under racy, which is right for it, having nobody to race with;
   the runtime is told as well (SNAKEHEAD_THREADS_ALONE), and ends a program that starts one all the same. Lifetime: one program. *)
let alone = ref false

(* The host of such a program shares none of its objects: shares = true in [host] is not said (nor host_threads). `snakehead
   build` alone knows it. The compiler may then prove objects one thread's own (Semantic.Thread_types), and the runtime is
   told (SNAKEHEAD_HOST_KEEPS), which refuses begin_sharing(). Lifetime: one program. *)
let host_keeps = ref false

(* The host of such a program uses its objects inside entries and by Handles alone, on its main thread too: enters = true in [host]. The
   runtime is told (SNAKEHEAD_HOST_ENTERS), which may then open lists (docs/design/threads-gc.md section 17). Lifetime: one program. *)
let host_enters = ref false

(* No lock and no atomic read, by either *)
let unlocked () = !racy || !alone

(* T7's atomic operations *)
let atomic () = !on && not (unlocked ())

(* Whether fields and module variables are read and stored as atomics in the module being lowered:
   in the standard library's modules under racy too, since threading.py's classes, as CPython's, read
   a field of theirs without the lock (RLock._owner, Event._flag), and a program that synchronises
   its own use races in none of them. Lifetime: a module's lowering (Decls.lower_module). *)
let in_library = ref false
let atomic_fields () = !on && not !alone && (!in_library || not !racy)

(* Whether a store of what may refer to an object, into a field or a closure's cell, goes through the runtime
   (snakehead::store): under racy too, where the collector alone reads the field beside the program, and has to
   see what is overwritten while it marks. *)
let marked_stores () = !on && not !alone

let hidden_call n = Printf.sprintf "$thread_call%d" n
let most_args = 6

(* The local names of Thread, those of the module threading, and what the other names that
   `from m import f as g` binds are called where they are defined: of the imports in [body], those
   of the functions in it left to them. *)
let bindings (body : A.stmt list) =
  let direct = ref [] and modules = ref [] and renamed = ref [] in
  let rec walk (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some "threading", aliases, 0) ->
       List.iter (fun (a : A.alias) ->
           if a.aname = "Thread" then direct := Option.value a.asname ~default:a.aname :: !direct
           else if a.aname = "*" then direct := "Thread" :: !direct) aliases
     | A.ImportFrom (_, aliases, _) ->
       List.iter (fun (a : A.alias) -> Option.iter (fun n -> renamed := (n, a.aname) :: !renamed) a.asname) aliases
     | A.Import aliases ->
       List.iter (fun (a : A.alias) -> if a.aname = "threading" then modules := Option.value a.asname ~default:"threading" :: !modules) aliases
     | _ -> ());
    List.iter (List.iter walk) (W.blocks s) in
  List.iter walk body;
  (!direct, !modules, !renamed)

let module_ (m : A.module_) : A.module_ =
  let used = Hashtbl.create 4 in
  let rewrite_with (direct, modules, renamed) =
    let is_thread (e : A.expr) = match e.desc with
      | A.Name n -> List.mem n direct
      | A.Attribute ({ desc = A.Name md; _ }, "Thread") -> List.mem md modules
      | _ -> false in
    fun (e : A.expr) ->
      match e.desc with
      | A.Call (f, _, kws)
        when is_thread f
          && List.exists (fun (k : A.keyword) -> match k.value.desc with
              | A.Call ({ desc = A.Name n; _ }, _, _) -> String.starts_with ~prefix:"$thread_call" n
              | _ -> false) kws -> e   (* rewritten in its function's turn *)
      | A.Call (f, args, kws) when is_thread f ->
        let kw n = List.find_opt (fun (k : A.keyword) -> k.arg = Some n) kws in
        List.iter (fun (k : A.keyword) ->
            match k.arg with
            | Some "daemon" -> error k.kloc "Thread's daemon= is not supported yet: a program waits for its threads at its end"
            | Some "kwargs" -> error k.kloc "Thread's kwargs= is not supported: pass the arguments by args="
            | Some "context" -> error k.kloc "Thread's context= is not supported"
            | None -> error k.kloc "Thread's arguments are written at the call"
            | _ -> ()) kws;
        if args <> [] then
          error (List.hd args).loc "Thread's arguments are passed by keyword here: Thread(target=f, args=(...))";
        (match (kw "target", kw "args") with
         | None, None -> e
         | None, Some a -> error a.kloc "Thread's args= without a target="
         | Some { value = { desc = A.Constant A.None_; _ }; _ }, None -> e
         | Some t, a ->
           let xs = match a with
             | None -> []
             | Some { value = { desc = A.Tuple xs; _ }; _ } ->
               List.iter (fun (x : A.expr) -> match x.desc with
                   | A.Starred _ -> error x.loc "Thread's args= takes its arguments one by one"
                   | _ -> ()) xs;
               xs
             | Some k -> error k.value.loc "Thread's args= is a tuple written at the call: args=(a, b)" in
           (match a with
            | Some k when (k.kloc.line, k.kloc.col) < (t.kloc.line, t.kloc.col) ->
              error k.kloc "Thread's target= comes before args= here (they are evaluated in that order)"
            | _ -> ());
           (* the arguments are evaluated with the target: what is written between them would come
              after them *)
           let still (x : A.expr) = match x.desc with A.Constant _ | A.Name _ | A.Lambda _ -> true | _ -> false in
           (match a with
            | Some a when not (List.for_all still xs) ->
              let at (k : A.keyword) = (k.kloc.line, k.kloc.col) in
              List.iter (fun (k : A.keyword) ->
                  if at k > at t && at k < at a && not (still k.value) then
                    error k.kloc "Thread's args= comes right after target= here, and %s= after it (they are evaluated in that order)"
                      (Option.value k.arg ~default:"")) kws
            | _ -> ());
           let n = List.length xs in
           if n > most_args then error e.loc "a Thread's target takes at most %d arguments here: pass an object" most_args;
           Hashtbl.replace used n ();
           let loc = t.value.loc in
           let call = A.mk (A.Call (A.mk (A.Name (hidden_call n)) loc, t.value :: (if xs = [] then [ A.mk (A.Constant (A.Bool false)) loc ] else xs), [])) loc in
           (* (_call0 takes a value it drops: a generic function, whose target the checker takes
              whatever it returns) *)
           let name = match t.value.desc with
             | A.Name n -> Option.value (List.assoc_opt n renamed) ~default:n
             | A.Attribute (_, n) -> n
             | A.Lambda _ -> "<lambda>"
             | _ -> "" in
           let kws = List.filter_map (fun (k : A.keyword) ->
               match k.arg with
               | Some "target" -> Some { k with value = call }
               | Some "args" -> None
               | _ -> Some k) kws in
           let kws = if name = "" then kws
             else kws @ [ { A.arg = Some "_target_name"; value = A.mk (A.Constant (A.Str name)) loc; kloc = t.kloc } ] in
           { e with desc = A.Call (f, args, kws) })
      | _ -> e in
  let some (direct, modules, _) = direct <> [] || modules <> [] in
  (* each function's own imports in it, then the module's in all of it (its classes' bodies too) *)
  let own_names = bindings m.body in
  let rec inner ((_, _, renamed) as outer) (s : A.stmt) : A.stmt =
    match s.s with
    | A.FunctionDef f ->
      let direct, modules, own = bindings f.body in
      let names = (direct, modules, own @ renamed) in
      let body = List.map (inner names) f.body in
      let body = if some names then List.map (Ctxmgr.map_stmt (rewrite_with names)) body else body in
      { s with s = A.FunctionDef { f with body } }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (inner outer) c.cbody } }
    | _ -> W.map_blocks (List.map (inner outer)) s in
  let body = List.map (inner own_names) m.body in
  let body = if some own_names then List.map (Ctxmgr.map_stmt (rewrite_with own_names)) body else body in
  if Hashtbl.length used = 0 then m
  else begin
    let at = match body with s :: _ -> { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
    let imports =
      Hashtbl.fold (fun n () acc -> n :: acc) used [] |> List.sort compare
      |> List.map (fun n ->
          { A.s = A.ImportFrom (Some "threading", [ { A.aname = Printf.sprintf "_call%d" n; asname = Some (hidden_call n); alias_loc = at } ], 0); sloc = at }) in
    let body = match body with
      | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: imports @ rest
      | _ -> imports @ body in
    { A.body }
  end

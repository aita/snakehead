(* SPDX-License-Identifier: MIT *)
(* All that the compiler holds, in every table of every module, once a program is loaded and before it is checked:

     program_state PROGRAM [--store ROOT] [--show OFFSET/FIELD ...]
     program_state --make ROOT MODULE   the files of this standard module and those it imports, into ROOT, for --store

   A line for each value at the top of a module of the compiler: OFFSET/FIELD DIGEST, where OFFSET is the module's place in the
   executable (tests/library_store_test.py finds its name in the symbols). Two runs that hold the same print the same: so what a load
   that takes a standard module from the store (Semantic.Library_store) leaves otherwise than one that makes it is found, whichever
   table it is in, and nobody has to keep a list of the tables. --show prints the values themselves.

   A Hashtbl counts as a set of its bindings, a closure as nothing. *)

external globals : unit -> Obj.t list = "snk_state_globals"
external address : Obj.t -> int = "snk_state_address"
external offset : Obj.t -> int = "snk_state_offset"

let mix h x = ((h * 1000003) lxor x) land max_int

let is_table v =
  Obj.tag v = 0 && Obj.size v = 4 && Obj.is_int (Obj.field v 0) && Obj.is_block (Obj.field v 1) && Obj.is_int (Obj.field v 2) && Obj.is_int (Obj.field v 3)
  && (let d = Obj.field v 1 in
      Obj.tag d = 0 && Obj.size d land (Obj.size d - 1) = 0
      && (let ok = ref true in
          for i = 0 to Obj.size d - 1 do
            let b = Obj.field d i in
            if not (if Obj.is_int b then Obj.obj b = 0 else Obj.tag b = 0 && Obj.size b = 3) then ok := false
          done; !ok))

let bindings v =
  let d = Obj.field v 1 and out = ref [] in
  for i = 0 to Obj.size d - 1 do
    let b = ref (Obj.field d i) in
    while Obj.is_block !b do
      out := (Obj.field !b 0, Obj.field !b 1) :: !out;
      b := Obj.field !b 2
    done
  done; !out

(* (the bytes of a Buffer past its length are whatever was in the memory) *)
let is_buffer v =
  Obj.tag v = 0 && Obj.size v = 3 && Obj.is_int (Obj.field v 1) && Obj.is_block (Obj.field v 2) && Obj.tag (Obj.field v 2) = Obj.string_tag
  && (let i = Obj.field v 0 in
      Obj.is_block i && Obj.tag i = 0 && Obj.size i = 2 && Obj.is_block (Obj.field i 0) && Obj.tag (Obj.field i 0) = Obj.string_tag && Obj.is_int (Obj.field i 1)
      && (Obj.obj (Obj.field i 1) : int) = String.length (Obj.obj (Obj.field i 0) : string))

let digests : (int, int) Hashtbl.t = Hashtbl.create 100_000

let rec digest v =
  if Obj.is_int v then mix 7 (Obj.obj v : int)
  else
    let t = Obj.tag v in
    if t = Obj.string_tag then Hashtbl.hash (Digest.string (Obj.obj v : string))
    else if t = Obj.double_tag then Hashtbl.hash (Int64.bits_of_float (Obj.obj v : float))
    else if t = Obj.closure_tag || t = Obj.infix_tag then 11
    else if t >= Obj.no_scan_tag then (try Hashtbl.hash (Marshal.to_string v []) with Invalid_argument _ -> 19)   (* (a channel) *)
    else begin
      let a = address v in
      match Hashtbl.find_opt digests a with
      | Some h -> h
      | None ->
        Hashtbl.replace digests a 13;   (* (met again below itself) *)
        let h =
          if is_buffer v then Hashtbl.hash (Digest.string (Buffer.contents (Obj.obj v : Buffer.t)))
          else if is_table v then List.fold_left (fun h (k, x) -> (h + mix (digest k) (digest x)) land max_int) 17 (bindings v)
          else begin
            let h = ref (mix t (Obj.size v)) in
            for i = 0 to Obj.size v - 1 do h := mix !h (digest (Obj.field v i)) done;
            !h
          end in
        Hashtbl.replace digests a h; h
    end

let rec show depth b v =
  let p fmt = Printf.bprintf b fmt in
  if Obj.is_int v then p "%d" (Obj.obj v : int)
  else
    let t = Obj.tag v in
    if t = Obj.string_tag then p "%S" (let s : string = Obj.obj v in if String.length s > 200 then String.sub s 0 200 else s)
    else if t = Obj.double_tag then p "%h" (Obj.obj v : float)
    else if t >= Obj.no_scan_tag || t = Obj.closure_tag || t = Obj.infix_tag then p "<%d>" t
    else if depth = 0 then p "#%x" (digest v)
    else if is_table v then
      List.iter (p "\n%s") (List.sort compare (List.map (fun (k, x) ->
          let b = Buffer.create 100 in show depth b k; Buffer.add_string b " -> "; show (depth - 1) b x; Buffer.contents b) (bindings v)))
    else begin
      p "(%d" t;
      for i = 0 to Obj.size v - 1 do p " "; show (depth - 1) b (Obj.field v i) done;
      p ")"
    end

(* What may differ: what is remembered of the files as they were parsed, and of where they are; the numbers and the files of the store; and what a pass leaves of the module
   that it was run on last, which nobody reads before the pass runs again. A table that is not here and differs is a fault: a module's loading told
   something that Library_store.tables does not keep. *)
let may_differ = Semantic.[
    Obj.repr Front_units.parsed_files; Obj.repr Front_units.read_trees; Obj.repr Front_find.found_in; Obj.repr Syntax.Ast_walk.var_cache; Obj.repr H1.Walk.var_cache;
    Obj.repr Front_units.kept_units; Obj.repr Front_units.versions; Obj.repr Front_units.version_of; Obj.repr Front_units.version_at; Obj.repr Front_units.stamp_of;
    Obj.repr Driver.Library_bytes.known; Obj.repr Library_store.listing; Obj.repr Library_store.roots; Obj.repr Library_store.current; Obj.repr Library_store.wish; Obj.repr Library_store.verified;
    Obj.repr Front_units.unordered_last; Obj.repr Dynamic.path; Obj.repr Dynamic.module_binds; Obj.repr Dynamic.speaks_of_bytes; Obj.repr Dynamic.told_of;
    Obj.repr Dynamic.needs_field; Obj.repr Typed_loops.whole; Obj.repr Typed_loops.room; Obj.repr Syntax.Local_classes.marks;
    (* (the first two statements that store a name: how many there are is all that is asked) *)
    Obj.repr Dynamic.store_places ]

let print shown =
  Gc.full_major ();   (* (now nothing that is held moves: an address stands for the block) *)
  List.iter (fun g ->
      if Obj.tag g = 0 then
        for i = 0 to Obj.size g - 1 do
          let name = Printf.sprintf "%d/%d" (offset g) i in
          if List.memq (Obj.field g i) may_differ then () else if shown = [] then Printf.printf "%s %x\n" name (digest (Obj.field g i))
          else if List.mem name shown then begin
            let b = Buffer.create 1000 in
            show 7 b (Obj.field g i);
            Printf.printf "== %s\n%s\n" name (Buffer.contents b)
          end
        done) (globals ())

let () =
  let module Store = Semantic.Library_store in
  Store.compiler := "a test's";
  Driver.Library_bytes.on ();
  match Array.to_list Sys.argv with
  | [ _; "--make"; root; name ] -> Driver.Library_units.write (Store.options ~files:true) root name
  | _ :: program :: rest ->
    let rest = match rest with "--store" :: root :: rest -> Store.roots := [ root ]; rest | _ -> rest in
    let shown = List.filter (fun a -> a <> "--show") rest in
    Semantic.Front.on_loaded := (fun () -> print shown; exit 0);
    (match Semantic.Front.load_program program with
     | _ -> prerr_endline "the program was not loaded"; exit 1
     | exception Syntax.Diag.Error (l, m) -> Printf.eprintf "%s:%d: %s\n" !Syntax.Diag.file l.line m; exit 1)
  | _ -> prerr_endline "usage: program_state PROGRAM [--show OFFSET/FIELD ...]"; exit 2

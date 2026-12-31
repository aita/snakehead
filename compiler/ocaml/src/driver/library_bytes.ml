(* SPDX-License-Identifier: MIT *)
(* The files of the standard modules (Semantic.Library_store) as bytes, and what their loading told: values of every type, by
   Marshal and Obj. Apart from the rest because python_of_ocaml has neither: in the compiler translated to Python there are no such files, and
   each standard module is loaded with each program. *)
open Semantic
open Library_store
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* -- what a module's loading tells --------------------------------------------------------------------------- *)

(* Whose entries of a table are the module's: by its file, by its C++ name, or by the names that its tree has *)
type who = { file : string; cname : string; names : (string, unit) Hashtbl.t }
type table = Table : { table : ('k, 'v) Hashtbl.t; mine : who -> 'k -> bool } -> table

(* The tables that a load fills as it rewrites a module, and that no pass fills again from the tree that it left. Those that Front.take_kept
   fills are not here, nor what only the pass that is running reads. One that is missing is found by tests/library_store_test.py, which compares all that the compiler holds. *)
let tables =
  let by_file w (f, _) = f = w.file and by_module w (m, _) = m = w.cname and by_file3 w (f, _, _) = f = w.file and by_name w n = Hashtbl.mem w.names n in
  Syntax.[ Table { table = Diag.ignores; mine = (fun w f -> f = w.file) };
           Table { table = Diag.own; mine = (fun w f -> f = w.file) };
           Table { table = Options.modules; mine = (fun w f -> f = w.file) };
           Table { table = Diag.shown_names; mine = by_name };
           Table { table = Class_consts.constant_of; mine = by_name };
           Table { table = Overloads.of_methods; mine = by_module };
           Table { table = Overloads.none_params; mine = by_file };
           Table { table = Read_params.of_def; mine = by_module };
           Table { table = Exit_args.unhinted; mine = by_file };
           Table { table = Ctxmgr.generated; mine = by_file };
           Table { table = Ctxmgr.passes_on; mine = by_file };
           Table { table = Ctxmgr.source_names; mine = by_file3 };
           Table { table = Made.alone; mine = by_name };
           Table { table = Dynamic.attr_places; mine = by_file3 };
           Table { table = Dynamic.attr_values; mine = by_file3 };
           Table { table = Typed_loops.made; mine = by_file3 } ]

let names_of (m : A.module_) =
  let t = Hashtbl.create 256 in
  let add n = Hashtbl.replace t n () in
  let expr (e : A.expr) = (match e.desc with
      | A.Name n | A.Attribute (_, n) -> add n
      | A.Call (_, _, ks) -> List.iter (fun (k : A.keyword) -> Option.iter add k.arg) ks
      | _ -> ()); e in
  let arguments (a : A.arguments) =
    List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let rec stmt (s : A.stmt) =
    ignore (Syntax.Ctxmgr.map_stmt expr s);
    match s.s with
    | A.FunctionDef f -> add f.fname; arguments f.fargs; List.iter stmt f.body
    | A.ClassDef c -> add c.cname; List.iter stmt c.cbody
    | A.Import l | A.ImportFrom (_, l, _) -> List.iter (fun (a : A.alias) -> add a.aname; Option.iter add a.asname) l
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body;
  t

let has_walrus (m : A.module_) =
  let found = ref false in
  List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.NamedExpr _ -> found := true | _ -> ()); e) s)) m.body;
  !found

let told ~file ~cname ~unordered (trees : A.module_ list) : told =
  let names = Hashtbl.create 256 in
  List.iter (fun t -> Hashtbl.iter (Hashtbl.replace names) (names_of t)) trees;
  let who = { file; cname; names } in
  { entries = List.map (fun (Table t) -> Hashtbl.fold (fun k v l -> if t.mine who k then (Obj.repr k, Obj.repr v) :: l else l) t.table []) tables;
    unordered;
    walrus = List.exists has_walrus trees }

(* Whether what a module tells now is what its file has ([first]: and no more) *)
let same_told ~first (now : told) (kept : told) =
  now.unordered = kept.unordered && now.walrus = kept.walrus
  && List.for_all2 (fun now kept -> List.for_all (fun e -> List.exists (fun x -> compare x e = 0) now) kept
                                    && (not first || List.compare_lengths now kept = 0)) now.entries kept.entries

let tell (t : told) =
  List.iter2 (fun (Table t) entries -> List.iter (fun (k, v) -> Hashtbl.replace t.table (Obj.obj k) (Obj.obj v)) entries) tables t.entries;
  List.iter (fun (n, xs) -> Dynamic.not_in_order n xs) t.unordered;
  if t.walrus then W.any_walrus := true

(* -- the files ------------------------------------------------------------------------------------------------ *)

(* [v], a value of its own, with the paths in stdlib/ [from] as those of [dir], in it. (A file beside the compiler was made where Snakehead was
   packaged.) *)
let moved ~from ~dir (v : 'a) : 'a =
  let n = String.length from in
  let rec go o =
    if Obj.is_block o && Obj.tag o < Obj.no_scan_tag then
      for i = 0 to Obj.size o - 1 do
        let x = Obj.field o i in
        if Obj.is_block x && Obj.tag x = Obj.string_tag then begin
          let s : string = Obj.obj x in
          if String.starts_with ~prefix:from s then Obj.set_field o i (Obj.repr (dir ^ String.sub s n (String.length s - n)))
        end
        else go x
      done in
  go (Obj.repr v); v

(* A copy of [v] whose paths in stdlib/ do not say where that is *)
let anywhere (v : 'a) : 'a =
  moved ~from:(Option.value (Lazy.force Stdmods.dir) ~default:"") ~dir:"<stdlib>" (Marshal.from_string (Marshal.to_string v [ Marshal.No_sharing ]) 0)

(* What stands for a value of any type *)
let digest_of v = Digest.to_hex (Digest.string (Marshal.to_string v [ Marshal.No_sharing ]))

(* (a digest of the rest comes first) *)
let write ~path (f : ('k, 'b) file) =
  let body = Marshal.to_string f [] in
  let tmp = Printf.sprintf "%s.%d.new" path (Unix.getpid ()) in
  Out_channel.with_open_bin tmp (fun oc -> output_string oc (Digest.string body); output_string oc body);
  Sys.rename tmp path

let read path : ('k, 'b) file option =
  match In_channel.with_open_bin path In_channel.input_all with
  | exception Sys_error _ -> None
  | s ->
    if String.length s > 16 && String.sub s 0 16 = Digest.substring s 16 (String.length s - 16) then Some (Marshal.from_string s 16) else None

(* ... but where one of the same source is there: another process may have made it, the same *)
let put ~path f =
  match read path with
  | Some (there : _ file) when there.source = f.source -> ()
  | _ -> write ~path f

(* The files read, and those looked for in vain, by their name in the directory: a program may be loaded several times. Lifetime: the process *)
let known : (string * string, Obj.t option) Hashtbl.t = Hashtbl.create 16

(* The file of the standard module [pyname], read or made; None: there is none. [parts]: what of a variant has paths *)
let find ~(parts : 'k -> Obj.t list) ~pyname ~cname ~source_path : ('k, 'b) file option =
  match !current with
  | None -> None
  | Some (o, name) ->
    let name = Lazy.force name in
    let key = (name, cname) in
    match Hashtbl.find_opt known key with
    | Some f -> Option.map Obj.obj f
    | None ->
      let source = Digest.string (Syntax.Seen.read_file source_path) in
      let look () = List.find_map (fun r -> match read (path_in r name cname) with Some f when f.source = source -> !used (Filename.concat r name); Some f | _ -> None) !roots in
      let f = match look () with
        | Some f -> Some f
        | None -> if !make o pyname then look () else None in
      let dir = Option.value (Lazy.force Stdmods.dir) ~default:"" in
      Option.iter (fun f -> if f.dir <> dir then List.iter (fun v -> List.iter (fun p -> ignore (moved ~from:f.dir ~dir p)) (parts v)) f.variants) f;
      Hashtbl.replace known key (Option.map Obj.repr f);
      f

let on () =
  reads := true;
  Front.file_of := (fun u ->
      find ~parts:(fun (s : Front.stored) -> [ Obj.repr s.unit_.key; Obj.repr s.said ]) ~pyname:u.pyname ~cname:u.cname ~source_path:u.path);
  Front.stamp := (fun source key on -> digest_of (source, anywhere key, on));
  Front.said := (fun ~file ~cname ~unordered trees -> told ~file ~cname ~unordered trees);
  Front.say := tell;
  Front.same_said := same_told

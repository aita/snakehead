(* SPDX-License-Identifier: MIT *)
(* What the whole-program analyses find on a program's HIR (its document, docs/design/hir-json.md), as text:
   compiler/python/print_analyses.py writes the same with their ports, and tests/analyses_test.py compares.

     analyses LIST              lines "DOCUMENT OUTPUT": the fields that may be unset, the levels, the small functions,
                                what escapes
     analyses --instances LIST  only whether the generic functions' instances have an end, and what they are given as keys
     analyses --rejected LIST   lines "SOURCE DOCUMENT": the HIR of the programs that the analyses reject
     analyses --restrictions LIST  what the lowering cannot write of each definition, and the C++ names of a generator's locals;
                                the warnings of differences from CPython; what hashing each dataclass asks
     analyses --claims LIST     what may allocate, where a collection or a thread's stop may be, and what each function's
                                claims @noalloc and @noraise would say
     analyses --names LIST      lines "NAMES OUTPUT": the C++ names of the names in a file *)

open Hir
module U = Semantic.Unset
module E = Semantic.Escape
module L = Semantic.Levels
module C = Semantic.Cpp_shape

let read path = In_channel.with_open_bin path In_channel.input_all
let write path s = Out_channel.with_open_bin path (fun oc -> output_string oc s)
let lines s = List.filter (fun l -> l <> "") (String.split_on_char '\n' s)
let flag b = if b then "1" else "0"
let named (c : cls) = c.cmod ^ "." ^ c.cname
let number = function None -> "-" | Some i -> string_of_int i

let unset out (p : program) =
  let line fmt = Printf.bprintf out fmt in
  let own = List.filter (fun (c : cls) -> not c.cbuiltin && c.chost = None && c.origin = None) (program_classes p) in
  List.iter (fun (c : cls) ->
      let say what xs = if xs <> [] then line "  %s: %s\n" what (String.concat " " xs) in
      line "class %s: complete %s table %s closed %s sees %s root %s cap %d size %d\n" (named c) (flag (U.complete c)) (flag (U.has_table c)) (flag (U.closed c))
        (flag (U.construction_sees_self c)) (match U.order_root c with None -> "-" | Some k -> named k) (U.order_cap c) (U.layout_size c);
      say "maybe unset" c.maybe_unset;
      say "late" (U.late_fields c);
      say "made" (U.init_order c);
      say "above" (List.map string_of_int (U.above_root_order c));
      say "vars" (U.vars_order c);
      List.iter (fun (k : cls) -> List.iter (fun (f : field) ->
          let n = f.fname in
          line "  .%s %s %s only %s default %s\n" n (number (U.layout_index c n)) (number (U.order_index c n)) (flag (U.class_attribute_only c n))
            (flag (class_default_of c n <> None))) k.fields) (U.chain c)) own;
  let sorted what xs = List.iter (fun s -> line "%s %s\n" what s) (List.sort_uniq compare xs) in
  let field ((c : cls), n) = named c ^ "." ^ n in
  sorted "defaultable" (List.map field !defaultable);
  sorted "checked" (List.map field !proto_checked);
  sorted "exposed" (List.map field !bits_exposed)

(* The answers about each expression, two hexadecimal digits each, a line for each statement *)
let shapes out (body : stmt list) =
  let line fmt = Printf.bprintf out fmt in
  let rec expr codes (x : expr) =
    let bits = [ C.stable x; C.needs_pre x; C.value_needs_pre x; C.is_table x; C.has_raising_call x; C.constant_init x; C.reads_self x; C.checked_in_place x ] in
    Printf.bprintf codes " %02x" (List.fold_left (fun n b -> (2 * n) + Bool.to_int b) 0 bits);
    Option.iter (fun n -> Printf.bprintf codes "=%Ld" n) (C.literal_int x);
    Option.iter (fun f -> Printf.bprintf codes "=%h" f) (C.literal_special x);
    Option.iter (fun ((f : func), (g : expr)) ->
        let args, order = match[@warning "-4"] g.e with Call (_, xs, order) -> (List.length xs, order) | _ -> (0, []) in
        Printf.bprintf codes "=%s/%d(%s)" f.name args (String.concat "," (List.map string_of_int order))) (C.direct_gen x);
    List.iter (expr codes) (children x) in
  let rec stmt (s : stmt) =
    let codes = Buffer.create 64 in
    List.iter (expr codes) (stmt_exprs s);
    line "  %d:%d%s\n" s.sloc.line s.sloc.col (Buffer.contents codes);
    List.iter (List.iter stmt) (sub_blocks s) in
  List.iter stmt body

let places out ~generator params (body : stmt list) =
  let line fmt = Printf.bprintf out fmt in
  let ids vs = String.concat " " (List.map (fun (v : var) -> string_of_int v.vid) vs) in
  let given = C.place_params ~params body in
  let all = C.collect_vars [] body in
  line "  mentions %s\n  given %s\n" (ids all) (ids given);
  let p = C.place ~generator body ~params:given in
  let decision = function C.Init d -> ("init", d) | Before d -> ("before", d) | Header d -> ("header", d) | Param d -> ("param", d) in
  List.iter (fun (v, d) -> let k, at = decision d in line "  %d %s %d\n" v k at)
    (List.sort compare (Hashtbl.fold (fun v d acc -> (v, d) :: acc) p.decisions []));
  line "  raw %s; loops %s\n" (ids (List.filter (fun (v : var) -> v.raw) all))
    (String.concat " " (List.map string_of_int (List.sort compare (Hashtbl.fold (fun i () acc -> i :: acc) p.raw_loops []))))

let cpp out (p : program) =
  let line fmt = Printf.bprintf out fmt in
  let named (f : func) = Printf.sprintf "%s:%d" f.name f.floc_.line in
  Semantic.Field_ranges.program ~unseen:false p;
  let bounds (r : Semantic.Ranges.range) = Printf.sprintf "[%s, %s]" (Semantic.Ranges.show_bound r.lo) (Semantic.Ranges.show_bound r.hi) in
  Semantic.Field_ranges.Keys.iter (fun (m, c, f) (k : Semantic.Field_ranges.place) -> line "field %s.%s.%s: %s; %s\n" m c f (bounds k.settled) (bounds k.held))
    !Semantic.Field_ranges.proven;
  Semantic.Field_ranges.Keys.iter (fun (m, c, f) r -> line "counter %s.%s.%s: %s\n" m c f (bounds r)) !Semantic.Field_ranges.counters;
  Semantic.Field_ranges.Keys.iter (fun ((m, f, n) as k) r ->
      line "param %s.%s(%s): %s%s\n" m (Semantic.Field_ranges.written_name f) n (bounds r) (if Semantic.Field_ranges.Named.mem k !Semantic.Field_ranges.stepped then " stepped" else ""))
    !Semantic.Field_ranges.params;
  Semantic.Settled.during @@ fun () ->
  List.iter (fun (f : func) ->
      line "body of %s: suspends %s closes %s\n" (func_key f) (flag (C.has_yield f.body)) (flag (C.gen_closes f));
      shapes out f.body) (program_funcs p);
  List.iter (fun (m : meth) ->
      line "body of %s: anys %s three %s\n" (meth_key m) (flag (C.exit_takes_anys m)) (flag (C.exit_takes_three m));
      shapes out m.mbody) (program_meths p);
  List.iter (fun (f : func) -> line "locals of %s\n" (func_key f); places out ~generator:(f.generator <> None) f.fsig.params f.body) (program_funcs p);
  List.iter (fun (m : meth) -> line "locals of %s\n" (meth_key m); places out ~generator:false m.msig.params m.mbody) (program_meths p);
  List.iter (fun (m : module_) ->
      let gens = List.filter_map (function IFunc f when f.generator <> None -> Some f | IFunc _ | IClass _ | IConst _ | IEnum _ -> None) m.items in
      let order = match C.order_generators gens with Ok fs -> fs | Error f -> [ f ] in
      line "generators of %s: %s; deferred %s\n" m.mod_name (String.concat " " (List.map named order))
        (String.concat " " (List.map named (C.deferred_generators order)));
      line "classes of %s: %s\n" m.mod_name
        (match C.order_classes (List.filter_map (function IClass c -> Some c | IFunc _ | IConst _ | IEnum _ -> None) m.items) with
         | Ok cs -> String.concat " " (List.map (fun (c : cls) -> c.cname) cs)
         | Error c -> "a cycle at " ^ c.cname)) p.modules

let level = function Pure -> "pure" | Ordered -> "ordered" | Heap -> "heap"

let analyses (p : program) =
  let out = Buffer.create 4096 in
  let line fmt = Printf.bprintf out fmt in
  unset out p;
  List.iter (fun (k, l) -> line "level %s %s\n" k (level l))
    (List.sort compare (Hashtbl.fold (fun k l acc -> (k, l) :: acc) L.func_levels []));
  let size key n = line "small %s %s\n" key (number n) in
  List.iter (fun f -> size (func_key f) (Semantic.Small.func_size f)) (program_funcs p);
  List.iter (fun m -> size (meth_key m) (Semantic.Small.meth_size m)) (program_meths p);
  List.iter (fun (k, a) -> line "keeps %s %s\n" k (String.concat "" (List.map flag (Array.to_list a))))
    (List.sort compare (Hashtbl.fold (fun k a acc -> (k, a) :: acc) E.summaries []));
  List.iter (fun (m, (l : loc), c, where) -> line "object %s %d:%d %s %s\n" m l.line l.col c where) (List.rev !E.reports);
  List.iter (fun s -> line "frame %d\n" s) (List.sort compare (Hashtbl.fold (fun s () acc -> s :: acc) E.frame_sites []));
  cpp out p;
  Buffer.contents out

let said fine check p =
  match check p with
  | () -> fine
  | exception Syntax.Diag.Error (l, msg) -> Printf.sprintf "%s:%d:%d %s" (Filename.basename !Syntax.Diag.file) l.line l.col msg

let marked what has (p : program) =
  Printf.sprintf "%s: %s" what (String.concat " " (List.filter_map (fun c -> if has c then Some (named c) else None) (program_classes p)))

let unmarked (p : program) =
  List.iter (fun (c : cls) -> List.iter (fun (k : cls) -> k.hashed <- false; k.compared <- false; k.printed <- false) (c :: Option.to_list c.origin))
    (program_classes p @ !all_classes)

let instances (p : program) =
  let ends = said "an end" Semantic.Instances.check p in
  unmarked p;
  let keys = said "fine" Semantic.Passes.hashed_type_args p in
  Printf.sprintf "%s\nkeys %s\n%s\n" ends keys (marked "hashed" (fun c -> c.hashed) p)

(* What hashing each dataclass by its fields asks of it and marks *)
let hashed out (p : program) =
  List.iter (fun (c : cls) -> if c.dhash then begin
      unmarked p;
      c.hashed <- true;
      let says = said "fine" Semantic.Passes.check_hashed p in
      Printf.bprintf out "%s, %s, %s, %s: %s\n" (named c) (marked "hashed" (fun c -> c.hashed) p) (marked "compared" (fun c -> c.compared) p)
        (marked "printed" (fun c -> c.printed) p) says
    end) (program_classes p)

let warnings out (p : program) =
  Syntax.Diag.reset_warnings ();
  Semantic.Passes.cpython_diffs p;
  List.iter (fun (w : Syntax.Diag.warning) ->
      Printf.bprintf out "warning %s:%d:%d [%s] %s; %s: fine\n" (Filename.basename w.wfile) w.wloc.line w.wloc.col (Option.value w.once ~default:"") w.what w.hint)
    (Syntax.Diag.given ~default:"")

(* The HIR as it was where the error came: some of the analyses have marked it *)
let rejected source out =
  Semantic.Passes.given := None;
  match Semantic.Front.load_program ~project:(Semantic.Project.load source) source with
  | _ -> ()
  | exception Syntax.Diag.Error _ ->
    Option.iter (fun p -> enter_mod p.root.mod_name; write out (Hirjson.Write.to_string ~source p)) !Semantic.Passes.given

(* The reads of dynamic code's variables that may come before an assignment, which the raise sets count. (A typed module's is
   an error, which a document whose statements are moved is not asked about.) *)
let unbound_reads (p : program) =
  (* (what it found of the documents before, by ids that another document of the program has too) *)
  let module D = Semantic.Defassign in
  Hashtbl.reset D.maybe_unbound;
  List.iter Hashtbl.reset [ D.unset_reads ];
  List.iter Hashtbl.reset [ D.maybe_free; D.unbound_first; D.closed ];
  List.iter Hashtbl.reset [ D.unbound_by; D.unbound_globals ];
  Semantic.Passes.definite_assignment ~again:true { p with modules = List.filter (fun (m : module_) -> Hashtbl.mem Semantic.Types.dynamic_mods m.mod_name) p.modules }

let restrictions (p : program) =
  let module R = Semantic.Restrictions in
  let out = Buffer.create 4096 in
  let ask what name f x =
    let said = match f x with () -> "fine" | exception Syntax.Diag.Error (l, m) -> Printf.sprintf "%d:%d %s" l.line l.col m in
    Printf.bprintf out "%s %s: %s\n" what name said in
  List.iter (fun (f : func) -> f.raises <- []; f.fails <- false) (program_funcs p);
  List.iter (fun (m : meth) -> m.mraises <- []; m.mfails <- false) (program_meths p);
  Semantic.Unset.classes p;
  Semantic.Effects.raises_and_fails p;
  Semantic.Levels.compute p;
  (* (the documents have the names made unique already) *)
  List.iter (fun (f : func) -> if f.generator <> None then begin
      let vars = List.map (fun q -> q.pvar) f.fsig.params @ C.collect_vars [] f.body in
      List.iter (fun (v : var) -> v.cname_ <- Semantic.Names.cpp v.vname) vars;
      C.unique_generator_locals f;
      Printf.bprintf out "fields %s: %s: fine\n" (func_key f) (String.concat " " (List.map (fun (v : var) -> v.cname_) vars))
    end) (program_funcs p);
  let names (m : module_) = match C.order_items m.items with
    | Error _ -> ()
    | Ok ordered -> match C.cpp_name_clash ordered with
      | Some (n, loc) -> Syntax.Diag.error loc "two definitions have the C++ name %s: rename one" n
      | None -> () in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      ask "names" m.mod_name names m;
      ask "private names" m.mod_name R.private_names m;
      ask "value classes" m.mod_name R.value_classes m;
      List.iter (fun ((f : func), _) -> ask "closure" (func_key f) (R.closure ~out_of_line:false) f) (m.closures @ List.map (fun (f, _) -> (f, f)) m.method_closures);
      List.iter (function
          | IConst k -> ask "const" k.kname R.const k; ask "constant" k.kname R.constants { m with items = [ IConst k ] }
          | IClass c -> ask "class" (named c) R.cls c
          | IFunc f -> ask "function" (func_key f) R.func f
          | IEnum _ -> ()) m.items;
      ask "None" m.mod_name Semantic.Passes.none_values m) p.modules;
  warnings out p;
  hashed out p;
  Buffer.contents out

(* Of a big program not every function is claimed *)
let claimed = 60

let claims (p : program) =
  (* (the port's document has no ends of the places: no text of the source is quoted) *)
  let p = { p with modules = List.map (fun (m : module_) -> { m with source = "" }) p.modules } in
  let out = Buffer.create 4096 in
  let line fmt = Printf.bprintf out fmt in
  let funcs = program_funcs p and meths = program_meths p in
  List.iter (fun (f : func) -> f.raises <- []; f.fails <- false; f.unsafe <- None) funcs;
  List.iter (fun (m : meth) -> m.mraises <- []; m.mfails <- false; m.munsafe <- None) meths;
  let module F = Semantic.Effects in
  U.classes p;
  unbound_reads p;
  F.raises_and_fails p;
  E.run p ~is_recursive:(function `F f -> F.is_recursive_func f | `M m -> F.is_recursive_meth m) ~may_raise:(fun e -> F.expr_raises e <> []);
  line "claims: %s\n" (said "fine" F.claims_and_rules p);
  let unsafe = function None -> "-" | Some (u : unsafe) -> Printf.sprintf "%d:%d %s" u.at.line u.at.col (F.describe u) in
  let steps = Hashtbl.copy F.step_keys in
  F.find_stops funcs meths;
  let say key why = line "allocates %s: step %s stop %s %s\n" key (flag (Hashtbl.mem steps key)) (flag (Hashtbl.mem F.stopping key)) (unsafe why) in
  List.iter (fun (f : func) -> say (func_key f) f.unsafe) funcs;
  List.iter (fun (m : meth) -> say (meth_key m) m.munsafe) meths;
  let claim : loc option = Some { line = 7; col = 1; end_line = 7; end_col = 9 } in
  let some xs = let k = 1 + (List.length xs / claimed) in List.filteri (fun i _ -> i mod k = 0) xs in
  let bare_f = List.map (fun (f : func) -> { f with noraise = None }) funcs and bare_m = List.map (fun (m : meth) -> { m with mnoraise = None }) meths in
  let ask what key f = line "%s %s: %s\n" what key (said "fine" f ()) in
  List.iter (fun (f : func) ->
      let k = func_key f in
      ask "noalloc" k (fun () -> F.check_noalloc [ { f with noalloc = claim } ] []);
      ask "noraise" k (fun () -> F.check_noraise [ { f with noraise = claim } ] []);
      ask "text" k (fun () -> F.check_noraise_texts (List.map2 (fun g bare -> if g == f then { f with noraise = claim } else bare) funcs bare_f) bare_m)) (some funcs);
  List.iter (fun (m : meth) ->
      let k = meth_key m in
      ask "noalloc" k (fun () -> F.check_noalloc [] [ { m with mnoalloc = claim } ]);
      ask "noraise" k (fun () -> F.check_noraise [] [ { m with mnoraise = claim } ]);
      ask "text" k (fun () -> F.check_noraise_texts bare_f (List.map2 (fun n bare -> if n == m then { m with mnoraise = claim } else bare) meths bare_m))) (some meths);
  Buffer.contents out

(* How each name is written in C++, alone and joined to the one after it, and what it says of itself *)
let names (ns : string list) =
  let module N = Semantic.Names in
  Hashtbl.reset N.hidden_types;
  List.iteri (fun i n -> if i mod 3 = 0 then Hashtbl.replace N.hidden_types ("", N.cpp n) ()) ns;
  let out = Buffer.create 4096 in
  let rec go = function
    | a :: (b :: _ as rest) ->
      Printf.bprintf out "%s %s %s %s %s %s%s%s%s\n" (N.cpp a) (N.type_cpp ~md:"" a) (N.escape a) (N.hidden a) (N.join a b)
        (flag (N.is_hidden a)) (flag (N.is_made a)) (flag (N.holds_operand a)) (flag (N.reserved a));
      go rest
    | _ -> () in
  go ns;
  Buffer.contents out

(* The table of the ranges of fields as a checker reads it (Field_ranges.evidence, left_out): whether what each field holds first
   and each store into it is inside its range, which is one step of an induction; why the other int fields have none; and
   the two controls, a range narrower by one and a store that the walk did not see, one for each field: how many are found *)
let field_table (p : program) =
  let module F = Semantic.Field_ranges in
  let out = Buffer.create 4096 in
  let line fmt = Printf.bprintf out fmt in
  let name (m, c, f) = m ^ "." ^ c ^ "." ^ f in
  let run () = F.program ~unseen:false p; F.evidence p in
  let outside (first, stores) =
    List.length (List.filter (fun (k, r) -> not (F.inside r (F.Keys.find k !F.proven).held)) first)
    + List.length (List.filter (fun (s : F.store) -> not (F.inside s.what (F.Keys.find s.into !F.proven).held)) stores) in
  let first, stores = run () in
  let table = !F.proven in
  line "table: %d fields, %d stores, %d outside\n" (F.Keys.cardinal table) (List.length stores) (outside (first, stores));
  List.iter (fun (k, why) -> line "no range %s: %s\n" (name k) why) (F.left_out ~unseen:false p);
  let narrowed = List.length (List.filter (fun (k, _) ->
      F.narrowed := Some k;
      let n = outside (run ()) in
      F.narrowed := None;
      n > 0) (F.Keys.bindings table)) in
  let one_of k = List.find_opt (fun (s : F.store) -> s.into = k) stores in
  let missed = List.length (List.filter (fun (k, _) -> match one_of k with
      | None -> true
      | Some s ->
        F.overlooked := Some s.at.id;
        let _, seen = run () in
        F.overlooked := None;
        not (List.exists (fun (t : F.store) -> t.at == s.at) seen)) (F.Keys.bindings table)) in
  line "controls: %d narrower found, %d overlooked found\n" narrowed missed;
  Buffer.contents out

let () =
  Semantic.Relations.off := true;   (* the ports have no prover *)
  let each f list = List.iter (fun job -> match String.split_on_char ' ' job with
      | [ json; out ] -> write out (f (snd (Hirjson.Read.of_string (read json))))
      | _ -> failwith job) (lines (read list)) in
  match List.tl (Array.to_list Sys.argv) with
  | [ "--instances"; list ] -> each instances list
  | [ "--fields"; list ] -> each (fun p -> Hashtbl.reset Semantic.Defassign.maybe_unbound; Hirjson.Read.analyse p; field_table p) list
  | [ "--claims"; list ] -> each (fun p -> try claims p with Syntax.Diag.Error (l, m) -> Printf.sprintf "%d:%d %s\n" l.line l.col m) list
  | [ "--restrictions"; list ] ->
    (* (an analysis before them may reject the program) *)
    each (fun p -> try restrictions p with Syntax.Diag.Error (l, m) -> Printf.sprintf "%d:%d %s\n" l.line l.col m) list
  | [ "--names"; list ] -> List.iter (fun job -> match String.split_on_char ' ' job with
      | [ path; out ] -> write out (names (lines (read path)))
      | _ -> failwith job) (lines (read list))
  | [ "--rejected"; list ] ->
    Syntax.Diag.all_off ();
    List.iter (fun job -> match String.split_on_char ' ' job with
        | [ source; out ] -> (try rejected source out with Failure _ | Sys_error _ -> ())
        | _ -> failwith job) (lines (read list))
  | [ list ] -> each (fun p ->
      Hashtbl.reset Semantic.Defassign.maybe_unbound;   (* (the last program's: the compiler has one) *)
      Hirjson.Read.analyse p;
      analyses p) list
  | _ -> prerr_endline "usage: analyses [--instances | --rejected | --restrictions | --claims | --names | --fields] LIST"; exit 2

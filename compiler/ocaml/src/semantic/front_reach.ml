(* SPDX-License-Identifier: MIT *)
(* The loader (Front): what of each module the program reaches from its roots. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Front_find
open Front_units

(* -- reachability across modules -------------------------------------------------- *)

(* The standard modules whose class is a Numeric in a program that loads them *)
let number_classes = [ ("decimal", "Decimal"); ("fractions", "Fraction") ]

(* A program that loads one of them and names Numeric: the module, with what it imports, comes before the modules that
   name Numeric, whose functions have an instance for a Decimal and a Fraction *)
let numbers_first (st : state) =
  let names_numeric (u : unit_) =
    let bound (p : A.type_param) = match p.tbound with
      | Some { desc = A.Tuple [ _; { desc = A.Name n; _ } ]; _ } -> n = Syntax.Read_params.numeric_mark
      | _ -> false in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f -> List.exists bound f.type_params
      | A.ClassDef c -> List.exists bound c.ctype_params || List.exists stmt c.cbody
      | _ -> false in
    List.exists stmt u.ast.body in
  match List.filter (fun (d : unit_) -> Stdmods.in_dir d.path) (List.filter_map (fun (m, _) -> Hashtbl.find_opt st.units m) number_classes) with
  | [] -> ()
  | loaded ->
    let users = List.filter names_numeric st.order in
    if users <> [] then begin
      let first = ref [] in
      let rec visit py =
        if not (List.mem py !first) then
          Option.iter (fun (u : unit_) -> first := py :: !first; List.iter visit u.deps) (Hashtbl.find_opt st.units py) in
      List.iter (fun (d : unit_) -> visit d.pyname) loaded;
      let before, after = List.partition (fun (u : unit_) -> List.mem u.pyname !first) st.order in
      st.order <- before @ after;
      List.iter (fun (d : unit_) ->
          List.iter (fun (u : unit_) -> if not (List.mem u.pyname !first || List.mem d.pyname u.deps) then u.deps <- u.deps @ [ d.pyname ]) users) loaded
    end

let is_private_in (u : unit_) n =
  (match all_names u.ast.body with Some names -> not (List.mem n names) | None -> W.is_private n)
  && not (Context.kept_for_tests ~private_:(W.is_private n) n && not (Stdmods.in_dir u.path))
  && not (Syntax.Module_stores.is_setter n) && not (Context.sets_for_loaded n) && not (Hashtbl.mem Types.opened (u.cname, n)) && not (Context.wanted_elsewhere u.cname n)

(* The function of bisect or heapq that the function [n] is for objects ordered by a method of their
   class (stdlib/heapq.py) *)
let objects_variant = Check_generics.objects_variant

(* Whether modules in [exports] names the module [u]: one of the program's own *)
let registered (r : Project.register) (u : unit_) =
  match r with
  | Reg_none -> false
  | Reg_all -> not (Stdmods.in_dir u.path)
  | Reg_modules names -> List.mem u.pyname names

(* The program's units, of the load that is going on or was last *)
let all_units : (string, unit_) Hashtbl.t ref = ref (Hashtbl.create 1)

(* Whether one of them imports what loads modules, as far as the load came *)
let may_load () = List.exists (Hashtbl.mem !all_units) [ "importlib"; "_snakehead_path" ]

(* What modules in [exports] asks that this program does not have, and a main guard whose call would run in
   the modules' tops, which a host starts *)
let check_register (r : Project.register) (st : state) (root : unit_) =
  (match r with
   | Reg_modules names ->
     List.iter (fun n ->
         match List.find_opt (fun (u : unit_) -> u.pyname = n) st.order with
         | None -> error A.no_loc "modules in [exports] of snakehead.toml names %s, which is no module of the program" n
         | Some u when Stdmods.in_dir u.path -> error A.no_loc "modules in [exports] of snakehead.toml names %s, a standard module: only the program's own are registered" n
         | Some _ -> ()) names
   | Reg_none | Reg_all -> ());
  if r <> Reg_none then begin
    Syntax.Diag.file := root.display;
    let rec guards = function
      | [] -> ()
      | (s : A.stmt) :: rest ->
        if W.main_block s <> None && (W.is_main_guard s = None || List.exists (W.is_module_statement ~first:false) rest || List.exists W.is_module_var rest) then
          error s.sloc "with modules in [exports] of snakehead.toml a host runs the module's top, and this main guard with it: make it one call of a function, at the end of the module";
        guards rest in
    W.with_module_body ~foreign:root.foreign root.ast.body (fun () -> guards root.ast.body)
  end

(* For each module, the names of it the program reaches: from the first module's main guard,
   or (a module a host drives) its public names. Only these are checked and compiled. *)
let reach ?(register = Project.Reg_none) (st : state) (root : unit_) =
  let seen : (string * string, unit) Hashtbl.t = Hashtbl.create 64 in
  let rec visit_stmt (u : unit_) (s : A.stmt) =
    let acc = Hashtbl.create 16 in
    W.names_in_stmt acc s;
    Hashtbl.iter (fun k () -> visit_name u k) acc
  and visit_name (u : unit_) k =
    if Hashtbl.mem u.defs k then visit u k
    else match Hashtbl.find_opt u.names k with
      | Some (Def (m, x), _) -> visit (Hashtbl.find st.units m) x
      | _ -> ()
  and visit (u : unit_) n =
    if Hashtbl.mem u.defs n && not (Hashtbl.mem seen (u.pyname, n)) then begin
      Hashtbl.replace seen (u.pyname, n) ();
      List.iter (visit u) (Syntax.Memo.parts n);
      List.iter (visit u) (Syntax.Overloads.parts n);
      (* a generic class of stdlib/ whose calls and instances are definitions beside it (Types.maker, given_class); random.choice(range(n)) *)
      if Stdmods.in_dir u.path then List.iter (visit u) [ "_snk_new_" ^ n; "_snk_class_" ^ n ^ "_str"; "_snk_class_" ^ n ^ "_bytes"; "_snk_" ^ n ^ "_of_range"; "snk_real_" ^ n ];
      (* (and those of iterables of several types: Check_generics.mixed_variant) *)
      if Stdmods.in_dir u.path && u.pyname = "itertools" then List.iter (fun k -> visit u ("_snk_" ^ n ^ "_mixed" ^ k)) [ ""; "_2"; "_3"; "_4" ];
      let acc = Hashtbl.create 16 in
      let d = Hashtbl.find u.defs n in
      (* a module variable: every top-level assignment of it *)
      if W.with_module_body ~foreign:u.foreign u.ast.body (fun () -> W.is_module_var d) then
        W.with_module_body ~foreign:u.foreign u.ast.body (fun () ->
            List.iter (fun (s : A.stmt) -> if W.is_module_var s && W.def_name s = Some n then W.names_in_stmt acc s) u.ast.body)
      else W.names_in_stmt acc d;
      Hashtbl.iter (fun k () ->
          if Hashtbl.mem u.defs k then visit u k
          else match Hashtbl.find_opt u.names k with
            | Some (Def (m, x), loc) ->
              let v = Hashtbl.find st.units m in
              if is_private_in v x && Types.dialect_of u.cname = Syntax.Dialect.Python && not (Stdmods.in_dir v.path) then Hashtbl.replace Types.opened (v.cname, x) ();
              if is_private_in v x && not (u == root && !Context.test_names <> None) (* (the runner's, which the compiler wrote) *) then begin
                Syntax.Diag.file := u.display;
                error loc "%s is private to module %s (it starts with _ or is not in __all__): it is not exported from %s's C++ module"
                  x m m
              end;
              visit v x
            | _ -> ()) acc
    end
  in
  let roots =
    match W.main_guard root.ast.body with
    | Some (main, _) -> [ main ]
    | None -> Hashtbl.fold (fun k _ acc -> if is_private_in root k then acc else k :: acc) root.defs []
  in
  List.iter (visit root) roots;
  (* reflect.find_type (reflection's step 4) reads any module's names by name: every definition
     of every module is reached (compiled), as each is an attribute of its module in CPython *)
  let is_find (e : A.expr) = match e.desc with A.Attribute (_, "find_type") | A.Name "find_type" -> true | _ -> false in
  let rec uses (s : A.stmt) =
    List.exists (W.exists_expr is_find) (W.stmt_exprs s)
    || List.exists (List.exists uses) (W.blocks s)
    || (match s.s with A.FunctionDef f -> List.exists uses f.body | A.ClassDef c -> List.exists uses c.cbody | _ -> false) in
  let finds_types = List.exists (fun (u : unit_) -> List.exists uses u.ast.body) st.order in
  let finds_types = finds_types || !making_units in   (* (whatever a program may call) *)
  if finds_types then List.iter (fun (u : unit_) -> Hashtbl.iter (fun k _ -> visit u k) u.defs) st.order;
  (* the library compiled apart, and what is built beforehand: all that a user may call *)
  if !Library_apart.building || !Library_apart.whole <> [] then
    List.iter (fun (u : unit_) ->
        let std = Stdmods.in_dir u.path in
        Hashtbl.iter (fun k _ -> if Library_apart.reached ~std ~md:u.pyname k then visit u k) u.defs) st.order;
  (* pickle is told which modules are the program's: it takes no object of another's by its private fields *)
  let own (u : unit_) = not (Stdmods.in_dir u.path) && not (Enum_twins.is_twin u.pyname) in
  List.iter (fun (p : unit_) ->
      if p.pyname = "pickle" && Stdmods.in_dir p.path then begin
        let names = List.filter_map (fun (u : unit_) -> if not (own u) then None else Some (if u == root then "__main__" else u.pyname)) st.order in
        p.ast <- { A.body = List.map (fun (s : A.stmt) -> match s.s with
            | A.Assign ([ { desc = A.Name "_program_modules"; _ } ] as t, v) -> { s with s = A.Assign (t, { v with desc = A.Constant (A.Str (String.concat " " names)) }) }
            | A.Assign ([ { desc = A.Name "_library_modules"; _ } ] as t, v) when List.exists (fun (u : unit_) -> u.pyname = "importlib" && Stdmods.in_dir u.path) st.order ->
              let library = Given_std.all @ Syntax.Loaded.compiled @ List.filter_map (fun (u : unit_) -> if own u then None else Some u.pyname) st.order in
              { s with s = A.Assign (t, { v with desc = A.Constant (A.Str (String.concat " " (List.sort_uniq compare library))) }) }
            | _ -> s) p.ast.body }
      end) st.order;
  (* what a host finds by name: the public names of the registered modules *)
  List.iter (fun (u : unit_) ->
      if registered register u then Hashtbl.iter (fun k _ -> if not (is_private_in u k) then visit u k) u.defs) st.order;
  (* all of a module that a program loads: what it reads of it is not known here *)
  List.iter (fun (u : unit_) -> if in_loaded u.path then Hashtbl.iter (fun k _ -> visit u k) u.defs) st.order;
  (* the functions C calls (snakehead.ffi's extern "Python") *)
  List.iter (fun (d : Ffi.defined) ->
      List.iter (fun (u : unit_) -> if u.cname = d.in_module then visit u d.pyname) st.order) !Ffi.defined;
  (* the typed functions that calls of dynamic code's other forms of them are (Syntax.Twins) *)
  Hashtbl.iter (fun (m, n) () -> Option.iter (fun u -> visit u n) (Hashtbl.find_opt st.units m)) Syntax.Twins.wanted;
  (* each module's top: its initialisation runs it all (its variables, its statements), as
     CPython does *)
  List.iter (fun (u : unit_) ->
      W.with_module_body ~foreign:u.foreign u.ast.body (fun () ->
          List.iteri (fun i (s : A.stmt) ->
              if W.is_module_var s then Option.iter (visit u) (W.def_name s)
              else if (W.is_module_statement ~first:(i = 0) s && W.is_main_guard s = None)
                   && (W.main_block s = None || u == root) then
                visit_stmt u s) u.ast.body)) st.order;
  (* pickle.loads reached, by whatever name the program calls it: a stream names a class of any module of the program *)
  if (match Hashtbl.find_opt st.units "pickle" with Some p -> Stdmods.in_dir p.path && Hashtbl.mem seen ("pickle", "loads") | None -> false) then
    List.iter (fun (u : unit_) -> if own u then Hashtbl.iter (fun k _ -> visit u k) u.defs) st.order;
  (* bisect's and heapq's functions for objects (Check_generics.objects_function), where the program has a class
     whose objects are ordered *)
  let ordered (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      List.exists (fun (m : A.stmt) -> match m.s with A.FunctionDef { fname = "__lt__" | "__gt__"; _ } -> true | _ -> false) c.cbody
      || List.exists (fun (d : A.expr) -> match d.desc with A.Call (_, _, kws) -> List.exists (fun (k : A.keyword) -> k.arg = Some "order") kws | _ -> false) c.cdecorators
    | _ -> false in
  if Hashtbl.length Total_ordering.marked > 0 || List.exists (fun (u : unit_) -> List.exists ordered u.ast.body) st.order then
    List.iter (fun (u : unit_) ->
        if List.mem u.pyname [ "bisect"; "heapq" ] then
          List.iter (fun n -> if Hashtbl.mem seen (u.pyname, n) then visit u (objects_variant n)) (List.of_seq (Hashtbl.to_seq_keys u.defs))) st.order;
  (* the functions that a thread pool's submit(f, a) and map(f, xs) are calls of (Check_library.pool_call) *)
  (match Hashtbl.find_opt st.units "concurrent.futures.thread" with
   | None -> ()
   | Some pool ->
     let asks (e : A.expr) = match e.desc with
       | A.Call ({ desc = A.Attribute (_, (("submit" | "map") as m)); _ }, args, _) -> let n = List.length args - 1 in
         visit pool (Printf.sprintf "_%s%d" m n); visit pool (Printf.sprintf "_none%d" n); false
       | A.Call ({ desc = A.Attribute (_, "add_done_callback"); _ }, _, _) -> visit pool "_done1"; visit pool "_none1"; false
       | _ -> false in
     let rec look (s : A.stmt) =
       List.iter (fun e -> ignore (W.exists_expr asks e)) (W.stmt_exprs s);
       List.iter (List.iter look) (W.blocks s);
       match s.s with A.FunctionDef f -> List.iter look f.body | A.ClassDef c -> List.iter look c.cbody | _ -> () in
     List.iter (fun (u : unit_) -> if not (Stdmods.in_dir u.path) then List.iter look u.ast.body) st.order);
  let of_module = Hashtbl.create 64 in
  Hashtbl.iter (fun (m, n) () -> Hashtbl.replace of_module m (n :: Option.value (Hashtbl.find_opt of_module m) ~default:[])) seen;
  Hashtbl.filter_map_inplace (fun _ l -> Some (List.sort compare l)) of_module;
  fun (u : unit_) -> Option.value (Hashtbl.find_opt of_module u.pyname) ~default:[]

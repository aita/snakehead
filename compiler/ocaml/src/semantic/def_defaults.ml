(* SPDX-License-Identifier: MIT *)
(* The default values computed where a def runs: `def f(w: int = W, xs: list[int] = [])`.

   CPython evaluates a default once, when the def (or a method's class) statement runs, and every
   call that leaves the argument out shares it. A constant one is written into each call. Any other
   becomes a module variable of a hidden name, typed as the parameter is and assigned just before
   the def or class statement, which nothing assigns again; the parameter's default reads it.

   Whether a name is a constant is known only once the modules are checked: a default of names and
   operators is taken for a constant first, and the program loaded again where one turns out to be
   a variable (Check_expr.def_time_var_read, as Class_consts does for its attributes). The variable of an
   unannotated parameter is one too: inference gives it the default's type, and the parameter that of its
   calls. A default of a type parameter's type stays as it is written, and dynamic code's others are Dynamic.defaults'. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

let is_hidden n = String.starts_with ~prefix:Syntax.Made.default n

(* The defaults of names and operators found to read a variable: file, line, column. Lifetime: one
   program. *)
let computed : (string * int * int, unit) Hashtbl.t = Hashtbl.create 8
(* ([standard], of a file: Class_consts.reset) *)
let reset ~again ~standard =
  if not again then Hashtbl.filter_map_inplace (fun (file, _, _) () -> if standard file then Some () else None) computed

let computed_in file = List.sort compare (Hashtbl.fold (fun ((f, _, _) as k) () l -> if f = file then k :: l else l) computed [])

let place (loc : A.loc) = (!Syntax.Diag.file, loc.line, loc.col)

(* The default being checked, if a signature's is (Decl.signature): the program is loaded again
   with it computed *)
let checking : A.expr option ref = ref None
let turn_out_computed () = match !checking with
  | Some d when not (Hashtbl.mem computed (place d.loc)) ->
    Hashtbl.replace computed (place d.loc) ();
    raise Class_consts.Load_again
  | _ -> ()

(* A default a function value keeps as it is (the VM's image: Vmgen.default_word); dynamic code's others
   are held in variables, a tuple of constants too *)
let literal (d : A.expr) = match d.desc with
  | A.Constant (A.Int s) -> Int64.of_string_opt s <> None
  | A.Constant (A.Str _ | A.Float _ | A.Bool _ | A.None_) -> true
  | A.UnaryOp (A.USub, { desc = A.Constant (A.Int s); _ }) -> Int64.of_string_opt s <> None
  | A.UnaryOp (A.USub, { desc = A.Constant (A.Float _); _ }) -> true
  | _ -> false

(* A class body whose methods' defaults read its own constants, `def next(self, how=FIRST)` below `FIRST = 0`: the value written
   there, which the name has when the def runs. (Of a number, a str, a bool or None; a default that reads another of the
   body's names is refused: Decl.) *)
let own_constants (body : A.stmt list) =
  let known : (string, A.expr) Hashtbl.t = Hashtbl.create 8 in
  let default (d : A.expr) = match d.desc with
    | A.Name n -> (match Hashtbl.find_opt known n with Some v -> { v with loc = d.loc } | None -> d)
    | _ -> d in
  List.map (fun (s : A.stmt) ->
      let s = match s.s with
        | A.FunctionDef f ->
          let a = f.fargs in
          { s with s = A.FunctionDef { f with fargs = { a with defaults = List.map default a.defaults; kw_defaults = List.map (Option.map default) a.kw_defaults } } }
        | _ -> s in
      Hashtbl.iter (fun n () -> Hashtbl.remove known n) (W.assigned_names [ s ]);
      List.iter (Hashtbl.remove known) (W.other_bindings [ s ]);
      (match s.s with
       | (A.Assign ([ { desc = A.Name n; _ } ], v) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some v, _)) when literal v -> Hashtbl.replace known n v
       | _ -> ());
      s) body

(* [inferred]: the types of names without hints are looked for (not those of a dynamic module whose names are
   all Anys) *)
let module_ ~const_shape ~dynamic ~inferred (m : A.module_) : A.module_ =
  let taken = Hashtbl.create 8 in
  let assigned = lazy (W.assigned_names m.body) in
  (* names of the module's variables, and operators on them *)
  let of_variables (d : A.expr) =
    const_shape d && W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name _ -> true | _ -> false) d
    && not (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name n -> not (Hashtbl.mem (Lazy.force assigned) n) | _ -> false) d) in
  let args owner generic out (f : A.funcdef) =
    let known (d : A.expr) =
      d.desc = A.Constant A.Ellipsis || (if dynamic then literal d else const_shape d && not (Hashtbl.mem computed (place d.loc))) in
    let moved (x : A.arg) (d : A.expr) =
      let assign n = match x.annotation with
        | Some t when not (known d || W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name n -> List.mem n generic | _ -> false) t) ->
          Some (A.AnnAssign (A.mk (A.Name n) d.loc, t, Some d, true))
        | None when inferred && not (known d) && of_variables d -> Some (A.Assign ([ A.mk (A.Name n) d.loc ], d))
        | _ -> None in
      if assign "" = None then d
      else begin
        let rec fresh k =
          let n = Syntax.Made.name Syntax.Made.default (owner @ [ f.fname; x.name ] @ (if k = 0 then [] else [ string_of_int k ])) in
          if Hashtbl.mem taken n then fresh (k + 1) else (Hashtbl.replace taken n (); n) in
        let n = fresh 0 in
        out := { A.s = Option.get (assign n); sloc = d.loc } :: !out;
        A.mk (A.Name n) d.loc
      end in
    let a = f.fargs in
    let positional = a.posonlyargs @ a.args in
    let first = List.length positional - List.length a.defaults in
    let defaults = List.mapi (fun i d -> moved (List.nth positional (first + i)) d) a.defaults in
    let kw_defaults = List.map2 (fun x d -> Option.map (moved x) d) a.kwonlyargs a.kw_defaults in
    { f with fargs = { a with defaults; kw_defaults } } in
  let names (ps : A.type_param list) = List.map (fun (p : A.type_param) -> p.tname) ps in
  let plain (f : A.funcdef) = not (List.exists (fun (d : A.expr) -> match d.desc with
      | A.Name "overload" | A.Attribute (_, "overload") -> true | _ -> false) f.decorators) in
  { A.body = List.concat_map (fun (s : A.stmt) ->
        let out = ref [] in
        match s.s with
        | A.FunctionDef f when plain f ->
          let f = args [] (names f.type_params) out f in
          List.rev ({ s with s = A.FunctionDef f } :: !out)
        | A.ClassDef c ->
          let c = { c with cbody = own_constants c.cbody } in
          let own = Hashtbl.create 8 in
          List.iter (fun n -> Hashtbl.replace own n ()) (W.other_bindings c.cbody);
          Hashtbl.iter (fun n () -> Hashtbl.replace own n ()) (W.assigned_names c.cbody);
          let reads_own (d : A.expr) = W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name n -> Hashtbl.mem own n | _ -> false) d in
          let cbody = List.map (fun (t : A.stmt) -> match t.s with
              (* (a default that reads the class body's own names is refused: Decl) *)
              | A.FunctionDef f when plain f && not (List.exists reads_own (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)) ->
                { t with s = A.FunctionDef (args [ c.cname ] (names c.ctype_params @ names f.type_params) out f) }
              | _ -> t) c.cbody in
          List.rev ({ s with s = A.ClassDef { c with cbody } } :: !out)
        | _ -> [ s ]) m.body }

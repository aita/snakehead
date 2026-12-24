(* SPDX-License-Identifier: MIT *)
(* The default values computed where a def runs: `def f(w: int = W, xs: list[int] = [])`.

   CPython evaluates a default once, when the def (or a method's class) statement runs, and every
   call that leaves the argument out shares it. A constant one is written into each call. Any other
   becomes a module variable of a hidden name, typed as the parameter is and assigned just before
   the def or class statement, which nothing assigns again; the parameter's default reads it.

   Whether a name is a constant is known only once the modules are checked: a default of names and
   operators is taken for a constant first, and the program loaded again where one turns out to be
   a variable (Check.def_time_var_read, as Class_consts does for its attributes). A default of an
   unannotated parameter (dynamic code's too), or of a type parameter's type, stays as it is written. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk

let prefix = Names.hidden "default_"
let is_hidden n = String.starts_with ~prefix n

(* The defaults of names and operators found to read a variable: file, line, column. Lifetime: one
   program. *)
let computed : (string * int * int, unit) Hashtbl.t = Hashtbl.create 8
let reset ~again = if not again then Hashtbl.reset computed

let place (loc : A.loc) = (!Syntax.Diag.file, loc.line, loc.col)

(* The default being checked, if a signature's is (Decl.signature): the program is loaded again
   with it computed *)
let checking : A.expr option ref = ref None
let turn_out_computed () = match !checking with
  | Some d when not (Hashtbl.mem computed (place d.loc)) ->
    Hashtbl.replace computed (place d.loc) ();
    raise Class_consts.Load_again
  | _ -> ()

let module_ ~const_shape ~dynamic (m : A.module_) : A.module_ =
  let taken = Hashtbl.create 8 in
  (* a function value of dynamic code keeps a literal default, or the variable (the VM's image) *)
  let rec literal (d : A.expr) = match d.desc with A.Constant _ -> true | A.UnaryOp (_, x) -> literal x | _ -> false in
  let args owner generic out (f : A.funcdef) =
    let known (d : A.expr) =
      d.desc = A.Constant A.Ellipsis || (if dynamic then literal d else const_shape d && not (Hashtbl.mem computed (place d.loc))) in
    let moved (x : A.arg) (d : A.expr) = match x.annotation with
      | Some t when (not (known d)) && not (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name n -> List.mem n generic | _ -> false) t) ->
        let rec fresh k =
          let n = prefix ^ owner ^ f.fname ^ "_" ^ x.name ^ (if k = 0 then "" else "_" ^ string_of_int k) in
          if Hashtbl.mem taken n then fresh (k + 1) else (Hashtbl.replace taken n (); n) in
        let n = fresh 0 in
        out := { A.s = A.AnnAssign (A.mk (A.Name n) d.loc, t, Some d, true); sloc = d.loc } :: !out;
        A.mk (A.Name n) d.loc
      | _ -> d in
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
          let f = args "" (names f.type_params) out f in
          List.rev ({ s with s = A.FunctionDef f } :: !out)
        | A.ClassDef c ->
          let own = Hashtbl.create 8 in
          List.iter (fun n -> Hashtbl.replace own n ()) (W.other_bindings c.cbody);
          Hashtbl.iter (fun n () -> Hashtbl.replace own n ()) (W.assigned_names c.cbody);
          let reads_own (d : A.expr) = W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name n -> Hashtbl.mem own n | _ -> false) d in
          let cbody = List.map (fun (t : A.stmt) -> match t.s with
              (* (a default that reads the class body's own names is refused: Decl) *)
              | A.FunctionDef f when plain f && not (List.exists reads_own (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)) ->
                { t with s = A.FunctionDef (args (c.cname ^ "_") (names c.ctype_params @ names f.type_params) out f) }
              | _ -> t) c.cbody in
          List.rev ({ s with s = A.ClassDef { c with cbody } } :: !out)
        | _ -> [ s ]) m.body }

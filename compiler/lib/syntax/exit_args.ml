(* SPDX-License-Identifier: MIT *)
(* `def __exit__(self, *exc: object)`: an __exit__ whose three arguments are taken as one tuple, as
   much Python is written, rewritten in typed code to the parameters the checker knows,

       def __exit__(self, $exc_type: type[BaseException] | None, $exc_value: BaseException | None,
                    $exc_tb: TracebackType | None)

   where its body does no more with the tuple than read exc[0], exc[1] or exc[2] and pass it on
   whole (`self.file.__exit__( *exc)`), each written as those parameters. Any other use of it is an
   error that says so: a tuple of these is no value of typed code. The annotation is `object`, `Any`
   or left out. No program can write the names: a local of its own is another. (Dynamic code's __exit__ takes any parameters as it is: Types.is_dyn_exit.) *)

module A = Ast
module W = Ast_walk

(* types.TracebackType, whatever the module imports (Types.ann_ty) *)
let traceback = "$TracebackType"

(* The functions whose `*exc` had no hint, by file and place *)
let unhinted : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

let names tuple = [ "$" ^ tuple ^ "_type"; "$" ^ tuple ^ "_value"; "$" ^ tuple ^ "_tb" ]

let rewritten (fd : A.funcdef) : A.funcdef =
  let plain (a : A.arg) = match a.annotation with
    | None | Some { desc = A.Name ("object" | "Any"); _ } -> true
    | _ -> false in
  match fd.fargs with
  | { vararg = Some v; kwonlyargs = []; kwarg = None; defaults = []; _ } as args
    when fd.fname = "__exit__" && List.length (args.posonlyargs @ args.args) = 1 && plain v ->
    if v.annotation = None then Hashtbl.replace unhinted (!Diag.file, v.aloc) ();
    let ps = names v.name in
    let mk desc = A.mk desc v.aloc in
    let optional t = mk (A.BinOp (t, A.BitOr, mk (A.Constant A.None_))) in
    let base = mk (A.Name "BaseException") in
    let hints = [ optional (mk (A.Subscript (mk (A.Name "type"), base))); optional base; optional (mk (A.Name traceback)) ] in
    let is_tuple (e : A.expr) = match e.desc with A.Name n -> n = v.name | _ -> false in
    let part (e : A.expr) = match e.desc with
      | A.Subscript (t, { desc = A.Constant (A.Int ("0" | "1" | "2" as k)); _ }) when is_tuple t -> { e with desc = A.Name (List.nth ps (int_of_string k)) }
      | A.Call (f, xs, kws) ->
        { e with desc = A.Call (f, List.concat_map (fun (x : A.expr) -> match x.desc with
              | A.Starred t when is_tuple t -> List.map (fun p -> { x with desc = A.Name p }) ps
              | _ -> [ x ]) xs, kws) }
      | _ -> e in
    let left (e : A.expr) =
      if is_tuple e then
        Diag.error e.loc "%s, the arguments of an __exit__ as one tuple, is only read as %s[0], %s[1] and %s[2] or passed on as *%s here: write __exit__(self, exc_type, exc, tb)"
          v.name v.name v.name v.name v.name;
      e in
    let body = List.map (fun s -> Ctxmgr.map_stmt left (Ctxmgr.map_stmt part s)) fd.body in
    { fd with body; fargs = { args with vararg = None; args = args.args @ List.map2 (fun name h -> { A.name; annotation = Some h; aloc = v.aloc }) ps hints } }
  | _ -> fd

(* The arguments of a function as they were written, `*exc: object` for the three made of it *)
let original (a : A.arguments) : A.arguments =
  match List.rev a.args with
  | ({ annotation = Some { desc = A.BinOp ({ desc = A.Name n; _ }, _, _); _ }; name; aloc } : A.arg) :: _ :: _ :: before when n = traceback ->
    { a with args = List.rev before;
             vararg = Some { name = String.sub name 1 (String.length name - String.length "$_tb"); annotation = Some (A.mk (A.Name "object") aloc); aloc } }
  | _ -> a

let rec stmt (s : A.stmt) : A.stmt =
  let s = W.map_blocks (List.map stmt) s in
  match s.s with
  | A.FunctionDef fd -> { s with s = A.FunctionDef { fd with body = List.map stmt fd.body } }
  | A.ClassDef c ->
    let cbody = List.map (fun (m : A.stmt) -> match m.s with
        | A.FunctionDef fd -> { m with s = A.FunctionDef (rewritten fd) }
        | _ -> m) (List.map stmt c.cbody) in
    { s with s = A.ClassDef { c with cbody } }
  | _ -> s

let module_ (m : A.module_) : A.module_ = { A.body = List.map stmt m.body }

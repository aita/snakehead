(* SPDX-License-Identifier: MIT *)
(* Generic functions and classes as they were written before PEP 695, written as it writes them: with
   `T = TypeVar("T")` (a bound, a list of types, or typing.AnyStr) and `P = ParamSpec("P")` at the top of the module,

       def first(xs: list[T]) -> T: ...            def first[T](xs: list[T]) -> T: ...
       class Box(Generic[T]): ...                  class Box[T]: ...

   A def whose signature names a type variable that no class or def around it has gets it, in the order
   they are named. *)
module A = Ast
module W = Ast_walk

let error = Diag.error

let names = [ "TypeVar"; "ParamSpec"; "Generic"; "AnyStr" ]

let module_ (m : A.module_) : A.module_ =
  let from_typing = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "typing", als, 0) -> List.filter_map (fun (a : A.alias) -> if a.asname = None then Some a.aname else None) als
      | _ -> []) m.body in
  let has n = List.mem n from_typing in
  if not (List.exists has names) then m
  else begin
    let vars : (string * A.type_param) list ref = ref [] in
    if has "AnyStr" then
      vars := [ ("AnyStr", { A.tname = "AnyStr"; tbound = Some (A.mk (A.Tuple [ A.mk (A.Name "str") A.no_loc; A.mk (A.Name "bytes") A.no_loc ]) A.no_loc); tloc = A.no_loc }) ];
    let variable (s : A.stmt) =
      match s.s with
      | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Call ({ desc = A.Name (("TypeVar" | "ParamSpec") as what); _ }, args, kws); _ } as call)) when has what ->
        let given, types = match args with
          | { desc = A.Constant (A.Str g); _ } :: ts -> (g, ts)
          | _ -> error call.loc "%s() takes a name: %s = %s(\"%s\")" what n what n in
        if given <> n then error call.loc "%s(\"%s\") is assigned to %s: a type checker wants the same name" what given n;
        let bound = ref None and ways = ref [] in
        let flag (k : A.keyword) = match k.value.desc with A.Constant (A.Bool false) -> false | _ -> true in
        List.iter (fun (k : A.keyword) -> match k.arg with
            | Some "bound" when what = "TypeVar" -> bound := Some k.value
            (* (which way a class varies, a type checker says) *)
            | Some ("covariant" | "contravariant" | "infer_variance" as w) -> if flag k then ways := w :: !ways
            | Some a -> error k.kloc "%s(%s=...) is not supported yet" what a
            | None -> error k.kloc "%s(**...) is not supported" what) kws;
        (* what CPython refuses as the module runs *)
        if List.mem "covariant" !ways && List.mem "contravariant" !ways then
          error call.loc "%s(\"%s\") is both covariant and contravariant (CPython raises ValueError: Bivariant types are not supported.)" what n;
        if List.length !ways > 1 then
          error call.loc "%s(\"%s\") has infer_variance beside a variance (CPython raises ValueError: Variance cannot be specified with infer_variance.)" what n;
        if List.length types = 1 then
          error call.loc "%s(\"%s\") has one constraint: write two or more, or bound=... (CPython raises TypeError: A single constraint is not allowed)" what n;
        if types <> [] && !bound <> None then
          error call.loc "%s(\"%s\") has constraints and a bound: write one of them (CPython raises TypeError: Constraints cannot be combined with bound=...)" what n;
        (match !bound with
         | Some { desc = A.Name "TypedDict"; loc } -> error loc "TypedDict is no type of its own: name the TypedDict that bounds %s" n
         | _ -> ());
        let tbound = if types <> [] then Some (A.mk (A.Tuple types) call.loc) else !bound in
        vars := (n, { A.tname = (if what = "ParamSpec" then "**" ^ n else n); tbound; tloc = s.sloc }) :: !vars;
        true
      | _ -> false in
    let body = List.filter (fun s -> not (variable s)) m.body in
    let vars = !vars in
    (* the type variables an expression names, in order; a quoted annotation's too *)
    let rec named acc (e : A.expr) = match e.desc with
      | A.Name n when List.mem_assoc n vars -> if List.mem n acc then acc else acc @ [ n ]
      | A.Constant (A.Str s) -> (match W.parse_string_annotation e.loc s with e -> named acc e | exception Diag.Error _ -> acc)
      | _ -> List.fold_left named acc (W.children e) in
    let param n = List.assoc n vars in
    let rec stmt bound (s : A.stmt) =
      match s.s with
      | A.FunctionDef f ->
        let a = f.fargs in
        let args = a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg in
        let anns = List.filter_map (fun (x : A.arg) -> x.annotation) args @ Option.to_list f.returns in
        let mine = List.filter (fun n -> not (List.mem n bound)) (List.fold_left named [] anns) in
        if mine <> [] && f.type_params <> [] then
          error s.sloc "%s has type parameters of its own and names the TypeVar %s: write all of them one way" f.fname (List.hd mine);
        let type_params = f.type_params @ List.map param mine in
        { s with s = A.FunctionDef { f with type_params; body = List.map (stmt (mine @ bound)) f.body } }
      | A.ClassDef c ->
        let is_form (b : A.expr) = match b.desc with
          | A.Subscript ({ desc = A.Name "Generic"; _ }, _) -> has "Generic"
          | A.Subscript ({ desc = A.Name "Protocol"; _ }, _) -> has "Protocol"
          | _ -> false in
        let forms, rest = List.partition is_form c.bases in
        List.iter (fun (f : A.expr) -> match f.desc with
            | A.Subscript ({ desc = A.Name g; _ }, args) ->
              let named = match args.desc with A.Tuple xs -> xs | _ -> [ args ] in
              let names = List.filter_map (fun (x : A.expr) -> match x.desc with A.Name n -> Some n | _ -> None) named in
              if List.length (List.sort_uniq compare names) <> List.length names then
                error f.loc "%s[...] names a type variable twice (CPython raises TypeError: Parameters to %s[...] must all be unique)" g g
            | _ -> ()) forms;
        let mine = match forms with
          | f :: _ -> named [] f
          | [] -> List.filter (fun n -> not (List.mem n bound)) (List.fold_left named [] rest) in   (* `class Ints(Box[T])` *)
        if mine <> [] && c.ctype_params <> [] then
          error s.sloc "%s has type parameters of its own and names the TypeVar %s: write all of them one way" c.cname (List.hd mine);
        let protocol = List.exists (fun (b : A.expr) -> match b.desc with A.Subscript ({ desc = A.Name "Protocol"; _ }, _) -> true | _ -> false) forms in
        let bases = rest @ (if protocol then [ A.mk (A.Name "Protocol") s.sloc ] else []) in
        { s with s = A.ClassDef { c with bases; ctype_params = c.ctype_params @ List.map param mine; cbody = List.map (stmt (mine @ bound)) c.cbody } }
      | _ -> W.map_blocks (List.map (stmt bound)) s in
    let import (s : A.stmt) = match s.s with
      | A.ImportFrom (Some "typing", als, 0) ->
        (match List.filter (fun (a : A.alias) -> not (List.mem a.aname names && a.asname = None)) als with
         | [] -> { s with s = A.Pass }
         | als -> { s with s = A.ImportFrom (Some "typing", als, 0) })
      | _ -> s in
    { A.body = List.map (fun s -> stmt [] (import s)) body }
  end

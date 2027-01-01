(* SPDX-License-Identifier: MIT *)
(* Docstrings as values. __doc__ is the module's own, a constant; f.__doc__ of a function or a class that the module defines once is one
   too. In dynamic code another x.__doc__ is asked as the program runs, of what each module notes at its top:

       print(g.__doc__)    -->    _snk_note_docs("m", {"f": "...", "C": None, "C.m": "..."})
                                  print(_snk_doc_of(g))

   x.__module__ of a function is asked the same way (_snk_module_name_of).

   [asked]: whether some module of the program does so, which is known once it is loaded (Front loads it again then). *)

module A = Ast
module W = Ast_walk

let asked = ref false
let asked_at_load = ref false

(* The text as CPython's compiler keeps it (3.13): tabs as spaces, and without the indentation that the lines after the first share *)
let cleaned s =
  let b = Buffer.create (String.length s) and col = ref 0 in
  String.iter (fun c -> match c with
      | '\t' -> let n = 8 - (!col mod 8) in Buffer.add_string b (String.make n ' '); col := !col + n
      | '\n' | '\r' -> Buffer.add_char b c; col := 0
      | c -> Buffer.add_char b c; if Char.code c land 0xC0 <> 0x80 then incr col) s;
  let spaces l = let n = String.length l in let rec go i = if i < n && l.[i] = ' ' then go (i + 1) else i in go 0 in
  let drop k l = String.sub l k (String.length l - k) in
  match String.split_on_char '\n' (Buffer.contents b) with
  | first :: rest ->
    let margin = List.fold_left (fun m l -> let k = spaces l in if k < String.length l then min m k else m) max_int rest in
    String.concat "\n" (drop (spaces first) first :: List.map (fun l -> drop (min margin (spaces l)) l) rest)
  | [] -> s

let of_body (body : A.stmt list) = match body with
  | { A.s = A.Expr { desc = A.Constant (A.Str s); _ }; _ } :: _ -> Some (cleaned s)
  | _ -> None

let constant (e : A.expr) = function
  | Some s -> { e with A.desc = A.Constant (A.Str s) }
  | None -> { e with A.desc = A.Constant A.None_ }

(* What a module defines, by __qualname__ *)
let defined (m : A.module_) =
  let found = ref [] in
  let rec stmt path (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      found := (Made.written_name (path ^ f.fname), of_body f.body) :: !found;
      List.iter (stmt (path ^ f.fname ^ ".<locals>.")) f.body
    (* (@dataclass writes one where there is none) *)
    | A.ClassDef c ->
      if of_body c.cbody <> None || c.cdecorators = [] then found := (Made.written_name (path ^ c.cname), of_body c.cbody) :: !found;
      List.iter (stmt (path ^ c.cname ^ ".")) c.cbody
    | _ -> List.iter (List.iter (stmt path)) (W.blocks s) in
  List.iter (stmt "") m.body;
  (* (of two of one name nothing is said) *)
  List.filter (fun (n, d) -> List.for_all (fun (n', d') -> n' <> n || d' = d) !found) !found
  |> List.sort_uniq compare

(* `__doc__ = "text"` in a class's body as its docstring *)
let rec given_as_name (s : A.stmt) : A.stmt =
  let s = W.map_blocks (List.map given_as_name) s in
  match s.s with
  | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map given_as_name f.body } }
  | A.ClassDef c ->
    let is (t : A.stmt) = match t.s with A.Assign ([ { desc = A.Name "__doc__"; _ } ], _) -> true | _ -> false in
    let given, rest = List.partition is (List.map given_as_name c.cbody) in
    let cbody = match List.rev given with
      | [] -> rest
      | { A.s = A.Assign (_, ({ desc = A.Constant (A.Str _ | A.None_); _ } as v)); sloc } :: _ ->
        let rest = match rest with { A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } :: rest -> rest | _ -> rest in
        (match v.desc with A.Constant A.None_ when rest <> [] -> rest | A.Constant A.None_ -> [ { A.s = A.Pass; sloc } ] | _ -> { A.s = A.Expr v; sloc } :: rest)
      | t :: _ -> Diag.error t.sloc "a __doc__ that a class's body computes is not supported yet: write it as a text" in
    { s with s = A.ClassDef { c with cbody } }
  | _ -> s

let module_ ~name ~dynamic (m : A.module_) : A.module_ =
  let m = if dynamic then { A.body = List.map given_as_name m.body } else m in
  let doc = of_body m.body in
  let bound = W.assigned_names m.body in
  let once n = W.binding_sites m.body n = 1 && not (List.mem n (W.rebound_globals m.body)) in
  let own = if Hashtbl.mem bound "__doc__" then None else Some doc in
  (* (functools.update_wrapper(f, g) gives f another one) *)
  let updated = lazy (
    let found = ref false in
    let look (e : A.expr) = (match e.desc with A.Name "update_wrapper" | A.Attribute (_, "update_wrapper") -> found := true | _ -> ()); e in
    List.iter (fun s -> ignore (Ctxmgr.map_stmt look s)) m.body;
    !found) in
  let here = if not dynamic then [] else List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef { decorators = []; fname; body; _ } when once fname && not (Lazy.force updated) -> Some (fname, of_body body)
      | A.ClassDef { cname; cbody; _ } when once cname && of_body cbody <> None -> Some (cname, of_body cbody)
      | _ -> None) m.body in
  let inner = lazy (W.inner_names ~functions:true m.body) in
  let runs = ref false in
  let ask (e : A.expr) (x : A.expr) = match x.desc with
    | A.Name n when List.mem_assoc n here && not (Hashtbl.mem (Lazy.force inner) n) -> constant e (List.assoc n here)
    | _ -> runs := true; { e with desc = A.Call (A.mk (A.Name "_snk_doc_of") e.loc, [ x ], []) } in
  let modules = ref false in
  let expr (e : A.expr) = match e.desc, own with
    | A.Attribute (x, "__module__"), _ when dynamic -> modules := true; { e with desc = A.Call (A.mk (A.Name "_snk_module_name_of") e.loc, [ x ], []) }
    | A.Name "__doc__", Some doc -> constant e doc
    | A.Attribute (x, "__doc__"), _ when dynamic -> ask e x
    | A.Call ({ desc = A.Name "getattr"; _ }, x :: { desc = A.Constant (A.Str "__doc__"); _ } :: ([] | [ _ ]), []), _ when dynamic -> ask e x
    | _ -> e in
  (* (a store of x.__doc__ stays the error it is) *)
  let rec stores (e : A.expr) = match e.desc with A.Attribute (_, ("__doc__" | "__module__")) -> true | A.Tuple xs | A.List xs -> List.exists stores xs | _ -> false in
  let rec stmt (s : A.stmt) : A.stmt = match s.s with
    | A.Assign (ts, v) when List.exists stores ts -> { s with s = A.Assign (ts, Ctxmgr.map_expr expr v) }
    | A.AnnAssign (t, h, v, simple) -> { s with s = A.AnnAssign (t, h, Option.map (Ctxmgr.map_expr expr) v, simple) }
    | A.FunctionDef f ->
      let bare = Ctxmgr.map_stmt expr { s with s = A.FunctionDef { f with body = [] } } in
      (match bare.s with A.FunctionDef g -> { s with s = A.FunctionDef { g with body = List.map stmt f.body } } | _ -> s)
    | A.ClassDef c ->
      let bare = Ctxmgr.map_stmt expr { s with s = A.ClassDef { c with cbody = [] } } in
      (match bare.s with A.ClassDef d -> { s with s = A.ClassDef { d with cbody = List.map stmt c.cbody } } | _ -> s)
    | _ when W.blocks s = [] -> Ctxmgr.map_stmt expr s
    | _ ->
      (* (the blocks in the order that map_blocks takes them) *)
      let kept = Queue.create () in
      let bare = Ctxmgr.map_stmt expr (W.map_blocks (fun b -> Queue.push b kept; []) s) in
      W.map_blocks (fun _ -> List.map stmt (Queue.pop kept)) bare in
  let body = List.map stmt m.body in
  if !runs || !modules then asked := true;
  let body = if not !modules then body else Implicit_import.add ~m:"_dyn_docs" ~as_:"_snk_module_name_of" "module_of" body in
  let body = if not !runs then body else Implicit_import.add ~m:"_dyn_docs" ~as_:"_snk_doc_of" "doc_of" body in
  if not (dynamic && !asked_at_load) then { A.body }
  else begin
    let at = match m.body with s :: _ -> { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
    let e d = A.mk d at in
    let docs = defined m in
    let text s = e (A.Constant (A.Str s)) in
    let call = { A.sloc = at; s = A.Expr (e (A.Call (e (A.Name "_snk_note_docs"), [ text name;
        e (A.Dict (List.map (fun (n, _) -> Some (text n)) docs, List.map (fun (_, d) -> constant (e (A.Constant A.None_)) d) docs)) ], []))) } in
    let rec put = function
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ } | A.Import _ | A.ImportFrom _; _ } as s) :: rest -> s :: put rest
      | rest -> call :: rest in
    { A.body = put (Implicit_import.add ~m:"_dyn_docs" ~as_:"_snk_note_docs" "note" body) }
  end

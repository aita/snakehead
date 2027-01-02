(* SPDX-License-Identifier: MIT *)
(* `snakehead emit cpp -X dump-cpp-tree=FILE`: the C++ trees the lowering made for a program (Cppgen.Cpp),
   before they are split and printed, as JSON, with what Build.generate reads beside them to write
   the program's files: the input of the printer's port in compiler/python/ (docs/design/self-hosting.md).

   A node of the tree is an array: its constructor's name, then its arguments in the order of
   cpp.ml; a constructor without arguments is an array of one. A record of cpp.ml is an array of
   its fields in their order, an option null or its value. The program around the trees is
   objects, their keys always in the order written here (the port's reader takes them so). *)

module Json = Syntax.Json

open Cppgen.Cpp

type json = Json.t

(* The file to write; none unless the option is given. *)
let path : string option ref = ref None

let str s : json = Json.String s
let strs l : json = Json.List (List.map str l)
let int n : json = Json.Int n
let opt f : _ -> json = function None -> Json.Null | Some x -> f x
let list f l : json = Json.List (List.map f l)
let node name args : json = Json.List (str name :: args)

let rec expr : expr -> json = function
  | Id s -> node "Id" [ str s ]
  | Line n -> node "Line" [ int n ]
  | Call (f, args) -> node "Call" [ expr f; list expr args ]
  | Bin (op, a, b) -> node "Bin" [ str op; expr a; expr b ]
  | Un (op, a) -> node "Un" [ str op; expr a ]
  | Dot (b, m) -> node "Dot" [ expr b; str m ]
  | Arrow (b, m) -> node "Arrow" [ expr b; str m ]
  | Index (b, i) -> node "Index" [ expr b; expr i ]
  | Cond (c, a, b) -> node "Cond" [ expr c; expr a; expr b ]
  | Braced (t, xs) -> node "Braced" [ opt str t; list expr xs ]
  | Rows (make, row, xs) -> node "Rows" [ str make; str row; list expr xs ]
  | Post (op, a) -> node "Post" [ str op; expr a ]
  | Lined (id, a) when id < 0 && id <> mark_none && id <> mark_optional -> expr a   (* a mark for the passes, which prints as nothing *)
  | Lined (id, a) -> node "Lined" [ int id; expr a ]

let init = function
  | NoInit -> node "NoInit" []
  | Eq e -> node "Eq" [ expr e ]
  | Brace xs -> node "Brace" [ list expr xs ]

let test = function
  | TCheck l -> node "TCheck" [ int l ]
  | TRequire (e, l) -> node "TRequire" [ expr e; int l ]
  | TMissed (e, f) -> node "TMissed" [ expr e; str f ]
  | TPass -> node "TPass" []
  | TSafepoint l -> node "TSafepoint" [ int l ]
  | TRaise (e, l) -> node "TRaise" [ expr e; int l ]

let rec stmt (x : stmt) : json = Json.List [ sdesc x.st; opt int x.src ]
and stmts b = list stmt b

and sdesc = function
  | Comment ls -> node "Comment" [ strs ls ]
  | Decl (t, n, i) -> node "Decl" [ str t; str n; init i ]
  | ExprS e -> node "ExprS" [ expr e ]
  | Return e -> node "Return" [ opt expr e ]
  | If (c, a, b) -> node "If" [ expr c; stmts a; stmts b ]
  | Check (c, b) -> node "Check" [ expr c; stmt b ]
  | Test t -> node "Test" [ test t ]
  | While (c, b) -> node "While" [ expr c; stmts b ]
  | For (h, b) ->
    node "For" [ Json.List [ opt str h.ftype; str h.fvar; expr h.fstart; expr h.fcond; expr h.fstep ]; stmts b ]
  | ForEach (t, n, r, b) -> node "ForEach" [ str t; str n; expr r; stmts b ]
  | Block b -> node "Block" [ stmts b ]
  | Break -> node "Break" []
  | Continue -> node "Continue" []
  | Switch (c, b) -> node "Switch" [ expr c; stmts b ]
  | Case l -> node "Case" [ str l ]
  | TryGuard (b, excepts, otherwise, finally) ->
    let clause (classes, name, body) : json = Json.List [ strs classes; opt str name; stmts body ] in
    node "TryGuard" [ stmts b; list clause excepts; opt stmts otherwise; opt stmts finally ]
  | WithGuard (m, t, v, b, suppressed, l) ->
    node "WithGuard" [ expr m; str t; opt str v; stmts b; stmts suppressed; int l ]
  | Blank -> node "Blank" []

let func (f : func) : json =
  Json.List [ strs f.comment; str f.ret; str f.name; strs f.params; str f.qual;
          list (fun (n, e) -> Json.List [ str n; expr e ]) f.inits; stmts f.body; opt int f.fsrc; str f.prefix; strs f.fields ]

let member = function
  | MField (t, n, i) -> node "MField" [ str t; str n; init i ]
  | MText t -> node "MText" [ str t ]
  | MFunc f -> node "MFunc" [ func f ]
  | MBlank -> node "MBlank" []

let rec decl = function
  | DComment ls -> node "DComment" [ strs ls ]
  | DText t -> node "DText" [ str t ]
  | DStruct (comment, name, base, members, src) ->
    node "DStruct" [ strs comment; str name; opt str base; list member members; opt int src ]
  | DFunc f -> node "DFunc" [ func f ]
  | DNamespace (n, exported, ds) -> node "DNamespace" [ str n; Json.Bool exported; list decl ds ]
  | DBlank -> node "DBlank" []

let file (f : file) : json =
  Json.List [ strs f.header; Json.Bool f.pragma_once; strs f.includes; strs f.local_includes; opt str f.module_name;
          strs f.imports; list decl f.decls ]

(* A module: what its files and its part of the source map (Lowering.Decls.source_map) are made of.
   [imports]: the program's modules it imports; [closure]: the headers of its import closure. *)
let module_ (m : Hir.module_) (out : Lowering.Decls.output) ~imports ~closure : json =
  let src = Lowering.Comments.source_of m in
  let locs = List.sort compare (Hashtbl.fold (fun id (l : Syntax.Ast.loc) acc -> (id, l.line) :: acc) m.stmt_locs []) in
  Json.Assoc [ ("name", str m.mod_name); ("namespace", str (Hir.namespace_of m.mod_name)); ("file", str m.file);
           ("guard", opt int (if m.main = None then None else Lowering.Decls.guard_call_line m));
           ("imports", strs imports); ("closure", strs closure);
           ("lines", strs (List.map String.trim (Array.to_list src.lines)));
           ("locs", list (fun (id, l) -> Json.List [ int id; int l ]) locs);
           ("tree", file out.cppm); ("main", opt file out.main_cpp);
           (* what the port's function digests are compared with (Cppgen.Emit.function_digests) *)
           ("digests", list (fun (n, d) -> Json.List [ str n; str d ]) (Cppgen.Emit.function_digests out.cppm)) ]

(* [mods]: each module with its output, imports and import closure's headers; [cycles]: each import
   cycle's unit, its members and the headers of its import closure; [order]: the units, each after
   the ones it imports; [root]: the first module's name. *)
let program ~program ~root ~modules ~split_members ~order ~cycles mods : json =
  Json.Assoc [ ("program", str program); ("root", str root); ("modules", Json.Bool modules); ("split_members", Json.Bool split_members);
           ("order", strs order);
           ("cycles", list (fun (u, (ms : Hir.module_ list), closure) ->
                Json.Assoc [ ("unit", str u); ("members", strs (List.map (fun (m : Hir.module_) -> m.mod_name) ms));
                         ("closure", strs closure) ]) cycles);
           ("generated", Json.List (List.sort compare (Hashtbl.fold (fun id () acc -> int id :: acc) Lowering.Decls_classes.generated_srcs [])));
           ("mods", list (fun (m, out, imports, closure) -> module_ m out ~imports ~closure) mods) ]

let write path (j : json) =
  let oc = open_out_bin path in
  Fun.protect ~finally:(fun () -> close_out oc) (fun () -> output_string oc (Json.to_string j); output_char oc '\n')

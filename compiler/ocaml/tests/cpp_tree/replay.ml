(* SPDX-License-Identifier: MIT *)
(* The C++ trees of `snakehead emit cpp -X dump-cpp-tree` (Driver.Tree_dump), read back and printed by
   Cppgen: what the port in compiler/python/ is compared with (tests/selfhost_test.py) and timed against
   (bench/selfhost.py). `print_cpp.py --trees` does the same work and writes the same files.

     replay [--repeat N] LIST

   LIST: lines `TREE DIR`. For each module of TREE, DIR gets its tree printed whole
   (<module>.whole), and split into a header and a source (.h, .s) and into an interface and an
   implementation unit (.i, .m), each with (1) and without (0) moving the member functions, every
   file with its records at its end. *)

open Cppgen
open Cpp

type json = Yojson.Safe.t

let bad (j : json) = failwith ("replay: unexpected " ^ Yojson.Safe.to_string j)
let str = function `String s -> s | j -> bad j
let int = function `Int n -> n | j -> bad j
let bool = function `Bool b -> b | j -> bad j
let list f = function `List l -> List.map f l | j -> bad j
let strs = list str
let opt f = function `Null -> None | j -> Some (f j)

let rec expr : json -> expr = function
  | `List (`String tag :: args) as j -> (
    match (tag, args) with
    | "Id", [ s ] -> Id (str s)
    | "Line", [ n ] -> Line (int n)
    | "Call", [ f; a ] -> let f = expr f in Call (f, list expr a)
    | "Bin", [ op; a; b ] -> Bin (str op, expr a, expr b)
    | "Un", [ op; a ] -> Un (str op, expr a)
    | "Dot", [ b; m ] -> Dot (expr b, str m)
    | "Arrow", [ b; m ] -> Arrow (expr b, str m)
    | "Index", [ b; i ] -> Index (expr b, expr i)
    | "Cond", [ c; a; b ] -> Cond (expr c, expr a, expr b)
    | "Braced", [ t; xs ] -> Braced (opt str t, list expr xs)
    | "Rows", [ make; row; xs ] -> Rows (str make, str row, list expr xs)
    | "Post", [ op; a ] -> Post (str op, expr a)
    | "Lined", [ id; a ] -> Lined (int id, expr a)
    | _ -> bad j)
  | j -> bad j

let init = function
  | `List [ `String "NoInit" ] -> NoInit
  | `List [ `String "Eq"; e ] -> Eq (expr e)
  | `List [ `String "Brace"; xs ] -> Brace (list expr xs)
  | j -> bad j

let test = function
  | `List [ `String "TCheck"; l ] -> TCheck (int l)
  | `List [ `String "TRequire"; e; l ] -> TRequire (expr e, int l)
  | `List [ `String "TMissed"; e; `String f ] -> TMissed (expr e, f)
  | `List [ `String "TPass" ] -> TPass
  | `List [ `String "TSafepoint"; l ] -> TSafepoint (int l)
  | `List [ `String "TRaise"; e; l ] -> TRaise (expr e, int l)
  | j -> bad j

let rec stmt : json -> stmt = function
  | `List [ st; src ] -> { st = sdesc st; src = opt int src }
  | j -> bad j

and stmts j = list stmt j

and sdesc = function
  | `List (`String tag :: args) as j -> (
    match (tag, args) with
    | "Comment", [ ls ] -> Comment (strs ls)
    | "Decl", [ t; n; i ] -> Decl (str t, str n, init i)
    | "ExprS", [ e ] -> ExprS (expr e)
    | "Return", [ e ] -> Return (opt expr e)
    | "If", [ c; a; b ] -> If (expr c, stmts a, stmts b)
    | "Check", [ c; b ] -> Check (expr c, stmt b)
    | "Test", [ t ] -> Test (test t)
    | "While", [ c; b ] -> While (expr c, stmts b)
    | "For", [ `List [ t; v; a; c; s ]; b ] ->
      For ({ ftype = opt str t; fvar = str v; fstart = expr a; fcond = expr c; fstep = expr s }, stmts b)
    | "ForEach", [ t; n; r; b ] -> ForEach (str t, str n, expr r, stmts b)
    | "Block", [ b ] -> Block (stmts b)
    | "Break", [] -> Break
    | "Continue", [] -> Continue
    | "Switch", [ c; b ] -> Switch (expr c, stmts b)
    | "Case", [ l ] -> Case (str l)
    | "TryGuard", [ b; excepts; otherwise; finally ] ->
      let clause = function
        | `List [ cs; n; b ] -> (strs cs, opt str n, stmts b)
        | j -> bad j in
      TryGuard (stmts b, list clause excepts, opt stmts otherwise, opt stmts finally)
    | "WithGuard", [ m; t; v; b; s; l ] -> WithGuard (expr m, str t, opt str v, stmts b, stmts s, int l)
    | "Blank", [] -> Blank
    | _ -> bad j)
  | j -> bad j

let func = function
  | `List [ comment; ret; name; params; qual; inits; body; fsrc; prefix; fields ] ->
    let member_init = function `List [ n; e ] -> (str n, expr e) | j -> bad j in
    { comment = strs comment; ret = str ret; name = str name; params = strs params; qual = str qual;
      inits = list member_init inits; body = stmts body; fsrc = opt int fsrc; prefix = str prefix; fields = strs fields }
  | j -> bad j

let member = function
  | `List [ `String "MField"; t; n; i ] -> MField (str t, str n, init i)
  | `List [ `String "MText"; t ] -> MText (str t)
  | `List [ `String "MFunc"; f ] -> MFunc (func f)
  | `List [ `String "MBlank" ] -> MBlank
  | j -> bad j

let rec decl = function
  | `List [ `String "DComment"; ls ] -> DComment (strs ls)
  | `List [ `String "DText"; t ] -> DText (str t)
  | `List [ `String "DStruct"; c; n; b; ms; src ] -> DStruct (strs c, str n, opt str b, list member ms, opt int src)
  | `List [ `String "DFunc"; f ] -> DFunc (func f)
  | `List [ `String "DNamespace"; n; e; ds ] -> DNamespace (str n, bool e, list decl ds)
  | `List [ `String "DBlank" ] -> DBlank
  | j -> bad j

let file : json -> file = function
  | `List [ header; once; includes; local; name; imports; decls ] ->
    { header = strs header; pragma_once = bool once; includes = strs includes; local_includes = strs local;
      module_name = opt str name; imports = strs imports; decls = list decl decls; names = [] }
  | j -> bad j

let field k = function `Assoc l -> List.assoc k l | j -> bad j

type module_ = { name : string; namespace : string; imports : string list; closure : string list; tree : file; digests : (string * string) list }

let module_ j =
  let digest = function `List [ n; d ] -> (str n, str d) | j -> bad j in
  { name = str (field "name" j); namespace = str (field "namespace" j); imports = strs (field "imports" j); closure = strs (field "closure" j);
    tree = file (field "tree" j); digests = list digest (field "digests" j) }

(* A printed file, its records after it. *)
let printed (text, records) =
  let b = Buffer.create (String.length text * 2) in
  Buffer.add_string b text;
  List.iter (fun (line, id) ->
      Buffer.add_string b
        (match if id < 0 then Emit.frame_of id else None with
         | Some (Emit.Func { last; def_line; fname; machine }) ->
           Printf.sprintf "%s %d %d %d %s\n" (if machine then "c" else "f") line last def_line fname
         | Some (Emit.Lambda { last }) -> Printf.sprintf "l %d %d\n" line last
         | None -> Printf.sprintf "%d %d\n" line id)) records;
  Buffer.contents b

let files m =
  (m.name ^ ".whole", printed (Emit.file m.tree))
  :: List.concat_map (fun members ->
      let end_ s = m.name ^ (if members then ".1." else ".0.") ^ s in
      let h, s = Split.split ~members m.tree ~header_name:(m.name ^ ".hpp") ~imports:(List.map (fun i -> i ^ ".hpp") m.imports)
          ~closure:m.closure in
      let i, c = Split.split_module ~templates:members m.tree in
      let named = Spelling.give [] (Spelling.module_of ~ns:m.namespace m.tree) in
      let h, s = named (h, s) and i, c = named (i, c) in
      [ (end_ "h", printed (Emit.file h)); (end_ "s", printed (Emit.file s));
        (end_ "i", printed (Emit.file i)); (end_ "m", printed (Emit.file ~implementation:true c)) ]) [ true; false ]

let read path = In_channel.with_open_bin path In_channel.input_all

let () =
  let repeat, list_file = match Array.to_list Sys.argv with
    | [ _; l ] -> (1, l)
    | [ _; "--repeat"; n; l ] -> (int_of_string n, l)
    | _ -> prerr_endline "usage: replay [--repeat N] LIST"; exit 2 in
  let clock = Unix.gettimeofday in
  let programs = ref 0 and read_s = ref 0. and decode_s = ref 0. and print_s = ref 0. and digest_s = ref 0. in
  let timed best f = let t = clock () in let r = f () in best := min !best (clock () -. t); r in
  List.iter (fun l ->
      match String.index_opt l ' ' with
      | None -> ()
      | Some k ->
        let dir = String.sub l (k + 1) (String.length l - k - 1) in
        let t = clock () in
        let text = read (String.sub l 0 k) in
        read_s := !read_s +. clock () -. t;
        let decode = ref infinity and print = ref infinity and digest = ref infinity in
        let out = ref [] in
        for _ = 1 to repeat do
          let mods = timed decode (fun () -> list module_ (field "mods" (Yojson.Safe.from_string text))) in
          out := timed print (fun () -> List.concat_map files mods);
          timed digest (fun () ->
              List.iter (fun m -> if Emit.function_digests m.tree <> m.digests then failwith (l ^ ": digests")) mods)
        done;
        decode_s := !decode_s +. !decode; print_s := !print_s +. !print; digest_s := !digest_s +. !digest;
        List.iter (fun (name, text) ->
            Out_channel.with_open_bin (Filename.concat dir name) (fun oc -> output_string oc text)) !out;
        incr programs) (String.split_on_char '\n' (read list_file));
  Printf.printf "%d programs: read %.4f s, decode %.4f s, print %.4f s, digests %.4f s\n" !programs !read_s !decode_s !print_s !digest_s

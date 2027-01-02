(* SPDX-License-Identifier: MIT *)
(* The standard library for the modules that a program loads while it runs (docs/design/loading.md, 3).

   A loaded module has a few standard modules of its own (Syntax.Loaded.compiled). The others are the program's to give: natives
   that open files or read memory cannot be checked in an image from outside. They are given as the program's own modules are:
   a function of dynamic code, written here, gives the value of a name, and importlib._provide hands it over:

       def _std0(n):
           import json as _m0
           if n == "dumps":
               return _m0.dumps
           ...
           return None
       _provide("json", "f 0 dumps ;...", _std0, None)

   The program shares those that it imports itself, so that a datetime of its own is one to the loaded module too. The rest are in
   an image of their own, which the program carries and loads when one of them is imported first (Driver.Standard). *)
module A = Syntax.Ast

(* The modules, but those that need a C library (Stdmods.native_modules and what is made of them), which only a program that
   imports them itself has *)
let any_size = [
  "_snakehead_plain";   "abc"; "argparse"; "base64"; "binascii"; "bisect"; "calendar"; "collections"; "colorsys"; "configparser"; "contextlib"; "copy"; "csv"; "datetime"; "decimal";
  "difflib"; "errno"; "fnmatch"; "fractions"; "functools"; "gc"; "getopt"; "glob"; "graphlib"; "hashlib"; "heapq"; "hmac"; "html"; "html.entities"; "html.parser"; "http"; "http.cookies"; "io";
  "ipaddress"; "itertools"; "json"; "json.decoder"; "json.encoder"; "keyword"; "logging"; "math"; "mimetypes"; "mmap"; "ntpath"; "operator"; "os"; "os.path";
  "pathlib"; "pickle"; "posixpath"; "pprint"; "quopri"; "random"; "re"; "shlex"; "shutil"; "stat"; "statistics"; "string"; "struct"; "subprocess"; "tempfile";
  "textwrap"; "time"; "tomllib"; "traceback"; "urllib"; "urllib.parse"; "xml"; "xml.etree"; "xml.etree.ElementTree"; "xml.etree.ElementPath" ]
let with_library = [ "bz2"; "lzma"; "zlib"; "gzip"; "sqlite3"; "compression"; "compression.zstd" ]
(* Those that need ints of any size (Stdmods): not there in a program whose int has a fixed one, int = 64 *)
let too_large = [ "decimal"; "ipaddress"; "statistics" ]
(* (whether the image that is being made is for such a program: Cli.Main) *)
let for_fixed = ref false
let alone () = if !Syntax.Int_mode.bigint && not !for_fixed then any_size else List.filter (fun m -> not (List.mem m too_large)) any_size
let all = any_size @ with_library
let has m = List.mem m all

(* Those whose objects are the others': a program that shares one shares the rest with it, as a date of tomllib's would
   be none of its own datetime's (configparser writes to a file of io's) *)
let kin = [ [ "io"; "configparser" ]; [ "datetime"; "calendar"; "tomllib" ]; [ "decimal"; "fractions"; "statistics" ] ]
(* (never pickle: the loaded modules' own knows their classes, which a program compiled to C++ does not) *)
let with_kin ms = List.filter (fun m -> m <> "pickle") (List.sort_uniq compare (ms @ List.concat (List.filter (List.exists (fun m -> List.mem m ms)) kin)))

(* The modules that an import of a package binds in it *)
let submodules = [ ("os", [ "path" ]); ("json", [ "decoder"; "encoder" ]) ]

(* The names whose value in dynamic code is of another module, NAME of m there as m_NAME; and re's flags *)
let written = [
  ("_given_files", [ ("io", [ "open" ]); ("os", [ "fdopen" ]); ("shutil", [ "copyfileobj"; "copytree"; "ignore_patterns"; "rmtree" ]); ("tempfile", [ "NamedTemporaryFile"; "TemporaryFile" ]) ]);
  ("_given_tools", [ ("gc", [ "collect" ]); ("contextlib", [ "closing"; "nullcontext"; "suppress" ]) ]);
  ("_given_subprocess", [ ("subprocess", [ "Popen"; "run"; "call"; "check_call"; "check_output"; "CompletedProcess" ]) ]);
  ("_given_urls", [ ("urllib.parse", [ "urlencode" ]) ]) ]
let writes m n =
  if m = "re" && List.mem n Syntax.Module_stores.flags then Some (Syntax.Module_stores.re_flags, n)
  else List.find_map (fun (from, ms) -> match List.assoc_opt m ms with
      | Some ns when List.mem n ns -> Some (from, String.concat "_" (String.split_on_char '.' m) ^ "_" ^ n)
      | _ -> None) written

(* Those that no value stands for, and why *)
let left_out = [
  (("contextlib", "contextmanager"), "it is a decorator that the compiler knows: a module that is loaded has it itself");
  (("os", "PathLike"), "it is a protocol of typed code"); (("xml.etree.ElementPath", "xpath_tokenizer_re"), "it is a pattern of typed code"); (("compression.zstd", "open"), "it is overloaded: ZstdFile is there") ]

(* Names that CPython has elsewhere: what the compiler writes for input(), sys.stdin and the like (Syntax.Implicit_import) *)
let more = [ ("io", [ "input"; "_BinaryBase"; "_set_sys_stdout"; "_set_sys_stderr"; "_now_sys_stdout"; "_now_sys_stderr" ] @ List.map snd Syntax.Implicit_import.sys_files) ]

(* The names of [m] that CPython has too: what its top defines, a function or a class ('f'), or a variable ('v') *)
let names m =
  let path = match Lazy.force Stdmods.dir with
    | Some d ->
      let f = Filename.concat d (String.concat Filename.dir_sep (String.split_on_char '.' m)) in
      if Syntax.Seen.file_exists (f ^ ".py") then Some (f ^ ".py") else Some (Filename.concat f "__init__.py")
    | None -> None in
  let body = match path with Some p when Syntax.Seen.file_exists p -> (Syntax.Parse.module_ (Syntax.Parse.read_file p)).body | _ -> [] in
  let listed = List.find_map (fun (s : A.stmt) -> match s.s with
      | A.Assign ([ { desc = A.Name "__all__"; _ } ], { desc = A.List es | A.Tuple es; _ }) ->
        Some (List.filter_map (fun (e : A.expr) -> match e.desc with A.Constant (A.Str s) -> Some s | _ -> None) es)
      | _ -> None) body in
  let listed_ n = match listed with Some ns -> List.mem n ns | None -> true in
  let found = Hashtbl.create 64 and out = ref [] in
  let add ?(again = false) k n =
    if not (String.starts_with ~prefix:"_" n) && (again || listed_ n) && not (Hashtbl.mem found n) && (match Stdmods.defines m n with Ok there -> there | Error _ -> true) then begin
      Hashtbl.replace found n ();
      out := (k, n) :: !out
    end in
  let rec stmt (s : A.stmt) = match s.s with
    | A.FunctionDef f -> add 'f' f.fname
    | A.ClassDef c -> add 'f' c.cname
    | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with A.Name n -> add 'v' n | _ -> ()) ts
    | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> add 'v' n
    | A.ImportFrom (Some from, als, _) when from <> "__future__" && from <> "typing" && from <> "typing_extensions" ->
      List.iter (fun (a : A.alias) ->
          let n = Option.value a.asname ~default:a.aname in
          if a.asname = Some a.aname then add ~again:true 'f' n else if listed <> None && listed_ n then add 'f' n) als
    | A.If (_, a, b) -> List.iter stmt a; List.iter stmt b
    | _ -> () in
  List.iter stmt body;
  List.rev_append !out (List.map (fun n -> ('f', n)) (Option.value (List.assoc_opt m more) ~default:[]))

(* The text that gives the modules [ms], one of dynamic code; [first]: the number of the first *)
let text ?(first = 0) ms =
  let b = Buffer.create 65536 in
  let line fmt = Printf.ksprintf (fun s -> Buffer.add_string b s; Buffer.add_char b '\n') fmt in
  List.iteri (fun i m ->
      let i = first + i in
      let names = names m in
      let own = List.map (fun (k, n) -> (k, n, writes m n, List.assoc_opt (m, n) left_out)) names in
      line "";
      line "";
      line "def _std%d(n):" i;
      line "    import %s as _m%d" m i;
      List.iter (fun from -> if List.exists (fun (_, _, w, _) -> match w with Some (f, _) -> f = from | None -> false) own then line "    import %s" from)
        (Syntax.Module_stores.re_flags :: List.map fst written);
      List.iter (fun (_, n, w, out) ->
          if out = None then begin
            line "    if n == %S:" n;
            match w with
            | Some (from, x) -> line "        return %s.%s" from x
            | None -> line "        return _m%d.%s" i n
          end) own;
      line "    return None";
      line "";
      line "";
      line "_provide(%S, %S, _std%d, None)" m
        (String.concat "" (List.map (fun (k, n, _, out) -> match out with Some why -> Printf.sprintf "x 0 %s %s;" n why | None -> Printf.sprintf "%c 0 %s ;" k n) own
                           @ List.map (fun s -> Printf.sprintf "m 0 %s %s.%s;" s m s) (Option.value (List.assoc_opt m submodules) ~default:[]))) i) ms;
  Buffer.contents b

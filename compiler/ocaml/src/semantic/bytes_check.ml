(* SPDX-License-Identifier: MIT *)
(* bytes and bytearray (COMPILER.md, "bytes and bytearray"): their constructors, methods and
   codecs, checked. The checker passes its own check of an expression ([chk]: Check_base.check_expr
   of the function's state), so that this module stays apart from its recursion. *)

open Hir
open Context
open Types
open Builtin_facts
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

let error = Syntax.Diag.error

type chk = ?expected:ty -> A.expr -> expr

let is_byte_seq = function TBytes | TByteArray -> true | _ -> false

(* The built-in memoryview (stdlib/snakehead_memoryview.py) *)
let is_view = Builtin_facts.is_view

(* A bytes-like argument that is a memoryview: its bytes, which the runtime's functions take *)
let bytes_of_view (x : expr) =
  match x.ty with
  | TClass c when is_view x.ty -> mk (Call (Method (Option.get (find_method c "_bytes")), [ x ], [ 0 ])) TBytes x.loc
  | _ -> x

let class_cpp = function TBytes -> "snakehead::bytes" | _ -> "snakehead::bytearray"

(* A bytearray's or a memoryview's bytes as they are now *)
let as_bytes (x : expr) = match x.ty with
  | TByteArray -> call_rt (runtime ~fails:false ~allocates:(Some "allocates a bytes") (CFunc "snakehead::bytes::of_view")) TBytes x.loc [ x ]
  | _ -> bytes_of_view x

let alloc_of = function TBytes -> "allocates a bytes" | TByteArray -> "allocates a bytearray" | TStr -> "allocates a str" | TList _ -> "allocates a list" | _ -> "allocates"

(* -- codecs -------------------------------------------------------------------------- *)

type codec = Utf8 | Ascii | Latin1

(* An encoding's name as CPython's codec registry finds it: lower case, then
   encodings.normalize_encoding (each run of characters other than letters, digits and '.' one
   '_', none at the start; a non-ASCII character counts as a letter, which CPython drops: each is
   taken so here), then encodings.aliases (the name, then with each '.' a '_'), then the codecs'
   own module names (a name with a '.' is no module). The three codecs the runtime has; None for
   any other. The runtime's lookup of a name given when the program runs is the same
   (runtime/src/bytes.cpp, codec_named). *)
let codec_of_name (name : string) =
  let b = Buffer.create (String.length name) in
  let gap = ref false in
  String.iter (fun c ->
      let c = Char.lowercase_ascii c in
      let kept = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '.' in
      if Char.code c >= 0x80 && Char.code c < 0xC0 then ()   (* a continuation byte *)
      else if kept || Char.code c >= 0xC0 then begin
        if !gap && Buffer.length b > 0 then Buffer.add_char b '_';
        gap := false;
        if kept then Buffer.add_char b c
      end else gap := true) name;
  let alias = function
    | "utf8" | "u8" | "utf" | "utf8_ucs2" | "utf8_ucs4" | "cp65001" -> Some Utf8
    | "646" | "ansi_x3.4_1968" | "ansi_x3_4_1968" | "ansi_x3.4_1986" | "cp367" | "csascii" | "ibm367" | "iso646_us"
    | "iso_646.irv_1991" | "iso_ir_6" | "us" | "us_ascii" -> Some Ascii
    | "8859" | "cp819" | "csisolatin1" | "ibm819" | "iso8859" | "iso8859_1" | "iso_8859_1" | "iso_8859_1_1987"
    | "iso_ir_100" | "l1" | "latin" | "latin1" -> Some Latin1
    | _ -> None in
  let n = Buffer.contents b in
  match alias n with
  | Some c -> Some c
  | None -> (
    match alias (String.map (fun c -> if c = '.' then '_' else c) n) with
    | Some c -> Some c
    | None when String.contains n '.' -> None
    | None -> (match n with "utf_8" -> Some Utf8 | "ascii" -> Some Ascii | "latin_1" -> Some Latin1 | _ -> None))

let codec_suffix = function Utf8 -> "utf8" | Ascii -> "ascii" | Latin1 -> "latin1"

(* How the codec is chosen: [Known], when compiling, for a literal name (or none: utf-8)
   the runtime has, with errors "strict" (or none); [Named], when the program runs, with the
   name and errors as str values (runtime: encode_named, decode_named), for a computed name or
   errors (a computed errors is warned of: cpython-may-diff). A literal name the runtime does not
   have is an error (CPython may have the codec: telling its names apart would need its list),
   and so is a literal errors naming a handler the runtime does not have. *)
type choice = Known of codec | Named of expr * expr

(* The error handlers the runtime applies *)
let handler_supported = function
  | "strict" | "ignore" | "replace" | "backslashreplace" | "surrogateescape" | "surrogatepass" -> true
  | _ -> false

let codec_choice (chk : chk) what loc (enc : A.expr option) (errs : A.expr option) =
  let strict =
    match errs with
    | None | Some { desc = A.Constant (A.Str "strict"); _ } -> true
    | Some { desc = A.Constant (A.Str s); loc } ->
      if handler_supported s then false
      else error loc "errors='%s' is not supported yet (Snakehead has 'strict', 'ignore', 'replace', 'backslashreplace', 'surrogateescape' and 'surrogatepass')" s
    | Some (e : A.expr) ->
      Syntax.Diag.warn Syntax.Diag.May_diff e.loc
        ~hint:"pass one of \"strict\", \"ignore\", \"replace\", \"backslashreplace\", \"surrogateescape\" or \"surrogatepass\" as a literal, or handle the error with try/except"
        "errors given when the program runs: Snakehead has the handlers \"strict\", \"ignore\", \"replace\", \"backslashreplace\", \"surrogateescape\" and \"surrogatepass\", so a CPython handler such as \"xmlcharrefreplace\" raises LookupError where CPython applies it";
      false in
  let known =
    match enc with
    | None -> Some Utf8
    | Some { desc = A.Constant (A.Str s); loc } -> (
      if String.contains s '\000' then error loc "the encoding's name holds a NUL (CPython raises ValueError: embedded null character)";
      match codec_of_name s with
      | Some c -> Some c
      | None ->
        error loc "unknown encoding: %s (Snakehead supports utf-8, ascii and latin-1, by any of CPython's names for them; a name given when the program runs is looked up then)" s)
    | Some _ -> None in
  match known with
  | Some c when strict -> Known c
  | _ ->
    let arg name default = function
      | None -> mk (Str default) TStr loc
      | Some (e : A.expr) ->
        let x = chk ~expected:TStr e in
        no_any x ("passing it to " ^ what);
        if x.ty <> TStr then error e.loc "%s argument '%s' must be str, not %s (CPython raises TypeError)" what name (ty_name x.ty);
        x in
    let name = arg "encoding" "utf-8" enc in
    Named (name, arg "errors" "strict" errs)

(* Arguments to named parameters, by position then by keyword, as CPython binds them. *)
let bind loc what (names : string list) (args : A.expr list) (kws : A.keyword list) =
  let slots = Array.make (List.length names) None in
  if List.length args > Array.length slots then error loc "%s takes at most %d argument(s)" what (Array.length slots);
  List.iteri (fun i a -> slots.(i) <- Some a) args;
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      | None -> error k.kloc "** arguments are not supported"
      | Some n -> (
        match List.find_index (( = ) n) names with
        | Some i when slots.(i) = None -> slots.(i) <- Some k.value
        | Some _ -> error k.kloc "%s got multiple values for argument '%s'" what n
        | None -> error k.kloc "%s got an unexpected keyword argument '%s'" what n)) kws;
  Array.to_list slots

(* s.encode(encoding, errors), bytes(s, encoding), bytearray(s, encoding): the encoder of the
   codec, or the one named when the program runs; a bytes (copied into a bytearray for one) *)
let encode loc (s : expr) choice (result : ty) =
  let b = match choice with
    | Known codec -> call_rt (runtime ~fails:true ~allocates:(Some "allocates a bytes") (CFunc ("snakehead::encode_" ^ codec_suffix codec))) TBytes loc [ s ]
    | Named (name, errs) -> call_rt (runtime ~fails:true ~allocates:(Some "allocates a bytes") (CFunc "snakehead::encode_named")) TBytes loc [ s; name; errs ] in
  if result = TBytes then b
  else call_rt (runtime ~allocates:(Some "allocates a bytearray") (CFunc "snakehead::bytearray::of_view")) TByteArray loc [ b ]

let str_encode (chk : chk) loc (s : expr) (args : A.expr list) kws =
  match bind loc "str.encode()" [ "encoding"; "errors" ] args kws with
  | [ enc; errs ] -> encode loc s (codec_choice chk "str.encode()" loc enc errs) TBytes
  | _ -> assert false

(* -- arguments ----------------------------------------------------------------------- *)

let int_arg (chk : chk) what (a : A.expr) =
  let x = chk ~expected:TInt a in
  no_any x ("passing it to " ^ what);
  expect_ty a.loc ~target:TInt x

(* a bytes-like argument: a bytes or a bytearray (the C++ takes either as a ByteView) *)
let byte_like (chk : chk) what (a : A.expr) =
  let x = bytes_of_view (chk a) in
  no_any x ("passing it to " ^ what);
  if not (is_byte_seq x.ty) then error a.loc "%s takes a bytes-like object (bytes or bytearray), not %s" what (ty_name x.ty);
  x

(* an int (a byte) or a bytes-like object: find(), index(), count(), `in` *)
let int_or_bytes (chk : chk) what (a : A.expr) =
  let x = bytes_of_view (widen (chk a)) in
  no_any x ("passing it to " ^ what);
  match x.ty with
  | TInt | TBool -> expect_ty a.loc ~target:TInt x
  | t when is_byte_seq t -> x
  | t -> error a.loc "%s takes an int or a bytes-like object (bytes or bytearray), not %s" what (ty_name t)

(* `x in b`: an int in range(256) (CPython's ValueError otherwise, an error) or a bytes-like part *)
let contains loc ~negated (b : expr) (x : expr) =
  let x = bytes_of_view x in
  (match x.ty with
   | TInt | TBool -> ()
   | t when is_byte_seq t -> ()
   | t -> error x.loc "`in` on a %s takes an int or a bytes-like object, not %s" (ty_name b.ty) (ty_name t));
  let has = call_rt_ (method_fact ~allocates:nothing ~writes:false ~fails:(not (is_byte_seq x.ty)) "contains") TBool loc [ b; x ] [ 1; 0 ] in
  if negated then mk (Not has) TBool loc else has

(* list[int] (or a tuple[int, ...]) where bytes(xs) and extend(xs) take ints *)
let int_list (x : expr) =
  match x.ty with
  | TList TInt -> Some x
  | TTupleOf TInt -> Some (as_seq x)
  | _ -> None

(* -- constructors -------------------------------------------------------------------- *)

(* bytes(), bytes(n), bytes(xs) of ints, bytes(b) of a bytes-like object, bytes(s, encoding[,
   errors]); bytearray(...) alike *)
let construct (chk : chk) loc (t : ty) (args : A.expr list) (kws : A.keyword list) =
  let name = ty_name t in
  let cls = class_cpp t in
  let rt ?(fails = false) fn xs = call_rt (runtime ~fails ~allocates:(Some (alloc_of t)) (CFunc (cls ^ fn))) t loc xs in
  match bind loc (name ^ "()") [ "source"; "encoding"; "errors" ] args kws with
  | [ None; None; None ] -> call_rt (runtime ~allocates:(Some (alloc_of t)) (CFunc cls)) t loc []
  | [ Some s; enc; errs ] when enc <> None || errs <> None ->
    let x = chk s in
    if x.ty <> TStr then error s.loc "%s() with an encoding takes a str, not %s" name (ty_name x.ty);
    if enc = None then error loc "string argument without an encoding (CPython raises TypeError)";
    encode loc x (codec_choice chk (name ^ "()") loc enc errs) t
  | [ Some s; None; None ] -> (
    let x = bytes_of_view (widen (chk s)) in
    no_any x ("passing it to " ^ name ^ "()");
    match x.ty with
    | TInt -> rt ~fails:true "::of_count" [ x ]
    | TStr -> error s.loc "string argument without an encoding (CPython raises TypeError): write %s(s, \"utf-8\") or s.encode()" name
    | ty when is_byte_seq ty || (match ty with TArray _ -> true | _ -> false) -> rt "::of_view" [ x ]
    | _ -> (
      match int_list x with
      | Some xs -> rt ~fails:true "::of_ints" [ xs ]
      | None -> error s.loc "%s() of a %s is not supported (an int, a list of ints, bytes, bytearray or a str with an encoding is)" name (ty_name x.ty)))
  | _ -> error loc "%s() takes a source, then an encoding and errors" name

(* bytes.fromhex(s), bytearray.fromhex(s) *)
let fromhex (chk : chk) loc (t : ty) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s.fromhex() takes no keyword arguments" (ty_name t);
  match args with
  | [ a ] ->
    let x = chk a in
    let x = if x.ty = TAny && dynamic_now () then dyn_to a.loc ~target:TStr x else x in
    if x.ty <> TStr then error a.loc "%s.fromhex() takes a str here, not %s" (ty_name t) (ty_name x.ty);
    call_rt (runtime ~fails:true ~allocates:(Some (alloc_of t)) (CFunc (class_cpp t ^ "::fromhex"))) t loc [ x ]
  | _ -> error loc "%s.fromhex() takes exactly one argument" (ty_name t)

(* int.from_bytes(b[i : i + 4], "little"): those bytes of [b] read as a word where they are all there, else [whole],
   the call as written. For a bytes (which no thread changes) in a local, a width of 1 to 8 (as many as an int
   that wraps holds) and a constant order. *)
let word ~own hold (source : expr) (byteorder : expr) (is_signed : expr) (whole : expr) : expr =
  let loc = whole.loc in
  let plain, again = Struct_expand.(plain ~own, again) in
  let widest signed = if !Syntax.Int_mode.bigint then 8L else Int64.of_int ((Syntax.Int_mode.word_bits () / 8) - if signed then 0 else 1) in
  let split (x : expr) = match x.e with
    | Int n -> (None, n)
    | Arith (Syntax.Ast.Add, a, { e = Int n; _ }) -> (Some a, n)
    | _ -> (Some x, 0L) in
  let rec same (a : expr) (b : expr) = match a.e, b.e with
    | Local v, Local w -> v == w
    | Int m, Int n -> m = n
    | Arith (o, a, b), Arith (o', a', b') -> o = o' && same a a' && same b b'
    | _ -> false in
  match source.e, byteorder.e, is_signed.e with
  | Call (Builtin { info = { bcall = CMethod "slice"; _ }; _ }, [ ({ ty = TBytes; _ } as b); lo; hi ], _), Str (("little" | "big") as order), Bool signed
    when plain b && plain lo && plain hi ->
    let (at, m), (upto, n) = (split lo, split hi) in
    let k = Int64.sub n m in
    let same_base = match at, upto with None, None -> true | Some a, Some b -> same a b | _ -> false in
    if same_base && k >= 1L && k <= widest signed then
      let k = Int64.to_int k in
      let read = call_rt (runtime ~allocates:nothing (CFunc (if signed then "snakehead::structs::read_int" else "snakehead::structs::read_uint"))) TInt loc
          [ again b; again lo; Struct_expand.int loc k; Struct_expand.flag loc (order = "little") ] in
      (* (a slice has no more bytes than that, which the mask says to the range rules) *)
      let whole = if signed || k > 6 then whole
        else mk (Arith (Syntax.Ast.BitAnd, whole, mk (Int (Int64.sub (Int64.shift_left 1L (8 * k)) 1L)) TInt loc)) TInt loc in
      match Struct_expand.choose hold "word" loc (Struct_expand.inside loc lo (Struct_expand.len loc (again b)) k) read whole with
      | { e = Local v; _ }, set -> mk (Comp (set, v)) TInt loc
      | _ -> assert false
    else whole
  | _ -> whole

(* bytes.maketrans(a, b), bytearray.maketrans(a, b): a table of 256 bytes, a bytes of either *)
let maketrans (chk : chk) loc (t : ty) (args : A.expr list) (kws : A.keyword list) =
  let what = ty_name t ^ ".maketrans()" in
  if kws <> [] then error loc "%s takes no keyword arguments" what;
  match args with
  | [ a; b ] ->
    let a = byte_like chk what a in
    let b = byte_like chk what b in
    call_rt (runtime ~fails:true ~allocates:(Some (alloc_of TBytes)) (CFunc "snakehead::bytes_maketrans")) TBytes loc [ a; b ]
  | _ -> error loc "%s takes exactly two arguments" what

(* int.from_bytes(bytes, byteorder="big", *, signed=False) of a bytes-like object or of ints, which are
   made a bytes first as CPython does; the arguments are evaluated as written *)
let int_from_bytes (chk : chk) ~own hold loc (args : A.expr list) (kws : A.keyword list) =
  let what = "int.from_bytes()" in
  if List.length args > 2 then error loc "%s takes at most 2 positional arguments" what;
  let slots = bind loc what [ "bytes"; "byteorder"; "signed" ] args kws in
  let written = List.filter_map Fun.id (List.mapi (fun i a -> Option.map (fun (a : A.expr) -> ((a.loc.line, a.loc.col), i)) a) slots) in
  let order = List.map snd (List.sort compare written) in
  let typed i ty default = match List.nth slots i with
    | None -> mk default ty loc
    | Some (a : A.expr) ->
      let x = chk ~expected:ty a in
      no_any x ("passing it to " ^ what);
      expect_ty a.loc ~target:ty x in
  let source = match List.nth slots 0 with
    | None -> error loc "%s missing required argument 'bytes' (CPython raises TypeError)" what
    | Some a -> (
      let x = bytes_of_view (widen (chk a)) in
      no_any x ("passing it to " ^ what);
      if is_byte_seq x.ty then x
      else match int_list x with
        | Some xs -> call_rt (runtime ~fails:true ~allocates:(Some (alloc_of TBytes)) (CFunc "snakehead::bytes::of_ints")) TBytes a.loc [ xs ]
        | None -> error a.loc "%s of a %s is not supported (bytes, bytearray or a list of ints is)" what (ty_name x.ty)) in
  let byteorder = typed 1 TStr (Str "big") in
  let signed = typed 2 TBool (Bool false) in
  word ~own hold source byteorder signed @@
  call_rt_ (runtime ~fails:true ~allocates:(Some "may allocate a big int") (CFunc "snakehead::int_from_bytes")) TInt loc
    [ source; byteorder; signed ] (order @ List.filter (fun i -> not (List.mem i order)) [ 0; 1; 2 ])

(* -- methods ------------------------------------------------------------------------- *)

let call_method loc (b : expr) ret name ~writes ~fails ~allocates (xs : expr list) =
  call_rt (method_fact ~allocates ~writes ~fails name) ret loc (b :: xs)

(* A method of a bytes or a bytearray [b] (of type [t]) *)
let method_call (chk : chk) loc (b : expr) (t : ty) attr (args : A.expr list) (kws : A.keyword list) =
  let what = Printf.sprintf "%s.%s()" (ty_name t) attr in
  let no_kws () = if kws <> [] then error loc "%s takes no keyword arguments" what in
  let alloc = alloc_of t in
  let bounds rest = List.map (int_arg chk what) rest in
  match (attr, t) with
  | "decode", _ -> (
    match bind loc what [ "encoding"; "errors" ] args kws with
    | [ enc; errs ] -> (
      match codec_choice chk what loc enc errs with
      | Known c -> call_method loc b TStr ("decode_" ^ codec_suffix c) ~writes:false ~fails:(c <> Latin1) ~allocates:(Some "allocates a str") []
      | Named (name, errs) -> call_method loc b TStr "decode_named" ~writes:false ~fails:true ~allocates:(Some "allocates a str") [ name; errs ])
    | _ -> assert false)
  | "hex", _ ->
    no_kws ();
    if args <> [] then error loc "%s with a separator is not supported yet" what;
    call_method loc b TStr "hex" ~writes:false ~fails:false ~allocates:(Some "allocates a str") []
  | ("find" | "index" | "count"), _ -> (
    no_kws ();
    match args with
    | part :: (([] | [ _ ] | [ _; _ ]) as rest) ->
      let p = int_or_bytes chk what part in
      call_method loc b TInt attr ~allocates:nothing ~writes:false ~fails:(attr = "index" || not (is_byte_seq p.ty)) (p :: bounds rest)
    | _ -> error loc "%s takes one to three arguments" what)
  | ("startswith" | "endswith"), _ -> (
    no_kws ();
    match args with
    | { desc = A.Tuple _; loc = l } :: _ -> error l "%s of a tuple is not supported yet" what
    | part :: (([] | [ _ ] | [ _; _ ]) as rest) ->
      call_method loc b TBool attr ~allocates:nothing ~writes:false ~fails:false (byte_like chk what part :: bounds rest)
    | _ -> error loc "%s takes one to three arguments" what)
  | "split", _ -> (
    match bind loc what [ "sep"; "maxsplit" ] args kws with
    | [ (None | Some { desc = A.Constant A.None_; _ }); None ] -> call_method loc b (TList t) "split" ~writes:false ~fails:false ~allocates:(Some "allocates a list") []
    | [ (None | Some { desc = A.Constant A.None_; _ }); Some n ] ->
      call_method loc b (TList t) "split_whitespace" ~writes:false ~fails:false ~allocates:(Some "allocates a list") [ int_arg chk what n ]
    | [ Some sep; n ] ->
      call_method loc b (TList t) "split" ~writes:false ~fails:true ~allocates:(Some "allocates a list")
        (byte_like chk what sep :: Option.to_list (Option.map (int_arg chk what) n))
    | _ -> assert false)
  | "join", _ -> (
    no_kws ();
    match args with
    | [ a ] ->
      let x = as_seq (match a.desc with A.List [] -> chk ~expected:(TList TBytes) a | _ -> chk a) in
      (match x.ty with
       | TList e when is_byte_seq e -> ()
       | ty -> error a.loc "%s takes a list of bytes or of bytearrays here, not %s" what (ty_name ty));
      call_method loc b t "join" ~writes:false ~fails:false ~allocates:(Some alloc) [ x ]
    | _ -> error loc "%s takes exactly one argument" what)
  | "replace", _ -> (
    match bind loc what [ "old"; "new"; "count" ] args kws with
    | [ Some o; Some n; c ] ->
      call_method loc b t "replace" ~writes:false ~fails:false ~allocates:(Some alloc)
        ([ byte_like chk what o; byte_like chk what n ] @ Option.to_list (Option.map (int_arg chk what) c))
    | _ -> error loc "%s takes two or three arguments" what)
  | ("strip" | "lstrip" | "rstrip"), _ -> (
    no_kws ();
    match args with
    | [] | [ { desc = A.Constant A.None_; _ } ] -> call_method loc b t attr ~writes:false ~fails:false ~allocates:(Some alloc) []
    | [ a ] -> call_method loc b t attr ~writes:false ~fails:false ~allocates:(Some alloc) [ byte_like chk what a ]
    | _ -> error loc "%s takes at most one argument" what)
  | ("upper" | "lower"), _ ->
    no_kws ();
    if args <> [] then error loc "%s takes no arguments" what;
    call_method loc b t attr ~writes:false ~fails:false ~allocates:(Some alloc) []
  | "translate", _ -> (
    let deleted (d : A.expr) = byte_like chk what d in
    let deletes = match args, kws with
      | [ _ ], [] -> None
      | [ _; d ], [] | [ _ ], [ { arg = Some "delete"; value = d; _ } ] -> Some d
      | _ -> error loc "%s takes a table (or None) and the bytes to delete" what in
    match (List.hd args).desc, deletes with
    | A.Constant A.None_, d ->
      let d = match d with None -> mk (Bytes "") TBytes loc | Some d -> deleted d in
      call_method loc b t "delete_bytes" ~writes:false ~fails:false ~allocates:(Some alloc) [ d ]
    | _, d ->
      let table = byte_like chk what (List.hd args) in
      call_method loc b t "translate" ~writes:false ~fails:true ~allocates:(Some alloc) (table :: List.map deleted (Option.to_list d)))
  (* a bytearray's own *)
  | "append", TByteArray -> (
    no_kws ();
    match args with
    | [ a ] -> call_method loc b TNone "append" ~writes:true ~fails:true ~allocates:(Some "grows a bytearray, which can allocate") [ int_arg chk what a ]
    | _ -> error loc "%s takes exactly one argument" what)
  | "extend", TByteArray -> (
    no_kws ();
    match args with
    | [ a ] ->
      let x = bytes_of_view (chk a) in
      no_any x ("passing it to " ^ what);
      let x = if is_byte_seq x.ty then x
        else match int_list x with
          | Some xs -> xs
          | None -> error a.loc "%s takes bytes, a bytearray or a list of ints here, not %s" what (ty_name x.ty) in
      call_method loc b TNone "extend" ~writes:true ~fails:(Ffi.in_use () || not (is_byte_seq x.ty)) ~allocates:(Some "grows a bytearray, which can allocate") [ x ]
    | _ -> error loc "%s takes exactly one argument" what)
  | "pop", TByteArray -> (
    no_kws ();
    match args with
    | [] -> call_method loc b TInt "pop" ~allocates:nothing ~writes:true ~fails:true []
    | [ i ] -> call_method loc b TInt "pop" ~allocates:nothing ~writes:true ~fails:true [ int_arg chk what i ]
    | _ -> error loc "%s takes at most one argument" what)
  | "insert", TByteArray -> (
    no_kws ();
    match args with
    | [ i; x ] ->
      call_method loc b TNone "insert" ~writes:true ~fails:true ~allocates:(Some "grows a bytearray, which can allocate")
        [ int_arg chk what i; int_arg chk what x ]
    | _ -> error loc "%s takes exactly two arguments" what)
  | "remove", TByteArray -> (
    no_kws ();
    match args with
    | [ x ] -> call_method loc b TNone "remove" ~allocates:nothing ~writes:true ~fails:true [ int_arg chk what x ]
    | _ -> error loc "%s takes exactly one argument" what)
  | ("clear" | "reverse"), TByteArray ->
    no_kws ();
    if args <> [] then error loc "%s takes no arguments" what;
    call_method loc b TNone attr ~allocates:nothing ~writes:true ~fails:(attr = "clear" && Ffi.in_use ()) []
  | "copy", TByteArray ->
    no_kws ();
    if args <> [] then error loc "%s takes no arguments" what;
    call_method loc b TByteArray "copy" ~writes:false ~fails:false ~allocates:(Some alloc) []
  | ("append" | "extend" | "pop" | "insert" | "remove" | "clear" | "reverse" | "copy"), _ ->
    error loc "bytes has no method %s (a bytes cannot be changed; a bytearray can)" attr
  | _ -> error loc "%s is not supported yet" what

(* -- operators ----------------------------------------------------------------------- *)

(* a + b (of the left operand's type), a * n, n * a; None for other operands *)
let binop loc op (a : expr) (b : expr) =
  let b = if op = A.Add && is_byte_seq a.ty then bytes_of_view b else b in
  match (op, a.ty, b.ty) with
  | A.Add, ta, tb when is_byte_seq ta && is_byte_seq tb -> Some (mk (Arith (A.Add, a, b)) ta loc)
  | A.Mult, ta, TInt when is_byte_seq ta -> Some (mk (Arith (A.Mult, a, b)) ta loc)
  | A.Mult, TInt, tb when is_byte_seq tb -> Some (mk (Arith (A.Mult, a, b)) tb loc)
  | _ -> None

(* b[i] (an int) and its slices (of its type) *)
let index loc (v : expr) (i : expr) =
  if i.ty <> TInt then error i.loc "a %s index must be an int" (ty_name v.ty);
  mk (Index (v, i)) TInt loc

let slice loc (v : expr) (lo : expr) (hi : expr) =
  call_rt_ (runtime ~allocates:(Some (alloc_of v.ty)) (CMethod "slice")) v.ty loc [ v; lo; hi ] [ 0; 1; 2 ]

let slice_step loc (v : expr) (lo : expr) (hi : expr) (st : expr) =
  call_rt_ (runtime ~fails:true ~allocates:(Some (alloc_of v.ty)) (CMethod "slice")) v.ty loc [ v; lo; hi; st ] [ 0; 1; 2; 3 ]

(* list(b): its bytes as ints *)
let to_list loc (x : expr) = call_rt (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "to_list") (TList TInt) loc [ x ]

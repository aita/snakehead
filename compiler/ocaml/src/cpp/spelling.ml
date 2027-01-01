(* SPDX-License-Identifier: MIT *)
(* How generated C++ writes names (docs/design/readable-cpp.md, "Names"). The passes and the lowering write each in
   full; the printer (Emit) gives every line of a module's namespace its short names, by what is computed here:

   - snakehead:: is py:: (namespace py = snakehead;);
   - a type of the runtime's (short_types) stands alone, by a using-declaration, unless the module has something else of
     that name: any name of its own that code could take for it, a local too, or one of a class it derives from;
   - ::snk::shop::total, of the module shop itself, is shop::total: a call without its namespace would look for the
     function by its arguments too;
   - a local that the compiler named after its place (snk_h_v_i_26_15) has the program's name again. *)

open Cpp

let starts p s = String.starts_with ~prefix:p s
let is_ident_char c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_'
let is_digit c = c >= '0' && c <= '9'

(* Whether [s] stands in [text] at [p] (nothing is copied: this is asked at every character) *)
let is_at text p s =
  let k = String.length s in
  let rec same i = i = k || (text.[p + i] = s.[i] && same (i + 1)) in
  p >= 0 && p + k <= String.length text && same 0

module Name_set = Set.Make (String)

let short_types =
  Name_set.of_list
    [ "Any"; "Int"; "Iterator"; "Generator"; "Object"; "Optional"; "bytearray"; "bytes"; "dict"; "fn"; "frozenset"; "list"; "none"; "set"; "str";
      "tuple_of";
      "ArithmeticError"; "AssertionError"; "AttributeError"; "BaseException"; "BlockingIOError"; "BrokenPipeError"; "BufferError";
      "ChildProcessError"; "ConnectionAbortedError"; "ConnectionError"; "ConnectionRefusedError"; "ConnectionResetError"; "EOFError";
      "Exception"; "FileExistsError"; "FileNotFoundError"; "FloatingPointError"; "GeneratorExit"; "ImportError"; "IndexError";
      "InterruptedError"; "IsADirectoryError"; "KeyError"; "KeyboardInterrupt"; "LookupError"; "MemoryError"; "ModuleNotFoundError";
      "NameError"; "NotADirectoryError"; "NotImplementedError"; "OSError"; "OverflowError"; "PermissionError"; "ProcessLookupError";
      "RecursionError"; "ReferenceError"; "RuntimeError"; "StopIteration"; "SystemExit"; "TimeoutError"; "TypeError"; "UnboundLocalError";
      "UnicodeDecodeError"; "UnicodeEncodeError"; "UnicodeError"; "ValueError"; "ZeroDivisionError" ]

(* -- a line of C++ by its words ---------------------------------------------------------- *)

(* The words of a text outside its literals and its comment, each with where it starts and ends: [f start stop kind]. *)
type kind =
  | Free  (** a name looked up where it stands *)
  | Runtime  (** X of snakehead::X; the word starts at snakehead *)
  | Other  (** a member, or a name of another namespace *)

let words f text =
  let n = String.length text in
  let is_at p s = is_at text p s in
  let rec stop i = if i < n && is_ident_char text.[i] then stop (i + 1) else i in
  let rec go i quote =
    if i < n then
      let c = text.[i] in
      if quote then go (if c = '\\' then i + 2 else i + 1) (c <> '"')
      else if c = '"' then go (i + 1) true
      else if c = '\'' && i + 2 < n && text.[i + 1] <> '\\' && text.[i + 2] = '\'' then go (i + 3) false
      else if c = '\'' && i + 3 < n && text.[i + 1] = '\\' && text.[i + 3] = '\'' then go (i + 4) false
      else if is_at i "// " && (i = 0 || text.[i - 1] = ' ' || text.[i - 1] = '\n') then
        (match String.index_from_opt text i '\n' with Some k -> go k false | None -> ())
      else if is_ident_char c then begin
        let e = stop i in
        if is_digit c then go e false
        else if is_at (i - 2) "::" || is_at (i - 2) "->" || (is_at (i - 1) "." && not (is_at (i - 3) "...")) then (f i e Other; go e false)
        else if String.sub text i (e - i) = "snakehead" && is_at e "::" && stop (e + 2) > e + 2 then begin
          let e = stop (e + 2) in
          f i e Runtime;
          go e false
        end
        else (f i e Free; go e false)
      end
      else go (i + 1) false in
  go 0 false

(* -- T | None ---------------------------------------------------------------------------- *)

(* A type T | None as snakehead::Optional<T>, and how one is made, in a line of C++ or a part of one; what stands in a string
   literal or behind // is left. *)
let optional_open = "std::variant<"

let optionals text =
  let n = String.length text in
  let is_at p s = is_at text p s in
  let rec has i = i + 13 <= n && (is_at i optional_open || has (i + 1)) in
  if not (has 0) then text
  else begin
    let buf = Buffer.create n in
    (* the end of a type's argument list that starts at [i], and its commas *)
    let args i =
      let rec go i depth commas =
        if i >= n then None
        else match text.[i] with
          | '<' | '(' | '[' | '{' -> go (i + 1) (depth + 1) commas
          | '>' when text.[i - 1] = '-' -> go (i + 1) depth commas
          | '>' when depth = 0 -> Some (i, List.rev commas)
          | '>' | ')' | ']' | '}' -> go (i + 1) (depth - 1) commas
          | ',' when depth = 0 -> go (i + 1) depth (i :: commas)
          | _ -> go (i + 1) depth commas in
      go i 0 [] in
    let rec go i stop quote =
      if i < stop then
        let c = text.[i] in
        if quote then begin
          Buffer.add_char buf c;
          if c = '\\' && i + 1 < stop then (Buffer.add_char buf text.[i + 1]; go (i + 2) stop true) else go (i + 1) stop (c <> '"')
        end
        else if c = '"' then (Buffer.add_char buf c; go (i + 1) stop true)
        else if is_at i " // " then Buffer.add_string buf (String.sub text i (stop - i))
        else if is_at i optional_open then
          match args (i + 13) with
          | Some (close, [ comma ]) when close < stop && String.sub text comma (close - comma) = ", std::monostate" ->
            Buffer.add_string buf "snakehead::Optional<";
            go (i + 13) comma false;
            Buffer.add_char buf '>';
            let tag of_ word k = if is_at (close + 1) of_ then Some (word, close + 1 + String.length of_) else k in
            (match tag "{std::in_place_index<0>" "{snakehead::some" (tag "{std::in_place_index<1>" "{snakehead::nothing" None) with
             | Some (word, next) -> Buffer.add_string buf word; go next stop false
             | None -> go (close + 1) stop false)
          | _ -> Buffer.add_string buf optional_open; go (i + 13) stop false
        else (Buffer.add_char buf c; go (i + 1) stop false) in
    go 0 n false;
    Buffer.contents buf
  end

(* -- names for long unions ------------------------------------------------------------------- *)

(* The unions of many members have names in a large module's namespace (Split.parts): std::variant<...> written out is most of
   its text, a union of 30 classes at each of ten thousand places. By their text in full; empty for another module. *)
let unions : (string, string) Hashtbl.t = Hashtbl.create 16
let many = 8

(* The end of the type that starts at [i] with std::variant<, and how many commas are between its members *)
let union_end text i =
  let n = String.length text in
  let rec go i depth commas =
    if i >= n then None
    else match text.[i] with
      | '<' | '(' | '[' | '{' -> go (i + 1) (depth + 1) commas
      | '>' when text.[i - 1] = '-' -> go (i + 1) depth commas
      | '>' when depth = 0 -> Some (i + 1, commas)
      | '>' | ')' | ']' | '}' -> go (i + 1) (depth - 1) commas
      | ',' when depth = 0 -> go (i + 1) depth (commas + 1)
      | _ -> go (i + 1) depth commas in
  go (i + String.length optional_open) 0 0

(* f start stop of each union of many members, the outer ones first; what it says true to is not looked into *)
let unions_in f text =
  let n = String.length text and k = String.length optional_open in
  let rec go i =
    if i + k <= n then
      if text.[i] = 's' && is_at text i optional_open then
        match union_end text i with
        | Some (stop, commas) when commas >= many && f i stop -> go stop
        | _ -> go (i + k)
      else go (i + 1) in
  go 0

let with_unions text =
  if Hashtbl.length unions = 0 then text
  else begin
    let buf = Buffer.create (String.length text) and last = ref 0 in
    unions_in (fun i stop -> match Hashtbl.find_opt unions (String.sub text i (stop - i)) with
        | Some name ->
          Buffer.add_string buf (String.sub text !last (i - !last)); Buffer.add_string buf name; last := stop; true
        | None -> false) text;
    if !last = 0 then text
    else (Buffer.add_string buf (String.sub text !last (String.length text - !last)); Buffer.contents buf)
  end

(* -- the short names --------------------------------------------------------------------- *)

(* What is in force: the names of the namespace being printed, and the new names of the locals of the function. *)
let names : names option ref = ref None
let locals : (string, string) Hashtbl.t = Hashtbl.create 16

let local name = Option.value (Hashtbl.find_opt locals name) ~default:name

let respell_part text =
  let text = optionals (if !names = None then text else with_unions text) in
  if !names = None && Hashtbl.length locals = 0 then text
  else begin
    let n = String.length text in
    let bare, alias, own = match !names with
      | Some s -> ((if starts "using snakehead::" text then Name_set.empty else s.bare), s.alias, if s.own then Some s.ns else None)
      | None -> (Name_set.empty, false, None) in
    let buf = Buffer.create n and last = ref 0 in
    let put upto text' next = Buffer.add_substring buf text !last (upto - !last); Buffer.add_string buf text'; last := next in
    words (fun i e kind ->
        match kind with
        | Runtime ->
          let x = String.sub text (i + 11) (e - i - 11) in
          if Name_set.mem x bare then put i x e else if alias then put i ("py::" ^ x) e
        | Free -> (match Hashtbl.find_opt locals (String.sub text i (e - i)) with Some name -> put i name e | None -> ())
        | Other -> (
          (* ::snk::shop::total: the word is snk *)
          match own with
          | Some ns when e - i = 3 && i >= 2 && (i < 3 || not (is_ident_char text.[i - 3] || text.[i - 3] = '>'))
                         && i + String.length ns + 2 <= n && String.sub text i (String.length ns + 2) = ns ^ "::" ->
            let k = String.rindex ns ':' + 1 in
            put (i - 2) (String.sub ns k (String.length ns - k)) (i + String.length ns)
          | _ -> ())) text;
    Buffer.add_substring buf text !last (n - !last);
    Buffer.contents buf
  end

(* What stands between these two in a text (or after the first) keeps its full names: in_full. *)
(* (not those of the printer's own marks: Emit) *)
let full_from = '\006' and full_to = '\007'

let rec respell text =
  match String.index_opt text full_from with
  | None -> respell_part text
  | Some i ->
    let n = String.length text in
    let j = Option.value (String.index_from_opt text i full_to) ~default:n in
    let rest = if j + 1 < n then respell (String.sub text (j + 1) (n - j - 1)) else "" in
    respell_part (String.sub text 0 i) ^ optionals (String.sub text (i + 1) (j - i - 1)) ^ rest

(* -- what a file has ---------------------------------------------------------------------- *)

(* Every text of a declaration's that is C++ (no comment): [f]; the reads of an Optional's value and the Nones: [mark]. *)
let rec expr_texts f mark e =
  let go = expr_texts f mark in
  match e with
  | Id s -> f s
  | Line _ -> ()
  | Call (g, xs) -> go g; List.iter go xs
  | Bin (_, a, b) | Index (a, b) -> go a; go b
  | Un (_, a) | Dot (a, _) | Arrow (a, _) | Post (_, a) -> go a
  | Lined (id, a) -> mark id; go a
  | Cond (a, b, c) -> go a; go b; go c
  | Braced (t, xs) -> Option.iter f t; List.iter go xs
  | Rows (make, row, xs) -> f make; f row; List.iter go xs

let init_texts f mark = function
  | NoInit -> ()
  | Eq e -> expr_texts f mark e
  | Brace es -> List.iter (expr_texts f mark) es

let rec stmt_texts f mark (x : stmt) =
  let ex = expr_texts f mark and block = List.iter (stmt_texts f mark) in
  match x.st with
  | Comment _ | Blank | Return None | Break | Continue | Case _ | Test (TCheck _ | TPass | TSafepoint _) -> ()
  | Decl (t, n, i) -> f t; f n; init_texts f mark i
  | ExprS e | Return (Some e) | Test (TRequire (e, _) | TMissed (e, _) | TRaise (e, _)) -> ex e
  | If (c, a, b) -> ex c; block a; block b
  | Check (c, s) -> ex c; stmt_texts f mark s
  | While (c, a) | Switch (c, a) -> ex c; block a
  | For (h, a) -> Option.iter f h.ftype; f h.fvar; ex h.fstart; ex h.fcond; ex h.fstep; block a
  | ForEach (t, n, r, a) -> f t; f n; ex r; block a
  | Block a -> block a
  | TryGuard (a, hs, e, fin) ->
    block a;
    List.iter (fun (ts, v, h) -> List.iter f ts; Option.iter f v; block h) hs;
    Option.iter block e;
    Option.iter block fin
  | WithGuard (m, t, v, a, b, _) -> ex m; f t; Option.iter f v; block a; block b

let func_texts f mark (fn : func) =
  f fn.prefix; f fn.ret; f fn.name;
  List.iter f fn.params;
  List.iter (fun (n, e) -> f n; expr_texts f mark e) fn.inits;
  List.iter (stmt_texts f mark) fn.body

(* [bodies]: the functions' too *)
let rec decl_texts ~bodies f mark d =
  let func (fn : func) = if bodies then func_texts f mark fn else (f fn.ret; f fn.name; List.iter f fn.params) in
  match d with
  | DComment _ | DBlank -> ()
  | DText t -> if not (starts "#" t) then f t
  | DStruct (_, n, base, ms, _) ->
    f n;
    Option.iter f base;
    List.iter (function
        | MField (t, n, i) -> f t; f n; init_texts f mark i
        | MText t -> f t
        | MFunc fn -> func fn
        | MBlank -> ()) ms
  | DFunc fn -> func fn
  | DNamespace (_, _, ds) -> List.iter (decl_texts ~bodies f mark) ds

(* About how many characters the declaration is, its names in full *)
let text_size d =
  let n = ref 0 in
  decl_texts ~bodies:true (fun t -> n := !n + String.length t) ignore d;
  !n

(* The unions of many members that a module's header writes often, and those its source does (what its header names stands there
   too): their definitions, for each. A name for the header is chosen by the header alone, so that an edit of a body changes no
   header. They stand before the module's own classes, of which those they have are declared first; one of another name of the
   module's own (a template's class, an Enum) is written out. [large]: a source in parts, which names each it writes. *)
let source_union = "snk_union_s"
let name_unions ~large (header : file) (sources : file list) : decl list * decl list =
  Hashtbl.reset unions;
  let structs = Hashtbl.create 16 in
  let rec classes = function
    | DStruct (_, n, _, _, _) when n <> "" && String.for_all is_ident_char n -> Hashtbl.replace structs n ()
    | DNamespace (_, _, ds) -> List.iter classes ds
    | _ -> () in
  List.iter classes header.decls;
  let known = [ "std"; "const"; "void"; "bool"; "double" ] in
  (* the module's own classes it has, or None where it has another name of the module's own *)
  let own text =
    let names = ref (Some []) in
    words (fun i e kind ->
        let x = String.sub text i (e - i) in
        if kind = Free && not (is_digit x.[0] || List.mem x known) then
          names := match !names with
            | Some l when Hashtbl.mem structs x -> Some (if List.mem x l then l else x :: l)
            | _ -> None) text;
    !names in
  let find prefix least (files : file list) =
    let uses = Hashtbl.create 16 and order = ref [] in
    let rec note text =
      unions_in (fun i stop ->
          let u = String.sub text i (stop - i) in
          (match Hashtbl.find_opt uses u with
           | Some n -> incr n
           | None -> if not (Hashtbl.mem unions u) then (Hashtbl.replace uses u (ref 1); order := u :: !order));
          note (String.sub u 1 (String.length u - 1));
          true) text in
    List.iter (fun (f : file) -> List.iter (decl_texts ~bodies:true note ignore) f.decls) files;
    let n = ref 0 and declared = Hashtbl.create 16 in
    List.concat_map (fun u ->
        if !(Hashtbl.find uses u) < least then []
        else match own u with
          | None -> []
          | Some mine ->
            incr n;
            let name = Printf.sprintf "%s%d" prefix !n in
            Hashtbl.replace unions u name;
            let first = List.filter (fun x -> not (Hashtbl.mem declared x)) (List.rev mine) in
            List.iter (fun x -> Hashtbl.replace declared x ()) first;
            List.map (fun x -> DText (Printf.sprintf "struct %s;" x)) first
            @ [ DText (Printf.sprintf "using %s = %c%s%c;" name full_from u full_to) ]) (List.rev !order) in
  let least = if large then 1 else 8 in
  let of_header = find "snk_union_" least [ header ] in
  (of_header, find source_union least sources)

(* once the sources are printed, for the header, which has none of theirs *)
let forget_source_unions () = Hashtbl.filter_map_inplace (fun _ name -> if starts source_union name then None else Some name) unions

type found = {
  mutable free : Name_set.t;  (** the names it looks up where they stand, those it declares among them *)
  mutable runtime : Name_set.t;  (** X of each snakehead::X *)
  mutable types : Name_set.t;  (** the types it declares *)
  mutable reads_optional : bool;
}

let nothing () = { free = Name_set.empty; runtime = Name_set.empty; types = Name_set.empty; reads_optional = false }

let look (found : found) text =
  let text = optionals text in
  let before = ref "" in
  words (fun i e kind ->
      (match kind with
       | Runtime -> found.runtime <- Name_set.add (String.sub text (i + 11) (e - i - 11)) found.runtime
       | Free ->
         let x = String.sub text i (e - i) in
         found.free <- Name_set.add x found.free;
         if List.mem !before [ "struct"; "class"; "enum"; "using"; "typename"; "concept" ] then found.types <- Name_set.add x found.types
       | Other -> ());
      before := String.sub text i (e - i)) text

let mark (found : found) id =
  if id = mark_optional then found.reads_optional <- true;
  if id = mark_none then found.runtime <- Name_set.add "none" found.runtime

let of_decls ~bodies ds =
  let found = nothing () in
  let rec struct_names = function
    | DStruct (_, n, _, _, _) ->
      let n = match String.rindex_opt n '>' with Some k when starts "template" n && k + 1 < String.length n -> String.sub n (k + 1) (String.length n - k - 1) | _ -> n in
      look found ("struct " ^ String.trim n)
    | DNamespace (_, _, ds) -> List.iter struct_names ds
    | _ -> () in
  List.iter struct_names ds;
  List.iter (decl_texts ~bodies (look found) (mark found)) ds;
  found

(* A module for the names of others: its namespace, what its declarations have (no function's body: a change of one
   changes nothing outside its file), and the namespaces of the classes its own derive from. *)
type module_ = { ns : string; declared : found; bases : string list }

let module_of ~ns (f : file) =
  let bases = ref [] in
  let rec go = function
    | DStruct (_, _, Some b, _, _) -> bases := b :: !bases
    | DNamespace (_, _, ds) -> List.iter go ds
    | _ -> () in
  List.iter go f.decls;
  { ns; declared = of_decls ~bodies:false f.decls; bases = List.rev !bases }

let contains s sub =
  let n = String.length s and k = String.length sub in
  let rec go i = i + k <= n && ((k = 0 || s.[i] = sub.[0]) && String.sub s i k = sub || go (i + 1)) in
  go 0

(* Does the [text] of a unit whose modules' namespaces are [within] name something of the namespace [ns]: in full, or by
   the short name of a package's own (::snk::re::_engine:: is re::_engine:: in snk::re; [respell])? *)
let mentions ~within text ns =
  contains text ("::" ^ ns ^ "::")
  || List.exists (fun own ->
      starts (own ^ "::") ns
      && let k = match String.rindex_opt own ':' with Some k -> k + 1 | None -> 0 in
      contains text (String.sub ns k (String.length ns - k) ^ "::")) within

(* The names that hide a type of the runtime's in module [m]: its own, those of the modules whose classes it derives from, and
   those of the modules inside its namespace. *)
let hiding (all : module_ list) (m : module_) =
  let rec up seen (m : module_) =
    if List.memq m seen then seen
    else
      List.fold_left (fun seen (o : module_) -> if List.exists (fun b -> contains b ("::" ^ o.ns ^ "::")) m.bases then up seen o else seen)
        (m :: seen) all in
  let own = List.fold_left (fun acc (m : module_) -> Name_set.union acc m.declared.free) Name_set.empty (up [] m) in
  List.fold_left (fun acc (o : module_) ->
      let p = m.ns ^ "::" in
      if starts p o.ns then
        let rest = String.sub o.ns (String.length p) (String.length o.ns - String.length p) in
        Name_set.add (List.hd (String.split_on_char ':' rest)) acc
      else acc) own all

(* Neighbouring blocks of one namespace as one (neither exported, or both). *)
let rec joined = function
  | DNamespace (n, e, ds) :: DNamespace (m, e', ds') :: rest when n = m && e = e' -> joined (DNamespace (n, e, ds @ (DBlank :: ds')) :: rest)
  | d :: rest -> d :: joined rest
  | [] -> []

(* The name of the module's file, which the functions' heads take (Lower.Decls), out of the header where nothing in it
   uses it: a module that is only moved changes no header. *)
let file_constant = "inline constexpr const char* snk_file_ ="
let is_file_constant = function DText t -> starts file_constant t | _ -> false

let split_file_constant (header : file) =
  let rec without = function
    | DNamespace (n, e, ds) :: rest when List.exists is_file_constant ds -> (
      match List.filter (fun d -> not (is_file_constant d)) ds with
      | DBlank :: ds | ds -> if ds = [] then without rest else DNamespace (n, e, ds) :: rest)
    | d :: rest -> d :: without rest
    | [] -> [] in
  let decls = without header.decls in
  if Name_set.mem "snk_file_" (of_decls ~bodies:true decls).free then (header, None)
  else
    let constant = List.find_map (function DNamespace (_, _, ds) -> List.find_opt is_file_constant ds | _ -> None) header.decls in
    ({ header with decls }, match constant with Some (DText t) -> Some (String.sub t 7 (String.length t - 7)) | _ -> None)

(* A declaration's text (or a parameter's) with what stands after each " = " marked to keep its full names: up to the ", ",
   the bracket or the semicolon that ends it. *)
let full_defaults t =
  let n = String.length t in
  let buf = Buffer.create (n + 8) in
  (* [depth]: of the brackets open in the value under way, or -1 outside one *)
  let rec go i depth quoted =
    if i >= n then (if depth >= 0 then Buffer.add_char buf full_to)
    else
      let c = t.[i] in
      let put c' depth quoted = Buffer.add_char buf c'; go (i + 1) depth quoted in
      if quoted then
        if c = '\\' && i + 1 < n then (Buffer.add_char buf c; Buffer.add_char buf t.[i + 1]; go (i + 2) depth true)
        else put c depth (c <> '"')
      else if c = '"' then put c depth true
      else if depth < 0 then
        if c = ' ' && i + 3 <= n && String.sub t i 3 = " = " then (Buffer.add_string buf " = "; Buffer.add_char buf full_from; go (i + 3) 0 false)
        else put c depth false
      else
        match c with
        | '(' | '[' | '{' | '<' -> put c (depth + 1) false
        | (')' | ',' | ';') when depth = 0 -> Buffer.add_char buf full_to; put c (-1) false
        | ')' | ']' | '}' | '>' when depth > 0 -> put c (depth - 1) false
        | _ -> put c depth false in
  go 0 (-1) false;
  Buffer.contents buf

(* The default arguments of an interface's templates, and what the fields of its class templates start with, in full names:
   MSVC (19.44) reads them anew in the unit that instantiates the template, and does not find the interface's alias and
   using-declarations from there. *)
let in_full (interface : file) =
  let func (f : func) = { f with params = List.map full_defaults f.params } in
  let rec decl = function
    | DNamespace (n, e, ds) -> DNamespace (n, e, List.map decl ds)
    | DFunc f when starts "template" f.prefix -> DFunc (func f)
    | DText t when starts "template" t -> DText (full_defaults t)
    | DStruct (c, n, b, ms, src) ->
      let template = starts "template" n in
      DStruct (c, n, b, List.map (function
          | MFunc f when template || starts "template" f.prefix -> MFunc (func f)
          | MText t when (template || starts "template" t) && not (starts "//" t) -> MText (full_defaults t)
          | MField (t, n, i) when template && i <> NoInit -> MField (t, n ^ String.make 1 full_from, i)
          | m -> m) ms, src)
    | d -> d in
  { interface with decls = List.map decl interface.decls }

(* A module's header and source (or its interface and implementation unit) with their short names, and the declarations
   of those at the top of their namespace. *)
let give (all : module_ list) (m : module_) (header, source) =
  let header, constant = split_file_constant header in
  let hidden = hiding all m in
  let inside = List.filter_map (fun (o : module_) -> if starts (m.ns ^ "::") o.ns then Some o.ns else None) all in
  let last = match String.rindex_opt m.ns ':' with Some k -> String.sub m.ns (k + 1) (String.length m.ns - k - 1) | None -> m.ns in
  let is_inside n = List.exists (fun ns -> ns = m.ns ^ "::" ^ n || starts (m.ns ^ "::" ^ n ^ "::") ns) inside in
  let is_type n = Name_set.mem n m.declared.types || is_inside n in
  let alias = not (is_type "py") in
  let own = last <> "" && last <> m.ns && not (is_type last) in
  let short ~given hidden (f : file) =
    let has = of_decls ~bodies:true f.decls in
    let bare = Name_set.diff (Name_set.inter short_types has.runtime) (Name_set.union hidden has.free) in
    let using = Name_set.elements (Name_set.diff bare given) in
    let q = if alias then "py::" else "snakehead::" in
    let lines =
      (if using = [] then [] else [ "using " ^ String.concat ", " (List.map (fun x -> q ^ x) using) ^ ";" ])
      @ (if has.reads_optional then [ "using " ^ q ^ "operator*;" ] else []) in
    (lines, bare, { f with names = [ { ns = m.ns; alias; bare; own } ] }) in
  let block ~alias lines = List.map (fun t -> DText t) ((if alias then [ "namespace py = snakehead;" ] else []) @ lines) in
  let lines, bare, header = short ~given:Name_set.empty hidden header in
  let header = match block ~alias lines with
    | [] -> header
    | ds -> { header with decls = joined (DNamespace (m.ns, false, ds) :: header.decls) } in
  (* an implementation unit has them all itself: MSVC (19.44) does not find there what the interface declares without
     exporting it, if it is an alias of a namespace or a using-declaration *)
  let unit = source.module_name <> None in
  let lines, _, source = short ~given:(if unit then Name_set.empty else bare) hidden source in
  let lines = (if unit && alias then [ "namespace py = snakehead;" ] else []) @ lines @ Option.to_list constant in
  let spaced lines = List.concat_map (fun t -> if starts "constexpr" t && List.length lines > 1 then [ DBlank; DText t ] else [ DText t ]) lines in
  let rec put = function
    | DNamespace (n, e, ds) :: rest when n = m.ns -> DNamespace (n, e, spaced lines @ (DBlank :: ds)) :: rest
    | d :: rest -> d :: put rest
    | [] -> [] in
  ((if unit then in_full header else header), if lines = [] then source else { source with decls = put source.decls })

(* -- a function's locals -------------------------------------------------------------------- *)

(* The name a local of the compiler's goes by: without the prefix and the place in its name, or None. *)
let plain_name name =
  let strip p s = if starts p s then Some (String.sub s (String.length p) (String.length s - String.length p)) else None in
  match strip "snk_h_" name with
  | Some s ->
    let s = Option.value (strip "v_" s) ~default:s in
    let n = String.length s in
    (* the last _<line>_<column>, at the end or before a word *)
    let rec digits i = if i < n && is_digit s.[i] then digits (i + 1) else i in
    let rec find i =
      if i < 0 then None
      else if s.[i] = '_' then
        let a = digits (i + 1) in
        if a > i + 1 && a < n && s.[a] = '_' then
          let b = digits (a + 1) in
          if b > a + 1 && (b = n || (b + 1 < n && s.[b] = '_' && not (is_digit s.[b + 1]))) then Some (i, b) else find (i - 1)
        else find (i - 1)
      else find (i - 1) in
    Some (match find (n - 1) with Some (a, b) -> String.sub s 0 a ^ String.sub s b (n - b) | None -> s)
  | None -> if starts "snk_held_" name then Some "held" else None

(* What no local may be called, whatever the function has: what the macros of snakehead/check.hpp name. *)
let kept_names = Name_set.of_list [ "state"; "out"; "py"; "snk"; "snakehead"; "std" ]

(* The new names of the locals of [f] (its parameters too), for [locals]. *)
let name_locals (f : func) =
  Hashtbl.reset locals;
  let hidden = ref [] in
  let declared n =
    let n = String.trim n in
    (* (a constructor's member may have the parameter's name) *)
    if plain_name n <> None && not (List.mem n !hidden) && not (List.mem_assoc n f.inits) then hidden := n :: !hidden in
  let rec st (x : stmt) = match x.st with
    | Decl (_, n, _) | ForEach (_, n, _, _) when n <> "" && n.[0] = '[' ->
      List.iter declared (String.split_on_char ',' (String.sub n 1 (String.length n - 2)));
      sub x
    | Decl (_, n, _) | ForEach (_, n, _, _) -> declared n; sub x
    | For (h, _) -> (if h.ftype <> None then declared h.fvar); sub x
    | TryGuard (_, hs, _, _) -> List.iter (fun (_, v, _) -> Option.iter declared v) hs; sub x
    | WithGuard (_, _, v, _, _, _) -> Option.iter declared v; sub x
    | _ -> sub x
  and sub (x : stmt) = match x.st with
    | If (_, a, b) | WithGuard (_, _, _, a, b, _) -> List.iter st a; List.iter st b
    | Check (_, s) -> st s
    | While (_, a) | Switch (_, a) | For (_, a) | ForEach (_, _, _, a) | Block a -> List.iter st a
    | TryGuard (a, hs, e, fin) ->
      List.iter st a;
      List.iter (fun (_, _, h) -> List.iter st h) hs;
      Option.iter (List.iter st) e;
      Option.iter (List.iter st) fin
    | _ -> () in
  List.iter (fun p ->
      let p = match String.index_opt p '=' with Some k -> String.trim (String.sub p 0 k) | None -> p in
      match String.rindex_opt p ' ' with Some k -> declared (String.sub p (k + 1) (String.length p - k - 1)) | None -> ()) f.params;
  List.iter st f.body;
  if !hidden <> [] then begin
    let found = nothing () in
    func_texts (look found) ignore f;
    let taken = ref (Name_set.union (Name_set.union found.free found.runtime) (Name_set.union kept_names short_types)) in
    List.iter (fun n ->
        match plain_name n with
        | Some base when base <> "" && not (is_digit base.[0]) && not (contains base "__") && not (Semantic.Names.is_cpp_keyword base) ->
          let rec free i =
            let x = if i = 1 then base else Printf.sprintf "%s%s%d" base (if base.[String.length base - 1] = '_' then "" else "_") i in
            if Name_set.mem x !taken then free (i + 1) else x in
          let x = free 1 in
          taken := Name_set.add x !taken;
          Hashtbl.replace locals n x
        | _ -> ()) (List.rev !hidden)
  end

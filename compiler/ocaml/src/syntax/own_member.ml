(* SPDX-License-Identifier: MIT *)
(* A program's member by the name of a private one that only our own standard library has (Semantic.Private_names): class
   D(random.Random) with self._index = 3, where CPython's Random has no _index. The program's is a member of its own, as
   there: once the checker has met such a pair (Decl.private_clashes) the program is loaded again, and in the program's own
   modules, not in stdlib/, the name is spelled with a mark that no source can hold. Every pass then sees two names; what is
   shown or found by text while the program runs is the name as written (written below), and the C++ has `_index_`. *)

module A = Ast

let mark = "$own\xEE\x80\x80"

(* The names met, which the loads of one program keep; [found]: one more was met in this load, whose checking goes on to
   meet the others, and which is loaded again whatever comes of it (Front.load_program) *)
let names : (string, unit) Hashtbl.t = Hashtbl.create 4
let found = ref false
let meet n = if not (Hashtbl.mem names n) then (Hashtbl.replace names n (); found := true)

(* Whether the member [n] of the class of a module is a standard module's own (Decl sets it) *)
let is_ours : (string -> string -> string -> bool) ref = ref (fun _ _ _ -> false)

let () = Hashtbl.replace Diag.shown_names mark ""

(* Names not met that a text of the program is spelled with the mark for, where the class has only the standard module's (Check_tools.seen_of):
   the mark after one of them is no text of the program's either *)
let sought : (string, unit) Hashtbl.t = Hashtbl.create 4
let seek n = Hashtbl.replace sought n (); n ^ mark

let own n = if Hashtbl.mem names n then n ^ mark else n
(* Whether [n] is written as the C++ of such a name is *)
let meets n = Hashtbl.length names > 0 && String.ends_with ~suffix:"_" n && Hashtbl.mem names (String.sub n 0 (String.length n - 1))
let is_own n = String.ends_with ~suffix:mark n
let unmarked n = if is_own n then String.sub n 0 (String.length n - String.length mark) else n

(* The names that a text of a checked program has the mark after, alone or within it (`getattr:_state` with the mark), are ones met:
   a program read from its JSON *)
let meet_marked s =
  if String.contains s '\xEE' then begin
    let k = String.length mark in
    let of_name c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '\x80' .. '\xff' -> true | _ -> false in
    for i = 1 to String.length s - k do
      if String.sub s i k = mark then begin
        let j = ref i in
        while !j > 0 && of_name s.[!j - 1] do decr j done;
        if !j < i then Hashtbl.replace names (String.sub s !j (i - !j)) ()
      end
    done
  end

(* [s] with each such name in it as the program writes it; [with_]: what stands for the mark. The mark after anything but a name
   met or sought is the program's own text, as the name of a private use character in a str constant is *)
let written ?(with_ = "") s =
  if (Hashtbl.length names = 0 && Hashtbl.length sought = 0) || not (String.contains s '\xEE') then s
  else begin
    let k = String.length mark and n = String.length s in
    let b = Buffer.create n in
    let after_name i =
      let ends m () found = found || (let l = String.length m in l <= i && String.sub s (i - l) l = m) in
      Hashtbl.fold ends sought (Hashtbl.fold ends names false) in
    let rec go i =
      if i < n then
        if i + k <= n && String.sub s i k = mark && after_name i then (Buffer.add_string b with_; go (i + k)) else (Buffer.add_char b s.[i]; go (i + 1)) in
    go 0;
    Buffer.contents b
  end

let by_text = [ "getattr"; "setattr"; "hasattr"; "delattr" ]

let expr (e : A.expr) = match e.desc with
  | A.Attribute (b, n) when Hashtbl.mem names n -> { e with desc = A.Attribute (b, own n) }
  | A.Call (({ desc = A.Name f; _ } as g), o :: ({ desc = A.Constant (A.Str n); _ } as t) :: rest, kws) when List.mem f by_text && Hashtbl.mem names n ->
    { e with desc = A.Call (g, o :: { t with desc = A.Constant (A.Str (own n)) } :: rest, kws) }
  | _ -> e

let rec pattern (p : A.pattern) : A.pattern =
  { p with p = (match p.p with
        | A.MatchClass (c, ps, ks, kps) -> A.MatchClass (c, List.map pattern ps, List.map own ks, List.map pattern kps)
        | A.MatchSequence ps -> A.MatchSequence (List.map pattern ps)
        | A.MatchMapping (ks, ps, r) -> A.MatchMapping (ks, List.map pattern ps, r)
        | A.MatchAs (q, n) -> A.MatchAs (Option.map pattern q, n)
        | A.MatchOr ps -> A.MatchOr (List.map pattern ps)
        | (A.MatchValue _ | A.MatchSingleton _ | A.MatchStar _) as d -> d) }

(* The statements of a class's body: the names it binds are members. A name read there is one of them once a statement before has
   bound it, and until then the module's; a lambda and a comprehension are scopes of their own, which see no member (Nested.expr) *)
let rec members (body : A.stmt list) : A.stmt list =
  let bound = Hashtbl.create 4 in
  let bind n = if Hashtbl.mem names n then Hashtbl.replace bound n () in
  let read e = if Hashtbl.length bound = 0 then e else Nested.expr (Hashtbl.fold (fun n () ns -> (n, own n) :: ns) bound []) e in
  let rec target (e : A.expr) = match e.desc with
    | A.Name n -> bind n; { e with desc = A.Name (own n) }
    | A.Tuple ts -> { e with desc = A.Tuple (List.map target ts) }
    | A.List ts -> { e with desc = A.List (List.map target ts) }
    | A.Starred t -> { e with desc = A.Starred (target t) }
    | _ -> read e in
  let text = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with A.Constant (A.Str n) -> { e with desc = A.Constant (A.Str (own n)) } | _ -> e) in
  let rec member (s : A.stmt) : A.stmt =
    match s.s with
    | A.FunctionDef f ->
      let decorators = List.map read f.decorators in
      let fargs = { f.fargs with defaults = List.map read f.fargs.defaults; kw_defaults = List.map (Option.map read) f.fargs.kw_defaults } in
      bind f.fname;
      { s with s = A.FunctionDef { f with fname = own f.fname; decorators; fargs } }
    | A.Assign ([ { desc = A.Name ("__slots__" | "__match_args__"); _ } ] as ts, v) -> { s with s = A.Assign (ts, text v) }
    | A.Assign (ts, v) -> let v = read v in { s with s = A.Assign (List.map target ts, v) }
    | A.AugAssign (t, op, v) -> let v = read v in { s with s = A.AugAssign (target t, op, v) }
    | A.AnnAssign (({ desc = A.Name n; _ } as t), a, None, simple) -> { s with s = A.AnnAssign ({ t with desc = A.Name (own n) }, a, None, simple) }
    | A.AnnAssign (t, a, Some v, simple) -> let v = read v in { s with s = A.AnnAssign (target t, a, Some v, simple) }
    | A.Expr e -> { s with s = A.Expr (read e) }
    | A.If (c, a, b) -> let c = read c in let a = List.map member a in { s with s = A.If (c, a, List.map member b) }
    | A.For (t, it, a, b) -> let it = read it in let t = target t in let a = List.map member a in { s with s = A.For (t, it, a, List.map member b) }
    | _ -> Ast_walk.map_blocks (List.map member) s in
  List.map member body

(* The classes in a statement, and the names in its class patterns *)
let rec classes (s : A.stmt) : A.stmt =
  match s.s with
  | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = members (List.map classes c.cbody) } }
  | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map classes f.body } }
  | A.Match (x, cases) ->
    { s with s = A.Match (x, List.map (fun (c : A.match_case) -> { c with pattern = pattern c.pattern; mbody = List.map classes c.mbody }) cases) }
  | _ -> Ast_walk.map_blocks (List.map classes) s

let module_ (m : A.module_) : A.module_ =
  if Hashtbl.length names = 0 then m else { A.body = List.map (fun s -> classes (Ctxmgr.map_stmt expr s)) m.body }

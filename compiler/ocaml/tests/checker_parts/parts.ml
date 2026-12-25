(* SPDX-License-Identifier: MIT *)
(* What the parts of the checker that depend on nothing else of it give, for tests/checker_parts_test.py: the
   port (compiler/python/print_checker_parts.py) must write the same.

       parts [--int N] QUESTIONS OUTPUT      a line each: `fold OP A B`, `big OP A B`, `range OP LO HI LO HI N`,
                                                 `template TEXT`, `percent TEXT`, `spec TEXT` (TEXT in hex)
       parts [--int N] --hir LIST            lines of `JSON OUTPUT`: a program's constant expressions, and
                                                 what keeps each function from being a job, the ranges of its ints, and the
                                                 operations on its types *)

open Hir
module A = Syntax.Ast
module B = Syntax.Bigint
module R = Semantic.Ranges
module T = Semantic.Types

let ops : (string * A.binop) list =
  [ ("add", Add); ("sub", Sub); ("mult", Mult); ("matmult", MatMult); ("div", Div); ("mod", Mod); ("pow", Pow); ("lshift", LShift);
    ("rshift", RShift); ("bitor", BitOr); ("bitxor", BitXor); ("bitand", BitAnd); ("floordiv", FloorDiv) ]

let mk e = { e; ty = TInt; loc = A.no_loc }
let lit b = match B.to_int64 b with Some n -> mk (Int n) | None -> mk (BigInt b)

(* (a long one by its length and last digits: Python writes no int of more than 4,300) *)
let big b = if B.bit_length b <= 2000 then B.to_string b else Printf.sprintf "%d bits, %s" (B.bit_length b) (B.to_string (B.logand b (B.pred (B.pow2 64))))
let opt f = function None -> "-" | Some x -> f x

let folded e = opt (fun (k : T.folded) -> Printf.sprintf "%Ld,%b,%b" k.w k.consistent (T.exact_fold k)) (T.folded e)

let expression (e : expr) =
  Printf.sprintf "%s %s %b %b %s" (opt Int64.to_string (T.const_value e)) (opt big (T.const_big e)) (T.int_folded e) (T.const_exact e) (folded e)

let bound = function "-inf" -> R.NegInf | "inf" -> R.PosInf | s -> R.Fin (B.of_string s)
let show (r : R.range) =
  let held = match R.width r with R.H64 -> "word" | R.H128 -> "wide" | R.Tagged -> "tagged" in
  let b = function R.NegInf -> "-inf" | R.PosInf -> "inf" | R.Fin x -> B.to_string x in
  Printf.sprintf "[%s, %s] = [%s, %s] %s %b%s" (b r.lo) (b r.hi) (R.show_bound r.lo) (R.show_bound r.hi) held (R.in_small r)
    (match r.why with None | Some "" -> "" | Some w -> " " ^ w)

let range op a b n =
  match op with
  | "neg" -> R.neg a
  | "abs" -> R.abs_ a
  | "min" -> R.min_ a b
  | "max" -> R.max_ a b
  | "hull" -> R.hull a b
  | _ -> R.binop (List.assoc op ops) a b ~exponent:n

(* -- the little languages inside strings (Format_parse) -- *)

let unhex s = String.init (String.length s / 2) (fun i -> Char.chr (int_of_string ("0x" ^ String.sub s (2 * i) 2)))
let hex s = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq s)))

(* what the parser asks as it goes, then the parts, or the error *)
let formats what text =
  let asked = Buffer.create 64 in
  let ask fmt = Printf.ksprintf (fun s -> Buffer.add_string asked s; Buffer.add_char asked ';') fmt in
  let parsed parts =
    match parts () with
    | ps -> Buffer.contents asked ^ " = " ^ String.concat " " ps
    | exception Syntax.Diag.Error (_, msg) -> Buffer.contents asked ^ " error " ^ msg in
  let module F = Semantic.Format_parse in
  let lit s = "'" ^ hex s ^ "'" in
  match what with
  | "template" ->
    parsed (fun () ->
        F.str_format A.no_loc text ~positional:(fun k -> ask "arg %d" k; string_of_int k) ~named:(fun n -> ask "arg %s" (hex n); "x" ^ hex n) ~lit
          ~lookup:(fun x l -> let l = match l with `Attr a -> "." ^ hex a | `Key k -> "[" ^ hex k ^ "]" in ask "%s" l; x ^ l)
          ~field:(fun x conv spec ->
              let spec = match spec with `None -> "" | `Lit s -> ":" ^ lit s | `Dyn ps -> ":(" ^ String.concat " " ps ^ ")" in
              let part = Printf.sprintf "{%s!%s%s}" x (match conv with 0 -> "" | c -> String.make 1 (Char.chr c)) spec in
              ask "%s" part; part))
  | "percent" ->
    parsed (fun () ->
        F.percent A.no_loc text ~lit ~conversion:(fun c ->
            let part = Printf.sprintf "%%(%s)%s:%s:%s:%b:%b:%s:%s" (opt (fun k -> "k" ^ hex k) c.key) c.shown c.spec (opt (fun p -> "p" ^ p) c.precision)
                c.star_width c.star_precision c.flags c.width in
            ask "%s" part; part))
  | _ -> String.concat " | " (List.map (fun t -> Option.value (F.spec_error t text) ~default:"fine") [ TStr; TFloat; TInt ])

let question line =
  match String.split_on_char ' ' line with
  | [ "fold"; op; a; b ] ->
    let op = List.assoc op ops and a = Int64.of_string a and b = Int64.of_string b in
    opt (fun (v, differs) -> Printf.sprintf "%Ld %b" v differs) (T.fold_int_wrapped A.no_loc op a b)
  | [ "big"; op; a; b ] -> expression (mk (Arith (List.assoc op ops, lit (B.of_string a), lit (B.of_string b))))
  | [ "nested"; op; a; b; op2; c ] ->
    let inner = mk (Arith (List.assoc op ops, lit (B.of_string a), lit (B.of_string b))) in
    let c = lit (B.of_string c) in
    expression (mk (Arith (List.assoc op2 ops, inner, c))) ^ " | " ^ expression (mk (Arith (List.assoc op2 ops, c, mk (Neg inner))))
  | [ "range"; op; alo; ahi; blo; bhi; n ] ->
    let a = R.make ~why:"a" (bound alo) (bound ahi) and b = R.make ~why:"b" (bound blo) (bound bhi) in
    show (range op a b (if n = "-" then None else Some (Int64.of_string n)))
  | [ ("template" | "percent" | "spec") as what; text ] -> formats what (unhex text)
  | _ -> failwith line

(* every constant operation of the program, by its place *)
let constants (p : program) =
  let out = ref [] in
  let rec expr (e : expr) =
    (match e.e with
     | Arith _ | Neg _ | Const _ -> out := Printf.sprintf "%d %d %s\n" e.loc.line e.loc.col (expression e) :: !out
     | _ -> ());
    List.iter expr (children e) in
  let rec block b = List.iter (fun (s : stmt) -> List.iter expr (stmt_exprs s); List.iter block (sub_blocks s)) b in
  List.iter (fun (f : func) -> block f.body) (program_funcs p);
  List.iter (fun (m : meth) -> block m.mbody) (program_meths p);
  String.concat "" (List.sort compare !out)

(* the ranges of each function's ints; a text is its place *)
let ranges (p : program) =
  let out = Buffer.create 4096 in
  let line fmt = Printf.bprintf out fmt in
  let info (i : R.info) = show i.range ^ (match i.held with R.H64 -> " word" | H128 -> " wide" | Tagged -> " tagged") in
  let func name params body =
    let r = R.analyse ~text:(fun l -> Printf.sprintf "%d:%d" l.line l.col) ~params:(List.map (fun (q : param) -> q.pvar) params) body in
    line "ranges of %s\n" name;
    List.iter (fun (l : R.local_info) ->
        line "  %s from %d: %s; %s\n" l.var.vname l.first_line (info l.linfo) (match l.how with Hull | Rounds -> "" | Rule3 -> "rule 3" | No_range why -> "none " ^ why))
      r.local_infos;
    let at what (l : A.loc) i = Printf.sprintf "  %s %d:%d %s\n" what l.line l.col (info i) in
    let lines =
      Hashtbl.fold (fun _ xs acc -> List.map (fun ((x : expr), i) -> at "expr" x.loc i) xs @ acc) r.exprs []
      @ Hashtbl.fold (fun _ ((s : stmt), i) acc -> at "aug" s.sloc i :: acc) r.augs []
      @ List.map (fun ((x : expr), i) -> at "read" x.loc i) r.reads
      @ List.map (fun ((x : expr), range) -> at "plain" x.loc { R.range; held = R.width range }) r.conversions in
    List.iter (Buffer.add_string out) (List.sort compare lines) in
  List.iter (fun (f : func) -> func f.name f.fsig.params f.body) (program_funcs p);
  List.iter (fun (m : meth) -> func (m.mcls.cname ^ "." ^ m.mname) m.msig.params m.mbody) (program_meths p);
  Buffer.contents out

(* each function of the program as a job: whether it may be one *)
let jobs (p : program) =
  let checked name f =
    match f () with
    | () -> Printf.sprintf "%s: may be a job\n" name
    | exception Syntax.Diag.Error (l, msg) -> Printf.sprintf "%s: %d:%d %s\n" name l.line l.col msg in
  checked "program" (fun () -> Semantic.Jobs_check.program p)
  ^ String.concat "" (List.map (fun (f : func) -> checked f.name (fun () -> Semantic.Jobs_check.check_job f.floc_ f)) (program_funcs p))

(* -- operations on types (Types), on the types of a program -- *)

(* a type with each class's module, and its Self told from it *)
let rec spelled (t : ty) =
  let many ts = String.concat "," (List.map spelled ts) in
  match t with
  | TClass c ->
    let g = generic_of c in
    g.cmod ^ "." ^ g.cname ^ (if c.cself then "#self" else if c.origin <> None then "[" ^ many c.targs ^ "]" else "")
  | TEnum e -> e.emod ^ "." ^ e.ename
  | TList t -> "list[" ^ spelled t ^ "]" | TArray t -> "array[" ^ spelled t ^ "]" | TSet t -> "set[" ^ spelled t ^ "]" | TFrozenSet t -> "frozenset[" ^ spelled t ^ "]"
  | TMaybe t -> "maybe[" ^ spelled t ^ "]" | TOptional t -> "opt[" ^ spelled t ^ "]" | TIter t -> "iter[" ^ spelled t ^ "]" | TTupleOf t -> "tupleof[" ^ spelled t ^ "]"
  | TCoro t -> "coro[" ^ spelled t ^ "]" | TJob t -> "job[" ^ spelled t ^ "]" | TType t -> "type[" ^ spelled t ^ "]"
  | TTuple ts -> "tuple[" ^ many ts ^ "]" | TUnion ts -> "union[" ^ many ts ^ "]" | TDict (k, v) -> "dict[" ^ many [ k; v ] ^ "]"
  | TDictView (w, k, v) -> dview_name w ^ "[" ^ many [ k; v ] ^ "]" | TGen (y, s, r) -> "gen[" ^ many [ y; s; r ] ^ "]"
  | TFunc (ps, r) -> "func[" ^ many ps ^ ";" ^ spelled r ^ "]" | TVar n -> "$" ^ n
  | TLiteral (b, _) -> spelled b ^ ty_name t
  | t -> ty_name t

(* the types of the program's fields, functions and expressions, each once, by their spelling *)
let program_types (p : program) =
  let found = Hashtbl.create 64 in
  let add t = let s = spelled t in if not (Hashtbl.mem found s) then Hashtbl.replace found s t in
  let rec expr (e : expr) = add e.ty; List.iter expr (children e) in
  let rec block b = List.iter (fun (s : stmt) -> List.iter expr (stmt_exprs s); List.iter block (sub_blocks s)) b in
  let signature (s : signature) = List.iter (fun (q : param) -> add q.pty) s.params; add s.ret in
  List.iter (fun (f : func) -> signature f.fsig; block f.body) (program_funcs p);
  List.iter (fun (c : cls) -> add (TClass c); List.iter (fun (f : field) -> add f.fty) c.fields) (program_classes p);
  List.iter (fun (m : meth) -> signature m.msig; block m.mbody) (program_meths p);
  List.sort (fun (a, _) (b, _) -> compare a b) (Hashtbl.fold (fun s t acc -> (s, t) :: acc) found [])

let type_answers (p : program) =
  let all = program_types p in
  let out = Buffer.create 4096 in
  let line fmt = Printf.ksprintf (fun s -> Buffer.add_string out s; Buffer.add_char out '\n') fmt in
  let at n = { A.no_loc with line = n } in
  let attempt f = match f () with s -> s | exception Syntax.Diag.Error (l, msg) -> Printf.sprintf "error %d %s" l.line msg in
  let flags bs = String.concat "" (List.map (fun b -> if b then "1" else "0") bs) in
  (* the type parameters have bounds of each sort in turn *)
  let rec vars acc = function TVar n -> n :: acc | TClass c -> List.fold_left vars acc c.targs | _ -> acc in
  let names = List.sort_uniq compare (List.fold_left (fun acc (_, t) -> vars acc t) [] all) in
  let a_class = List.find_map (fun (_, t) -> match t with TClass c when c.origin = None -> Some t | _ -> None) all in
  Semantic.Context.fctx.type_bounds <- List.concat (List.mapi (fun i n -> match (i mod 5, a_class) with
      | 1, _ -> [ (n, Semantic.Context.TBound TInt) ]
      | 2, _ -> [ (n, TConstraints [ TInt; TStr ]) ]
      | 3, _ -> [ (n, TOrdered) ]
      | 4, Some c -> [ (n, TBound c) ]
      | _ -> []) names);
  (* the fields are read already; the instances of the program are the ones there are *)
  Semantic.Context.ensure_fields_hook := ignore;
  let classes = List.filter_map (fun (_, t) -> match t with TClass c -> Some c | _ -> None) all in
  Semantic.Context.pctx.instances <- List.filter is_instance_cls classes;
  Semantic.Context.fctx.cls <- List.find_opt (fun (c : cls) -> c.tparams <> []) classes;   (* its body is being read *)
  List.iteri (fun i (s, t) ->
      line "%s: %s" s (flags T.[ is_reference t; compared_by_eq t; own_eq t; hashable t; ordered t; mentions_any t; mentions_self t; has_type_var t; any_reads_as t; unboxable t = None;
                                 dyn_tuple_item t; dyn_reads_as t; dyn_union_member t; immutable t; deep_copied t ]);
      line "  any %s" (Option.value (T.unboxable t) ~default:"");
      line "  is %s" (match T.class_of_value t with Some c -> spelled (TClass c) | None -> "-");
      line "  key %s" (attempt (fun () -> T.require_hashable (match i mod 3 with 0 -> `Either | 1 -> `Key | _ -> `Elt) (at 1) t; "fine"));
      line "  mapped %s" (spelled (T.map_ty (fun u -> TOptional u) t));
      line "  none %s" (attempt (fun () -> spelled (T.union_ty (at 9) [ (at 1, t); (at 2, TNone) ])));
      match T.held t with
      | TClass c ->
        let g = generic_of c in
        let name = function None -> "-" | Some (c : cls) -> spelled (TClass c) in
        line "  class %s eq %s root %s identity %s self %s" (flags T.[ has_gen_eq c; gen_eq c; dc_eq_dispatches c; hashed_by_fields c; hash_or_eq_below c ])
          (name (T.generated_by (fun g -> g.deq) "__eq__" c)) (name (Some (T.eq_root c))) (name (T.identity_root c)) (spelled (T.member_ty c (TClass (T.self_class c))));
        List.iter (fun (f : field) -> line "  .%s %s" f.fname (spelled (T.member_ty c f.fty))) g.fields
      | TUnion ts -> line "  union %s" (flags T.[ union_eq_ok ts; plain_union ts ])
      | _ -> ()) all;
  (* pairs of some of them, spread over the list *)
  let n = List.length all in
  let step = max 1 ((n + 44) / 45) in
  let some = List.filteri (fun i _ -> i mod step = 0) all in
  let protocols = List.filter is_protocol classes in
  List.iter (fun (s, t) ->
      List.iter (fun (r, u) ->
          let log = Buffer.create 16 in
          T.unify ~unknown:(fun _ -> true) ~bind:(fun n t -> Printf.bprintf log " %s=%s" n (spelled t)) ~leaf:(fun a b -> Printf.bprintf log " %s/%s" (spelled a) (spelled b)) t u;
          line "%s <- %s: %s%s" s r (flags T.[ assignable ~target:t u; member_of_union ~target:t u; satisfies u (TBound t); satisfies u (TConstraints [ t; TInt ]); satisfies u TOrdered ])
            (Buffer.contents log);
          line "  | %s" (attempt (fun () -> spelled (T.union_ty (at 9) [ (at 1, t); (at 2, u) ])))) some) some;
  List.iter (fun p -> List.iter (fun c -> line "%s as %s: %s" (spelled (TClass c)) (spelled (TClass p)) (Option.value (T.conform_error c p) ~default:"conforms")) classes) protocols;
  Buffer.contents out

let read path = In_channel.with_open_bin path In_channel.input_all
let write path s = Out_channel.with_open_bin path (fun oc -> output_string oc s)
let lines s = List.filter (fun l -> l <> "") (String.split_on_char '\n' s)

let () =
  let args = List.tl (Array.to_list Sys.argv) in
  let size, args = match args with
    | "--int" :: n :: rest -> (Option.get (Syntax.Int_mode.size_of_text n), rest)
    | _ -> (Syntax.Int_mode.Big, args) in
  match args with
  | [ "--hir"; list ] ->
    List.iter (fun job -> match String.split_on_char ' ' job with
        | [ json; out ] ->
          let _, p = Hirjson.Read.of_string (read json) in
          Syntax.Int_mode.set size;
          (* in this order: a question of type_answers that passes makes a class's methods
             implementations of a Protocol's, which a job then reaches *)
          let told = constants p in
          let told = told ^ jobs p in
          let told = told ^ ranges p in
          write out (told ^ type_answers p)
        | _ -> failwith job) (lines (read list))
  | [ questions; out ] ->
    Syntax.Int_mode.set size;
    write out (String.concat "" (List.map (fun l -> question l ^ "\n") (lines (read questions))))
  | _ -> prerr_endline "usage: parts [--int big|64|32] QUESTIONS OUTPUT | --hir LIST"; exit 2

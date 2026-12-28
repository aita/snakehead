(* SPDX-License-Identifier: MIT *)
(* An HIR type holds its class, and a class its fields, methods, base and subclasses, whose types hold classes: Stdlib's
   =, compare, List.mem, ... go round in it until the memory is full. Hir.equal_ty and == compare them. This reads the
   typed trees (.cmt) that the build leaves and names each place where one of these functions is used at such a type.
   With a constant on one side (x.ty = TInt, t = TVar n) they end at the first constructor. *)
open Typedtree

let binary = [ "="; "<>"; "compare"; "<"; ">"; "<="; ">="; "max"; "min" ]
let in_lists = [ "List.mem"; "List.assoc"; "List.assoc_opt"; "List.mem_assoc"; "List.remove_assoc"; "Array.mem" ]
let in_tables = [ "find"; "find_opt"; "find_all"; "mem"; "replace"; "add"; "remove"; "hash" ]
let cyclic = [ "ty"; "cls"; "field"; "meth"; "func"; "expr"; "stmt"; "var"; "param" ]

let rec of_hir p = match p with Path.Pident i -> Ident.name i = "Hir" || Ident.name i = "Hir__Hir" | Path.Pdot (q, n) -> n = "Hir" || of_hir q | _ -> false

(* Whether values of the type hold an HIR type; [here]: in hir.ml itself *)
let rec holds ~here t = match Types.get_desc t with
  | Types.Tconstr (p, args, _) ->
    (List.mem (Path.last p) cyclic && (match p with Path.Pident _ -> here | _ -> of_hir p)) || List.exists (holds ~here) args
  (* (a tuple's parts by Btype: OCaml 5.4 gives them labels, 5.3 does not) *)
  | Ttuple _ ->
    let found = ref false in
    Btype.iter_type_expr (fun t -> if holds ~here t then found := true) t;
    !found
  | _ -> false

(* The expressions directly in [e], in order (an application: the function, then the arguments given). Found by
   the iterator, not by the constructors' arguments: those of tuples and applications differ between OCaml 5.3 and 5.4. *)
let children (e : expression) =
  let found = ref [] in
  Tast_iterator.default_iterator.expr { Tast_iterator.default_iterator with expr = (fun _ x -> found := x :: !found) } e;
  List.rev !found

(* An expression of constructors, constants and values that hold no type: comparing with it ends *)
let rec constant ~here (e : expression) = match e.exp_desc with
  | Texp_construct (_, _, xs) -> List.for_all (constant ~here) xs
  | Texp_tuple _ -> List.for_all (constant ~here) (children e)
  | Texp_constant _ -> true
  | _ -> not (holds ~here e.exp_type)

let failed = ref 0
let look ~here (e : expression) ~ends = match e.exp_desc with
  | Texp_ident (p, _, _) when String.starts_with ~prefix:"Stdlib." (Path.name p) ->
    let name = String.sub (Path.name p) 7 (String.length (Path.name p) - 7) in
    let of_table = String.starts_with ~prefix:"Hashtbl." name && List.mem (Path.last p) in_tables in
    let key = match Types.get_desc e.exp_type with
      | Types.Tarrow (_, a, _, _) when List.mem name binary || List.mem name in_lists || name = "Hashtbl.hash" -> Some a
      | Tarrow (_, a, _, _) when of_table -> (match Types.get_desc a with Tconstr (_, k :: _, _) -> Some k | _ -> None)
      | _ -> None in
    if not ends && Option.fold ~none:false ~some:(holds ~here) key then begin
      incr failed;
      let at = e.exp_loc.loc_start in
      Printf.printf "%s:%d:%d: %s compares HIR types by their structure: Hir.equal_ty, or == of classes\n" at.pos_fname at.pos_lnum (at.pos_cnum - at.pos_bol) name
    end
  | _ -> ()

let () =
  let read = ref 0 in
  for i = 1 to Array.length Sys.argv - 1 do
    let here = String.ends_with ~suffix:"hir__Hir.cmt" Sys.argv.(i) || String.ends_with ~suffix:"/hir.cmt" Sys.argv.(i) in
    let expr (it : Tast_iterator.iterator) (e : expression) = match e.exp_desc with
      | Texp_apply (({ exp_desc = Texp_ident (p, _, _); _ } as f), _) ->
        let xs = List.tl (children e) in
        let ends = List.length xs <= 2 && List.exists (constant ~here) xs in
        look ~here f ~ends:(ends && not (String.starts_with ~prefix:"Stdlib.Hashtbl." (Path.name p)));
        List.iter (it.expr it) xs
      | _ -> look ~here e ~ends:false; Tast_iterator.default_iterator.expr it e in
    (* (equal_ty's own last case: what is left of a type holds no class) *)
    let value_binding (it : Tast_iterator.iterator) (b : value_binding) = match b.vb_pat.pat_desc with
      | Tpat_var (n, _, _) when here && Ident.name n = "equal_ty" -> ()
      | _ -> Tast_iterator.default_iterator.value_binding it b in
    match (Cmt_format.read_cmt Sys.argv.(i)).cmt_annots with
    | Implementation s -> incr read; let it = { Tast_iterator.default_iterator with expr; value_binding } in it.structure it s
    | _ -> ()
  done;
  Printf.printf "%d modules read, %d comparisons of HIR types by structure\n" !read !failed;
  if !failed > 0 || !read < 80 then exit 1

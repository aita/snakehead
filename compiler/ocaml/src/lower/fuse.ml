(* SPDX-License-Identifier: MIT *)
(* A field counted by a constant and tested by the next statement (`b.life -= 1`, then `if b.life <= 0 or
   ...`), made one operation (snakehead::shadow::update_test): as two, the test asks again whether the
   value is a small int. After the shadow stack's pass, whose safe point for a big result between the
   two goes into the operation. The update stays a statement of its own, at its line.

   And the same value unpacked again and again into names that nothing reads (Opt.Simplify): one test that it is a tuple or a
   list of so many items, which stands for all of them; any other value goes the way they are written. *)
module C = Cppgen.Cpp

let cmp = function
  | "<" -> Some "Lt" | "<=" -> Some "Le" | ">" -> Some "Gt" | ">=" -> Some "Ge" | "==" -> Some "Eq" | "!=" -> Some "Ne" | _ -> None

(* a constant whose word is a small one, written in decimal *)
let literal (e : C.expr) = match e with
  | C.Id s | C.Un ("-", C.Id s) -> s <> "" && String.length s <= 9 && String.for_all (function '0' .. '9' -> true | _ -> false) s
  | _ -> false

let rec field (e : C.expr) = match e with
  | C.Arrow (a, _) -> (match a with C.Id n -> not (String.contains n '(') | _ -> field a)
  | _ -> false

(* the condition with its first test, which is always evaluated, [p] compared with a constant, given to [k] *)
let rec first_test p k (e : C.expr) = match e with
  | C.Bin (("||" | "&&") as op, a, b) -> Option.map (fun a -> C.Bin (op, a, b)) (first_test p k a)
  | C.Bin (op, q, m) when q = p && literal m -> Option.map (fun c -> k c m) (cmp op)
  | _ -> None

let statements (body : C.stmt list) : C.stmt list =
  let n = ref 0 in
  let rec has_case (x : C.stmt) = match x.st with C.Case _ -> true | _ -> List.exists has_case (Shadow.sub_stmts x) in
  (* a declaration with a value may not be jumped over by a generator's switch *)
  if List.exists has_case body then body
  else
    let join (x : C.stmt) p op by poll live rest =
      let rec next seen = function
        | ({ C.st = C.Comment _; _ } as c) :: tl -> next (c :: seen) tl
        | ({ C.st = C.If (c, a, d); _ } as i) :: tl ->
          let name = Printf.sprintf "snk_test_%d" (!n + 1) in
          let call = ref None in
          let c = first_test p (fun cmp m ->
              call := Some (C.Call (C.Id (Printf.sprintf "snakehead::shadow::update_test<%b, snakehead::shadow::Cmp::%s, %b>" (op = "-=") cmp poll), [ p; by; m ] @ live));
              C.Id name) c in
          Option.map (fun c ->
              incr n;
              ({ x with C.st = C.Decl ("const bool", name, C.Eq (Option.get !call)) } :: List.rev seen, { i with C.st = C.If (c, a, d) } :: tl)) c
        | _ -> None in
      next [] rest in
    let rec go (xs : C.stmt list) = match xs with
      | ({ C.st = C.ExprS (C.Bin (("+=" | "-=") as op, p, C.Lined (k, by))); _ } as x) :: rest when k = C.mark_int && field p && literal by ->
        let poll, live, tl = match rest with
          | { C.st = C.ExprS (C.Call (C.Id f, [ q ])); _ } :: tl when f = Shadow.safe_point_big_fn && q = p -> true, [], tl
          | { C.st = C.ExprS (C.Call (C.Id f, q :: live)); _ } :: tl when f = Shadow.safe_point_big_with_fn && q = p -> true, live, tl
          | _ -> false, [], rest in
        (match join x p op by poll live tl with
         | Some (made, rest) -> made @ go rest
         | None -> x :: go rest)
      | ({ C.st = C.ExprS (C.Call (C.Id "snakehead::dyn::unpacked", [ (C.Id _ as v); n ]) as call); _ } as x) :: rest ->
        let rec run many = function
          | ({ C.st = C.ExprS c; _ } as y) :: tl when c = call -> let taken, _, rest = run many tl in (y :: taken, true, rest)
          | ({ C.st = C.Test (C.TCheck _) | C.Comment _; _ } as y) :: tl -> let taken, more, rest = run many tl in (y :: taken, more, rest)
          | rest -> ([], many, rest) in
        let taken, more, left = run false rest in
        if more then { x with C.st = C.If (C.Un ("!", C.Call (C.Id "snakehead::dyn::unpacks", [ v; n ])), x :: taken, []) } :: go left
        else x :: go rest
      | x :: rest -> let x = inside x in x :: go rest
      | [] -> []
    and inside (x : C.stmt) =
      { x with C.st = (match x.C.st with
            | C.If (c, a, d) -> C.If (c, go a, go d)
            | C.While (c, a) -> C.While (c, go a)
            | C.For (h, a) -> C.For (h, go a)
            | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, go a)
            | C.Block a -> C.Block (go a)
            | st -> st) } in
    go body

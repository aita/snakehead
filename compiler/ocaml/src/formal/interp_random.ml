(* SPDX-License-Identifier: MIT AND PSF-2.0 *)
(* The HIR for the interpreter (Interp): random's generator, CPython's MT19937 (Modules/_randommodule.c). *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Interp_tables
open Interp_func
module F = Formal_hir

(* random's generator: CPython's MT19937 (Modules/_randommodule.c), its state and position; a
   position of -1 until seeded (then seeded with 5489, as Snakehead's runtime does: CPython's
   own unseeded generator is seeded from the system's randomness) *)
let mt_global env = global env { (Semantic.Context.new_var "$mt" (TList TInt)) with vglobal = Some "$" }
let mti_global env = global env { (Semantic.Context.new_var "$mti" TInt) with vglobal = Some "$" }

let mt_mask = F.Int (Z.of_string "4294967295")

(* init_genrand(s) *)
let mt_init_genrand env ctx (s : F.expr) : F.stmt list =
  let mt = F.Global (mt_global env) and i = fresh ctx in
  let prev = xp F.PGetItem [ mt; subi (F.Local i) (int 1) ] in
  [ F.SetGlobal (mt_global env, F.ListLit (F.TNone, List.init 624 (fun _ -> int 0)));
    F.SetIndex (mt, int 0, band s mt_mask);
    F.ForRange (i, int 1, int 624, Z.one,
                [ F.SetIndex (mt, F.Local i, band (addi (muli (zi "1812433253") (bxor prev (shr prev 30))) (F.Local i)) mt_mask) ]);
    F.SetGlobal (mti_global env, int 624) ]

(* random.seed(n): init_by_array of |n|'s 32-bit words *)
let mt_seed env ctx (n : F.expr) : F.stmt list =
  let mt = F.Global (mt_global env) in
  let key = fresh ctx and m = fresh ctx and i = fresh ctx and j = fresh ctx and k = fresh ctx and kl = fresh ctx in
  let li = F.Local i and lj = F.Local j in
  let prev = xp F.PGetItem [ mt; subi li (int 1) ] in
  let wrap = F.If (xp (F.PCmp F.GtE) [ li; int 624 ],
                   [ F.SetIndex (mt, int 0, xp F.PGetItem [ mt; int 623 ]); F.Assign (i, int 1) ], []) in
  [ F.Assign (m, xp F.PAbs [ n ]); F.Assign (key, F.ListLit (F.TNone, []));
    F.While (xp (F.PCmp F.Gt0) [ F.Local m; int 0 ],
             [ F.ExprStmt (xp F.PAppend [ F.Local key; band (F.Local m) mt_mask ]); F.Assign (m, shr (F.Local m) 32) ]);
    F.If (xp (F.PCmp F.Eq0) [ xp F.PLen [ F.Local key ]; int 0 ], [ F.ExprStmt (xp F.PAppend [ F.Local key; int 0 ]) ], []) ]
  @ mt_init_genrand env ctx (zi "19650218")
  @ [ F.Assign (i, int 1); F.Assign (j, int 0);
      F.Assign (kl, xp F.PLen [ F.Local key ]);
      F.ForRange (k, int 0, F.IfExp (xp (F.PCmp F.Gt0) [ F.Local kl; int 624 ], F.Local kl, int 624), Z.one,
                  [ F.SetIndex (mt, li, band (addi (addi (bxor (xp F.PGetItem [ mt; li ]) (muli (bxor prev (shr prev 30)) (zi "1664525")))
                                                     (xp F.PGetItem [ F.Local key; lj ])) lj) mt_mask);
                    F.Assign (i, addi li (int 1)); F.Assign (j, addi lj (int 1)); wrap;
                    F.If (xp (F.PCmp F.GtE) [ lj; F.Local kl ], [ F.Assign (j, int 0) ], []) ]);
      F.ForRange (k, int 0, int 623, Z.one,
                  [ F.SetIndex (mt, li, band (subi (bxor (xp F.PGetItem [ mt; li ]) (muli (bxor prev (shr prev 30)) (zi "1566083941"))) li) mt_mask);
                    F.Assign (i, addi li (int 1)); wrap ]);
      F.SetIndex (mt, int 0, zi "2147483648") ]

(* genrand_uint32, its result in the local [y] *)
let mt_next env ctx (y : int) : F.stmt list =
  let mt = F.Global (mt_global env) and mti = F.Global (mti_global env) in
  let kk = fresh ctx and t = fresh ctx in
  let at e = xp F.PGetItem [ mt; e ] in
  let ly = F.Local y in
  [ F.If (xp (F.PCmp F.Lt0) [ mti; int 0 ], mt_init_genrand env ctx (int 5489), []);
    F.If (xp (F.PCmp F.GtE) [ mti; int 624 ],
          [ F.ForRange (kk, int 0, int 624, Z.one,
                        [ F.Assign (t, xp (F.PBin F.BitOr) [ band (at (F.Local kk)) (zi "2147483648");
                                                             band (at (xp (F.PBin F.Mod) [ addi (F.Local kk) (int 1); int 624 ])) (zi "2147483647") ]);
                          F.SetIndex (mt, F.Local kk,
                                      bxor (bxor (at (xp (F.PBin F.Mod) [ addi (F.Local kk) (int 397); int 624 ])) (shr (F.Local t) 1))
                                        (F.IfExp (xp (F.PCmp F.Eq0) [ band (F.Local t) (int 1); int 0 ], int 0, zi "2567483615"))) ]);
            F.SetGlobal (mti_global env, int 0) ], []);
    F.Assign (y, at mti);
    F.SetGlobal (mti_global env, addi mti (int 1));
    F.Assign (y, bxor ly (shr ly 11));
    F.Assign (y, bxor ly (band (shl ly 7) (zi "2636928640")));
    F.Assign (y, bxor ly (band (shl ly 15) (zi "4022730752")));
    F.Assign (y, bxor ly (shr ly 18)) ]

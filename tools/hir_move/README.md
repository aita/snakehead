# Moving the checker of bodies to H1

`move.py` makes the checker that reads H1, the HIR without types ([hir-check.md](../../docs/design/hir-check.md)), from 0.4's, which reads the syntax tree. `check.ml` changes on 0.4 meanwhile, so
the text of these files on the branch `claude/05-hir-check` is never changed by hand: it comes from the script and the edits.

| File | What |
|---|---|
| `move.py` | writes the files of its list `MOVED` (`check.ml`, `narrow.ml`, `decl.ml` and what they ask) and `h1/walk.ml`; `--check` says whether they are what it writes |
| `BASE` | the commit of 0.4 that they were made from |
| `edits/FILE.txt` | the edits after the substitutions: `@@ N` (how often; none: once), the old text, `==`, the new text |
| `edits/FILE.syntax` | the functions that keep the syntax tree (there `S`, its walk `SW`): what runs as a module is loaded. `walk.syntax`: the functions of `ast_walk.ml` that are wanted for H1 too |
| `edits/FILE.hints` | spans that read hints or a class's bases, which are the syntax tree's (`S` there): the text a span begins with, `...`, the text it ends with |
| `typecheck.sh` | `move.py`, then the first type error of each file, in some seconds |

`h1/tree.ml` and `h1/lower.ml` are written by hand.

## Taking 0.4 in

1. `git merge origin/0.4`. A conflict in one of the files above does not matter: they are written again (then `git add` them).
2. `python tools/hir_move/move.py origin/0.4`. An edit whose old text is not there as often as it says is an error that shows the text: 0.4 changed that place. Mend the edit in `edits/`.
3. `bash tools/hir_move/typecheck.sh`: what is new on 0.4 and needs an edit is a type error. Mostly it is a type read from an expression (`written_type`, not `ann_ty`), a hint that is taken apart (a span) or made (`S.mk`, not `A.mk`), or a function of the
   syntax tree that H1 has no twin of yet (a name more in `walk.syntax`, or in `TWINS`).
4. `git add`, then compare with 0.4: `git worktree add ../base origin/0.4 && python tests/hir_same_test.py --base ../base`.

The types do not see one thing: `==` and `compare` of expressions. A name that the checker made has the scope `Made`, one from the source its own, so `x.desc = A.Name n` would be false. The script writes `A.is_name n x` for that form; another one needs an edit.

These scripts go when 0.4 is no longer merged into 0.5's checker.

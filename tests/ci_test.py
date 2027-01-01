# SPDX-License-Identifier: MIT
"""The CI's own rules (.github/ci/, docs/internals.md, "The CI"): which jobs an event runs, which run lets a commit be
tagged, what is put into a release's draft, which night comes next, and what the report says. GitHub is a stub: a `gh` that answers from files.

    python tests/ci_test.py
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from dataclasses import replace
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
CI = ROOT / ".github" / "ci"
failed = 0


def expect(ok: bool, what: str) -> None:
    global failed
    if not ok:
        failed += 1
        print(f"FAIL {what}")


def plan(tmp: Path, branch: str, message: str, by_hand: str = "") -> dict[str, str]:
    """The outputs of ci.py matrix for a push, or for a run by hand."""
    out = tmp / "output"
    out.write_text("", encoding="utf-8")
    env = {**os.environ, "CI_EVENT": "workflow_dispatch" if by_hand else "push", "CI_BRANCH": branch, "CI_MESSAGE": message,
           "CI_INPUT_JOBS": by_hand, "CI_INPUT_REPEAT": "1", "GITHUB_OUTPUT": str(out)}
    r = subprocess.run([sys.executable, str(CI / "ci.py"), "matrix"], env=env, capture_output=True, text=True)
    return dict(line.split("=", 1) for line in out.read_text(encoding="utf-8").splitlines()) if r.returncode == 0 else {}


def names(matrix: str) -> set[str]:
    return {e["job"] for e in json.loads(matrix)["include"]} if matrix else set()


def first(outputs: dict[str, str]) -> set[str]:
    """The jobs a plan runs at once."""
    return set().union(*(names(outputs[stage]) for stage in ("test", "windows", "arm", "mac")))


def sets(tmp: Path) -> None:
    sys.path.insert(0, str(CI))
    import ci

    push, full = plan(tmp, "0.4", "x"), plan(tmp, "work", "x\n\nCI-Jobs: full")
    every = first(full)
    part = {n for n in first(push) if n.startswith("sample-")}   # (their programs are in the other jobs, with all others)
    expect("corpus-clang" in first(push) and "corpus-msvc" not in first(push) and push["later"] == "", "a push to 0.4 is the push set")
    expect(push["whole"] == "false" and full["whole"] == "true" and full["later"] == "", "the full set at once may be tagged, a push may not")
    release = plan(tmp, "0.4", "Version 0.4.0\n\nCI-Jobs: release")
    expect(bool(part) and first(release) == first(push) - part and first(release) | names(release["later"]) == every and release["whole"] == "true",
           "a release is the push set, then all the others")
    expect(first(plan(tmp, "0.4", "x\n\nCI-Jobs: corpus-gcc")) == first(push), "on a release branch no push has less than the push set")
    expect(first(plan(tmp, "work", "x\n\nCI-Jobs: corpus-gcc")) == {"corpus-gcc"}, "on another branch a job by name")
    nights = [first(plan(tmp, "0.4", "", f"night-{k}")) for k in (1, 2, 3)]
    week = {j.name for j in ci.JOBS if j.set == ci.WEEK}
    expect(first(push) - part | nights[0] | nights[1] | nights[2] == every - week and week <= every, "the pushes and three nights have every job but the week's, and the full set those too")
    expect(week == {"boards", "self-host", "dist-linux", "dist-arm64", "dist-windows", "corpus-clang-assert-wrapping", "corpus-clang-no-opt", "corpus-clang-one-thread"}, "what waits for the week is known: a new one needs its reason in docs/design/ci.md")
    expect(plan(tmp, "0.4", "", "night-1")["carry"] == push["carry"] == "true" and full["carry"] == "false", "nights and pushes carry results, the full set does not")
    expect(names(plan(tmp, "0.4", "", "night-1")["arm"]) == {"arm64", "corpus-arm64"} and names(release["later"]) >= {"arm64", "corpus-arm64"}, "arm64 Linux is of the nights and of a release")
    mac = plan(tmp, "0.4", "", "macos")
    expect("macos" not in every and names(mac["mac"]) == {"macos"} and mac["systems"] == '["macos-15"]', "macOS is in no set, and runs where it is asked for")
    expect("dist-macos" not in every and {f"dist-{s}" for s in ("linux", "arm64", "windows", "macos")} <= set(ci.FETCHES), "a release's archives are never carried, and macOS's is made by hand")
    expect("translated" in first(push) and push["translate"] == "true" and plan(tmp, "work", "x\n\nCI-Jobs: docs")["translate"] == "false", "every push to a release branch translates the compiler")
    both = plan(tmp, "0.4", "x\n\nCI-Jobs: release by-self-host")
    expect(both["compiler"] == "self-host" and both["test"] == release["test"] and both["later"] == release["later"] and push["compiler"] == "ocaml", "a release by the self-hosted compiler has the same jobs")
    expect(set(json.loads(both["self_host"])) == {"ubuntu-24.04", "ubuntu-24.04-arm", "windows-2022"} and push["self_host"] == "", "which is built where its tests run, and not on a push")
    expect(release["self_host"] != "" and json.loads(plan(tmp, "work", "x\n\nCI-Jobs: dist-macos")["self_host"]) == ["macos-15"], "and for a release's files")
    expect(release["whole"] == ("true" if not ci.RELEASE_BY_SELF_HOST or release["compiler"] == "self-host" else "false") and both["whole"] == "true", "what may be tagged")
    every_but_one = plan(tmp, "0.4", "", " ".join(sorted(every - {"docs"})))
    expect(every_but_one["whole"] == "false", "a run without one job may not be tagged")
    expect(plan(tmp, "work", "x\n\nCI-Jobs: no-such-job") == {}, "a job that is not there is an error")


def dealt(tmp: Path) -> None:
    """The machines of a job run each command between them, and each unsharded one once."""
    sys.path.insert(0, str(CI))
    import ci

    for job in ci.JOBS:
        parts = [ci.of_machine(job.commands, ci.shard.Shard(k, job.machines)) for k in range(1, job.machines + 1)]
        for c in job.commands:
            expect(sum(c in p for p in parts) == (job.machines if c.sharded or c.turn else 1), f"{job.name}: the machines that run {c}")
        expect(all(parts), f"{job.name}: each machine has a command")


def stub(tmp: Path, answers: dict[str, str], files: dict[str, Path] = {}) -> dict[str, str]:
    """An environment whose gh gives, for a path that holds a key of [answers], that JSON through the call's --jq; what it posts or deletes is kept, and the answer to a post is the number 77."""
    bin_dir = tmp / "bin"
    bin_dir.mkdir(exist_ok=True)
    (tmp / "answers.json").write_text(json.dumps(answers), encoding="utf-8")
    (tmp / "posted").write_text("", encoding="utf-8")
    gh = bin_dir / "gh"
    gh.write_text(f"""#!{sys.executable}
import json, subprocess, sys
args = sys.argv[1:]
if "POST" in args or "DELETE" in args:
    given = sys.stdin.read() if "-" in args else ""
    open({str(tmp / 'posted')!r}, "a").write(" ".join(args) + " " + given.replace("\\n", " ") + "\\n")
    if "--jq" in args:
        print(77)
    sys.exit()
for key, file in {({k: str(f) for k, f in files.items()})!r}.items():
    if key in args[1]:
        sys.stdout.buffer.write(open(file, "rb").read())
        sys.exit()
for key, answer in json.load(open({str(tmp / 'answers.json')!r})).items():
    if key in args[1]:
        if "--jq" not in args:
            print(answer)
            sys.exit()
        sys.exit(subprocess.run(["jq", "-r", args[args.index("--jq") + 1]], input=answer, text=True).returncode)
sys.exit("no answer: " + args[1])
""", encoding="utf-8")
    gh.chmod(0o755)
    return {**os.environ, "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}", "GITHUB_REPOSITORY": "o/r"}


def tag(tmp: Path) -> None:
    """tag.sh in a repository of its own, whose commit has the checks named."""
    def git(*argv: str) -> str:
        return subprocess.run(["git", *argv], cwd=tmp / "work", check=True, capture_output=True, text=True).stdout.strip()

    for checks, tagged in [
            ({"CI result": "success"}, False),                                    # a push's few jobs
            ({"CI result": "success", "Release result": "skipped"}, False),       # the same, as GitHub lists the check that did not run
            ({"CI result": "failure", "Release result": "failure"}, False),
            ({"CI result": "success", "Release result": "success"}, True)]:
        for d in ("work", "origin"):
            shutil.rmtree(tmp / d, ignore_errors=True)
        subprocess.run(["git", "init", "-q", "--bare", str(tmp / "origin")], check=True)
        (tmp / "work" / "docs" / "releases").mkdir(parents=True)
        git("init", "-q", "-b", "0.9")
        git("config", "user.name", "t")
        git("config", "user.email", "t@example.com")
        git("config", "commit.gpgsign", "false")
        git("remote", "add", "origin", str(tmp / "origin"))
        (tmp / "work" / "snakehead.opam").write_text('version: "0.9.1"\n', encoding="utf-8")
        git("add", ".")
        git("commit", "-q", "-m", "0.9.1")
        (tmp / "work" / "docs" / "releases" / "0.9.1.md").write_text(f"Commit: {git('rev-parse', 'HEAD')}\n\nFixes.\n", encoding="utf-8")
        git("push", "-q", "origin", "0.9")
        git("fetch", "-q", "origin")
        runs = [{"name": n, "conclusion": c, "app": {"slug": "github-actions"}} for n, c in checks.items()]
        # (GitHub filters by check_name: so does the stub, by the name in the path)
        env = stub(tmp, {f"check_name={n.replace(' ', '%20')}&": json.dumps({"check_runs": [r for r in runs if r["name"] == n]}) for n in ("CI result", "Release result")})
        r = subprocess.run(["bash", str(CI / "tag.sh")], cwd=tmp / "work", env=env, capture_output=True, text=True)
        expect((r.returncode == 0 and "0.9.1" in git("ls-remote", "--tags", "origin")) == tagged, f"tag.sh with the checks {checks}: exit status {r.returncode}\n{r.stdout}{r.stderr}")


def release(tmp: Path) -> None:
    """release.sh in a repository of its own, whose tag 0.9.1 has the archives named, made of the tagged commit unless said."""
    work = tmp / "work"

    def git(*argv: str) -> str:
        return subprocess.run(["git", *argv], cwd=work, check=True, capture_output=True, text=True).stdout.strip()

    (work / "docs" / "releases").mkdir(parents=True)
    git("init", "-q", "-b", "0.9")
    for k, v in (("user.name", "t"), ("user.email", "t@example.com"), ("commit.gpgsign", "false"), ("tag.gpgsign", "false")):
        git("config", k, v)
    (work / "a").write_text("a", encoding="utf-8")
    git("add", ".")
    git("commit", "-q", "-m", "0.4.0")
    git("tag", "-a", "-m", "old", "0.4.0")   # (from before there were archives)
    (work / "tools").mkdir()
    shutil.copy(ROOT / "tools" / "dist.py", work / "tools")
    git("add", ".")
    git("commit", "-q", "-m", "0.9.1")
    commit = git("rev-parse", "HEAD")
    git("tag", "-a", "-m", "Fixes.", "0.9.1")
    for v in ("0.4.0", "0.9.1", "0.9.2"):   # (0.9.2 has no tag)
        (work / "docs" / "releases" / f"{v}.md").write_text(f"Commit: {commit}\n\nFixes of {v}.\n", encoding="utf-8")

    systems = {"dist-linux": "linux-x86_64.tar.gz", "dist-arm64": "linux-arm64.tar.gz", "dist-windows": "windows-x86_64.zip", "dist-macos": "macos-arm64.tar.gz"}
    three = {"dist-linux", "dist-arm64", "dist-windows"}
    draft, published = [{"id": 5, "tag_name": "0.9.1", "draft": True}], [{"id": 5, "tag_name": "0.9.1", "draft": False}]
    cases: list[tuple[str, set[str], list[dict[str, Any]], int | None, dict[str, Any]]] = [
            ("all four", {*systems}, [], 7, {}), ("no Mac", three, [], 6, {}), ("no Windows", {"dist-linux", "dist-arm64", "dist-macos"}, [], None, {}),
            ("another commit's", {*systems}, [], None, {"sha": "0" * 40}), ("another version's", {*systems}, [], None, {"version": "0.9.1-dev"}),
            ("a damaged one", {*systems}, [], None, {"damaged": True}), ("published already", {*systems}, published, 0, {}), ("a draft without a Mac", {*systems}, draft, 7, {}),
            ("a dry run", {*systems}, [], 0, {"dry": True})]
    for what, jobs, releases, uploads, options in cases:
        answers: dict[str, str] = {}
        files: dict[str, Path] = {}
        for number, (job, end) in enumerate(systems.items(), 1):
            name, data = f"snakehead-{options.get('version', '0.9.1')}-{end}", job.encode()
            with zipfile.ZipFile(tmp / f"{job}.zip", "w") as z:
                z.writestr(name, data + (b"x" if options.get("damaged") else b""))
                z.writestr(f"{name}.sha256", f"{hashlib.sha256(data).hexdigest()}  {name}\n")
                for other in ("snakehead_0.9.1_amd64.deb", "snakehead-0.9.1-x86_64.AppImage") if job == "dist-linux" else ():
                    z.writestr(other, data)
                    z.writestr(f"{other}.sha256", f"{hashlib.sha256(data).hexdigest()}  {other}\n")
            files[f"artifacts/{number}/zip"] = tmp / f"{job}.zip"
            answers[f"artifacts?name={job}&"] = json.dumps({"artifacts": [
                {"id": number, "expired": False, "created_at": "2026-01-02", "workflow_run": {"head_sha": options.get("sha", commit)}},
                {"id": 99, "expired": True, "created_at": "2026-01-03", "workflow_run": {"head_sha": commit}}] if job in jobs else []})
        answers |= {"releases?": json.dumps(releases), "releases/5/assets": json.dumps([{"id": 8, "name": "SHA256SUMS"}, {"id": 9, "name": "snakehead-0.9.1-linux-x86_64.tar.gz"}]),
                    "releases/77/assets": "[]"}
        env = stub(tmp, answers, files)
        r = subprocess.run(["bash", str(CI / "release.sh"), *(["--dry-run"] if options.get("dry") else [])], cwd=work, env=env, capture_output=True, text=True)
        posted = (tmp / "posted").read_text(encoding="utf-8").splitlines()
        sent = [line for line in posted if "uploads.github.com" in line]
        said = f"a release with {what}: exit status {r.returncode}, {posted}\n{r.stdout}{r.stderr}"
        expect((r.returncode == 0 and len(sent) == uploads) if uploads is not None else (r.returncode != 0 and posted == []), said)
        if uploads and not releases:
            body = [line for line in posted if "repos/o/r/releases --input" in line]
            expect(len(body) == 1 and '"draft": true' in body[0] and "Fixes of 0.9.1." in body[0] and "Commit:" not in body[0] and "SHA256SUMS" in sent[-1], said)
        if releases == draft:
            expect(sum("DELETE" in line for line in posted) == 2 and all("releases/5/" in line for line in sent), said)
        expect(("::warning::" in r.stdout) == (what == "no Mac"), said)


def night(tmp: Path) -> None:
    def runs(*of: tuple[str, str, str]) -> str:
        return json.dumps({"workflow_runs": [{"display_title": f"{jobs} of 0.10", "head_sha": sha, "conclusion": how} for jobs, sha, how in of]})

    refs = json.dumps([{"ref": f"refs/heads/{b}"} for b in ("0.9", "0.10", "0.2", "0.9-try")])
    for day, before, started in [
            ("3", [], "night-1"), ("3", [("night-1", "old", "success")], "night-2"), ("3", [("night-3", "old", "failure"), ("night-2", "older", "success")], "night-1"),
            ("3", [("night-1", "tip", "failure")], ""), ("3", [("night-2", "tip", "cancelled"), ("night-1", "old", "success")], "night-2"),
            ("3", [("corpus-gcc", "tip", "success"), ("night-1", "old", "success")], "night-2"),
            ("7", [("night-1", "tip", "success")], "full"), ("7", [("night-1", "tip", "success"), ("full", "tip", "success")], "")]:
        env = stub(tmp, {"matching-refs": refs, "commits/0.10": json.dumps({"sha": "tip"}), "/runs?": runs(*before)})
        r = subprocess.run(["bash", str(CI / "night.sh")], env={**env, "DAY": day}, capture_output=True, text=True)
        posted = (tmp / "posted").read_text(encoding="utf-8")
        expect(r.returncode == 0 and (f"inputs[jobs]={started}" in posted and "ref=0.10" in posted if started else posted == ""),
               f"the night of day {day} after {before}: {posted!r}, not {started!r}\n{r.stderr}")
        expect(("inputs[jobs]=macos" in posted) == (started == "full"), f"macOS runs beside the full set alone: {posted!r}")


def reports(tmp: Path) -> None:
    d = tmp / "reports"
    d.mkdir()
    for job, what in (("corpus-msvc", ["bytes_words"]), ("corpus-gcc", ["bytes_words", "lists"])):
        (d / f"{job}.json").write_text(json.dumps({"job": job, "part": "1/1", "key": "", "again": [], "minutes": 2, "failures": [{"command": "c", "runs": 1, "of": 1, "what": what}]}), encoding="utf-8")
    r = subprocess.run([sys.executable, str(CI / "ci.py"), "report", str(d)], capture_output=True, text=True, env={k: v for k, v in os.environ.items() if k != "GITHUB_STEP_SUMMARY"})
    expect("| bytes_words | corpus-gcc, corpus-msvc |\n| lists | corpus-gcc |" in r.stdout, f"the report names each failure once, with its jobs: {r.stdout}{r.stderr}")


def samples(tmp: Path) -> None:
    """The programs of the sample jobs: which changed since the last green push, and every part of all in turn."""
    def git(*argv: str) -> str:
        return subprocess.run(["git", *argv], cwd=ROOT, check=True, capture_output=True, text=True).stdout.strip()

    base = git("rev-parse", "HEAD")
    runs = [(4, "success", "0" * 40, "other"), (3, "failure", "1" * 40, "0.4"), (2, "success", base, "0.4"), (1, "success", "2" * 40, "0.4")]
    zipped = tmp / "plan.zip"
    with zipfile.ZipFile(zipped, "w") as z:
        z.writestr("plan.json", json.dumps({"number": 11}))
    env = stub(tmp, {"artifacts?name=push-plan": json.dumps({"artifacts": [
        {"id": k, "expired": False, "created_at": f"2026-01-0{k}", "workflow_run": {"id": k, "head_branch": branch, "head_sha": sha}} for k, _, sha, branch in runs]}),
        **{f"actions/runs/{k}": json.dumps({"conclusion": how}) for k, how, _, _ in runs}}, {"artifacts/3/zip": zipped})
    # (in a clone: other tests read this tree's programs at the same time)
    tree = tmp / "tree"
    subprocess.run(["git", "clone", "-q", "--depth", "1", ROOT.as_uri(), str(tree)], check=True)
    shutil.copytree(ROOT / ".github", tree / ".github", dirs_exist_ok=True)
    for f in (ROOT / "tests").glob("*.py"):
        shutil.copy(f, tree / "tests")
    program = tree / "tests" / "cases" / "bytes_words.py"
    program.write_bytes(program.read_bytes() + b"\n# (changed by ci_test.py)\n")
    r = subprocess.run([sys.executable, str(tree / ".github" / "ci" / "ci.py"), "sample"], cwd=tree, env={**env, "CI_BRANCH": "0.4"}, capture_output=True, text=True)
    number, changed = 0, []
    if r.returncode == 0:
        got = json.loads((tree / "build" / "ci-plan" / "plan.json").read_text(encoding="utf-8"))
        number, changed = got["number"], got["changed"]
    expect(number == 12 and "bytes_words" in changed and len(changed) < 20,
           f"push 12 of 0.4 takes the program that changed since the last green push: {number}, {changed}\n{r.stdout}{r.stderr[-2000:]}")
    sys.path[:0] = [str(CI), str(ROOT / "tests")]
    import ci
    import corpus_test
    everything = [p[0] for p in corpus_test.PROGRAMS]
    ci.PLAN = tmp / "ci-plan"
    for programs in (1, 2, 3, 5, 8, 200):
        lanes = [lane for k in (1, 2) for lane in ci.lanes_of(programs, ci.shard.Shard(k, 2), 4)]
        expect(sorted(lanes) == sorted(f"{k}/{min(8, programs)}" for k in range(1, min(8, programs) + 1)), f"two machines run every lane of {programs} programs once: {lanes}")
    seen: dict[str, set[str]] = {}
    for number in range(4 * ci.PARTS):
        ci.write_plan(number, ["changed_one"], everything[number % ci.PARTS::ci.PARTS])
        for job in ci.JOBS:
            for c in job.commands if job.set == ci.SAMPLE else []:
                chosen = ci.chosen(c)
                expect("changed_one" in chosen, f"a changed program runs with {c}")
                seen.setdefault(str(c), set()).update(chosen)
    for command, programs in seen.items():
        some = [c.turn for job in ci.JOBS for c in job.commands if str(c) == command and c.turn][0]
        expect(len(some) == 1 or programs >= set(everything), f"in {4 * ci.PARTS} pushes {command} has every program")


def keys(tmp: Path) -> None:
    """What a job's key holds: a change of a file must change the key of every job that can see it."""
    sys.path[:0] = [str(CI), str(ROOT / "tests")]
    import ci
    base = dict(ci.tree())
    jobs = ci.select(ci.FULL)[0]

    def changed(*paths: str) -> tuple[set[str], set[str]]:
        """The jobs whose key another content of [paths] changes, and those whose programs' key it changes."""
        found: list[list[str]] = []
        for tree in (base, {**base, **{p: "another" for p in paths}}):
            setattr(ci, "tree", lambda files=tuple(sorted(tree.items())): files)
            found.append([ci.key(j, "1/1", "image") for j in jobs] + [ci.programs_key(j, "image") for j in jobs])
        whole = [a != b for a, b in zip(*found)]
        return {j.name for j, c in zip(jobs, whole) if c}, {j.name for j, c in zip(jobs, whole[len(jobs):]) if c}

    gcc = next(j for j in jobs if j.name == "corpus-gcc")
    other = replace(gcc, commands=[ci.py("tests/corpus_test.py", "--cc", "gcc", "--hash-seed", "7", sharded=True)])
    expect(ci.key(gcc, "1/3", "image") != ci.key(other, "1/3", "image") and ci.programs_key(gcc, "image") != ci.programs_key(other, "image"), "another option of a job is another key")
    kept = ci.tree
    every = {j.name for j in jobs}
    try:
        expect(all(p in base for p in ("compiler/ocaml/src/cli/version.ml", "snakehead.opam", "runtime/src/core.cpp", "compiler/ocaml/src/semantic/check.ml", "compiler/ocaml/src/driver/build.ml", "tests/reports.py")),
               "the files this test changes are there")
        expect(changed("compiler/ocaml/src/cli/version.ml") == ({"front-end"}, {"front-end"}), "the version's number is seen by the front end's job alone")
        for path in ("runtime/src/core.cpp", "a_new_directory/file", "tests/a_new_file.txt", "compiler/ocaml/src/semantic/check.ml", ".github/workflows/ci.yml"):
            expect(changed(path)[0] == every, f"every job sees {path}")
        for path in ("runtime/src/core.cpp", "compiler/ocaml/src/driver/build.ml", "tests/corpus_test.py", "tests/reports.py", "a_new_directory/file", "stdlib/snakehead_system_build.py"):
            expect(changed(path)[1] == every, f"the programs' results depend on {path}")
        for path in ("compiler/ocaml/src/semantic/check.ml", "tests/cases/bytes_words.py", "stdlib/re/_engine.py"):
            expect(changed(path)[1] == set(), f"{path} is in the programs' own keys, not in what they have in common")
        expect("corpus-gcc" not in changed("docs/build.md")[0] and "docs" in changed("docs/build.md")[0], "the documents are seen by few")
        opam = base["snakehead.opam"]
        expect(re.search(r"^version:", opam, re.MULTILINE) is None and "ocaml" in opam, "snakehead.opam is in a key without its version")
    finally:
        setattr(ci, "tree", kept)


def carried(tmp: Path) -> None:
    """Which results may be carried: none that failed by the same key, but where it passed many times since."""
    sys.path[:0] = [str(CI)]
    import ci

    def artifact(run: int, day: int) -> dict[str, object]:
        return {"id": run, "expired": False, "created_at": f"2026-01-{day:02}", "workflow_run": {"id": run, "head_sha": "a" * 40}}

    here = ci.artifacts
    try:
        for passed, failed, steady, how in [([1], [], [], "passed"), ([], [], [], ""), ([], [1], [], ""), ([2], [1], [], "flaky"), ([1], [2], [], "flaky"),
                                            ([3], [2], [3], "passed"), ([1, 4], [4], [3], "flaky")]:
            kept = {"passed-x": passed, "failed-x": failed, "steady-x": steady}
            setattr(ci, "artifacts", lambda name, kept=kept: [artifact(d, d) for d in sorted(kept[name], reverse=True)])
            expect(ci.verdict("x")[0] == how, f"passed on days {passed}, failed {failed}, twenty times {steady}: {ci.verdict('x')}, not {how!r}")
        # of a program: the same, from what the runs left of the job's programs
        job = next(j for j in ci.JOBS if j.name == "corpus-gcc")
        setattr(ci, "artifacts", lambda name: [artifact(d, d) for d in (3, 2, 1)] if name.endswith("-1") else [])
        unpacked = ci.unpacked
        left = {1: {"passed": {"p": "p", "q": "q", "r": "r"}, "failed": {}, "steady": False}, 2: {"passed": {}, "failed": {"q": "q", "r": "r"}, "steady": False},
                                 3: {"passed": {"r": "r"}, "failed": {}, "steady": True}}
        setattr(ci, "unpacked", lambda a: left[a["id"]])
        found, flaky = ci.known_programs(job)
        setattr(ci, "unpacked", unpacked)
        expect(set(found) == {"p", "q", "r"} and flaky == {"q"}, f"a program that failed by the same key is not carried until it is steady: {found}, {flaky}")
    finally:
        setattr(ci, "artifacts", here)

    both, linux, mac = '["ubuntu-24.04", "windows-2022"]', '["ubuntu-24.04"]', '["macos-15"]'
    every = '["ubuntu-24.04", "ubuntu-24.04-arm", "windows-2022"]'

    def needs(planned: str, results: str, looked: str = "skipped", left: str = "") -> dict[str, dict[str, object]]:
        """[planned], [left]: the stages with something to run; [results]: of the compilers of Linux and Windows, test, windows and later,
        and, where they are not left out, of the compilers of arm64 and macOS, arm and mac."""
        systems = mac if planned == "mac" else every if "arm" in planned else both if "windows" in planned or "later" in planned else linux
        run = dict(zip(("compiler", "compiler-windows", "test", "windows", "later", "compiler-arm", "compiler-mac", "arm", "mac"), ({"s": "success", "-": "skipped", "f": "failure", "c": "cancelled"}[c] for c in results.ljust(9, "-"))))
        return {"plan": {"result": "success", "outputs": {"systems": systems, **{s: "some" if s in planned.split() else "" for s in ci.STAGES}}},
                **{job: {"result": result, "outputs": {"carried": looked, **{s: "some" if s in left.split() else "" for s in ci.STAGES}} if job == "compiler" else {}}
                   for job, result in run.items()}}

    def self_host(how: str, run: dict[str, dict[str, object]]) -> dict[str, dict[str, object]]:
        run["plan"]["outputs"]["self_host"] = linux   # type: ignore[index]
        return {**run, "self-host": {"result": how, "outputs": {}}}

    for what, run, green in [
            ("a self-hosted compiler", self_host("success", needs("test", "s-s--")), True), ("one that was not built", self_host("failure", needs("test", "s-s--")), False),
            ("a push", needs("test windows", "ssss-"), True), ("one that fails", needs("test windows", "ssfs-"), False), ("one that fails on Windows", needs("test windows", "sssf-"), False),
            ("one stopped", needs("test windows", "sscs-"), False), ("tests that did not run", needs("test windows", "ss-s-"), False), ("Linux alone", needs("test", "s-s--"), True),
            ("no compiler", needs("test windows", "fs-s-"), False), ("no compiler on Windows", needs("test windows", "sfs--"), False),
            ("a night with arm64", needs("test windows arm", "ssss-s-s-"), True), ("one that fails there", needs("test windows arm", "ssss-s-f-"), False),
            ("one without its compiler", needs("test windows arm", "ssss-f---"), False), ("macOS alone", needs("mac", "------s-s"), True), ("no Mac", needs("mac", "------c--"), False),
            ("a release", needs("test later", "sss-s"), True), ("a release whose later jobs did not run", needs("test later", "sss--"), False),
            ("a release all carried", needs("test later", "ss---", "success"), True),
            ("a release with the push set carried", needs("test later", "ss--s", "success", "later"), True),
            ("a release whose jobs were left to run, and did not", needs("test later", "sss--", "success", "test later"), False),
            ("a lookup that failed, and all run", needs("test later", "sss-s", "failure"), True),
            ("a lookup that failed, and nothing run", needs("test later", "ss---", "failure"), False)]:
        expect(ci.green(run) == green, f"{what} is {'green' if green else 'red'}")


def wrongly_carried(tmp: Path) -> None:
    """A job that fails though its key has passed (an input the key misses, or luck) is named by the run that carries nothing."""
    d = tmp / "reports"
    d.mkdir()
    failure = {"command": "c", "runs": 1, "of": 1, "what": ["lists"]}
    for job, again in (("corpus-gcc", ["lists"]), ("re", []), ("docs", [])):
        (d / f"{job}.json").write_text(json.dumps({"job": job, "part": "1/1", "key": f"{job}-key", "again": again, "minutes": 1, "failures": [failure]}), encoding="utf-8")
    old = json.dumps({"artifacts": [{"id": 1, "expired": False, "created_at": "2026-01-01"}]})
    env = stub(tmp, {"name=passed-re-key&": old, "name=passed-": json.dumps({"artifacts": []})})
    r = subprocess.run([sys.executable, str(CI / "ci.py"), "report", str(d)], capture_output=True, text=True,
                       env={**{k: v for k, v in env.items() if k != "GITHUB_STEP_SUMMARY"}, "GH_TOKEN": "x"})
    expect("passed before with the same key** (flaky, or the key misses an input: UNSEEN in ci.py): lists in corpus-gcc, re 1/1\n" in r.stdout + "\n", f"the report names what a key would have carried wrongly: {r.stdout}{r.stderr[-800:]}")


def main() -> int:
    with tempfile.TemporaryDirectory() as tmp:
        for part in (sets, dealt, tag, release, night, reports, samples, keys, carried, wrongly_carried):
            here = Path(tmp, part.__name__)
            here.mkdir()
            part(here)
    print("the CI's rules hold" if not failed else f"{failed} of the CI's rules do not hold")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

"""Calls of many functions of the standard library with a loaded module's values, each as CPython gives it."""

import io, os, sys


def t(name, f):
    try:
        print(name, f())
    except Exception as e:
        print(name, "RAISED", type(e).__name__, e)


import configparser, random, urllib.parse, shutil, csv, math, fnmatch, subprocess, statistics, decimal, glob, json, tempfile, datetime, ipaddress, fractions, pickle, struct, getopt, html.parser, logging, calendar, base64, time, traceback, operator, functools, heapq, bisect, collections, string, copy

d = tempfile.mkdtemp()
p = os.path.join(d, "x.ini")
open(p, "w").close()
with open(p, "w") as f:
    f.write("[s]\nk = v\n")
c = configparser.ConfigParser()
t("read", lambda: (len(c.read([p])), c["s"]["k"], c.has_option("s", "k"), dict(c["s"])))
t("read1", lambda: len(configparser.ConfigParser().read(p)))
t("prefixes", lambda: configparser.ConfigParser(comment_prefixes=("%",)).sections())


def wr():
    o = io.StringIO()
    c.write(o)
    return o.getvalue()


t("cwrite", wr)
r = random.Random(1)
t("choices", lambda: r.choices("abc", weights=[1, 0, 0], k=2))
t("choices2", lambda: r.choices([1, 2], cum_weights=(1, 2), k=2))
t("sample", lambda: r.sample([1, "a", None], 2))
t("gauss", lambda: r.gauss(0, 1) != 0)
t("utime", lambda: os.utime(p, (1, 2)) or os.stat(p).st_mtime)
t("unparse", lambda: urllib.parse.urlunparse(("http", "h", "/p", "", "q=1", "")))
t("unsplit", lambda: urllib.parse.urlunsplit(urllib.parse.urlsplit("http://h/p?q#f")))
t("parsed", lambda: (urllib.parse.urlparse("http://u:p@h:80/x").port, urllib.parse.parse_qsl("a=1&b=2"), tuple(urllib.parse.urlparse("//h/p"))))
t("walk", lambda: [(os.path.basename(a), b, sorted(x)) for a, b, x in os.walk(d, onerror=print)][0][2])
t("copytree", lambda: sorted(os.listdir(shutil.copytree(d, d + "2", ignore=shutil.ignore_patterns("*.ini")))))
t("copytree2", lambda: sorted(os.listdir(shutil.copytree(d, d + "3", ignore=lambda where, names: []))))
t("rmtree", lambda: shutil.rmtree(d + "3", onexc=lambda f, x, e: print("bad")))
t("disk", lambda: shutil.disk_usage("/").total > 0)


def dw():
    o = io.StringIO()
    w = csv.DictWriter(o, fieldnames=["a", "b"])
    w.writeheader()
    w.writerow({"a": 1, "b": "x"})
    w.writerows([{"a": 2, "b": None}])
    return o.getvalue()


t("dictwriter", dw)


def cw():
    o = io.StringIO()
    w = csv.writer(o, delimiter="\t", quoting=csv.QUOTE_ALL, lineterminator="\n")
    w.writerows([[1, 2], ("a", 3.5)])
    return o.getvalue()


t("cwriter", cw)
t("fsum", lambda: (math.fsum(x / 10 for x in range(3)), math.dist([0, 0], (3, 4)), math.isclose(1, 1.0), math.comb(5, 2), math.gcd(4, 6, 8)))
t("filter", lambda: fnmatch.filter(["a.py", "b.c"], "*.py"))
t(
    "call",
    lambda: (
        subprocess.call(["true"]),
        subprocess.call("exit 3", shell=True),
        subprocess.getoutput("echo a"),
        subprocess.getstatusoutput("exit 2"),
        subprocess.check_call(("true",)),
    ),
)
t("cpe", lambda: str(subprocess.CalledProcessError(1, "x")))


def to():
    try:
        subprocess.run(["sleep", "5"], timeout=0.05)
    except subprocess.TimeoutExpired as e:
        return str(e)[:20], e.timeout


t("timeout", to)
t(
    "stats",
    lambda: (
        statistics.fmean([1, 2]),
        statistics.quantiles([1, 2, 3, 4]),
        statistics.correlation([1, 2, 3], [1, 2, 3.5]),
        statistics.pvariance([1, 2]),
        statistics.linear_regression([1, 2], [3, 4]).slope,
        statistics.NormalDist(0, 1).cdf(0),
    ),
)


def dc():
    with decimal.localcontext() as x:
        x.prec = 3
        return decimal.Decimal(1) / 3, decimal.Decimal("1").as_tuple(), decimal.Decimal("NaN").is_nan()


t("decimal", dc)


def di():
    try:
        decimal.Decimal("x")
    except decimal.InvalidOperation as e:
        return type(e).__name__


t("invalid", di)
t("glob", lambda: (glob.glob("*.ini", root_dir=d), glob.escape("[")))


def jf():
    with open(p, "w") as f:
        json.dump({"a": [1]}, f)
    with open(p) as f:
        return json.load(f)


t("jsonf", jf)
t("hook", lambda: json.loads('{"a": 1}', object_hook=lambda o: list(o.items())))
t("pairs", lambda: json.loads('{"a": 1, "a": 2}', object_pairs_hook=lambda o: o))
t("seps", lambda: json.dumps({"é": (1, 2)}, separators=(",", ":"), ensure_ascii=False))
t("floats", lambda: json.loads("1.10", parse_float=str))
t("encoder", lambda: json.JSONEncoder(indent=1).encode([1]))
t(
    "dt",
    lambda: (
        datetime.datetime(2020, 1, 2, tzinfo=datetime.timezone(datetime.timedelta(hours=2))).isoformat(),
        datetime.datetime.combine(datetime.date(2020, 1, 1), datetime.time(3)),
        datetime.datetime.fromtimestamp(0, datetime.timezone.utc),
        max(datetime.date(2020, 1, 1), datetime.date(2021, 1, 1)),
        datetime.date(2020, 1, 1).replace(year=2021),
        datetime.timedelta(days=1) * 2,
        {datetime.date(2020, 1, 1): 1},
    ),
)
t(
    "frac",
    lambda: (
        fractions.Fraction(1, 3) + 1,
        fractions.Fraction(0.5),
        2 * fractions.Fraction("1/3"),
        fractions.Fraction(1, 3) < 1,
        sum([fractions.Fraction(1, 2)] * 2),
    ),
)
t("pickle", lambda: pickle.loads(pickle.dumps([{"a"}, (1, None), b"x", 2**70])))
t(
    "struct",
    lambda: (struct.calcsize("ii"), struct.Struct(">H").pack(1), list(struct.iter_unpack("<H", b"\1\0\2\0")), struct.unpack_from("<H", b"\0\1\0", 1)),
)
t("getopt", lambda: getopt.getopt(["-a", "--long=3", "x"], "a", ["long="]))
t("logf", lambda: logging.getLevelName(20))
t(
    "cal",
    lambda: (
        calendar.month(2020, 2).splitlines()[0].strip(),
        calendar.monthrange(2020, 2)[1],
        calendar.weekday(2020, 1, 1) == 2,
        calendar.monthcalendar(2020, 2)[0],
    ),
)
t("b64", lambda: (base64.urlsafe_b64decode("YWI="), base64.b32encode(b"a"), base64.b64decode(b"YWI=", validate=True), base64.b85encode(b"abc")))
t("tb", lambda: traceback.format_exception_only(ValueError("x")))
t("stringio", lambda: (io.BytesIO(b"abc").read(2), list(io.StringIO("a\nb")), io.TextIOWrapper(io.BytesIO(b"x\n")).readline()))
t("env", lambda: ("PATH" in os.environ, os.environ.get("NOPE", "d"), sorted(k for k in os.environ if k == "PATH")))
t(
    "osmisc",
    lambda: (
        os.path.relpath("/a/b", "/a"),
        os.path.commonpath(["/a/b", "/a/c"]),
        os.path.expanduser("~") != "",
        os.cpu_count() > 0,
        os.linesep,
        os.fspath("a"),
        os.access(d, os.R_OK),
    ),
)


def scan():
    with os.scandir(d) as it:
        return [(e.name, e.is_file(), e.stat().st_size) for e in it]


t("scandir", scan)


def rn():
    os.rename(p, p + "2")
    os.makedirs(os.path.join(d, "q/r"), exist_ok=True)
    os.replace(p + "2", p)
    os.chmod(p, 0o600)
    return oct(os.stat(p).st_mode & 0o777), os.path.getsize(p) > 0, os.path.samefile(p, p)


t("rename", rn)
t("cwd", lambda: os.chdir(d) or os.path.basename(os.getcwd()) == os.path.basename(d))
t("deep", lambda: copy.deepcopy({"a": [datetime.date(2020, 1, 1)]}))
t("which", lambda: shutil.which("sh") is not None)
t("args", lambda: len(sys.argv) > 0)
t("time", lambda: (time.perf_counter() > 0, time.monotonic_ns() > 0, time.sleep(0)))
shutil.rmtree(d)
shutil.rmtree(d + "2")

# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""subprocess, given its commands as tuples and as values whose type is known only when the program runs, by python mode."""
import subprocess
from json import loads as J


def subprocess_1():
    x = ['echo', 'a']
    print(subprocess.run(x, capture_output=True, text=True).stdout)


def subprocess_2():
    x = ('echo', 'a')
    print(subprocess.run(x, capture_output=True, text=True).stdout)


def subprocess_3():
    x = ('echo', 'a')
    print(subprocess.check_output(x))


def subprocess_4():
    print(subprocess.run(['sh', '-c', 'echo $Q'], env={'Q': '1', 'PATH': '/bin:/usr/bin'}, capture_output=True, text=True, timeout=5).stdout)


def subprocess_5():
    print(subprocess.run(J('["echo", "a"]'), capture_output=True, text=True).stdout, subprocess.run(('echo', 'a'), stdout=subprocess.PIPE).stdout)


def subprocess_6():
    print(subprocess.check_output(('echo', 'a')), subprocess.check_output(['echo', 'a'], text=True), subprocess.call(('true',)), subprocess.check_call(['true'], timeout=5))


def subprocess_7():
    p = subprocess.Popen(('cat',), stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    print(p.communicate('abc', timeout=5), p.returncode, subprocess.list2cmdline(('a b', 'c')), subprocess.list2cmdline(['a']))


def subprocess_8():
    print(subprocess.run(['sh', '-c', 'exit 3']).returncode, subprocess.getoutput('echo 1'), subprocess.getstatusoutput('exit 2'))


def subprocess_9():
    subprocess.run(('sh', '-c', 'exit 3'), check=True)


def subprocess_10():
    e = {'Q': '1', 'PATH': '/bin'}
    print(subprocess.run(('sh', '-c', 'echo $Q'), env=e, capture_output=True, text=True))


def subprocess_11():
    subprocess.run(('sleep', '5'), timeout=0.05)


def subprocess_12():
    p = subprocess.Popen(['sleep', '5'])
    p.wait(timeout=0)


def subprocess_13():
    r = subprocess.run(('true',))
    print(r, r.args, isinstance(r, subprocess.CompletedProcess))
    r.check_returncode()


def attempt(f):
    print("--", f.__name__)
    try:
        f()
    except Exception as e:
        print(type(e).__name__, e)


for f in [subprocess_1, subprocess_2, subprocess_3, subprocess_4, subprocess_5, subprocess_6, subprocess_7,
          subprocess_8, subprocess_9, subprocess_10, subprocess_11, subprocess_12, subprocess_13]:
    attempt(f)

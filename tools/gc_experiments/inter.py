"""inter.py OUT ROUNDS NAME=EXE[,ENV=V]...: the versions by turns on each of the 50 programs: least CPU seconds, peak MB, digest."""
import os,sys,json,hashlib
S='/tmp/claude-0/s/441704407550/scratchpad'; T=S+'/top'; P=json.load(open(S+'/big50.json'))
out,R=sys.argv[1],int(sys.argv[2]); V=[(a.split('=',1)[0],a.split('=',1)[1].split(',')) for a in sys.argv[3:]]
r={n:{} for n,_ in V}
for k in range(R):
    for i,p in enumerate(P):
        for n,(exe,*env) in (V if (k+i)%2==0 else V[::-1]):
            o=f'{S}/sw/o'; fd=os.open(o,os.O_CREAT|os.O_TRUNC|os.O_RDWR); z=os.open('/dev/null',os.O_WRONLY)
            e={**os.environ,'SNAKEHEAD_STDLIB':T+'/stdlib',**dict(x.split('=') for x in env)}
            pid=os.posix_spawn('/bin/bash',['bash','-c',f'ulimit -s unlimited; cd {T}; exec {exe} {p}'],e,file_actions=[(os.POSIX_SPAWN_DUP2,fd,1),(os.POSIX_SPAWN_DUP2,z,2)])
            _,st,ru=os.wait4(pid,0); os.close(fd); os.close(z); d=hashlib.md5(open(o,'rb').read()).hexdigest()
            t=ru.ru_utime+ru.ru_stime; q=r[n].get(p); r[n][p]=(min(t,q[0]) if q else t,max(ru.ru_maxrss/1024,q[1]) if q else ru.ru_maxrss/1024,d,st)
json.dump(r,open(out,'w')); b=r[V[0][0]]
for n,_ in V:
    x=r[n]; q=sorted(x[p][0]/b[p][0] for p in P); m=sorted(x[p][1]/b[p][1] for p in P)
    print(f"{n:10} sum {sum(x[p][0] for p in P)/sum(b[p][0] for p in P):.2f} ({sum(x[p][0] for p in P):.1f} s) med {q[25]:.2f} {q[0]:.2f}-{q[-1]:.2f}; GB {sum(x[p][1] for p in P)/1000:.1f} med x{m[25]:.1f} max {max(x[p][1] for p in P):.0f} MB; differ {sum(x[p][2]!=b[p][2] or x[p][3]!=b[p][3] for p in P)}")

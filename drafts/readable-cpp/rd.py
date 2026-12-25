import re,glob,sys
def k(l):
    s=l.strip()
    if not s: return 'blank'
    if s.startswith('//'): return 'comment'
    if re.match(r'snakehead::shadow::|SNK_(ROOTS|CHECK|SAFEPOINT|FRAME|ENTER|LIB_FRAME|PASS)\b|static constexpr snakehead::Function fn_',s): return 'bookkeeping'
    if s in '{}' or s in('};','});','}));','} else {'): return 'brace'
    return 'code'
for name,fs in (("shop",["../tst/r/shop.cpp"]),("cases",[f for f in glob.glob("tests/golden/*.cpp") if 'main' not in f])):
    c={};pre=0;ch=0
    for f in fs:
        for l in open(f): c[k(l)]=c.get(k(l),0)+1; pre+=l.count('snakehead::')*11; ch+=len(l.strip())
    print(name,len(fs),c,"bookkeeping of (book+code)",round(100*c['bookkeeping']/(c['bookkeeping']+c['code'])),"prefix chars %",round(100*pre/ch))

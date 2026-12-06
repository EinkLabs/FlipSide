"""Stage 4.5 host integration: SQLite production queries + Lua production exchange.
Transport and remote DB import are simulated; no native KOReader runtime.
"""
from pathlib import Path
import os, sqlite3, subprocess, tempfile, time, urllib.parse
ROOT=Path(__file__).resolve().parents[2]
s=(ROOT/'lib/statistics/flipside_learning_audit.lua').read_text()
local_q=s.split('local REVIEW_EVIDENCE_SQL = [[',1)[1].split(']]',1)[0]
remote_q=s.split('local REMOTE_REVIEW_EVIDENCE_SQL = [[',1)[1].split(']]',1)[0]
promote=s.split('local function recoverSharedAuditEvents(conn, now)',1)[1].split('runStatement(conn, [[',1)[1].split(']], now)',1)[0]
os.environ['TZ']='UTC'; time.tzset()
t=1796420000; day=time.strftime('%Y-%m-%d',time.gmtime(t))
cols=('event_key','word','review_time','got','undone','archived','hidden','review_mode')

def lua(v):
    if isinstance(v,str): return '"'+v.replace('\\','\\\\').replace('"','\\"').replace('\n','\\n')+'"'
    if isinstance(v,int): return str(v)
    if isinstance(v,list): return '{'+','.join(map(lua,v))+'}'
    if isinstance(v,dict): return '{'+','.join('['+lua(k)+']='+lua(w) for k,w in v.items())+'}'
    raise TypeError(type(v))

def run(fixture):
    with tempfile.TemporaryDirectory() as td:
        p=Path(td)/'fixture.lua'; p.write_text('return '+lua(fixture))
        return subprocess.check_output(['texlua','tests/tools/test_review_integration.lua',str(p)],cwd=ROOT,text=True)

def make():
    c=sqlite3.connect(':memory:'); c.executescript('''
    CREATE TABLE activity_events(id INTEGER PRIMARY KEY,event_time INTEGER,day_key TEXT,event_type TEXT,word TEXT,outcome TEXT,event_key TEXT UNIQUE);
    CREATE TABLE activity_undo_events(word TEXT, review_time INTEGER);
    CREATE TABLE activity_undo_identities(event_key TEXT PRIMARY KEY,word TEXT,review_time INTEGER);
    ATTACH DATABASE ':memory:' AS la;
    CREATE TABLE la.audit_events(seq INTEGER PRIMARY KEY,event_key TEXT UNIQUE,word TEXT,review_time INTEGER,got INTEGER,review_mode TEXT DEFAULT 'unknown',undone INTEGER DEFAULT 0,archived INTEGER DEFAULT 0);
    CREATE TABLE synced_events(event_key TEXT PRIMARY KEY,word TEXT,review_time INTEGER,got INTEGER,undone INTEGER,archived INTEGER,hidden INTEGER,review_mode TEXT);
    '''); return c

def event(i):
    return ('review-v1:fixture:'+str(i),'word'+str(i%3),t, i%2)

def put(c,i,only_activity=False):
    k,w,ts,got=event(i)
    if not only_activity: c.execute('INSERT INTO la.audit_events(event_key,word,review_time,got) VALUES (?,?,?,?)',(k,w,ts,got))
    c.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(ts,day,'review',w,'got' if got else 'forgot',k))

def local(c):
    return [dict(zip(cols+('seq',),r)) for r in c.execute('SELECT event_key,word,review_time,got,undone,archived,0,review_mode,seq FROM la.audit_events')]

def remote(c):
    return [dict(zip(cols,r)) for r in c.execute('SELECT '+','.join(cols)+' FROM synced_events')]

def merge(a,b):
    wire=run({'action':'merge','local_events':a,'remote_events':b})
    rows=[]
    for line in wire.splitlines()[1:-1]:
        _,k,w,t0,g,u,a0,h,m=line.split('\t')
        rows.append(dict(zip(cols,[urllib.parse.unquote(k),urllib.parse.unquote(w),int(t0),int(g),int(u),int(a0),int(h),{'U':'unknown','M':'meaning','S':'sentence','C':'contextual'}[m]])))
    return rows

def exchange(c,cloud):
    c.execute(promote,(t,)); outgoing=merge(merge(local(c),remote(c)),cloud)
    # Model the successful remote-store import; actual SQL import is tested
    # separately by the exact Undo/SQL tests. Never update local Audit rows.
    for e in outgoing:
        c.execute('INSERT INTO synced_events VALUES (?,?,?,?,?,?,?,?) ON CONFLICT(event_key) DO UPDATE SET undone=MAX(undone,excluded.undone), archived=MAX(archived,excluded.archived), hidden=MAX(hidden,excluded.hidden)',tuple(e[k] for k in cols))
    return outgoing

def counts(c):
    rows=c.execute(local_q,(0,t)).fetchall()+c.execute(remote_q,(0,t)).fetchall()
    keys=('origin','key','word','time','day','outcome','disposition','related_key')
    return tuple(map(int,run({'action':'project','rows':[dict(zip(keys,r)) for r in rows], 'day':day}).split()))

print(run({'action':'sort'}).strip())
a,b=make(),make()
for i in range(1,71): put(a,i,only_activity=(i==70))
for i in range(36,78): put(b,i)
a.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(t-60,day,'review','estimated','synced','snapshot:review:old'))
assert counts(a)==(70,1,0) and counts(b)==(42,0,0)
cloud=exchange(a,[]); cloud=exchange(b,cloud); cloud=exchange(a,cloud)
assert len(cloud)==77 and counts(a)==(77,1,0) and counts(b)==(77,0,0)
print('PASS 70 vs 42 synthetic reviews, 35 common IDs: 77 confirmed on both; local estimate separate')
for _ in range(5): cloud=exchange(a,cloud); cloud=exchange(b,cloud)
assert len(cloud)==77 and counts(a)[0]==counts(b)[0]==77
print('PASS five repeated two-device cycles: no inflation')
a.execute("UPDATE la.audit_events SET undone=1 WHERE event_key='review-v1:fixture:70'")
cloud=exchange(a,cloud); cloud=exchange(b,cloud); cloud=exchange(a,cloud)
assert counts(a)[0]==counts(b)[0]==76
# Restore a stale local copy, while the synchronized tombstone survives.
a.execute("UPDATE la.audit_events SET undone=0 WHERE event_key='review-v1:fixture:70'")
cloud=exchange(a,cloud); cloud=exchange(b,cloud)
assert counts(a)[0]==counts(b)[0]==76 and len(cloud)==77
print('PASS exact Undo convergence and stale local copy cannot resurrect review')
for c in (a,b):
    assert c.execute('PRAGMA main.integrity_check').fetchone()==('ok',)
    assert c.execute('PRAGMA la.integrity_check').fetchone()==('ok',)
print('PASS SQLite integrity of both simulated devices')

# Actual local evidence SQL sees a native snapshot before the remote audit is
# available. Once imported, projection must suppress only the redundant estimate.
a,b=make(),make()
for i in range(1,71): put(a,i)
# Historical snapshots distinct from the imported answer timestamps.
for i in range(42):
    b.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(t-100-i,day,'review','history'+str(i),'synced','snapshot:review:history'+str(i)))
cloud=exchange(a,[]); cloud=exchange(b,cloud)
assert counts(b)==(70,42,0)
# New answer from Kindle, then native DB snapshot on Android before Audit sync.
k,_,ts,got=event(71); w='newword'
a.execute('INSERT INTO la.audit_events(event_key,word,review_time,got) VALUES (?,?,?,?)',(k,w,ts,got))
a.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(ts,day,'review',w,'got' if got else 'forgot',k))
b.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(ts,day,'review',w,'synced','snapshot:review:'+w+':'+str(ts)))
assert counts(b)==(70,43,0)
cloud=exchange(a,cloud); cloud=exchange(b,cloud)
assert counts(a)==(71,0,0) and counts(b)==(71,42,0)
for _ in range(3): cloud=exchange(a,cloud); cloud=exchange(b,cloud)
assert counts(b)==(71,42,0) and len(cloud)==71
assert b.execute('SELECT COUNT(*) FROM activity_events').fetchone()[0]==43
print('PASS 70->71 confirmed: 43 raw snapshots retained, only 42 unmatched estimates displayed after sync; three repeated cycles')

# Legacy local dual-writer reconciliation with actual production SQL/projection.
a=make(); old='learning-v2:1796410000-0xabcd:1'; live='live:review:word:'+str(t)+':1'
a.execute('INSERT INTO la.audit_events(event_key,word,review_time,got) VALUES (?,?,?,?)',(old,'word',t,1))
a.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(t,day,'review','word','got',live))
assert counts(a)==(1,0,0)
cloud=exchange(a,[]); assert counts(a)==(1,0,0)
a.execute('INSERT INTO activity_undo_identities VALUES (?,?,?)',(old,'word',t)); assert counts(a)==(1,0,1)
a.execute('DELETE FROM activity_undo_identities'); a.execute('UPDATE la.audit_events SET undone=1 WHERE event_key=?',(old,)); assert counts(a)==(0,0,1)
print('PASS legacy SQL + Lua: local pair, repeated exchange, exact Undo marker and undone audit')

# Optional user-supplied copies: read-only, no fixture data shipped in package.
if len(__import__('sys').argv)>1:
    import shutil, hashlib
    src=Path(__import__('sys').argv[1]); names=['vocabulary_builder_activity.sqlite3','vocabulary_builder_learning_audit.sqlite3','vocabulary_builder_learning_audit_remote_v1.sqlite3']
    os.environ['TZ']='America/Sao_Paulo'; time.tzset()
    with tempfile.TemporaryDirectory() as td:
        paths=[Path(td)/n for n in names]
        for name,p in zip(names,paths): shutil.copy2(src/name,p)
        hashes=[hashlib.sha256(p.read_bytes()).hexdigest() for p in paths]
        def ro(p): return sqlite3.connect(p.as_uri()+'?mode=ro&immutable=1',uri=True)
        with ro(paths[0]) as db, ro(paths[2]) as rem:
            db.execute('ATTACH DATABASE ? AS la',(paths[1].as_uri()+'?mode=ro&immutable=1',))
            db.execute('PRAGMA query_only=ON'); rem.execute('PRAGMA query_only=ON')
            rows=db.execute(local_q,(0,1796440000)).fetchall()+rem.execute(remote_q,(0,1796440000)).fetchall()
            keys=('origin','key','word','time','day','outcome','disposition','related_key')
            fixture={'action':'project','rows':[dict(zip(keys,r)) for r in rows],'day':'2026-12-04'}
            result=run(fixture).strip(); assert result.split()==['72','0','0'],result
            assert run(fixture).strip()==result
            assert all(c.execute(q).fetchone()==('ok',) for c,q in [(db,'PRAGMA main.integrity_check'),(db,'PRAGMA la.integrity_check'),(rem,'PRAGMA integrity_check')])
            print('PASS supplied database copies: confirmed/estimated/unlinked =',result)
        assert hashes==[hashlib.sha256(p.read_bytes()).hexdigest() for p in paths]

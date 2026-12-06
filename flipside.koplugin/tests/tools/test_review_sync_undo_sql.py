"""Stage 4.4: execute exact production fallback SQL on isolated DBs."""
from pathlib import Path
import sqlite3, tempfile, shutil, sys
s=(Path(__file__).resolve().parents[2]/'lib/statistics/flipside_learning_audit.lua').read_text()
q=s.split('local function recoverSharedAuditEvents(conn, now)',1)[1].split('runStatement(conn, [[',1)[1].split(']], now)',1)[0]
flush=s.split('insert_event = conn:prepare([[',1)[1].split(']])',1)[0].replace(']] .. MATCH_WINDOW .. [[','60')
c=sqlite3.connect(':memory:'); c.executescript('''
CREATE TABLE activity_events(id INTEGER PRIMARY KEY,event_time INTEGER,day_key TEXT,event_type TEXT,word TEXT,outcome TEXT,event_key TEXT UNIQUE);
CREATE TABLE activity_undo_events(word TEXT, review_time INTEGER);
CREATE TABLE activity_undo_identities(event_key TEXT PRIMARY KEY,word TEXT,review_time INTEGER);
ATTACH DATABASE ':memory:' AS la;
CREATE TABLE la.audit_events(seq INTEGER PRIMARY KEY,event_key TEXT UNIQUE,word TEXT,review_time INTEGER,got INTEGER,review_mode TEXT,undone INTEGER DEFAULT 0,archived INTEGER DEFAULT 0);
''')
t=1796420000; day='2026-12-04'
a,b,d='review-v1:a:1','review-v1:a:2','review-v1:a:3'
for key,word,outcome,stamp in [(a,'word','got',t),(b,'word','forgot',t),(d,'other','got',t),('snapshot:x','word','synced',t),('legacy:1','word','got',t),('review-v1:future:1','word','got',t+1)]:
    c.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(stamp,day,'review',word,outcome,key))
c.execute('INSERT INTO activity_undo_identities VALUES (?,?,?)',(d,'other',t))
c.execute(q,(t,)); c.execute(q,(t,)); assert c.execute('SELECT event_key,got,review_mode FROM la.audit_events ORDER BY event_key').fetchall()==[(a,1,'unknown'),(b,0,'unknown')]
c.execute('UPDATE la.audit_events SET undone=1 WHERE event_key=?',(a,)); c.execute(q,(t,)); assert c.execute('SELECT undone FROM la.audit_events WHERE event_key=?',(a,)).fetchone()==(1,)
c.execute('DELETE FROM activity_events WHERE event_key=?',(d,)); c.execute(flush,(t,day,'review','other','got',d)); assert c.execute('SELECT count(*) FROM activity_events WHERE event_key=?',(d,)).fetchone()==(0,)
c.execute(flush,(t,day,'review','other','got','review-v1:a:4')); assert c.execute('SELECT changes()').fetchone()==(1,)
assert c.execute('PRAGMA integrity_check').fetchone()==('ok',)
print('PASS SQLite fallback: exact rated events only, repeat, preserved Undo, future/legacy/estimate exclusion, exact tombstone blocks replay but not another ID')

# Execute the exact recovery statements for a restored older Audit DB.
recovery=s.split('-- A restored older Audit DB must not resurrect a known exact Undo.',1)[1].split('if preserve_history == true then',1)[0]
queries=[chunk.split(']]',1)[0] for chunk in recovery.split('runStatement(conn, [[')[1:]]
assert len(queries)==2
c.execute('UPDATE la.audit_events SET undone=0 WHERE event_key=?',(a,))
c.execute('INSERT INTO activity_undo_identities VALUES (?,?,?)',(a,'word',t))
c.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(t,day,'review','other','got',d))
c.execute(queries[0],(t,)); c.execute(queries[1]); assert c.execute('SELECT event_key,undone FROM la.audit_events ORDER BY event_key').fetchall()==[(a,1),(b,0),(d,1)]
print('PASS restored older Audit database: exact Undo reapplied; matching surviving activity reconstructs only the undone event')
if len(sys.argv)>1:
    src=Path(sys.argv[1]); names=['vocabulary_builder_activity.sqlite3','vocabulary_builder_learning_audit.sqlite3']
    with tempfile.TemporaryDirectory() as td:
        paths=[Path(td)/n for n in names]
        for name,path in zip(names,paths): shutil.copy2(src/name,path)
        db=sqlite3.connect(paths[0]); db.execute('ATTACH DATABASE ? AS la',(str(paths[1]),))
        schema=s.split('local function ensureSchema(conn)',1)[1].split('conn:exec([[',1)[1].split(']])',1)[0]
        db.executescript(schema); db.execute(q,(t,)); db.execute(queries[0],(t,)); db.execute(queries[1]); db.commit()
        assert db.execute('PRAGMA main.integrity_check').fetchone()==('ok',) and db.execute('PRAGMA la.integrity_check').fetchone()==('ok',)
        print('PASS original DB copies: additive migration, recovery and integrity')
        db.close()

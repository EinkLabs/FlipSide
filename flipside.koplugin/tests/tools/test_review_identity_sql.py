"""Run the exact Stage 4.1 activity SQL on an isolated SQLite database."""
import sqlite3
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
s = (ROOT / 'lib/statistics/flipside_learning_audit.lua').read_text()
flush = s.split('insert_event = conn:prepare([[', 1)[1].split(']])', 1)[0]
flush = flush.replace(']] .. MATCH_WINDOW .. [[', '60')
recovery = s.split('local function recoverAuditEvents(', 1)[1].split('local function preserveNativeReviewDays', 1)[0]
queries = [q.split(']], timestamp', 1)[0] for q in recovery.split('runStatement(conn, [[')[1:]]
assert len(queries) == 2
c = sqlite3.connect(':memory:')
c.executescript('''
CREATE TABLE activity_events(id INTEGER PRIMARY KEY, event_time INTEGER, day_key TEXT, event_type TEXT, word TEXT, outcome TEXT, event_key TEXT UNIQUE);
CREATE TABLE activity_undo_events(word TEXT, review_time INTEGER);
CREATE TABLE activity_undo_identities(event_key TEXT PRIMARY KEY, word TEXT, review_time INTEGER);
ATTACH DATABASE ':memory:' AS la;
ATTACH DATABASE ':memory:' AS vb;
CREATE TABLE vb.vocabulary(word TEXT PRIMARY KEY);
CREATE TABLE la.audit_events(seq INTEGER PRIMARY KEY, event_key TEXT UNIQUE, word TEXT, review_time INTEGER, got INTEGER, undone INTEGER DEFAULT 0, archived INTEGER DEFAULT 0);
INSERT INTO vb.vocabulary VALUES ('word');
''')
at=1796420000
day=c.execute("SELECT strftime('%Y-%m-%d', ?, 'unixepoch','localtime')",(at,)).fetchone()[0]
a,b,d=('review-v1:'+('a'*32)+':'+str(i) for i in range(1,4))
def put(key, stamp=at):
    c.execute(flush,(stamp,day,'review','word','forgot',key))
    return c.execute('SELECT changes()').fetchone()[0]
assert put(a)==1 and put(a)==0 and put(b)==1
# Both identities remain distinct, even if the SRS state and timestamp agree.
assert c.execute('SELECT count(*) FROM activity_events').fetchone()[0]==2
c.executemany('INSERT INTO la.audit_events(event_key,word,review_time,got) VALUES (?,?,?,?)',[(k,'word',at,0) for k in (a,b,d)])
def recover():
    for q in queries: c.execute(q,(at-1000,at+1000))
recover(); recover()
assert c.execute('SELECT event_key FROM activity_events ORDER BY event_key').fetchall()==[(k,) for k in (a,b,d)]
# Recovery inserts a canonical ID rather than an audit-recovered sequence alias.
c.execute('DELETE FROM activity_events WHERE event_key=?',(b,)); recover()
assert c.execute('SELECT count(*) FROM activity_events WHERE event_key=?',(b,)).fetchone()[0]==1
# A nearby legacy snapshot does not collapse a new canonical answer.
c.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(at+10,day,'review','word','synced','snapshot:review:word:nearby'))
assert put('review-v1:'+('b'*32)+':1',at+15)==1
# Undone canonical events are not recovered from audit.
undo='review-v1:'+('c'*32)+':1'
c.execute('INSERT INTO la.audit_events(event_key,word,review_time,got,undone) VALUES (?,?,?,?,1)',(undo,'word',at,1)); recover()
assert c.execute('SELECT count(*) FROM activity_events WHERE event_key=?',(undo,)).fetchone()[0]==0
assert c.execute('PRAGMA integrity_check').fetchone()[0]=='ok'
print('PASS SQLite: same-second identities, idempotent flush/recovery, exact ID restoration, nearby snapshot, undone event exclusion')

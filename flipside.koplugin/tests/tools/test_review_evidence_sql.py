"""Stage 4.2: run the exact production SQL, never mutate user databases."""
import sqlite3
from pathlib import Path
import sys
import tempfile
import shutil
ROOT=Path(__file__).resolve().parents[2]
s=(ROOT/'lib/statistics/flipside_learning_audit.lua').read_text()
q=s.split('local REVIEW_EVIDENCE_SQL = [[',1)[1].split(']]',1)[0]
c=sqlite3.connect(':memory:')
c.executescript('''
CREATE TABLE activity_events(id INTEGER PRIMARY KEY, event_time INTEGER, day_key TEXT, event_type TEXT, word TEXT, outcome TEXT, event_key TEXT UNIQUE);
CREATE TABLE activity_undo_events(word TEXT, review_time INTEGER);
CREATE TABLE activity_undo_identities(event_key TEXT PRIMARY KEY, word TEXT, review_time INTEGER);
ATTACH DATABASE ':memory:' AS la;
CREATE TABLE la.audit_events(seq INTEGER PRIMARY KEY, event_key TEXT UNIQUE, word TEXT, review_time INTEGER, got INTEGER, undone INTEGER DEFAULT 0, archived INTEGER DEFAULT 0);
''')
t=1796420000; day='2026-12-04'
def audit(seq,key,word='word',stamp=t,got=1,undone=0,archived=0):
    c.execute('INSERT INTO la.audit_events VALUES (?,?,?,?,?,?,?)',(seq,key,word,stamp,got,undone,archived))
def act(key,word='word',stamp=t,outcome='got',kind='review'):
    c.execute('INSERT INTO activity_events(event_time,day_key,event_type,word,outcome,event_key) VALUES (?,?,?,?,?,?)',(stamp,day,kind,word,outcome,key))
def evidence(): return {(r[0],r[1]):(r[6],r[7]) for r in c.execute(q,(t-100,t+100))}
def check(origin,key,disposition,related=''):
    assert evidence()[origin,key]==(disposition,related),(key,evidence()[origin,key])
# Distinct official identities on the same word and second must survive.
audit(1,'review-v1:a:1'); audit(2,'review-v1:a:2'); act('review-v1:a:1'); act('review-v1:a:2')
check('audit','review-v1:a:1','confirmed'); check('audit','review-v1:a:2','confirmed')
check('activity','review-v1:a:1','alias','review-v1:a:1'); check('activity','review-v1:a:2','alias','review-v1:a:2')
# Old recovered sequence aliases must match all answer fields, not just time.
audit(3,'learning-v2:old:1'); audit(4,'learning-v2:old:2',got=0)
act('audit-recovered:3'); act('audit-recovered:4')
check('activity','audit-recovered:3','alias','learning-v2:old:1'); check('activity','audit-recovered:4','conflict')
check('audit','learning-v2:old:2','confirmed')
# Exact timestamp without identity is ambiguous; nearby times never collapse.
act('live:review:word:1'); check('activity','live:review:word:1','ambiguous')
act('live:review:word:2',stamp=t+1); check('activity','live:review:word:2','legacy')
act('snapshot:review:word:1',outcome='synced'); check('activity','snapshot:review:word:1','snapshot_overlap')
act('snapshot:review:word:2',stamp=t+2,outcome='synced'); check('activity','snapshot:review:word:2','estimated')
# Missing audit row is not a known alias.
act('audit-recovered:999',word='other'); check('activity','audit-recovered:999','ambiguous')
act('review-v1:b:1',word='other'); check('activity','review-v1:b:1','confirmed')
# Undo, archive, and key conflicts do not masquerade as extra confirmed events.
audit(5,'review-v1:a:3',undone=1); act('review-v1:a:3'); check('activity','review-v1:a:3','excluded','review-v1:a:3'); check('audit','review-v1:a:3','excluded')
audit(6,'learning-v2:old:3',archived=1); act('audit-recovered:6'); check('activity','audit-recovered:6','excluded','learning-v2:old:3')
audit(7,'review-v1:a:4',word='x'); act('review-v1:a:4',word='y'); check('activity','review-v1:a:4','conflict')
act('review-v1:b:2',word='undo'); c.execute('INSERT INTO activity_undo_events VALUES (?,?)',('undo',t)); check('activity','review-v1:b:2','ambiguous_undo')
act('add:1',kind='add'); assert ('activity','add:1') not in evidence()
act('future',stamp=t+101); assert ('activity','future') not in evidence()
# A legacy live row must remain ambiguous if an exact Undo exists in its slot.
audit(8,'learning-v2:1796410000-0xabcd:1',word='old',stamp=t)
act('live:review:old:'+str(t)+':1',word='old')
check('activity','live:review:old:'+str(t)+':1','ambiguous')
c.execute('INSERT INTO activity_undo_identities VALUES (?,?,?)',('learning-v2:1796410000-0xabcd:1','old',t))
check('activity','live:review:old:'+str(t)+':1','ambiguous_undo')
# A deterministic read, no deletion, no schema change, no counter inflation.
before=c.total_changes; first=evidence(); assert first==evidence() and c.total_changes==before
assert c.execute('PRAGMA integrity_check').fetchone()[0]=='ok'
print('PASS exact SQL: distinct same-second IDs, verified aliases, conflicts, ambiguity, estimates, Undo/archive, read-only repeat, range and additions')
if len(sys.argv)>1:
    src=Path(sys.argv[1]); names=['vocabulary_builder_activity.sqlite3','vocabulary_builder_learning_audit.sqlite3']
    with tempfile.TemporaryDirectory() as td:
        paths=[Path(td)/name for name in names]
        for name,path in zip(names,paths): shutil.copy2(src/name,path)
        db=sqlite3.connect(paths[0]); db.execute('ATTACH DATABASE ? AS la',(str(paths[1]),)); db.execute('PRAGMA query_only=ON')
        rows=db.execute(q,(0,1796429999)).fetchall(); assert rows==db.execute(q,(0,1796429999)).fetchall()
        assert db.execute('PRAGMA main.integrity_check').fetchone()[0]=='ok'
        assert db.execute('PRAGMA la.integrity_check').fetchone()[0]=='ok'
        db.close(); assert all(path.read_bytes()==(src/name).read_bytes() for name,path in zip(names,paths))
        print('PASS copies of original Activity/Audit: %d evidence rows, unchanged bytes'%len(rows))

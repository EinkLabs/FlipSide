"""Execute remote evidence SQL against isolated copies and synthetic rows."""
import sqlite3, tempfile, shutil, sys
from pathlib import Path
s=(Path(__file__).resolve().parents[2]/'lib/statistics/flipside_learning_audit.lua').read_text()
q=s.split('local REMOTE_REVIEW_EVIDENCE_SQL = [[',1)[1].split(']]',1)[0]
t=1796420000
with tempfile.TemporaryDirectory() as td:
    path=Path(td)/'remote.sqlite3'
    c=sqlite3.connect(path)
    c.execute('CREATE TABLE synced_events(event_key TEXT PRIMARY KEY,word TEXT,review_time INTEGER,got INTEGER,undone INTEGER,archived INTEGER,hidden INTEGER)')
    c.executemany('INSERT INTO synced_events VALUES (?,?,?,?,?,?,?)',[
        ('review-v1:a:1','word',t,1,0,0,0),('review-v1:a:2','word',t,0,0,0,0),
        ('hidden','word',t,1,0,0,1),('undone','word',t,1,1,0,0),('archived','word',t,1,0,1,0),
        ('invalid','word',t,2,0,0,0),('future','word',t+100,1,0,0,0)])
    c.commit(); c.close(); before=path.read_bytes()
    c=sqlite3.connect(path.as_uri()+'?mode=ro',uri=True); c.execute('PRAGMA query_only=ON')
    rows=c.execute(q,(0,t)).fetchall(); assert rows==c.execute(q,(0,t)).fetchall()
    d={r[1]:r[6] for r in rows}; assert d=={'review-v1:a:1':'confirmed','review-v1:a:2':'confirmed','hidden':'confirmed','undone':'excluded','archived':'excluded','invalid':'conflict'},d
    assert c.execute('PRAGMA integrity_check').fetchone()[0]=='ok'; c.close(); assert before==path.read_bytes()
print('PASS remote SQL: stable keys, same-second answers, reset/hidden, Undo/archive, invalid/future exclusion, repeat, unchanged database')

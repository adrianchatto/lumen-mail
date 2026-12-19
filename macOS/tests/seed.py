"""Import a connector snapshot through stdin. No plaintext file is created."""
import sys,os,time,json,subprocess
sys.path.insert(0,os.path.abspath('src'))
import engine
print("READY",flush=True)
data=json.loads(sys.stdin.buffer.readline())
rows=[]
for folder in ('Inbox','Sent','Archive'):
    rows.extend(engine.from_snapshot(m,folder) for m in data[folder])
print("Messages, distinct keys, previews, partials, dates, valid senders:")
print(len(rows),len(set((r['box'],r['id'],r['snapshotID']) for r in rows)),sum(bool(r['body']) for r in rows),
      sum(bool(r['partial']) for r in rows),sum(r['date']>0 for r in rows),sum(bool(r['fromAddr']) for r in rows))
if len(sys.argv)>1:
    payload=json.dumps(dict(user=data['user'],rows=rows,snapshot=int(time.time()*1000))).encode()
    r=subprocess.run([sys.argv[1],'--import']+(['--fresh-profile'] if '--fresh-profile' in sys.argv[2:] else []),input=payload,capture_output=True)
    if r.returncode: print("Import failed:",r.stdout.decode()[:150]);sys.exit(1)
    print(r.stdout.decode().strip())

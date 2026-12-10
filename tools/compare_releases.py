"""Acceptance/benchmark on two real release binaries. No writes in the player's game."""
import argparse, csv, hashlib, json, os, re, statistics, subprocess, tempfile, time, zipfile
from pathlib import Path

NAMES = {'BugSack','ForeverPlus','ForeverLootSparkles','Leatrix_Plus'}
def digest(data):
    return hashlib.sha256(data).hexdigest()
def tree(folder):
    return {f.relative_to(folder).as_posix():digest(f.read_bytes()) for f in folder.rglob('*') if f.is_file()}
def run(exe,args,env):
    start=time.perf_counter_ns()
    res=subprocess.run([exe,*map(str,args)],env=env,capture_output=True,timeout=180)
    seconds=(time.perf_counter_ns()-start)/1e9
    text=(res.stdout+res.stderr).decode('utf-8',errors='replace')
    if res.returncode:
        raise RuntimeError(f'{exe.name}: exit {res.returncode}\n{text}')
    return seconds,text
def setup(where,fixtures,bugsack_source='github:funkydude/BugSack'):
    game=where/'World of Warcraft'
    root=game/'_forever_/Interface/AddOns'
    root.mkdir(parents=True)
    (game/'.build.info').write_text('Product!STRING:0|Active!DEC:1|Version!STRING:0\nwowf|1|1.60.1.1\n')
    wtf=game/'_forever_/WTF/SavedVariables';wtf.mkdir(parents=True);guard=wtf/'Test.lua';guard.write_bytes(b'-- settings sentinel\n')
    sources=where/'sources.json';sources.write_text(json.dumps({'BugSack':bugsack_source}))
    for arc in fixtures.glob('*.zip'):
        with zipfile.ZipFile(arc) as z:
            for f in z.infolist():
                path=Path(f.filename)
                if not path.parts or path.parts[0] not in NAMES or f.is_dir():continue
                dest=(root/path).resolve()
                if not dest.is_relative_to(root):raise ValueError(path)
                dest.parent.mkdir(parents=True,exist_ok=True)
                dest.write_bytes(z.read(f))
    assert {f.name for f in root.iterdir()}==NAMES
    return root,guard,sources
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ('old','new','fixtures','workspace','live'):
        parser.add_argument('--'+name,required=True,type=Path)
    parser.add_argument('--check-sources',type=Path,help='Optional source map for the read-only installation')
    parser.add_argument('--bugsack-source',default='github:funkydude/BugSack',help='Source for BugSack in update fixtures')
    p=parser.parse_args();exes={'Python':p.old.resolve(),'Rust':p.new.resolve()}
    p.workspace.mkdir(parents=True,exist_ok=True)
    rows=[];baseline=None;check_baseline=None;env=os.environ.copy()
    env['PATH']=str(Path(os.environ['SystemRoot'])/'System32')
    env.pop('WAGO_API_TOKEN',None)
    def save():
        (p.workspace/'results.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2),encoding='utf-8')
    for workload,rounds in (('startup',12),('online-check',6),('online-update',4)):
        for i in range(rounds):
            for name in (('Rust','Python') if i%2==0 else ('Python','Rust')):
                with tempfile.TemporaryDirectory(dir=p.workspace,prefix='isolated-') as tmp:
                    w=Path(tmp).resolve()
                    if workload=='startup':
                        second,msg=run(exes[name],['--version'],env)
                        assert re.fullmatch(r'WoW Forever Addon Updater 2\.\d+\.\d+',msg.strip()) if name=='Rust' else '1.1.0' in msg
                    elif workload=='online-check':
                        opts=['--check','--lang','en','--addons-dir',p.live.resolve()]
                        if p.check_sources:opts+=['--sources',p.check_sources.resolve()]
                        second,msg=run(exes[name],opts,env)
                        inventory=sorted(line.strip() for line in msg.splitlines() if line.strip() and not re.match(r'^\[\d+/\d+\] ',line) and not line.startswith('WoW Forever '))
                        if check_baseline is None:check_baseline=inventory
                        assert inventory==check_baseline, 'read-only inventories or results differ'
                        assert 'Not verified: 0.' in msg
                    else:
                        root,guard,conf=setup(w,p.fixtures,p.bugsack_source)
                        opts=['--addons-dir',root,'--sources',conf,'--backup-dir',w/'backups','--lang','en']
                        before=tree(root);second,msg=run(exes[name],opts,env);after=tree(root)
                        assert 'Updated: 4.' in msg and 'Not verified: 0.' in msg,msg
                        assert before!=after and guard.read_bytes()==b'-- settings sentinel\n'
                        backups=list((w/'backups').glob('*.zip'));assert len(backups)==1
                        with zipfile.ZipFile(backups[0]) as z:
                            assert not z.testzip()
                            saved={f.filename.removeprefix('AddOns/'):digest(z.read(f)) for f in z.infolist() if not f.is_dir()}
                            assert saved==before, 'backup differs from original installation'
                        if baseline is None:baseline=after
                        assert after==baseline,'installed bytes differ across builds or runs'
                        assert not (root.parents[1]/'.mise-a-jour-addons').exists()
                        if i==0:
                            _,second_msg=run(exes[name],opts+['--check'],env)
                            assert 'Available updates: 0.' in second_msg and tree(root)==after
                            (p.workspace/f'first-{name}.txt').write_text(msg,encoding='utf-8')
                            (p.workspace/f'after-{name}.txt').write_text(second_msg,encoding='utf-8')
                        if i==0 and name=='Rust':
                            print(msg,flush=True)
                    rows.append(dict(workload=workload,round=i+1,implementation=name,seconds=second))
                    save()
                    if workload!='startup': print(workload,i+1,name,round(second,3),flush=True)
        for name in exes:
            a=[r['seconds'] for r in rows if r['implementation']==name and r['workload']==workload]
            print(workload,name,'median',round(statistics.median(a),4),'n',len(a),flush=True)
        # No network requests in the native or Python launch-time measurements.
if __name__=='__main__':main()

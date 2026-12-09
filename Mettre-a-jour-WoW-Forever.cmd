@echo off
setlocal
chcp 65001 >nul
title Mise a jour des addons WoW Forever
set "WOW_FOREVER_LAUNCHER=%~f0"
python -I -X utf8 -c "import os,pathlib,sys;p=pathlib.Path(os.environ['WOW_FOREVER_LAUNCHER']);sys.argv[0]=str(p);exec(compile(p.read_bytes().split(b'#--WOW-PYTHON'+b'--#',1)[1],str(p),'exec'))" %*
set "rc=%errorlevel%"
if "%~1"=="" pause
exit /b %rc%
#--WOW-PYTHON--#
import argparse, concurrent.futures, csv, ctypes, datetime, hashlib, io, json, os, re, shutil, stat, subprocess, sys, tempfile, uuid, zipfile
from pathlib import Path
from urllib.parse import quote

# Sources des projets reconnus. Le dossier principal est la cle.
CF = {
 'Auctionator':(6124,'auctionator'), 'AzerothTripview':(1737021,'tripview'),
 'BuloLayerForever':(484223,'layer-forever'), 'DBM-Party-Forever':(314994,None),
 'ForeverContext':(1796636,'forevercontext-ai-character-export'), 'ForeverDisenchant':(1813592,'foreverdisenchanter'),
 'ForeverDungeonJournal':(1707971,'dungeonjournal'), 'IDExport':(1721540,'idexport'),
 'LazyXP':(1819252,'lazy-xp-rested-xp-xp-per-hour-leveling-buffs'), 'Leatrix_Maps':(298842,'leatrix-maps'),
 'OneForAll':(1714201,'oneforall-forever'), 'PaladinSuite':(1840808,'paladinsuite'),
 'Plater':(100547,'plater-nameplates'), 'Questie':(334372,'questie')}
GH = {'DBM-Core':('DeadlyBossMods/DeadlyBossMods',r'DBM-Core-[\d.]+\.zip'),
      'Polestar':('fitzforge/polestar',r'Polestar-[\d.]+\.zip'),
      'QuestieDB':('Questie/QuestieDB',r'QuestieDB-[\d.]+-Forever\.zip')}
DBM={'DBM-Core','DBM-GUI','DBM-StatusBarTimers','DBM-VPVEM'}
DUN={'DBM-Party-Forever','DBM-Party-Vanilla'}
CURL=str(Path(os.environ['SystemRoot'])/'System32/curl.exe')
LAUNCHER=Path(sys.argv[0]).resolve()
def fail(s): raise ValueError(s)
def ensure(b,s):
 if not b: fail(s)
def owned(k,n):
 if k=='Polestar': return n=='Polestar' or bool(re.fullmatch(r'Polestar_[A-Za-z0-9_]+',n))
 if k=='DBM-Core': return n in DBM
 if k=='DBM-Party-Forever': return n in DUN
 return k==n
def child(parent,name):
 ensure(re.fullmatch(r'[A-Za-z0-9_-]+',name),'Nom de module incorrect')
 p=parent/name
 ensure(not p.is_symlink() and not p.is_junction() and p.resolve().parent==parent.resolve(),'Dossier redirigé ou inattendu : '+str(p))
 return p
def fetch(url, dest=None, size=32*1024**2):
 cmd=[CURL,'--disable','-fsSL','--proto','=https','--proto-redir','=https','--retry','2','--connect-timeout','12','--max-time','180' if dest else '30','--max-filesize',str(size)]
 if dest: cmd+=['-o',str(dest)]
 r=subprocess.run(cmd+[url],capture_output=True)
 if r.returncode: fail(r.stderr.decode(errors='replace').strip()+' ('+url+')')
 return r.stdout
def latest(k,game):
 if k in GH:
  repo,pattern=GH[k]; j=json.loads(fetch('https://api.github.com/repos/'+repo+'/releases/latest'))
  ensure(not j['draft'] and not j['prerelease'],'Publication non stable')
  a=next((x for x in j['assets'] if re.fullmatch(pattern,x['name'],re.I)),None)
  ensure(a,'Archive de distribution introuvable')
  ensure(a['browser_download_url'].startswith('https://github.com/'+repo+'/releases/download/'),'Lien de publication inattendu')
  return a['name'],a['browser_download_url'],a['size'],a.get('digest')
 ident,slug=CF[k]; errors=[]
 for endpoint in ([str(ident),'wow/addons/'+slug] if slug else [str(ident)]):
  try:
   j=json.loads(fetch('https://api.cfwidget.com/'+endpoint))
   ensure(j.get('id')==ident,'Projet inattendu')
   ff=[f for f in j['files'] if f.get('type')=='release' and game in f.get('versions',[]) and f['name'].lower().endswith('.zip') and 'nolib' not in f['name'].lower()]
   ensure(ff,'Aucune version stable publiée pour Forever '+game)
   a=max(ff,key=lambda f:(f['uploaded_at'],int(f['id'])));i=str(int(a['id']));fn=a['name']
   ensure(Path(fn).name==fn and not os.path.isreserved(fn),'Nom d’archive invalide')
   return fn,'https://edge.forgecdn.net/files/'+i[:-3]+'/'+str(int(i[-3:]))+'/'+quote(fn,safe=''),a['filesize'],None
  except Exception as e: errors.append(str(e))
 fail(' / '.join(errors))
def version(s):
 if not s: return None
 m=re.fullmatch(r'(?i)(?:Plater-)?[vr]?(\d+(?:\.\d+)*)(?:-Forever)?',s.strip())
 if not m: return None
 a=[int(x) for x in m[1].split('.')]
 while len(a)>1 and a[-1]==0: a.pop()
 return tuple(a)
def file_version(fn):
 m=re.search(r'(?i)(\d+(?:\.\d+)*)(?:-forever)?\.zip$',fn)
 return m[1] if m else None
def prop(t,field):return re.findall(r'(?im)^##\s*'+field+r'\s*:[ \t]*([^\r\n]*)',t)
def manifest(folder,interface):
 n=folder.name
 for suffix in ('_Forever.toc','-Forever.toc','_Camelot.toc','-Camelot.toc','.toc'):
  p=folder/(n+suffix)
  if not p.is_file(): continue
  t=p.read_text(encoding='utf-8-sig',errors='replace')
  ints=prop(t,'Interface(?:-Forever|-Camelot)?')
  compatible=any(str(interface) in re.findall(r'\b\d+\b',s) for s in ints)
  vals=prop(t,'Version')
  vs=next((s for s in vals if 'forever' in s.lower() or 'camelot' in s.lower()),vals[0] if vals else '')
  return vs.split(' [')[0].strip(),compatible,t
 fail('Fichier de description absent pour '+n)
def game_info(root):
 ensure(root.name=='AddOns' and root.parent.name=='Interface' and root.parents[1].name=='_forever_' and root.is_dir(),'Dossier WoW Forever introuvable : '+str(root))
 for p in (root,root.parent,root.parents[1]):
  ensure(not p.is_symlink() and not p.is_junction(),'Dossier WoW redirigé : '+str(p))
 p=root.parents[2]/'.build.info'; rows=csv.reader(p.read_text(encoding='utf-8-sig').splitlines(),delimiter='|')
 header=[s.split('!')[0] for s in next(rows)]
 for row in rows:
  d=dict(zip(header,row))
  if d.get('Product')=='wowf' and d.get('Active')=='1':
   a,b,c,_=map(int,d['Version'].split('.'));return f'{a}.{b}.{c}',a*10000+b*100+c
 fail('Version active de WoW Forever introuvable')
def game_closed():
 exe=str(Path(os.environ['SystemRoot'])/'System32/tasklist.exe')
 p=subprocess.run([exe,'/FI','IMAGENAME eq Wow.exe','/FO','CSV','/NH'],capture_output=True,check=True)
 ensure(not re.search(rb'^"wow\.exe"',p.stdout,re.I|re.M),'Ferme WoW puis relance la mise à jour.')
def safe_entry(e):
 ensure(e.orig_filename==e.filename,'Chemin ZIP ambigu')
 s=e.filename.rstrip('/')
 ensure(not e.filename.startswith('/') and '\\' not in s and all(i not in ('','.','..') and not os.path.isreserved(i) and not i.endswith((' ','.')) and ':' not in i for i in s.split('/')),'Chemin non autorisé dans le ZIP')
 ensure(not stat.S_ISLNK(e.external_attr>>16),'Lien symbolique dans le ZIP')
def hashfile(p):
 with p.open('rb') as f: return hashlib.file_digest(f,'sha256').hexdigest()
def unpack(k,source,stage,root,iface,expected):
 fn,url,size,digest=source
 ensure(isinstance(size,int) and 0<size<=512*1024**2,'Taille de téléchargement inattendue')
 archive=stage.parent/(k+'.zip');fetch(url,archive,size)
 ensure(archive.stat().st_size==size,'Téléchargement incomplet')
 if digest:ensure(digest=='sha256:'+hashfile(archive),'Empreinte de publication incorrecte')
 included={};total=0
 with zipfile.ZipFile(archive) as z:
  for e in z.infolist():
   safe_entry(e);n=e.filename.split('/')[0]
   if not owned(k,n):continue
   child(stage,n)
   if e.is_dir():continue
   path=stage/e.filename
   ensure(path.resolve().is_relative_to(stage) and path.suffix.casefold() not in {'.exe','.com','.dll','.bat','.cmd','.msi','.scr','.ps1','.lnk','.vbs','.js','.pif','.hta'},'Type de fichier ou chemin non autorisé : '+e.filename)
   total+=e.file_size;ensure(total<=2*1024**3,'Paquet trop volumineux')
   ensure(not path.exists(),'Fichier en double dans le paquet : '+e.filename)
   path.parent.mkdir(parents=True,exist_ok=True)
   with z.open(e) as src,path.open('xb') as out: shutil.copyfileobj(src,out)
   included.setdefault(n,{})[path.relative_to(stage/n).as_posix()]=hashfile(path)
 ensure(k in included,'Module principal absent')
 for n in included:
  v,ok,_=manifest(stage/n,iface)
  ensure(ok,'Archive incompatible avec le client Forever : '+n)
  if n==k:ensure(version(v)==version(expected),'Version du ZIP différente de celle annoncée : '+v)
 # Conserver les modules déjà installés si leur édition n'est pas livrée.
 return included
def backup(root,names,outdir):
 outdir.mkdir(parents=True,exist_ok=True)
 tag=datetime.datetime.now().strftime('%Y-%m-%d_%H-%M-%S')+'_'+uuid.uuid4().hex[:6]
 target=outdir/('AddOns-avant-MAJ-'+tag+'.zip')
 with zipfile.ZipFile(target,'x',zipfile.ZIP_DEFLATED,compresslevel=2) as z:
  for n in names:
   p=child(root,n)
   if p.exists():
    for q in p.rglob('*'):
     ensure(not q.is_symlink() and not q.is_junction() and q.resolve().is_relative_to(p),'Lien détecté dans '+n)
     if q.is_file():z.write(q,'AddOns/'+q.relative_to(root).as_posix())
 with zipfile.ZipFile(target) as z:ensure(z.testzip() is None,'La sauvegarde est illisible')
 return target
def install(root,stage,files,outdir):
 game_closed()
 dest=backup(root,sorted(files),outdir);print('Sauvegarde vérifiée :',dest,flush=True)
 game_closed()
 old=stage.parent/'anciens';old.mkdir()
 saved=[];swapped=[]
 try:
  for n in sorted(files):
   p=child(root,n);fallback=child(old,n)
   if p.exists():p.rename(fallback);saved.append(n)
   child(stage,n).rename(p);swapped.append(n)
  for n,manifest_files in files.items():
   p=child(root,n)
   for rel,sha in manifest_files.items():
    ensure(hashfile(p/rel)==sha,'Échec de vérification après copie : '+n+'/'+rel)
 except BaseException:
  for n in reversed(swapped):child(root,n).rename(child(stage,n))
  for n in reversed(saved):child(old,n).rename(child(root,n))
  raise
def remove_work(shared,root):
 ensure(shared.name=='.mise-a-jour-addons' and shared.resolve().parent==root.parents[1].resolve() and not shared.is_symlink() and not shared.is_junction(),'Dossier de travail inattendu')
 shutil.rmtree(shared)
def main():
 parser=argparse.ArgumentParser(description='Met à jour les addons reconnus de WoW Forever.')
 parser.add_argument('--check',action='store_true',help='Vérifier sans installer')
 parser.add_argument('--addons-dir',type=Path,help='Chemin complet vers _forever_/Interface/AddOns')
 parser.add_argument('--backup-dir',type=Path,help='Dossier où conserver les sauvegardes')
 args=parser.parse_args()
 root=(args.addons_dir or (Path(os.environ['ProgramFiles(x86)'])/'World of Warcraft/_forever_/Interface/AddOns')).absolute()
 game,iface=game_info(root);out=(args.backup_dir or LAUNCHER.parent/'Sauvegardes WoW Forever').resolve()
 ensure(not out.is_relative_to(root.parents[1].resolve()),'Choisis un dossier de sauvegarde hors du client WoW.')
 print('WoW Forever',game,'|',root,flush=True)
 keys=sorted(k for k in CF.keys()|GH.keys() if child(root,k).is_dir())
 unknown=sorted(p.name for p in root.iterdir() if p.is_dir() and not any(owned(k,p.name) for k in keys))
 if unknown:print('Dossiers hors catalogue, laissés en place :',', '.join(unknown))
 pending={};err={};current=0
 with concurrent.futures.ThreadPoolExecutor(6) as pool:
  jobs={k:pool.submit(latest,k,game) for k in keys}
  for k in keys:
   try:
    info=jobs[k].result();v,ok,_=manifest(root/k,iface);new=file_version(info[0]);a,b=version(v),version(new)
    ensure(a is not None and b is not None,'Version non reconnue : '+v+' / '+info[0])
    if a==b:
     ensure(ok,'Version identique mais interface non compatible')
     print('  À jour       ',k,v,flush=True);current+=1
    elif a>b:print('  Plus récente ',k,v,'(publication',str(new)+')',flush=True)
    else:pending[k]=(info,new);print('  Disponible   ',k,v,'->',new,flush=True)
   except Exception as e:err[k]=str(e)
 for a,b in [('Questie','QuestieDB'),('DBM-Core','DBM-Party-Forever')]:
  if a in err and b in pending:err[b]='Différé car '+a+' est indisponible.';pending.pop(b)
  if b in err and a in pending:err[a]='Différé car '+b+' est indisponible.';pending.pop(a)
 for k,msg in err.items(): print('  Non vérifié  ',k,'-',msg)
 done=0
 if pending and not args.check:
  game_closed()
  # Le dossier de travail sur le même volume permet de renommer chaque module et de revenir en arrière.
  shared=root.parents[1]/'.mise-a-jour-addons'
  try: shared.mkdir()
  except FileExistsError:fail('Une mise à jour est en cours ou a été interrompue. Dossier à examiner : '+str(shared))
  stage=shared/'prets';stage.mkdir();allfiles={}
  try:
   for k,(info,new) in pending.items():
    print('Préparation de',k,'...',flush=True)
    mods=unpack(k,info,stage,root,iface,new)
    ensure(not (allfiles.keys() & mods.keys()),'Collision entre deux projets');allfiles.update(mods)
   install(root,stage,allfiles,out);done=len(pending)
  except BaseException:
   old=shared/'anciens'
   if not old.is_dir() or not any(old.iterdir()):remove_work(shared,root)
   else: print('Fichiers de récupération conservés dans',shared)
   raise
  remove_work(shared,root)
 print(f'\n{len(keys)} projets détectés. {done} mis à jour. {len(err)} non vérifié(s).')
 if args.check:print(f'Vérification seule. {len(pending)} mise(s) à jour disponible(s).')
 elif not pending and not err:print('Aucune mise à jour nécessaire.')
 elif done:print('Installation vérifiée. Tu peux lancer WoW Forever.')
 return 1 if err else 0
if __name__=='__main__':
 try:sys.exit(main())
 except (Exception,KeyboardInterrupt) as e:
  print('\nMise à jour interrompue :',e,file=sys.stderr);sys.exit(1)

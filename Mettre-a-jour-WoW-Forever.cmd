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
VERSION='1.0.0'
FROZEN=getattr(sys,'frozen',False)
LAUNCHER=Path(sys.executable if FROZEN else sys.argv[0]).resolve()
def fail(s): raise ValueError(s)
def ensure(b,s):
 if not b: fail(s)
def owned(k,n):
 if k=='Polestar': return n=='Polestar' or bool(re.fullmatch(r'Polestar_[A-Za-z0-9_]+',n))
 if k=='DBM-Core': return n in DBM
 if k=='DBM-Party-Forever': return n in DUN
 return k==n
def child(parent,name):
 ensure(name and name not in ('.','..') and Path(name).name==name and not os.path.isreserved(name) and not name.endswith((' ','.')),'Nom de module incorrect')
 p=parent/name
 ensure(not p.is_symlink() and not p.is_junction() and p.resolve().parent==parent.resolve(),'Dossier redirigé ou inattendu : '+str(p))
 return p
def fetch(url, dest=None, size=32*1024**2):
 cmd=[CURL,'--disable','-fsSL','--proto','=https','--proto-redir','=https','--retry','2' if dest else '0','--connect-timeout','8','--max-time','180' if dest else '12','--max-filesize',str(size)]
 if dest: cmd+=['-o',str(dest)]
 r=subprocess.run(cmd+[url],capture_output=True)
 if r.returncode: fail('Échec réseau ('+str(r.returncode)+') auprès de '+urlsplit(url).hostname)
 return r.stdout
import functools, threading
from urllib.parse import urlsplit
from urllib.request import Request, build_opener, HTTPRedirectHandler

CATALOG = 'https://raw.githubusercontent.com/layday/instawow-data/data/base-catalogue-v8.compact.json'
LABEL = {'github':'GitHub', 'curse':'CurseForge', 'wowi':'WoWInterface', 'wago':'Wago'}
AUTHORS = {'Auctionator':'plusmouse', 'AzerothTripview':'Cloverdev', 'BuloLayerForever':'Bulo',
 'DBM-Core':'MysticalOS', 'DBM-Party-Forever':'MysticalOS', 'ForeverContext':'paell0',
 'ForeverDisenchant':'Jeff', 'ForeverDungeonJournal':'Exehn', 'IDExport':'DreggzCode',
 'LazyXP':'LazyLoafs', 'Leatrix_Maps':'Leatrix', 'OneForAll':'Smoergi', 'PaladinSuite':'Will',
 'Plater':'Terciob', 'Polestar':'Polestar', 'Questie':'Aero', 'QuestieDB':'Code: Logonz'}

def valid_source(provider, value):
 value=str(value).strip().rstrip('/')
 patterns={'github':r'[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+',
           'curse':r'(?:[1-9]\d*|[a-z][a-z0-9-]*)','wowi':r'[1-9]\d*','wago':r'[A-Za-z0-9]{8}'}
 ensure(provider in patterns and re.fullmatch(patterns[provider],value) and
        not any(x in ('.','..') for x in value.split('/')),'Source invalide')
 return provider,value.lower() if provider=='github' else value

def from_url(s):
 u=urlsplit(s.strip());h=u.netloc.lower();p=u.path.strip('/').split('/')
 if u.scheme!='https' or not h:return
 if h in ('github.com','www.github.com') and len(p)>=2:
  return valid_source('github',p[0]+'/'+p[1].removesuffix('.git'))
 if h in ('www.curseforge.com','curseforge.com') and len(p)>=3 and p[:2]==['wow','addons']:
  return valid_source('curse',p[2])
 if h in ('www.wowinterface.com','wowinterface.com') and p[0]=='downloads':
  m=re.match(r'(?:info|download)(\d+)',p[-1])
  if m:return valid_source('wowi',m[1])
 if h=='addons.wago.io' and len(p)==2 and p[0]=='addons' and re.fullmatch(r'[A-Za-z0-9]{8}',p[1]):
  return valid_source('wago',p[1])

def declared(t):
 result=[]
 for field,provider in [('X-Curse-Project-ID','curse'),('X-WoWI-ID','wowi'),('X-Wago-ID','wago')]:
  vals={v.strip() for v in prop(t,field) if v.strip() and '@' not in v}
  ensure(len(vals)<=1,'Plusieurs identifiants '+LABEL[provider]+' dans le manifeste')
  result.extend(valid_source(provider,v) for v in vals)
 for field in ('X-GitHub','X-GitHub-Repo','X-Source','X-Source-URL','X-Website','Website','X-Project-URL','X-CurseForge','X-WoWInterface','URL'):
  for s in prop(t,field):
   s=s.strip()
   if s.startswith('https://'): ref=from_url(s)
   elif field in ('X-GitHub','X-GitHub-Repo') and '/' in s: ref=valid_source('github',s)
   else:continue
   if ref:result.append(ref)
 unique=list(dict.fromkeys(result))
 if any(p=='curse' and i.isdigit() for p,i in unique):unique=[(p,i) for p,i in unique if p!='curse' or i.isdigit()]
 for provider in ('github','wowi','wago'):
  ensure(sum(p==provider for p,v in unique)<=1,'Sources '+LABEL[provider]+' ambiguës')
 return unique

def known(k,v):
 if k not in AUTHORS or not any(a.casefold().startswith(AUTHORS[k].casefold()) for a in prop(v,'Author')):return None
 if k in GH:return valid_source('github',GH[k][0])
 if k in CF:return valid_source('curse',CF[k][0])

def options(path):
 if path is None or not path.is_file():return {}
 raw=json.loads(path.read_text(encoding='utf-8-sig'));ensure(isinstance(raw,dict),'Associations JSON invalides')
 out={}
 for name,value in raw.items():
  ensure(isinstance(value,str) and ':' in value,'Association invalide pour '+name)
  out[name]=valid_source(*value.split(':',1))
 return out

@functools.lru_cache(maxsize=256)
def metadata(url):return json.loads(fetch(url))

@functools.lru_cache(maxsize=1)
def catalogue():
 data=metadata(CATALOG); out={}
 for row in data['entries']:
  if row.get('source')!='curse' or 'forever_classic' not in row.get('game_flavours',[]):continue
  for folders in row.get('folders',[]):
   for name in folders:
    out.setdefault(name.casefold(),set()).add(valid_source('curse',row['id']))
 return out

def curse_files(ident,game):
 url='https://api.cfwidget.com/'+(ident if ident.isdigit() else 'wow/addons/'+ident)
 j=metadata(url)
 if ident.isdigit():ensure(str(j.get('id'))==ident,'Projet CurseForge inattendu')
 else:
  ensure(from_url(j['urls']['curseforge'])==('curse',ident),'Projet CurseForge inattendu')
 return sorted((f for f in j['files'] if f.get('type')=='release' and game in f.get('versions',[]) and
                f['name'].lower().endswith('.zip') and 'nolib' not in f['name'].lower()),
               key=lambda f:(f['uploaded_at'],int(f['id'])),reverse=True)

def cf_asset(f):
 i=str(int(f['id']));fn=f['name']
 ensure(Path(fn).name==fn and not os.path.isreserved(fn),'Nom d’archive invalide')
 return fn,'https://edge.forgecdn.net/files/'+i[:-3]+'/'+str(int(i[-3:]))+'/'+quote(fn,safe=''),f['filesize'],None,file_version(fn) or file_version(f.get('display','')+'.zip')

def trusted_url(url,hosts):
 u=urlsplit(url)
 ensure(u.scheme=='https' and u.netloc.lower() in hosts,'Hôte de téléchargement inattendu')
 return url

class NoRedirect(HTTPRedirectHandler):
 def redirect_request(self,*args):return None

@functools.lru_cache(maxsize=128)
def wago_release(ident):
 token=os.getenv('WAGO_API_TOKEN')
 ensure(token,'Wago nécessite une clé personnelle ou une autre source dans sources.json')
 req=Request('https://addons.wago.io/api/external/addons/'+ident+'?game_version=forever',headers={'Authorization':'Bearer '+token,'Accept':'application/json'})
 with build_opener(NoRedirect()).open(req,timeout=20) as r:
  data=r.read(8*1024**2+1);ensure(len(data)<=8*1024**2,'Réponse Wago trop grande');j=json.loads(data)
 ensure(j['id']==ident,'Projet Wago inattendu')
 a=(j['recent_release'] or {}).get('stable')
 ensure(a and a.get('stability','stable')=='stable','Aucune publication stable Wago pour Forever')
 return 'wago.zip',trusted_url(a['download_link'],{'addons.wago.io','cdn.wago.io'}),None,None,a['label']

def latest(k,ref,game):
 provider,ident=ref
 if provider=='curse':
  files=curse_files(ident,game);ensure(files,'Aucune version stable CurseForge pour Forever '+game)
  return cf_asset(files[0])
 if provider=='wago':return wago_release(ident)
 if provider=='wowi':
  data=metadata('https://api.mmoui.com/v3/game/WOW/filedetails/'+ident+'.json')
  a=next((x for x in data if str(x.get('UID'))==ident),None)
  ensure(a and not int(a.get('UIPending') or 0),'Fichier WoWInterface indisponible')
  u=trusted_url(a['UIDownload'],{'cdn.wowinterface.com','www.wowinterface.com','wowinterface.com','cdn.mmoui.com'})
  return a['UIFileName'],u,None,('md5:'+a['UIMD5']) if a.get('UIMD5') else None,a['UIVersion']
 repo=ident
 j=metadata('https://api.github.com/repos/'+repo+'/releases/latest')
 ensure(not j['draft'] and not j['prerelease'],'Publication GitHub non stable')
 assets=[x for x in j['assets'] if x['name'].lower().endswith('.zip') and 'nolib' not in x['name'].lower()]
 pattern=GH[k][1] if k in GH and repo==GH[k][0].lower() else None
 if pattern:assets=[x for x in assets if re.fullmatch(pattern,x['name'],re.I)]
 else:
  forever=[x for x in assets if re.search(r'(?:^|[-_. ])(?:forever|camelot)(?:[-_. ]|$)',x['name'],re.I)]
  assets=forever or [x for x in assets if not re.search(r'(?:^|[-_. ])(?:retail|mainline|classic|era|vanilla|mists|wrath|bcc?|tbc|cata|wotlk|mop)(?:[-_. ]|$)',x['name'],re.I)]
  if len(assets)>1:
   # Un dépôt peut distribuer plusieurs addons. Le préfixe doit être un nom de dossier entier.
   assets=[x for x in assets if re.match(re.escape(k)+r'(?:[-_. ]|$)',x['name'],re.I)]
 ensure(len(assets)==1,'Aucune archive GitHub identifiable sans ambiguïté pour '+k)
 a=assets[0];u=a['browser_download_url']
 ensure(u.lower().startswith('https://github.com/'+repo.lower()+'/releases/download/'),'Lien de publication GitHub inattendu')
 return a['name'],u,a['size'],a.get('digest'),file_version(a['name']) or j.get('tag_name','')

def local_author(t):
 return {a.strip().casefold() for a in prop(t,'Author') if a.strip()}

_locks=[threading.Lock() for _ in range(32)]
def acquire(info,dest):
 with _locks[hash(info[1])%len(_locks)]:return _acquire(info,dest)

def _acquire(info,dest):
 fn,url,size,digest,_=info
 cap=512*1024**2
 ensure(size is None or isinstance(size,int) and 0<size<=cap,'Taille de téléchargement inattendue')
 p=dest/(hashlib.sha256(url.encode()).hexdigest()+'.zip')
 if not p.exists():
  tmp=dest/(uuid.uuid4().hex+'.part')
  try:
   fetch(url,tmp,size or cap)
   ensure(0<tmp.stat().st_size<=cap and (size is None or tmp.stat().st_size==size),'Téléchargement incomplet')
   if digest:
    alg,expected=digest.split(':',1);ensure(alg in ('sha256','md5'),'Empreinte non reconnue')
    with tmp.open('rb') as f:ensure(hashlib.file_digest(f,alg).hexdigest()==expected.lower(),'Empreinte incorrecte')
   os.replace(tmp,p)
  finally:tmp.unlink(missing_ok=True)
 return p

def zip_manifest(z,k,iface):
 for suffix in SUFFIXES:
  try:e=z.getinfo(k+'/'+k+suffix)
  except KeyError:continue
  safe_entry(e);ensure(e.file_size<=64*1024**2,'Manifeste trop volumineux')
  return read_manifest(z.read(e).decode('utf-8-sig',errors='replace'),iface)
 fail('Le dossier '+k+' et son manifeste sont absents du ZIP')

def identical_code(z,folder):
 prefix=folder.name+'/'; kinds={'.toc','.lua','.xml'};expected={}
 for e in z.infolist():
  if e.filename.startswith(prefix) and Path(e.filename).suffix.lower() in kinds:
   safe_entry(e);p=e.filename[len(prefix):];ensure(p not in expected,'Fichier dupliqué');expected[p]=e
 local={f.relative_to(folder).as_posix():f for f in folder.rglob('*') if f.is_file() and f.suffix.lower() in kinds}
 if not expected or expected.keys()!=local.keys() or not any(n.lower().endswith('.lua') for n in expected):return False
 if sum(e.file_size for e in expected.values())>512*1024**2:return False
 for n,e in expected.items():
  p=local[n]
  if not p.resolve().is_relative_to(folder.resolve()) or p.stat().st_size!=e.file_size:return False
  with z.open(e) as f:
   if hashlib.file_digest(f,'sha256').hexdigest()!=hashfile(p):return False
 return True

def prove(folder,v,game,iface,cache):
 candidates=catalogue().get(folder.name.casefold(),set())
 if not candidates:fail('Aucune source déclarée ou correspondance dans l’index. Associe ce dossier dans sources.json.')
 if len(candidates)!=1:fail('Nom ambigu dans l’index. Associe le projet voulu dans sources.json.')
 ref=next(iter(candidates)); local=version(v);ensure(local is not None,'Version locale non comparable')
 ff=[f for f in curse_files(ref[1],game) if version(file_version(f['name']))==local]
 for f in ff[:3]:
  with zipfile.ZipFile(acquire(cf_asset(f),cache)) as z:
   if identical_code(z,folder):return ref
 fail('Correspondance non confirmée pour '+':'.join(ref)+'. Utilise sources.json si c’est le bon projet.')

def inspect_one(k,record,refs,root,game,iface,cache):
 v,ok,t=record; local=version(v);ensure(local is not None,'Version locale non comparable : '+v[:100])
 if not refs:refs=[prove(root/k,v,game,iface,cache)]
 errors=[];valid=[]
 for ref in refs:
  if ref[0]=='wago' and not os.getenv('WAGO_API_TOKEN') and len(refs)>1:continue
  try:
   info=latest(k,ref,game);candidate=version(info[4])
   if candidate==local and ok:
    valid.append((local,'current',v,ref,None,None));continue
   if candidate is not None and candidate<local:
    valid.append((candidate,'ahead',v,ref,None,None));continue
   archive=acquire(info,cache)
   with zipfile.ZipFile(archive) as z:
    rv,compatible,rt=zip_manifest(z,k,iface)
   ensure(compatible,'Archive sans interface compatible Forever')
   remote=version(rv);ensure(remote is not None,'Version du manifeste distant non comparable')
   before,after=local_author(t),local_author(rt)
   ensure(not before or not after or before==after,'Auteur du manifeste différent, vérification manuelle nécessaire')
   if remote==local and ok:valid.append((remote,'current',v,ref,None,None))
   elif remote<local:valid.append((remote,'ahead',v,ref,None,None))
   else:valid.append((remote,'update',rv,ref,info,archive))
  except Exception as e:errors.append(LABEL[ref[0]]+' : '+str(e))
 if valid:return max(valid,key=lambda row:(row[0], row[1]=='update'))[1:]
 fail(' | '.join(errors) or 'Aucune source accessible')

def discover(root,iface,mapping):
 records={};errors={};refs={}
 for p in sorted(root.iterdir(),key=lambda x:x.name.casefold()):
  if not p.is_dir() or p.name.startswith(('.', 'Blizzard_')):continue
  k=p.name
  try:
   child(root,k);records[k]=manifest(p,iface)
  except Exception as e:errors[k]=str(e)
 # Ces extensions connues sont livrées en plusieurs dossiers par leur auteur.
 grouped={}
 for parent in ('Polestar','DBM-Core','DBM-Party-Forever'):
  if parent not in records or not known(parent,records[parent][2]):continue
  for k,(_,__,t) in records.items():
   if k==parent or not owned(parent,k) or k in mapping:continue
   authors=' '.join(local_author(t))
   if (parent=='Polestar' and authors.startswith('polestar')) or (parent!='Polestar' and any(a in authors for a in ('mysticalos','iceoven'))):
    grouped[k]=parent
 for k,(_,__,t) in records.items():
  if k in grouped:continue
  try:
   if k in mapping:r=[mapping[k]]
   else:
    r=declared(t);fallback=known(k,t)
    if fallback:
     # Même fournisseur mais identifiant local différent = respecter l’identité locale.
     if not any(p==fallback[0] and i!=fallback[1] for p,i in r):
      if k in GH:r.insert(0,fallback)
      else:r.append(fallback)
    # Wago exige une clé, les autres sources peuvent fonctionner anonymement.
    r.sort(key=lambda x: (x[0]=='wago' and not os.getenv('WAGO_API_TOKEN'),x[0]!='github'))
   refs[k]=list(dict.fromkeys(r))
  except Exception as e:errors[k]=str(e)
 return records,refs,errors,grouped

def version(s):
 if not s: return None
 m=re.fullmatch(r'(?i)(?:Plater-)?[vr]?(\d+(?:\.\d+)*)(?:[-_](?:Forever|Camelot|release|stable))*',s.strip())
 if not m: return None
 a=[int(x) for x in m[1].split('.')]
 while len(a)>1 and a[-1]==0: a.pop()
 return tuple(a)
def file_version(fn):
 m=re.search(r'(?i)(\d+(?:\.\d+)*)(?:[-_.](?:forever|camelot|release|stable))*\.zip$',fn)
 return m[1] if m else None
def prop(t,field):return re.findall(r'(?im)^##\s*'+field+r'\s*:[ \t]*([^\r\n]*)',t)
SUFFIXES=('_Forever.toc','-Forever.toc','_Camelot.toc','-Camelot.toc','.toc')
def read_manifest(t,interface):
 ints=prop(t,'Interface(?:-Forever|-Camelot)?')
 compatible=any(str(interface) in re.findall(r'\b\d+\b',s) for s in ints)
 vals=prop(t,'Version')
 vs=next((s for s in vals if 'forever' in s.lower() or 'camelot' in s.lower()),vals[0] if vals else '')
 return vs.split(' [')[0].strip(),compatible,t
def manifest(folder,interface):
 for suffix in SUFFIXES:
  p=folder/(folder.name+suffix)
  if p.is_file():
   ensure(not p.is_symlink() and p.resolve().parent==folder.resolve(),'Manifeste redirigé')
   return read_manifest(p.read_text(encoding='utf-8-sig',errors='replace'),interface)
 fail('Fichier de description absent pour '+folder.name)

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
def unpack(k,archive,stage,iface,expected,include):
 included={};total=0
 with zipfile.ZipFile(archive) as z:
  for e in z.infolist():
   safe_entry(e);n=e.filename.split('/')[0]
   if not include(n):continue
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
def run_player(root,game,iface,out,config,cache,check):
 mapping=options(config);records,refs,err,grouped=discover(root,iface,mapping)
 pending={};statuses={}
 with concurrent.futures.ThreadPoolExecutor(5) as pool:
  jobs={pool.submit(inspect_one,k,records[k],rr,root,game,iface,cache):k for k,rr in refs.items()}
  for job in concurrent.futures.as_completed(jobs):
   k=jobs[job]
   try:
    state,v,ref,info,arc=job.result()
    statuses[k]=state;old=records[k][0]
    line={'current':'À jour','ahead':'Version locale plus récente','update':'Disponible'}[state]
    print(f'  {line:26} {k}  {old}'+(' → '+v if state=='update' else '')+' ['+LABEL[ref[0]]+']',flush=True)
    if state=='update':pending[k]=(v,ref,arc)
   except Exception as e:err[k]=str(e)
 for a,b in [('Questie','QuestieDB'),('DBM-Core','DBM-Party-Forever')]:
  if a in err and b in pending:err[b]='Différé car '+a+' est indisponible.';pending.pop(b)
  if b in err and a in pending:err[a]='Différé car '+b+' est indisponible.';pending.pop(a)
 for k in sorted(err):print('  Non vérifié  ',k,'-',err[k],flush=True)
 done=0
 if pending and not check:
  game_closed();shared=root.parents[1]/'.mise-a-jour-addons'
  try:shared.mkdir()
  except FileExistsError:fail('Une mise à jour est en cours ou a été interrompue. Dossier à examiner : '+str(shared))
  stage=shared/'prets';stage.mkdir();allfiles={}
  try:
   for k,(new,ref,arc) in pending.items():
    def include(n):
     if n==k:return True
     if k not in ('Polestar','DBM-Core','DBM-Party-Forever') or ref!=known(k,records[k][2]) or not owned(k,n):return False
     return grouped.get(n)==k or not (root/n).exists()
    mods=unpack(k,arc,stage,iface,new,include)
    ensure(not (allfiles.keys() & mods.keys()),'Collision entre deux projets');allfiles.update(mods)
   # Les dépendances obligatoires du code chargé doivent être présentes, y compris les modules d’un même ZIP.
   for n in allfiles:
    _,_,t=manifest(stage/n,iface)
    for field in ('Dependencies','RequiredDeps','Dep'):
     for row in prop(t,field):
      if '[' in row:continue  # filtre de chargement propre à l’édition du client
      for dep in re.split(r'[,\s]+',row.strip()):
       if not dep or dep.startswith('Blizzard_'):continue
       ensure(dep in allfiles or child(root,dep).is_dir(),'Dépendance requise pour '+n+' : '+dep+'. Installe-la puis relance.')
   install(root,stage,allfiles,out);done=len(pending)
  except BaseException:
   old=shared/'anciens'
   if not old.is_dir() or not any(old.iterdir()):remove_work(shared,root)
   else:print('Fichiers de récupération conservés dans',shared)
   raise
  remove_work(shared,root)
 count=len(refs.keys()|err.keys())
 print(f'\n{count} projet(s) ou dossier(s) examinés, {len(grouped)} module(s) regroupé(s). {done} mis à jour. {len(err)} non vérifié(s).')
 if check:print(f'Vérification seule. {len(pending)} mise(s) à jour disponible(s).')
 elif not pending and not err:print('Aucune mise à jour nécessaire.')
 elif done:print('Installation vérifiée. Tu peux lancer WoW Forever.')
 return 1 if err else 0

def locate(custom):
 if custom:return custom.absolute()
 def standard(base):
  p=Path(base)
  for candidate in (p,p/'Interface/AddOns',p/'_forever_/Interface/AddOns'):
   if candidate.name=='AddOns' and candidate.is_dir() and candidate.parent.parent.name=='_forever_':return candidate.absolute()
 pref=Path(os.environ['LOCALAPPDATA'])/'WoWForeverAddonUpdater'/'installation.txt'
 locations=[os.getenv('WOW_FOREVER_ADDONS'),os.getenv('ProgramFiles(x86)','')+'/World of Warcraft']
 if pref.is_file():locations.insert(0,pref.read_text(encoding='utf-8-sig').strip())
 try:
  import winreg
  for key in (r'SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft',r'SOFTWARE\Blizzard Entertainment\World of Warcraft'):
   try:
    with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE,key) as h:locations.append(winreg.QueryValueEx(h,'InstallPath')[0])
   except OSError:pass
 except ImportError:pass
 for p in locations:
  if p:
   root=standard(p)
   if root:return root
 if sys.stdin.isatty():
  from tkinter import Tk,filedialog
  win=Tk();win.withdraw()
  try:p=filedialog.askdirectory(title='Choisis World of Warcraft, _forever_ ou Interface/AddOns')
  finally:win.destroy()
  root=standard(p) if p else None
  if root:
   game_info(root);pref.parent.mkdir(parents=True,exist_ok=True);pref.write_text(str(root),encoding='utf-8');return root
 fail('Installation introuvable. Indique --addons-dir avec le chemin vers _forever_/Interface/AddOns.')

def main():
 parser=argparse.ArgumentParser(description='Met à jour les addons installés dans WoW Forever.')
 parser.add_argument('--version',action='version',version='WoW Forever Addon Updater '+VERSION)
 parser.add_argument('--check',action='store_true',help='Vérifier sans installer')
 parser.add_argument('--addons-dir',type=Path,help='Chemin complet vers _forever_/Interface/AddOns')
 parser.add_argument('--backup-dir',type=Path,help='Dossier où conserver les sauvegardes')
 parser.add_argument('--sources',type=Path,help='Associations de sources JSON du joueur')
 args=parser.parse_args();root=locate(args.addons_dir)
 game,iface=game_info(root);out=(args.backup_dir or LAUNCHER.parent/'Sauvegardes WoW Forever').resolve()
 ensure(not out.is_relative_to(root.parents[1].resolve()),'Choisis un dossier de sauvegarde hors du client WoW.')
 config=args.sources or LAUNCHER.with_name('sources.json')
 if args.sources:ensure(config.is_file(),'Fichier d’associations introuvable')
 print('WoW Forever',game,'|',root,flush=True)
 with tempfile.TemporaryDirectory(prefix='WoWForever-') as tmp:
  return run_player(root,game,iface,out,config,Path(tmp),args.check)

if __name__=='__main__':
 if FROZEN:
  for stream in (sys.stdout,sys.stderr):
   if stream is not None and not stream.isatty():stream.reconfigure(encoding='utf-8',errors='replace')
 try:code=main()
 except (Exception,KeyboardInterrupt) as e:
  print('\nMise à jour interrompue :',e,file=sys.stderr);code=1
 if FROZEN and len(sys.argv)==1 and sys.stdin is not None and sys.stdin.isatty():
  try:input('\nAppuie sur Entrée pour fermer.')
  except (EOFError,KeyboardInterrupt):pass
 sys.exit(code)

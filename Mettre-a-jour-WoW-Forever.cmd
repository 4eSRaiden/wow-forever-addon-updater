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
VERSION='1.1.0'
FROZEN=getattr(sys,'frozen',False)
LAUNCHER=Path(sys.executable if FROZEN else sys.argv[0]).resolve()
MESSAGES={
 'module_name':('Nom de module incorrect', 'Invalid module name', 'Ungültiger Modulname', 'Nombre de módulo no válido'),
 'bad_dir':('Dossier redirigé ou inattendu — {0}', 'Unexpected or redirected folder — {0}', 'Unerwarteter oder umgeleiteter Ordner — {0}', 'Carpeta inesperada o redirigida — {0}'),
 'network':('Erreur réseau {0} en contactant {1}', 'Network error {0} while contacting {1}', 'Netzwerkfehler {0} beim Zugriff auf {1}', 'Error de red {0} al conectar con {1}'),
 'bad_source':('Source invalide', 'Invalid source', 'Ungültige Quelle', 'Fuente no válida'),
 'many_ids':('Plusieurs identifiants {0} dans le manifeste', 'Multiple {0} IDs in the manifest', 'Mehrere {0}-Kennungen in der Addon-Datei', 'Hay varios identificadores de {0} en el manifiesto'),
 'ambiguous_sources':('Sources {0} ambiguës', 'Ambiguous {0} sources', 'Mehrdeutige {0}-Quellen', 'Fuentes de {0} ambiguas'),
 'bad_json':('Associations JSON invalides', 'Invalid JSON source mappings', 'Ungültige JSON-Quellenzuordnung', 'Asignaciones de fuentes JSON no válidas'),
 'bad_association':('Association invalide pour {0}', 'Invalid source mapping for {0}', 'Ungültige Quellenzuordnung für {0}', 'Asignación de fuente no válida para {0}'),
 'cf_project':('Projet CurseForge inattendu', 'Unexpected CurseForge project', 'Unerwartetes CurseForge-Projekt', 'Proyecto de CurseForge inesperado'),
 'archive_name':('Nom d’archive invalide', 'Invalid archive name', 'Ungültiger Archivname', 'Nombre de archivo comprimido no válido'),
 'download_host':('Hôte de téléchargement inattendu', 'Unexpected download host', 'Unerwarteter Downloadserver', 'Servidor de descarga inesperado'),
 'wago_key':('Wago nécessite une clé personnelle ou une autre source dans sources.json', 'Wago needs a personal key or another source in sources.json', 'Wago benötigt einen persönlichen Schlüssel oder eine andere Quelle in sources.json', 'Wago requiere una clave personal u otra fuente en sources.json'),
 'wago_size':('Réponse Wago trop grande', 'Wago response is too large', 'Wago-Antwort zu groß', 'Respuesta de Wago demasiado grande'),
 'wago_project':('Projet Wago inattendu', 'Unexpected Wago project', 'Unerwartetes Wago-Projekt', 'Proyecto de Wago inesperado'),
 'wago_release':('Aucune publication stable Wago pour Forever', 'No stable Wago release for Forever', 'Keine stabile Wago-Version für Forever', 'No hay una versión estable de Wago para Forever'),
 'cf_release':('Aucune version stable CurseForge pour Forever {0}', 'No stable CurseForge release for Forever {0}', 'Keine stabile CurseForge-Version für Forever {0}', 'No hay una versión estable de CurseForge para Forever {0}'),
 'wowi_file':('Fichier WoWInterface indisponible', 'WoWInterface file unavailable', 'WoWInterface-Datei nicht verfügbar', 'Archivo de WoWInterface no disponible'),
 'gh_unstable':('Publication GitHub non stable', 'Not a stable GitHub release', 'Keine stabile GitHub-Version', 'La versión de GitHub no es estable'),
 'gh_asset':('Impossible de choisir une archive GitHub sans ambiguïté pour {0}', 'Cannot reliably identify a GitHub archive for {0}', 'Kein eindeutig passendes GitHub-Archiv für {0}', 'No se puede identificar con certeza un archivo de GitHub para {0}'),
 'gh_url':('Lien de publication GitHub inattendu', 'Unexpected GitHub release link', 'Unerwarteter GitHub-Downloadlink', 'Enlace de publicación de GitHub inesperado'),
 'download_size':('Taille de téléchargement inattendue', 'Unexpected download size', 'Unerwartete Downloadgröße', 'Tamaño de descarga inesperado'),
 'download_incomplete':('Téléchargement incomplet', 'Incomplete download', 'Download unvollständig', 'Descarga incompleta'),
 'hash_algo':('Empreinte non reconnue', 'Unknown checksum format', 'Unbekanntes Prüfsummenformat', 'Formato de suma de comprobación desconocido'),
 'hash_bad':('L’empreinte du fichier ne correspond pas', 'File checksum mismatch', 'Die Prüfsumme der Datei stimmt nicht überein', 'La suma de comprobación del archivo no coincide'),
 'toc_size':('Manifeste trop volumineux', 'Addon manifest is too large', 'Addon-Datei zu groß', 'El manifiesto del addon es demasiado grande'),
 'missing_dir':('Le dossier {0} et son manifeste sont absents du ZIP', 'Folder {0} and its manifest are missing from the ZIP', 'Der Ordner {0} und seine Addon-Datei fehlen im ZIP-Archiv', 'Faltan la carpeta {0} y su manifiesto en el ZIP'),
 'duplicate':('Fichier dupliqué', 'Duplicate file', 'Doppelte Datei', 'Archivo duplicado'),
 'no_source':('Aucune source identifiée. Associe ce dossier dans sources.json.', 'No source identified. Map this folder in sources.json.', 'Keine Quelle gefunden. Ordne diesen Ordner in sources.json zu.', 'No se identificó la fuente. Asocia esta carpeta en sources.json.'),
 'ambiguous_name':('Nom ambigu dans l’index. Associe le projet voulu dans sources.json.', 'Ambiguous name in the index. Map the correct project in sources.json.', 'Mehrdeutiger Name im Index. Ordne das richtige Projekt in sources.json zu.', 'Nombre ambiguo en el índice. Asocia el proyecto correcto en sources.json.'),
 'local_version':('Version locale non comparable', 'Cannot compare the installed version', 'Installierte Version nicht vergleichbar', 'No se puede comparar la versión instalada'),
 'unproven':('Correspondance non confirmée pour {0}. Vérifie le projet avant de l’associer dans sources.json.', 'Could not confirm a match for {0}. Verify the project before adding it to sources.json.', 'Zuordnung für {0} nicht bestätigt. Prüfe das Projekt vor dem Eintrag in sources.json.', 'No se pudo confirmar la coincidencia para {0}. Comprueba el proyecto antes de añadirlo a sources.json.'),
 'local_detail':('Version locale non comparable — {0}', 'Cannot compare the installed version — {0}', 'Installierte Version nicht vergleichbar — {0}', 'No se puede comparar la versión instalada — {0}'),
 'bad_flavor':('Archive incompatible avec l’interface de Forever', 'Archive is incompatible with the Forever interface', 'Archiv nicht mit der Forever-Version kompatibel', 'Archivo incompatible con la interfaz de Forever'),
 'remote_version':('Version du manifeste distant non comparable', 'Cannot compare the version in the published manifest', 'Version in der veröffentlichten Addon-Datei nicht vergleichbar', 'No se puede comparar la versión del manifiesto publicado'),
 'different_author':('L’auteur a changé. Vérifie le projet manuellement.', 'The author has changed. Check this project manually.', 'Der Autor hat sich geändert. Prüfe das Projekt manuell.', 'El autor ha cambiado. Comprueba el proyecto manualmente.'),
 'no_sources':('Aucune source accessible', 'No source available', 'Keine Quelle verfügbar', 'Ninguna fuente disponible'),
 'toc_redirect':('Manifeste redirigé', 'Redirected manifest', 'Umgeleitete Addon-Datei', 'Manifiesto redirigido'),
 'no_manifest':('Fichier de description absent pour {0}', 'Addon manifest missing for {0}', 'Addon-Datei für {0} fehlt', 'Falta el manifiesto de {0}'),
 'no_game':('Dossier WoW Forever introuvable — {0}', 'WoW Forever folder not found — {0}', 'WoW-Forever-Ordner nicht gefunden — {0}', 'No se encontró la carpeta de WoW Forever — {0}'),
 'game_redirect':('Dossier WoW redirigé — {0}', 'Redirected WoW folder — {0}', 'Umgeleiteter WoW-Ordner — {0}', 'Carpeta de WoW redirigida — {0}'),
 'no_build':('Version active de WoW Forever introuvable', 'Active WoW Forever build not found', 'Aktive WoW-Forever-Version nicht gefunden', 'No se encontró la versión activa de WoW Forever'),
 'close_game':('Ferme WoW puis relance la mise à jour.', 'Close WoW and run the updater again.', 'Schließe WoW und starte das Update erneut.', 'Cierra WoW y vuelve a ejecutar el actualizador.'),
 'zip_ambiguous':('Chemin ZIP ambigu', 'Ambiguous ZIP path', 'Mehrdeutiger ZIP-Pfad', 'Ruta ZIP ambigua'),
 'zip_path':('Chemin non autorisé dans le ZIP', 'Disallowed path in ZIP', 'Unzulässiger Pfad im ZIP-Archiv', 'Ruta no permitida en el ZIP'),
 'zip_link':('Lien symbolique dans le ZIP', 'Symbolic link in ZIP', 'Symbolischer Link im ZIP-Archiv', 'Enlace simbólico en el ZIP'),
 'file_type':('Type de fichier ou chemin non autorisé — {0}', 'Disallowed file type or path — {0}', 'Unzulässiger Dateityp oder Pfad — {0}', 'Tipo de archivo o ruta no permitidos — {0}'),
 'large_pack':('Paquet trop volumineux', 'Package is too large', 'Paket zu groß', 'El paquete es demasiado grande'),
 'dup_pack':('Fichier en double dans le paquet — {0}', 'Duplicate file in package — {0}', 'Doppelte Datei im Paket — {0}', 'Archivo duplicado en el paquete — {0}'),
 'no_main':('Module principal absent', 'Main module missing', 'Hauptmodul fehlt', 'Falta el módulo principal'),
 'incompatible_pack':('Archive incompatible avec le client Forever — {0}', 'Archive incompatible with the Forever client — {0}', 'Archiv nicht mit dem Forever-Client kompatibel — {0}', 'Archivo incompatible con el cliente Forever — {0}'),
 'wrong_version':('Version du ZIP différente de celle annoncée — {0}', 'Archive version differs from the published version — {0}', 'Archivversion weicht von der veröffentlichten Version ab — {0}', 'La versión del ZIP difiere de la anunciada — {0}'),
 'found_link':('Lien détecté dans {0}', 'Link detected in {0}', 'Verknüpfung in {0} gefunden', 'Se detectó un enlace en {0}'),
 'backup_unreadable':('La sauvegarde est illisible', 'The backup could not be read', 'Die Sicherung ist nicht lesbar', 'No se puede leer la copia de seguridad'),
 'verify_copy':('Échec de vérification après copie — {0}/{1}', 'Verification failed after copying — {0}/{1}', 'Prüfung nach dem Kopieren fehlgeschlagen — {0}/{1}', 'Error de verificación después de copiar — {0}/{1}'),
 'work_dir':('Dossier de travail inattendu', 'Unexpected working folder', 'Unerwarteter Arbeitsordner', 'Carpeta de trabajo inesperada'),
 'lock':('Mise à jour en cours ou interrompue. Vérifie le dossier {0}.', 'An update is running or was interrupted. Check folder {0}.', 'Ein Update läuft oder wurde unterbrochen. Prüfe den Ordner {0}.', 'Hay una actualización en curso o interrumpida. Comprueba la carpeta {0}.'),
 'overlap':('Deux projets utilisent le même dossier', 'Two projects use the same folder', 'Zwei Projekte verwenden denselben Ordner', 'Dos proyectos usan la misma carpeta'),
 'dependency':('Le module {0} nécessite {1}. Installe la dépendance puis relance.', 'Module {0} needs {1}. Install the dependency and try again.', 'Modul {0} benötigt {1}. Installiere die Abhängigkeit und versuche es erneut.', 'El módulo {0} necesita {1}. Instala la dependencia y vuelve a intentarlo.'),
 'locate_fail':('Installation introuvable. Indique le chemin de _forever_/Interface/AddOns avec --addons-dir.', 'Installation not found. Use --addons-dir with the path to _forever_/Interface/AddOns.', 'Installation nicht gefunden. Gib den Pfad zu _forever_/Interface/AddOns mit --addons-dir an.', 'No se encontró la instalación. Indica la ruta de _forever_/Interface/AddOns con --addons-dir.'),
 'backup_location':('Choisis un dossier de sauvegarde hors du client WoW.', 'Choose a backup folder outside the WoW client.', 'Wähle einen Sicherungsordner außerhalb des WoW-Clients.', 'Elige una carpeta de copias de seguridad fuera del cliente de WoW.'),
 'missing_config':('Fichier d’associations introuvable', 'Source mapping file not found', 'Datei mit Quellenzuordnungen nicht gefunden', 'No se encontró el archivo de asignaciones'),
 'verified_backup':('Sauvegarde vérifiée', 'Backup verified', 'Sicherung geprüft', 'Copia de seguridad verificada'),
 'current':('À jour', 'Up to date', 'Aktuell', 'Al día'),
 'ahead':('Version locale plus récente', 'Installed version is newer', 'Installierte Version ist neuer', 'La versión instalada es más reciente'),
 'update':('Disponible', 'Update available', 'Update verfügbar', 'Actualización disponible'),
 'unchecked':('Non vérifié', 'Not verified', 'Nicht geprüft', 'Sin verificar'),
 'deferred':('Différé car {0} est indisponible.', 'Deferred because {0} is unavailable.', 'Zurückgestellt, da {0} nicht verfügbar ist.', 'Se ha pospuesto porque {0} no está disponible.'),
 'recovered':('Fichiers de récupération conservés dans {0}', 'Recovery files kept in {0}', 'Wiederherstellungsdateien liegen in {0}', 'Archivos de recuperación guardados en {0}'),
 'summary':('Projets ou dossiers examinés\xa0: {0}. Modules regroupés\xa0: {1}. Mis à jour\xa0: {2}. Non vérifiés\xa0: {3}.', 'Projects or folders checked: {0}. Grouped modules: {1}. Updated: {2}. Not verified: {3}.', 'Geprüfte Projekte oder Ordner: {0}. Gruppierte Module: {1}. Aktualisiert: {2}. Nicht geprüft: {3}.', 'Proyectos o carpetas revisados: {0}. Módulos agrupados: {1}. Actualizados: {2}. Sin verificar: {3}.'),
 'check_only':('Vérification seule. Mises à jour disponibles\xa0: {0}.', 'Check only. Available updates: {0}.', 'Nur Prüfung. Verfügbare Updates: {0}.', 'Solo comprobación. Actualizaciones disponibles: {0}.'),
 'nothing':('Aucune mise à jour nécessaire.', 'No updates needed.', 'Keine Updates erforderlich.', 'No se necesitan actualizaciones.'),
 'done':('Installation vérifiée. Tu peux lancer WoW Forever.', 'Installation verified. You can start WoW Forever.', 'Installation geprüft. Du kannst WoW Forever starten.', 'Instalación verificada. Ya puedes iniciar WoW Forever.'),
 'choose':('Choisis World of Warcraft, _forever_ ou Interface/AddOns', 'Choose World of Warcraft, _forever_ or Interface/AddOns', 'Wähle World of Warcraft, _forever_ oder Interface/AddOns', 'Elige World of Warcraft, _forever_ o Interface/AddOns'),
 'description':('Met à jour les addons installés dans WoW Forever.', 'Update the addons installed in WoW Forever.', 'Aktualisiert die installierten Addons für WoW Forever.', 'Actualiza los addons instalados de WoW Forever.'),
 'help_check':('Vérifier sans installer', 'Check without installing', 'Prüfen, ohne zu installieren', 'Comprobar sin instalar'),
 'help_folder':('Chemin complet vers _forever_/Interface/AddOns', 'Full path to _forever_/Interface/AddOns', 'Vollständiger Pfad zu _forever_/Interface/AddOns', 'Ruta completa a _forever_/Interface/AddOns'),
 'help_backup':('Dossier où conserver les sauvegardes', 'Folder for backups', 'Ordner für Sicherungen', 'Carpeta para las copias de seguridad'),
 'help_sources':('Associations de sources JSON du joueur', 'Player’s JSON source mappings', 'JSON-Datei mit den Quellen des Spielers', 'Archivo JSON de fuentes del jugador'),
 'help_lang':('Choisir la langue d’affichage', 'Choose the display language', 'Anzeigesprache wählen', 'Elegir el idioma de la interfaz'),
 'help_version':('Afficher la version', 'Show the version', 'Version anzeigen', 'Mostrar la versión'),
 'help_help':('Afficher cette aide', 'Show this help', 'Diese Hilfe anzeigen', 'Mostrar esta ayuda'),
 'options':('Options', 'Options', 'Optionen', 'Opciones'),
 'usage':('Utilisation', 'Usage', 'Aufruf', 'Uso'),
 'arg_bad':('Arguments non valides. Consulte --help.', 'Invalid arguments. See --help.', 'Ungültige Argumente. Siehe --help.', 'Argumentos no válidos. Consulta --help.'),
 'stopped':('Mise à jour interrompue', 'Update interrupted', 'Update unterbrochen', 'Actualización interrumpida'),
 'pause':('Appuie sur Entrée pour fermer.', 'Press Enter to close.', 'Drücke zum Schließen die Eingabetaste.', 'Pulsa Intro para cerrar.'),
}
LANGS=('fr','en','de','es')
def windows_languages():
 """Return the user's ordered Windows display languages (not their region)."""
 try:
  f=ctypes.windll.kernel32.GetUserPreferredUILanguages
  dword=ctypes.c_ulong;ptr=ctypes.POINTER(dword)
  f.argtypes=(dword,ptr,ctypes.c_wchar_p,ptr);f.restype=ctypes.c_int
  n=dword();length=dword()
  if f(8,ctypes.byref(n),None,ctypes.byref(length)) and 0<length.value<=65536:
   buf=ctypes.create_unicode_buffer(length.value)
   if f(8,ctypes.byref(n),buf,ctypes.byref(length)):return [v for v in buf[:length.value].split('\0') if v]
 except (OSError,AttributeError):pass
 return []
def select_language(tags):
 for tag in tags:
  code=tag.strip().replace('_','-').split('-')[0].lower()
  if code in LANGS:return code
 return 'en'
LANG=select_language(windows_languages())
def tr(key,*args):
 s=MESSAGES[key][LANGS.index(LANG)]
 return s.format(*args) if args else s
def configure_language(argv):
 global LANG
 requested=os.environ.get('WOW_FOREVER_LANG','auto')
 for i,arg in enumerate(argv):
  if arg.startswith('--lang='):requested=arg.split('=',1)[1]
  elif arg=='--lang' and i+1<len(argv):requested=argv[i+1]
 LANG=select_language(windows_languages() if requested=='auto' else [requested])

class Parser(argparse.ArgumentParser):
 def format_help(self):
  return re.sub(r'^usage:',lambda m:tr('usage')+':',super().format_help())
 def format_usage(self):
  return re.sub(r'^usage:',lambda m:tr('usage')+':',super().format_usage())
 def error(self,message):
  self.print_usage(sys.stderr);self.exit(2,tr('arg_bad')+'\n')

def choose_folder():
 """Use the Windows folder picker so no Tcl/Tk runtime needs shipping."""
 from ctypes import wintypes as W
 V=ctypes.c_void_p
 class BrowseInfo(ctypes.Structure):
  _fields_=[('hwndOwner',W.HWND),('pidlRoot',V),('pszDisplayName',W.LPWSTR),
            ('lpszTitle',W.LPCWSTR),('ulFlags',W.UINT),('lpfn',V),
            ('lParam',W.LPARAM),('iImage',ctypes.c_int)]
 shell=ctypes.WinDLL('shell32');ole=ctypes.OleDLL('ole32')
 # WinDLL exposes the HRESULT directly, including RPC_E_CHANGED_MODE.
 init=ctypes.WinDLL('ole32').CoInitializeEx
 init.argtypes=(V,W.DWORD);init.restype=ctypes.c_long
 hr=init(None,2)
 shell.SHBrowseForFolderW.argtypes=(ctypes.POINTER(BrowseInfo),);shell.SHBrowseForFolderW.restype=V
 shell.SHGetPathFromIDListEx.argtypes=(V,W.LPWSTR,W.DWORD,W.DWORD);shell.SHGetPathFromIDListEx.restype=W.BOOL
 ole.CoTaskMemFree.argtypes=(V,);ole.CoTaskMemFree.restype=None
 ole.CoUninitialize.argtypes=();ole.CoUninitialize.restype=None
 disp=ctypes.create_unicode_buffer(260);info=BrowseInfo()
 info.pszDisplayName=ctypes.cast(disp,W.LPWSTR);info.lpszTitle=tr('choose')
 info.ulFlags=0x1 | (0x50 if hr>=0 else 0)
 pidl=None
 try:
  pidl=shell.SHBrowseForFolderW(ctypes.byref(info))
  if not pidl:return None
  buf=ctypes.create_unicode_buffer(32768)
  return buf.value if shell.SHGetPathFromIDListEx(pidl,buf,len(buf),0) else None
 finally:
  if pidl:ole.CoTaskMemFree(pidl)
  if hr>=0:ole.CoUninitialize()

def fail(s): raise ValueError(s)
def ensure(b,s):
 if not b: fail(s)
def owned(k,n):
 if k=='Polestar': return n=='Polestar' or bool(re.fullmatch(r'Polestar_[A-Za-z0-9_]+',n))
 if k=='DBM-Core': return n in DBM
 if k=='DBM-Party-Forever': return n in DUN
 return k==n
def child(parent,name):
 ensure(name and name not in ('.','..') and Path(name).name==name and not os.path.isreserved(name) and not name.endswith((' ','.')),tr('module_name'))
 p=parent/name
 ensure(not p.is_symlink() and not p.is_junction() and p.resolve().parent==parent.resolve(),tr('bad_dir',str(p)))
 return p
def fetch(url, dest=None, size=32*1024**2):
 cmd=[CURL,'--disable','-fsSL','--proto','=https','--proto-redir','=https','--retry','2' if dest else '0','--connect-timeout','8','--max-time','180' if dest else '12','--max-filesize',str(size)]
 if dest: cmd+=['-o',str(dest)]
 r=subprocess.run(cmd+[url],capture_output=True)
 if r.returncode: fail(tr('network',str(r.returncode),urlsplit(url).hostname))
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
        not any(x in ('.','..') for x in value.split('/')),tr('bad_source'))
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
  ensure(len(vals)<=1,tr('many_ids',LABEL[provider]))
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
  ensure(sum(p==provider for p,v in unique)<=1,tr('ambiguous_sources',LABEL[provider]))
 return unique

def known(k,v):
 if k not in AUTHORS or not any(a.casefold().startswith(AUTHORS[k].casefold()) for a in prop(v,'Author')):return None
 if k in GH:return valid_source('github',GH[k][0])
 if k in CF:return valid_source('curse',CF[k][0])

def options(path):
 if path is None or not path.is_file():return {}
 raw=json.loads(path.read_text(encoding='utf-8-sig'));ensure(isinstance(raw,dict),tr('bad_json'))
 out={}
 for name,value in raw.items():
  ensure(isinstance(value,str) and ':' in value,tr('bad_association',name))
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
 if ident.isdigit():ensure(str(j.get('id'))==ident,tr('cf_project'))
 else:
  ensure(from_url(j['urls']['curseforge'])==('curse',ident),tr('cf_project'))
 return sorted((f for f in j['files'] if f.get('type')=='release' and game in f.get('versions',[]) and
                f['name'].lower().endswith('.zip') and 'nolib' not in f['name'].lower()),
               key=lambda f:(f['uploaded_at'],int(f['id'])),reverse=True)

def cf_asset(f):
 i=str(int(f['id']));fn=f['name']
 ensure(Path(fn).name==fn and not os.path.isreserved(fn),tr('archive_name'))
 return fn,'https://edge.forgecdn.net/files/'+i[:-3]+'/'+str(int(i[-3:]))+'/'+quote(fn,safe=''),f['filesize'],None,file_version(fn) or file_version(f.get('display','')+'.zip')

def trusted_url(url,hosts):
 u=urlsplit(url)
 ensure(u.scheme=='https' and u.netloc.lower() in hosts,tr('download_host'))
 return url

class NoRedirect(HTTPRedirectHandler):
 def redirect_request(self,*args):return None

@functools.lru_cache(maxsize=128)
def wago_release(ident):
 token=os.getenv('WAGO_API_TOKEN')
 ensure(token,tr('wago_key'))
 req=Request('https://addons.wago.io/api/external/addons/'+ident+'?game_version=forever',headers={'Authorization':'Bearer '+token,'Accept':'application/json'})
 with build_opener(NoRedirect()).open(req,timeout=20) as r:
  data=r.read(8*1024**2+1);ensure(len(data)<=8*1024**2,tr('wago_size'));j=json.loads(data)
 ensure(j['id']==ident,tr('wago_project'))
 a=(j['recent_release'] or {}).get('stable')
 ensure(a and a.get('stability','stable')=='stable',tr('wago_release'))
 return 'wago.zip',trusted_url(a['download_link'],{'addons.wago.io','cdn.wago.io'}),None,None,a['label']

def latest(k,ref,game):
 provider,ident=ref
 if provider=='curse':
  files=curse_files(ident,game);ensure(files,tr('cf_release',game))
  return cf_asset(files[0])
 if provider=='wago':return wago_release(ident)
 if provider=='wowi':
  data=metadata('https://api.mmoui.com/v3/game/WOW/filedetails/'+ident+'.json')
  a=next((x for x in data if str(x.get('UID'))==ident),None)
  ensure(a and not int(a.get('UIPending') or 0),tr('wowi_file'))
  u=trusted_url(a['UIDownload'],{'cdn.wowinterface.com','www.wowinterface.com','wowinterface.com','cdn.mmoui.com'})
  return a['UIFileName'],u,None,('md5:'+a['UIMD5']) if a.get('UIMD5') else None,a['UIVersion']
 repo=ident
 j=metadata('https://api.github.com/repos/'+repo+'/releases/latest')
 ensure(not j['draft'] and not j['prerelease'],tr('gh_unstable'))
 assets=[x for x in j['assets'] if x['name'].lower().endswith('.zip') and 'nolib' not in x['name'].lower()]
 pattern=GH[k][1] if k in GH and repo==GH[k][0].lower() else None
 if pattern:assets=[x for x in assets if re.fullmatch(pattern,x['name'],re.I)]
 else:
  forever=[x for x in assets if re.search(r'(?:^|[-_. ])(?:forever|camelot)(?:[-_. ]|$)',x['name'],re.I)]
  assets=forever or [x for x in assets if not re.search(r'(?:^|[-_. ])(?:retail|mainline|classic|era|vanilla|mists|wrath|bcc?|tbc|cata|wotlk|mop)(?:[-_. ]|$)',x['name'],re.I)]
  if len(assets)>1:
   # Un dépôt peut distribuer plusieurs addons. Le préfixe doit être un nom de dossier entier.
   assets=[x for x in assets if re.match(re.escape(k)+r'(?:[-_. ]|$)',x['name'],re.I)]
 ensure(len(assets)==1,tr('gh_asset',k))
 a=assets[0];u=a['browser_download_url']
 ensure(u.lower().startswith('https://github.com/'+repo.lower()+'/releases/download/'),tr('gh_url'))
 return a['name'],u,a['size'],a.get('digest'),file_version(a['name']) or j.get('tag_name','')

def local_author(t):
 return {a.strip().casefold() for a in prop(t,'Author') if a.strip()}

_locks=[threading.Lock() for _ in range(32)]
def acquire(info,dest):
 with _locks[hash(info[1])%len(_locks)]:return _acquire(info,dest)

def _acquire(info,dest):
 fn,url,size,digest,_=info
 cap=512*1024**2
 ensure(size is None or isinstance(size,int) and 0<size<=cap,tr('download_size'))
 p=dest/(hashlib.sha256(url.encode()).hexdigest()+'.zip')
 if not p.exists():
  tmp=dest/(uuid.uuid4().hex+'.part')
  try:
   fetch(url,tmp,size or cap)
   ensure(0<tmp.stat().st_size<=cap and (size is None or tmp.stat().st_size==size),tr('download_incomplete'))
   if digest:
    alg,expected=digest.split(':',1);ensure(alg in ('sha256','md5'),tr('hash_algo'))
    with tmp.open('rb') as f:ensure(hashlib.file_digest(f,alg).hexdigest()==expected.lower(),tr('hash_bad'))
   os.replace(tmp,p)
  finally:tmp.unlink(missing_ok=True)
 return p

def zip_manifest(z,k,iface):
 for suffix in SUFFIXES:
  try:e=z.getinfo(k+'/'+k+suffix)
  except KeyError:continue
  safe_entry(e);ensure(e.file_size<=64*1024**2,tr('toc_size'))
  return read_manifest(z.read(e).decode('utf-8-sig',errors='replace'),iface)
 fail(tr('missing_dir',k))

def identical_code(z,folder):
 prefix=folder.name+'/'; kinds={'.toc','.lua','.xml'};expected={}
 for e in z.infolist():
  if e.filename.startswith(prefix) and Path(e.filename).suffix.lower() in kinds:
   safe_entry(e);p=e.filename[len(prefix):];ensure(p not in expected,tr('duplicate'));expected[p]=e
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
 if not candidates:fail(tr('no_source'))
 if len(candidates)!=1:fail(tr('ambiguous_name'))
 ref=next(iter(candidates)); local=version(v);ensure(local is not None,tr('local_version'))
 ff=[f for f in curse_files(ref[1],game) if version(file_version(f['name']))==local]
 for f in ff[:3]:
  with zipfile.ZipFile(acquire(cf_asset(f),cache)) as z:
   if identical_code(z,folder):return ref
 fail(tr('unproven',':'.join(ref)))

def inspect_one(k,record,refs,root,game,iface,cache):
 v,ok,t=record; local=version(v);ensure(local is not None,tr('local_detail',v[:100]))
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
   ensure(compatible,tr('bad_flavor'))
   remote=version(rv);ensure(remote is not None,tr('remote_version'))
   before,after=local_author(t),local_author(rt)
   ensure(not before or not after or before==after,tr('different_author'))
   if remote==local and ok:valid.append((remote,'current',v,ref,None,None))
   elif remote<local:valid.append((remote,'ahead',v,ref,None,None))
   else:valid.append((remote,'update',rv,ref,info,archive))
  except Exception as e:errors.append(LABEL[ref[0]]+' : '+str(e))
 if valid:return max(valid,key=lambda row:(row[0], row[1]=='update'))[1:]
 fail(' | '.join(errors) or tr('no_sources'))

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
# Some projects store their entire quest database in X-* headers. Keep only the
# metadata consumed by the updater before running the individual field lookups.
_TOC_FIELDS=re.compile(r'^##[ \t]*(?:Author|Version|Interface(?:-(?:Forever|Camelot))?|Dependencies|RequiredDeps|Dep|Website|URL|X-(?:Curse-Project-ID|WoWI-ID|Wago-ID|GitHub(?:-Repo)?|Source(?:-URL)?|Website|Project-URL|CurseForge|WoWInterface))[ \t]*:[^\r\n]*',re.I|re.M)
def read_manifest(t,interface):
 t='\n'.join(_TOC_FIELDS.findall(t))
 ints=prop(t,'Interface(?:-Forever|-Camelot)?')
 compatible=any(str(interface) in re.findall(r'\b\d+\b',s) for s in ints)
 vals=prop(t,'Version')
 vs=next((s for s in vals if 'forever' in s.lower() or 'camelot' in s.lower()),vals[0] if vals else '')
 return vs.split(' [')[0].strip(),compatible,t
def manifest(folder,interface):
 for suffix in SUFFIXES:
  p=folder/(folder.name+suffix)
  if p.is_file():
   ensure(not p.is_symlink() and p.resolve().parent==folder.resolve(),tr('toc_redirect'))
   return read_manifest(p.read_text(encoding='utf-8-sig',errors='replace'),interface)
 fail(tr('no_manifest',folder.name))

def game_info(root):
 ensure(root.name=='AddOns' and root.parent.name=='Interface' and root.parents[1].name=='_forever_' and root.is_dir(),tr('no_game',str(root)))
 for p in (root,root.parent,root.parents[1]):
  ensure(not p.is_symlink() and not p.is_junction(),tr('game_redirect',str(p)))
 p=root.parents[2]/'.build.info'; rows=csv.reader(p.read_text(encoding='utf-8-sig').splitlines(),delimiter='|')
 header=[s.split('!')[0] for s in next(rows)]
 for row in rows:
  d=dict(zip(header,row))
  if d.get('Product')=='wowf' and d.get('Active')=='1':
   a,b,c,_=map(int,d['Version'].split('.'));return f'{a}.{b}.{c}',a*10000+b*100+c
 fail(tr('no_build'))
def game_closed():
 exe=str(Path(os.environ['SystemRoot'])/'System32/tasklist.exe')
 p=subprocess.run([exe,'/FI','IMAGENAME eq Wow.exe','/FO','CSV','/NH'],capture_output=True,check=True)
 ensure(not re.search(rb'^"wow\.exe"',p.stdout,re.I|re.M),tr('close_game'))
def safe_entry(e):
 ensure(e.orig_filename==e.filename,tr('zip_ambiguous'))
 s=e.filename.rstrip('/')
 ensure(not e.filename.startswith('/') and '\\' not in s and all(i not in ('','.','..') and not os.path.isreserved(i) and not i.endswith((' ','.')) and ':' not in i for i in s.split('/')),tr('zip_path'))
 ensure(not stat.S_ISLNK(e.external_attr>>16),tr('zip_link'))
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
   ensure(path.resolve().is_relative_to(stage) and path.suffix.casefold() not in {'.exe','.com','.dll','.bat','.cmd','.msi','.scr','.ps1','.lnk','.vbs','.js','.pif','.hta'},tr('file_type',e.filename))
   total+=e.file_size;ensure(total<=2*1024**3,tr('large_pack'))
   ensure(not path.exists(),tr('dup_pack',e.filename))
   path.parent.mkdir(parents=True,exist_ok=True)
   with z.open(e) as src,path.open('xb') as out: shutil.copyfileobj(src,out)
   included.setdefault(n,{})[path.relative_to(stage/n).as_posix()]=hashfile(path)
 ensure(k in included,tr('no_main'))
 for n in included:
  v,ok,_=manifest(stage/n,iface)
  ensure(ok,tr('incompatible_pack',n))
  if n==k:ensure(version(v)==version(expected),tr('wrong_version',v))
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
     ensure(not q.is_symlink() and not q.is_junction() and q.resolve().is_relative_to(p),tr('found_link',n))
     if q.is_file():z.write(q,'AddOns/'+q.relative_to(root).as_posix())
 with zipfile.ZipFile(target) as z:ensure(z.testzip() is None,tr('backup_unreadable'))
 return target
def install(root,stage,files,outdir):
 game_closed()
 dest=backup(root,sorted(files),outdir);print(tr('verified_backup'),dest,flush=True)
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
    ensure(hashfile(p/rel)==sha,tr('verify_copy',n,rel))
 except BaseException:
  for n in reversed(swapped):child(root,n).rename(child(stage,n))
  for n in reversed(saved):child(old,n).rename(child(root,n))
  raise
def remove_work(shared,root):
 ensure(shared.name=='.mise-a-jour-addons' and shared.resolve().parent==root.parents[1].resolve() and not shared.is_symlink() and not shared.is_junction(),tr('work_dir'))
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
    line=tr(state)
    print(f'  {line:26} {k}  {old}'+(' → '+v if state=='update' else '')+' ['+LABEL[ref[0]]+']',flush=True)
    if state=='update':pending[k]=(v,ref,arc)
   except Exception as e:err[k]=str(e)
 for a,b in [('Questie','QuestieDB'),('DBM-Core','DBM-Party-Forever')]:
  if a in err and b in pending:err[b]=tr('deferred',a);pending.pop(b)
  if b in err and a in pending:err[a]=tr('deferred',b);pending.pop(a)
 for k in sorted(err):print(' ',tr('unchecked'),k,'-',err[k],flush=True)
 done=0
 if pending and not check:
  game_closed();shared=root.parents[1]/'.mise-a-jour-addons'
  try:shared.mkdir()
  except FileExistsError:fail(tr('lock',str(shared)))
  stage=shared/'prets';stage.mkdir();allfiles={}
  try:
   for k,(new,ref,arc) in pending.items():
    def include(n):
     if n==k:return True
     if k not in ('Polestar','DBM-Core','DBM-Party-Forever') or ref!=known(k,records[k][2]) or not owned(k,n):return False
     return grouped.get(n)==k or not (root/n).exists()
    mods=unpack(k,arc,stage,iface,new,include)
    ensure(not (allfiles.keys() & mods.keys()),tr('overlap'));allfiles.update(mods)
   # Les dépendances obligatoires du code chargé doivent être présentes, y compris les modules d’un même ZIP.
   for n in allfiles:
    _,_,t=manifest(stage/n,iface)
    for field in ('Dependencies','RequiredDeps','Dep'):
     for row in prop(t,field):
      if '[' in row:continue  # filtre de chargement propre à l’édition du client
      for dep in re.split(r'[,\s]+',row.strip()):
       if not dep or dep.startswith('Blizzard_'):continue
       ensure(dep in allfiles or child(root,dep).is_dir(),tr('dependency',n,dep))
   install(root,stage,allfiles,out);done=len(pending)
  except BaseException:
   old=shared/'anciens'
   if not old.is_dir() or not any(old.iterdir()):remove_work(shared,root)
   else:print(tr('recovered',shared))
   raise
  remove_work(shared,root)
 count=len(refs.keys()|err.keys())
 print('\n'+tr('summary',count,len(grouped),done,len(err)))
 if check:print(tr('check_only',len(pending)))
 elif not pending and not err:print(tr('nothing'))
 elif done:print(tr('done'))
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
  p=choose_folder()
  root=standard(p) if p else None
  if root:
   game_info(root);pref.parent.mkdir(parents=True,exist_ok=True);pref.write_text(str(root),encoding='utf-8');return root
 fail(tr('locate_fail'))

def main():
 configure_language(sys.argv[1:])
 parser=Parser(description=tr('description'),add_help=False,allow_abbrev=False)
 parser._optionals.title=tr('options')
 parser.add_argument('-h','--help',action='help',help=tr('help_help'))
 parser.add_argument('--lang',choices=('auto',)+LANGS,help=tr('help_lang'))
 parser.add_argument('--version',action='version',help=tr('help_version'),version='WoW Forever Addon Updater '+VERSION)
 parser.add_argument('--check',action='store_true',help=tr('help_check'))
 parser.add_argument('--addons-dir',type=Path,help=tr('help_folder'))
 parser.add_argument('--backup-dir',type=Path,help=tr('help_backup'))
 parser.add_argument('--sources',type=Path,help=tr('help_sources'))
 args=parser.parse_args();root=locate(args.addons_dir)
 game,iface=game_info(root);out=(args.backup_dir or LAUNCHER.parent/'Sauvegardes WoW Forever').resolve()
 ensure(not out.is_relative_to(root.parents[1].resolve()),tr('backup_location'))
 config=args.sources or LAUNCHER.with_name('sources.json')
 if args.sources:ensure(config.is_file(),tr('missing_config'))
 print('WoW Forever',game,'|',root,flush=True)
 with tempfile.TemporaryDirectory(prefix='WoWForever-') as tmp:
  return run_player(root,game,iface,out,config,Path(tmp),args.check)

if __name__=='__main__':
 if FROZEN:
  for stream in (sys.stdout,sys.stderr):
   if stream is not None and not stream.isatty():stream.reconfigure(encoding='utf-8',errors='replace')
 try:code=main()
 except (Exception,KeyboardInterrupt) as e:
  print('\n'+tr('stopped'),e,file=sys.stderr);code=1
 if FROZEN and len(sys.argv)==1 and sys.stdin is not None and sys.stdin.isatty():
  try:input('\n'+tr('pause'))
  except (EOFError,KeyboardInterrupt):pass
 sys.exit(code)

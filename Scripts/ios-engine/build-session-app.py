#!/usr/bin/env python3
"""Canonical local build entry point for the integrated isolated-session backend.

Uses separate immutable snapshots, real app/host builds and ABI3 link checks.
All source and package manifests are retained. Device installation is separate.
"""
from pathlib import Path
import hashlib,json,os,subprocess,datetime,time,ctypes,shutil
import argparse
ROOT=Path(__file__).resolve().parents[2]
p=argparse.ArgumentParser(description="Build and package isolated Ruby sessions from pinned source, for the principal app or Audit. Never installs or launches.")
p.add_argument('--snapshot',type=Path,required=True)
p.add_argument('--output',type=Path,required=True)
p.add_argument('--engine-artifacts',type=Path,required=True)
p.add_argument('--simulator-core',type=Path)
p.add_argument('--device-core',type=Path)
p.add_argument('--platform',action='append',choices=('iphoneos','iphonesimulator'),required=True)
p.add_argument('--bundle-identifier',choices=('com.alvarito.fgplay2.ios','com.alvarito.fgplay2.sessionaudit'),required=True)
p.add_argument('--build-number',type=int,required=True)
a=p.parse_args()
STAGE=a.snapshot.resolve(); OUT=a.output.resolve()
if a.build_number <= 0:p.error('Build number must be positive')
if STAGE.exists() or OUT.exists():p.error('Snapshot and output must be new')
platforms=list(dict.fromkeys(a.platform))
CORE={'iphonesimulator':a.simulator_core,'iphoneos':a.device_core}
if any(CORE[x] is None or not (CORE[x]/'receipt.json').is_file() for x in platforms):p.error('A verified core directory is required for each selected platform')
OUT.mkdir(parents=True)
appName='FGplay 2.app' if a.bundle_identifier.endswith('.ios') else 'RPGMR Session Audit.app'
prepare=['python3',str(ROOT/'Scripts/Support/isolated-mri-prototype/app/prepare.py'),'--output',str(STAGE),'--engine-artifacts',str(a.engine_artifacts.resolve()),'--bundle-identifier',a.bundle_identifier,'--build-number',str(a.build_number)]
(OUT/'prepare-command.json').write_text(json.dumps(prepare,indent=2)+'\n')
with (OUT/'prepare.log').open('wb') as log:subprocess.run(prepare,stdout=log,stderr=subprocess.STDOUT,check=True)

EXCLUDED={'.git','__pycache__','.DS_Store','output','.build','build-products'}
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def write(p,x):p.write_text(json.dumps(x,indent=2)+'\n')
def manifest():
 paths=set()
 for name in ('Sources','Resources','MacResources','IOSResources','ThirdParty','Scripts','Licenses','Tests'):
  for base,dirs,files in os.walk(STAGE/name,followlinks=False):
   dirs[:]=[d for d in dirs if d not in EXCLUDED]
   for name in files:
    p=Path(base)/name
    if name not in EXCLUDED and p.is_file() and not p.is_symlink():paths.add(p)
 for name in ('project.yml','project.json','THIRD_PARTY_NOTICES.md','prototype-prepare-receipt.json','FGplay.xcodeproj/project.pbxproj'):
  p=STAGE/name
  if p.is_file():paths.add(p)
 paths.update(p for p in (STAGE/'FGplay.xcodeproj').rglob('*.xcscheme')if not any(s in EXCLUDED for s in p.parts))
 return {str(p):sha(p)for p in sorted(paths)}
def appfiles(app):
 return {str(p.relative_to(app)):sha(p)for p in sorted(app.rglob('*'))if p.is_file() and not p.is_symlink()}
if (OUT/'receipt.json').exists():raise SystemExit('new output required')
before=manifest();write(OUT/'full-inputs-before.json',before)
lib=ctypes.CDLL(None,use_errno=True);clone=lib.clonefile;clone.argtypes=[ctypes.c_char_p,ctypes.c_char_p,ctypes.c_int];clone.restype=ctypes.c_int
frozen=OUT/'frozen-inputs';clones=0;fallback=0
for name,digest in before.items():
 p=Path(name);dest=frozen/p.relative_to(STAGE);dest.parent.mkdir(parents=True,exist_ok=True)
 if clone(os.fsencode(p),os.fsencode(dest),0):shutil.copy2(p,dest);fallback+=1
 else:clones+=1
 if sha(dest)!=digest:raise ValueError('frozen SHA mismatch:'+name)
rootCommit=subprocess.check_output(['git','-C',str(ROOT),'rev-parse','HEAD'],text=True).strip();mobileCommit=subprocess.check_output(['git','-C',str(ROOT/'ThirdParty/mkxp-z-apple-mobile'),'rev-parse','HEAD'],text=True).strip();assert sha(ROOT/'Scripts/Support/isolated-mri-prototype/build-bindings.py')==sha(STAGE/'Scripts/Support/isolated-mri-prototype/build-bindings.py'),'root builder differs from frozen stage copy'
receipt={'buildOrder':'app including final host -> bindings, on each SDK; no app rebuild after binding link','status':'building','snapshot':str(STAGE),'rootCommit':rootCommit,'mobileEngineCommit':mobileCommit,'frozenInputCount':len(before),'APFSClones':clones,'copyFallbacks':fallback,'scope':'Host + ABI3 bindings + unsigned app build (Release for devices, Debug for the simulator), then verified packaging. No signing, installation, execution or device changes.','builderSHA256':sha(ROOT/'Scripts/Support/isolated-mri-prototype/build-bindings.py'),'builderRootAndSnapshotByteIdentical':True,'gitMetadataNote':'Snapshot submodule .git pointer relative to absent root Git metadata. V41-compatible root builder reads root engine commit; source snapshot untouched.','fullInputScope':['Sources','Resources','MacResources','IOSResources','ThirdParty','Scripts','Licenses','Tests (extra)','project.yml','project.json (extra)','THIRD_PARTY_NOTICES.md (extra)','project.pbxproj','all xcschemes','prototype-prepare-receipt.json'],'excluded':sorted(EXCLUDED),'platforms':{},'commands':[]};write(OUT/'receipt.json',receipt)
print('FROZEN',len(before),'APFS',clones,'fallback',fallback,flush=True)
def run(cmd,log):
 entry={'command':cmd,'cwd':str(STAGE),'log':str(log),'startUTC':datetime.datetime.now(datetime.timezone.utc).isoformat()};receipt['commands'].append(entry);write(OUT/'receipt.json',receipt);start=time.monotonic()
 with log.open('wb')as f:p=subprocess.run(cmd,cwd=STAGE,stdout=f,stderr=subprocess.STDOUT,timeout=2400)
 entry.update(exitCode=p.returncode,elapsedSeconds=round(time.monotonic()-start,3),logSHA256=sha(log),finishUTC=datetime.datetime.now(datetime.timezone.utc).isoformat());write(OUT/'receipt.json',receipt);print(log.name,'exit',p.returncode,flush=True)
 if p.returncode:raise RuntimeError('command failed:'+log.name)
 # An object built for a newer iOS than the app's minimum only warns here,
 # then fails to load on that older system: engine artifacts and cores must
 # come from a build with the same minimum.
 if b'was built for newer' in log.read_bytes():raise RuntimeError('native inputs target a newer iOS than the app:'+log.name)
# The device app is what players receive: Release, so neither the DEBUG
# automation hooks nor the debug dylib are in it, stripped, and with its symbols
# kept apart (OUT/symbols) to read crash reports. The simulator app stays Debug,
# because the tests drive it through those hooks, but optimized the same.
# RPGMR_RELEASE_SIMULATOR=1 builds the simulator app like a delivery, to try it by hand.
RELEASE_SIMULATOR=os.environ.get('RPGMR_RELEASE_SIMULATOR')=='1'
CONFIGURATION={'iphoneos':'Release','iphonesimulator':'Release' if RELEASE_SIMULATOR else 'Debug'}
SETTINGS={
 'iphoneos':['DEBUG_INFORMATION_FORMAT=dwarf-with-dsym','DEPLOYMENT_POSTPROCESSING=YES','STRIP_INSTALLED_PRODUCT=YES','COPY_PHASE_STRIP=NO','SWIFT_COMPILATION_MODE=wholemodule'],
 'iphonesimulator':[] if os.environ.get('RPGMR_UNOPTIMIZED_SWIFT')=='1' else ['SWIFT_OPTIMIZATION_LEVEL=-O','SWIFT_COMPILATION_MODE=wholemodule','ENABLE_DEBUG_DYLIB=NO','ENABLE_TESTABILITY=NO']}
def keep_symbols(platform,products,images):
 """dSYM bundles of everything in the app, next to it but never inside."""
 folder=OUT/'symbols'/platform;folder.mkdir(parents=True)
 for dsym in sorted(products.glob('*.dSYM')):shutil.copytree(dsym,folder/dsym.name)
 for v in ('18','19','31'):
  name='RPGMRRuby'+v;subprocess.run(['xcrun','dsymutil',str(images/(name+'.framework')/name),'-o',str(folder/(name+'.framework.dSYM'))],check=True,stderr=subprocess.DEVNULL)
 return folder
try:
 for platform in platforms:
  objects=STAGE/('CleanHostObjects'if platform=='iphonesimulator'else'CleanDeviceHostObjects');products=STAGE/'HostProducts';data=STAGE/('CleanAppDerivedData'if platform=='iphonesimulator'else'CleanDeviceAppDerivedData')
  cmd=['xcodebuild','-project','FGplay.xcodeproj','-scheme','RPGMakerRunnerIOS','-configuration',CONFIGURATION[platform],'-sdk',platform,'-destination','generic/platform='+('iOS Simulator'if platform=='iphonesimulator'else'iOS'),'-derivedDataPath',str(data),'ARCHS=arm64','CODE_SIGNING_ALLOWED=NO','SYMROOT='+str(products),'OBJROOT='+str(objects),'-disableAutomaticPackageResolution','-skipPackageUpdates',*SETTINGS[platform],'build'];run(cmd,OUT/(platform+'-app-build.log'))
  host=products/(CONFIGURATION[platform]+'-'+platform)/'RPGMRNativeHost.framework/RPGMRNativeHost';hostSHA=sha(host);core=CORE[platform].resolve();cmd=['python3',str(ROOT/'Scripts/Support/isolated-mri-prototype/build-bindings.py'),'--snapshot',str(STAGE),'--platform',platform]
  for v in ('18','19','31'):cmd+=['--mri'+v+'-build',str(core)]
  run(cmd,OUT/(platform+'-bindings-build.log'))
  directory=STAGE/('SessionFrameworks'if platform=='iphonesimulator'else'DeviceSessionFrameworks');bp=directory/'receipt.json';br=json.loads(bp.read_text());assert br['status']=='built' and br['bindingABI']==3 and br['inputsUnchanged'];hostInputs=[(k,v)for k,v in br['inputSHA256'].items()if k.endswith('/RPGMRNativeHost.framework/RPGMRNativeHost')];assert len(hostInputs)==1 and hostInputs[0][1]==hostSHA
  assert sha(host)==hostSHA,'host changed after binding link'
  app=(products/(CONFIGURATION[platform]+'-'+platform)/appName).resolve();files=appfiles(app);write(OUT/(platform+'-app-files.json'),files)
  embedded=app/'Frameworks/RPGMRNativeHost.framework/RPGMRNativeHost';assert sha(embedded)==hostSHA,'embedded host differs from binding input'
  symbols=str(keep_symbols(platform,app.parent,directory))if platform=='iphoneos'else None
  receipt['platforms'][platform]={'app':str(app),'configuration':CONFIGURATION[platform],'symbols':symbols,'appFiles':files,'appFilesManifest':str(OUT/(platform+'-app-files.json')),'bindingReceipt':str(bp.resolve()),'bindingReceiptSHA256':sha(bp),'bindingABI':3,'bindingFingerprint':br['fingerprint'],'hostSHA256':hostSHA,'hostMatchesBindingInput':True,'embeddedHostMatches':True,'frameworkSHA256':{v:br['results'][v]['sha256']for v in ('18','19','31')},'appBuildReusedFromFirstAttempt':False,'appRuntimeComplete':False,'finalized':False,'signed':False,'installed':False,'executed':False};write(OUT/'receipt.json',receipt)
 after=manifest();write(OUT/'full-inputs-after.json',after);receipt['inputsUnchanged']=before==after
 if before!=after:raise RuntimeError('snapshot full-source inputs changed')
 receipt['status']='built';receipt['finishedUTC']=datetime.datetime.now(datetime.timezone.utc).isoformat();write(OUT/'receipt.json',receipt)
 sidecar={'schemaVersion':1,'status':'built','inputsUnchanged':True,'snapshot':str(STAGE),'rootCommit':rootCommit,'mobileEngineCommit':mobileCommit,'inputSHA256':before,'platforms':{p:{k:x[k]for k in ('app','appFiles','bindingReceipt','bindingReceiptSHA256','hostSHA256')}for p,x in receipt['platforms'].items()},'experimentalOnly':True,'finalized':False,'installed':False,'executed':False};write(OUT/'finalizer-inputs.json',sidecar);print('BUILT all platforms, finalizer-inputs ready',flush=True)
except Exception as exc:
 receipt['status']='failed';receipt['error']=repr(exc);after=manifest();write(OUT/'full-inputs-after-failure.json',after);receipt['inputsUnchanged']=before==after;write(OUT/'receipt.json',receipt);print('FAIL',repr(exc),flush=True);raise

for platform in platforms:
 cmd=['python3',str(ROOT/'Scripts/Support/isolated-mri-prototype/app/finalize.py'),'--snapshot',str(STAGE),'--platform',platform,'--build-receipt',str(OUT/'finalizer-inputs.json'),'--output',str(OUT/'packaged'/platform),'--bundle-identifier',a.bundle_identifier]
 with (OUT/(platform+'-package.log')).open('wb')as log:subprocess.run(cmd,stdout=log,stderr=subprocess.STDOUT,check=True)
print('PACKAGED',OUT/'packaged')

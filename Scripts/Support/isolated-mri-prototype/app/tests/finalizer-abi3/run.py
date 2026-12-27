#!/usr/bin/env python3
"""Static finalizer ABI3 tests; synthetic Mach-O headers, no native execution."""
import argparse,hashlib,importlib.util,json,shutil,sys,traceback
from pathlib import Path
from unittest.mock import patch
from fixtures import Fixture,sha,files,fingerprint,macho,write,write_json,VERSIONS
ROOT=Path(__file__).resolve().parents[6]
SOURCE=ROOT/'Scripts/Support/isolated-mri-prototype/app/finalize.py'

def check(condition,message):
 if not condition:raise AssertionError(message)
def snapshot(f):return {'tree':files(f.snapshot),'receipt':sha(f.build_path),'symlinks':{str(p.relative_to(f.snapshot)):str(p.readlink())for p in f.snapshot.rglob('*')if p.is_symlink()}}
def positive(mod,f,preflight_only=False):
 before=snapshot(f);check(set(f.inputs)=={str(p)for p in f.expected_input_paths},'independent full fixture source keys');check(mod.snapshot_files(f.snapshot)==f.inputs,'complete source scope/exclusions');plan=mod.preflight(f.snapshot,f.platform,f.build_path)
 check(plan['identity']['rootCommit']=='b'*40,'revision identity')
 check(plan['identity']['nativeCapabilities']==['fixture_input'],'experimental capability must be excluded')
 check(plan['identity']['rootSourceFingerprint']==fingerprint(f.inputs),'full source fingerprint')
 if not preflight_only:
  receipt=mod.finalize(f.snapshot,f.platform,f.build_path,f.output);app=f.output/f.app.name
  check(receipt['status']=='packaged-unsigned'and receipt['bindingABI']==3,'ABI3 package state')
  check(all(receipt[k]is False for k in ['codeSigningPerformed','distributionSigningVerified','installed','executed','gameplayVerified','runtimeExecutionVerified']),'static-only claims')
  check(receipt['linkerAdHocSignaturesMayBePresent']is True and 'signed'not in receipt,'precise linker ad-hoc/signing contract')
  check(receipt['bundleFiles']==files(app),'whole output manifest')
  check(receipt['bundleFingerprint']==fingerprint(files(app)),'actual bundle fingerprint')
  check(receipt['identitySHA256']==sha(app/'RPGMRRuntimeBuildIdentity.json'),'identity content hash')
  check(json.loads((f.output/'receipt.json').read_text())==receipt,'published receipt')
  check((app/'Assets/fixture.txt').read_bytes()==b'owned synthetic app data\n','input assets preserved')
  for version in VERSIONS:
   name='RPGMRRuby'+version+'.framework';check(files(app/'Frameworks'/name)==files(f.images/name),'image copied verbatim')
  identities=json.loads((app/'RPGMRRuntimeBuildIdentity.json').read_text())
  check(identities['rootSourceState']=='experimental-private-abi3-'+f.platform+'-unsigned-not-production','unsigned scope')
 check(snapshot(f)==before,'preflight/finalize changed original input')

def reject(mod,f,mutate,message,finalize=False):
 mutate(f);before=snapshot(f)
 try:
  if finalize:mod.finalize(f.snapshot,f.platform,f.build_path,f.output)
  else:mod.preflight(f.snapshot,f.platform,f.build_path)
 except (ValueError,OSError,KeyError,TypeError)as e:
  check(message in str(e),'wrong rejection: '+repr(e))
 else:raise AssertionError('invalid candidate accepted')
 check(snapshot(f)==before,'rejection changed original input')
 check(not f.output.exists(),'rejected output was published')

def modify_binding(f,edit):edit(f.binding);f.save_binding()
def mutate_capability(f):
 f.host_source.write_text(f.host_source.read_text().replace('fixture_input;','unknown_cap;fixture_input;'))
 f.inputs[str(f.host_source)]=sha(f.host_source);f.save_build()
def opposite_image(f):
 name='RPGMRRuby19';p=f.images/(name+'.framework')/name
 data=bytearray(p.read_bytes());data[40:44]=(2 if f.platform=='iphonesimulator'else 7).to_bytes(4,'little');p.write_bytes(data)
 f.binding['results']['19']['sha256']=sha(p)
 for gate in list(f.binding['results']['19']['gates']):f.gate('19',gate,sha256=sha(p))
 f.save_binding()
def opposite_app(f):
 p=f.app/'AuditHost';data=bytearray(p.read_bytes());data[40:44]=(2 if f.platform=='iphonesimulator'else 7).to_bytes(4,'little');p.write_bytes(data);f.update_app_manifest()
def old_images(f):
 for version in VERSIONS:shutil.copytree(f.images/('RPGMRRuby'+version+'.framework'),f.app/'Frameworks'/('RPGMRRuby'+version+'.framework'))
 f.update_app_manifest()
def tamper_host(f,update_sha=False):
 f.host.write_bytes(f.host.read_bytes()+b'tampered')
 f.build['platforms'][f.platform]['appFiles']=files(f.app)
 if update_sha:f.build['platforms'][f.platform]['hostSHA256']=sha(f.host)
 f.save_build()
def gate_remove(f):f.binding['results']['19']['gates'].pop('time');f.save_binding()
def fingerprint_false(f):f.binding['fingerprint']='0'*64;(f.images/'binding-fingerprint.txt').write_text('0'*64+'\n');f.save_binding()
def corrupt_framework_sha(f):f.binding['results']['19']['sha256']='c'*64;f.save_binding()
def debug_opposite(f):
 write(f.app/'AuditHost.debug.dylib',macho('iphoneos'if f.platform=='iphonesimulator'else'iphonesimulator',('inert-debug',)));f.update_app_manifest()
def symlink_image(f):
 source=f.images/'RPGMRRuby19.framework';target=f.base/'external-owned-image.framework';source.rename(target);source.symlink_to(target,target_is_directory=True)
def existing_output(mod,f):
 f.output.mkdir();(f.output/'keep.txt').write_bytes(b'untouched existing output');before=snapshot(f);out=files(f.output)
 try:mod.finalize(f.snapshot,f.platform,f.build_path,f.output)
 except ValueError as e:check('Output must be new'in str(e),'wrong existing-output error')
 else:raise AssertionError('existing output accepted')
 check(files(f.output)==out and snapshot(f)==before,'existing/original output replaced')
 check(not list(f.base.glob('.packaged-staging-*')),'staging created before output rejection')
def fault(mod,f,kind):
 before=snapshot(f);real_copy=mod.shutil.copytree;real_write=Path.write_text;top=[0]
 def copy(src,dst,*args,**kwargs):
  source=Path(src)
  if source==f.app or source.parent==f.images:
   top[0]+=1
   if kind=='copy-second'and top[0]==2:
    Path(dst).mkdir(parents=True);(Path(dst)/'partial-copy.txt').write_bytes(b'partial owned staging');raise OSError('injected second-copy failure')
  result=real_copy(src,dst,*args,**kwargs)
  if source==f.app and kind=='mutate-binding':f.binding_path.write_text(f.binding_path.read_text()+'\n')
  if source==f.app and kind=='add-source-during-copy':write(f.snapshot/'Sources/late.swift',b'external test actor adds source')
  return result
 def writing(path,text,*args,**kwargs):
  target=(kind=='write-identity'and path.name=='RPGMRRuntimeBuildIdentity.json')or(kind=='write-receipt'and path.name=='receipt.json'and path.parent.name.startswith('.packaged-staging-'))
  if target:real_write(path,'partial owned staging');raise OSError('injected write failure')
  return real_write(path,text,*args,**kwargs)
 with patch.object(mod.shutil,'copytree',copy),patch.object(Path,'write_text',writing):
  try:mod.finalize(f.snapshot,f.platform,f.build_path,f.output)
  except (OSError,ValueError)as e:
   expected='Changed input'if kind=='mutate-binding'else'Source files added or removed'if kind=='add-source-during-copy'else'injected'
   check(expected in str(e),'wrong injected failure: '+str(e))
  else:raise AssertionError('fault injection published success')
 after=snapshot(f)
 if kind in ['mutate-binding','add-source-during-copy']:
  # These two intentional external writes are the test actor, not finalizer.
  expected=before['tree'].copy()
  relative=str(f.binding_path.relative_to(f.snapshot))if kind=='mutate-binding'else'Sources/late.swift'
  expected[relative]=after['tree'][relative]
  check(after['tree']==expected and after['receipt']==before['receipt']and after['symlinks']==before['symlinks'],'finalizer changed additional input beyond external test actor')
 else:check(after==before,'fault changed original app/inputs')
 check(not f.output.exists(),'partial output published')
 stages=list(f.base.glob('.packaged-staging-*'));check(len(stages)==1,'missing diagnostic stage')
 failure=json.loads((stages[0]/'failure.json').read_text());check(failure['status']=='failed'and failure['published']is False,'diagnostic failure missing')
 check(failure.get('status')!='packaged-unsigned','failure marked success')
 # write-receipt deliberately leaves malformed partial receipt, never successful JSON.
 if (stages[0]/'receipt.json').exists():check((stages[0]/'receipt.json').read_text()=='partial owned staging','partial receipt falsely marked success')
 return {'stage':str(stages[0]),'stageFiles':files(stages[0]),'fault':kind}

def publication_race(mod,f):
 before=snapshot(f);real=mod.publish_exclusive
 def competing(stage,output):output.mkdir();return real(stage,output)
 with patch.object(mod,'publish_exclusive',competing):
  try:mod.finalize(f.snapshot,f.platform,f.build_path,f.output)
  except OSError as e:check(e.errno==17,'exclusive Darwin publication must reject EEXIST')
  else:raise AssertionError('empty competing output replaced')
 check(f.output.is_dir()and not list(f.output.iterdir()),'competing output changed')
 check(snapshot(f)==before,'race mutated original app/source')
 stages=list(f.base.glob('.packaged-staging-*'));check(len(stages)==1,'race failed stage missing');check(json.loads((stages[0]/'failure.json').read_text())['published']is False,'race failure marked published')
 return {'stage':str(stages[0]),'competingOutputEmpty':True}

def main():
 ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);a=ap.parse_args();out=a.output.resolve()
 if out.exists():ap.error('Unique output required')
 out.mkdir(parents=True);inputs=[SOURCE,Path(__file__).resolve(),Path(__file__).with_name('fixtures.py')];pins={str(p):sha(p)for p in inputs};frozen=out/'frozen';frozen.mkdir()
 for p in inputs:shutil.copy2(p,frozen/p.name)
 spec=importlib.util.spec_from_file_location('real_finalizer_abi3',frozen/'finalize.py');mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
 tests=[]
 for platform in ['iphonesimulator','iphoneos']:
  tests += [('preflight-'+platform,platform,lambda f:positive(mod,f,True)),('finalize-'+platform,platform,lambda f:positive(mod,f))]
 variants=[
 ('ABI2',lambda f:modify_binding(f,lambda b:b.update(bindingABI=2)),'ABI3 bindings'),
 ('bad-input-SHA',lambda f:(f.inputs.__setitem__(str(f.host_source),'bad'),f.save_build()),'Invalid input hash'),
 ('bad-image-SHA',corrupt_framework_sha,'MRI executable changed'),
 ('flags-commit-mismatch',lambda f:modify_binding(f,lambda b:b['results']['18']['compileFlags'].__setitem__(0,'-DRPGMR_NATIVE_ENGINE_COMMIT="'+'c'*40+'"')),'Engine revision'),
 ('flags-fingerprint-mismatch',lambda f:modify_binding(f,lambda b:b['results']['18']['compileFlags'].__setitem__(1,'-DRPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT="'+'c'*64+'"')),'Compiled fingerprint mismatch'),
 ('fingerprint-map-false',fingerprint_false,'fingerprint does not describe'),
 ('unknown-capability',mutate_capability,'Unexpected native capabilities'),
 ('opposite-MachO-image',opposite_image,'Wrong Mach-O platform'),
 ('opposite-MachO-app',opposite_app,'Wrong Mach-O platform'),
 ('missing-gate',gate_remove,'Missing or unknown private-runtime gates'),
 ('failing-gate',lambda f:f.gate('18','stdio',**{'pass':False}),'Gate did not pass'),
 ('gate-wrong-executable',lambda f:f.gate('18','time',sha256='f'*64),'Gate did not pass'),
 ('embedded-host-mismatch',lambda f:tamper_host(f),'Embedded host differs'),
 ('linked-host-mismatch',lambda f:tamper_host(f,True),'Bindings linked against a different host'),
 ('source-added',lambda f:write(f.snapshot/'Sources/added.swift',b'new owned source'),'Snapshot source manifest differs'),
 ('debug-wrong-platform',debug_opposite,'Wrong Mach-O platform'),
 ('symlink-root-framework',symlink_image,'Missing or symlinked bundle directory'),
 ('source-changed',lambda f:f.host_source.write_text('changed input source'),'Changed input'),
 ('app-added-file',lambda f:write(f.app/'unexpected.txt',b'new file'),'Input app differs'),
 ('app-changed-file',lambda f:write(f.app/'Assets/fixture.txt',b'changed file'),'Input app differs'),
 ('wrong-bundle-id',lambda f:(f.info.update(CFBundleIdentifier='com.foreign.app'),f.save_info()),'differs from requested delivery identity'),
 ('old-identity-existing',lambda f:(write_json(f.app/'RPGMRRuntimeBuildIdentity.json',{'schemaVersion':1}),f.update_app_manifest()),'already finalized'),
 ('three-frameworks-already',old_images,'already contains MRI images'),
 ('build-inputs-changed-flag',lambda f:(f.build.update(inputsUnchanged=False),f.save_build()),'Build inputs changed'),
 ('binding-inputs-changed-flag',lambda f:modify_binding(f,lambda b:b.update(inputsUnchanged=False)),'Binding platform or inputs mismatch'),
 ]
 for name,mutate,message in variants:tests.append((name,'iphonesimulator',lambda f,m=mutate,s=message:reject(mod,f,m,s)))
 # Device images have the same gates as the simulator; the OpenSSL CPUID gate is gone.
 tests.append(('device-extra-cpuid-gate','iphoneos',lambda f:reject(mod,f,lambda q:modify_binding(q,lambda b:b['results']['31']['gates'].update({'openssl-cpuid':'0'*64})),'Missing or unknown private-runtime gates')))
 # A delivery with a DEBUG automation hook is refused; the simulator app keeps them.
 def hook(f):write(f.app/f.info['CFBundleExecutable'],macho(f.platform,('RPGMR_IOS_AUTOMATION_SEQUENCE',),2));f.update_app_manifest()
 tests.append(('device-test-hook','iphoneos',lambda f:reject(mod,f,hook,'Test hook in a delivery')))
 tests.append(('existing-output-preserved','iphonesimulator',lambda f:existing_output(mod,f)))
 for kind in ['copy-second','write-identity','write-receipt','mutate-binding','add-source-during-copy']:tests.append((kind,'iphonesimulator',lambda f,k=kind:fault(mod,f,k)))
 tests.append(('empty-target-publication-race','iphonesimulator',lambda f:publication_race(mod,f)))
 records=[];failure=None
 for name,platform,test in tests:
  work=out/name;work.mkdir();f=Fixture(work,platform);record={'case':name,'platform':platform,'fixtureSnapshot':str(f.snapshot),'expectedNegative':name not in [x for x in ['preflight-iphonesimulator','preflight-iphoneos','finalize-iphonesimulator','finalize-iphoneos']]}
  try:extra=test(f);record.update({'pass':True,'extra':extra});(work/'stdout.txt').write_text('PASS '+name+'\n');(work/'stderr.txt').write_text('')
  except BaseException as e:record.update({'pass':False,'failure':repr(e)});(work/'stdout.txt').write_text('');(work/'stderr.txt').write_text(traceback.format_exc());failure=name+': '+repr(e)
  records.append(record);print(name,record['pass'],flush=True)
  if failure:break
 unchanged={p:{'before':h,'after':sha(Path(p)),'unchanged':h==sha(Path(p))}for p,h in pins.items()};passed=not failure and len(records)==len(tests)and all(v['unchanged']for v in unchanged.values())
 (out/'receipt.json').write_text(json.dumps({'status':'pass'if passed else'fail','failure':failure,'records':records,'inputs':unchanged,'expectedCaseCount':len(tests),'scope':__doc__,'limits':['Real finalizer imported from frozen source, no native images executed','Synthetic thin arm64 headers LC_BUILD_VERSION plus inert metadata; not linked binaries','Fixture receipts/hashes/fingerprints real for fixture files; no real build claim','Fault injections patch only copytree/write_text test seam, originals checked byte-identical after call','No app/game/privateMRI/network/device/simulator execution']},indent=2)+'\n');print(out/'receipt.json');return 0 if passed else 1
if __name__=='__main__':raise SystemExit(main())

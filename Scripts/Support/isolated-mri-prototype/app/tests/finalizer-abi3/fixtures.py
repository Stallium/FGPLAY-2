"""Synthetic static ABI3 tree. Mach-O headers have no executable code/segments."""
import hashlib,json,plistlib,struct
from pathlib import Path
VERSIONS=('18','19','31')
GATES={'environment','stdio','signal-mask','signal-domain','time','dynamic-loader'}
CAP='fixture_input;ios_isolated_ruby_sessions_v1'
COMMIT='a'*40

def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def fingerprint(mapping):return hashlib.sha256(json.dumps(mapping,sort_keys=True).encode()).hexdigest()
def write_json(path,data):path.parent.mkdir(parents=True,exist_ok=True);path.write_text(json.dumps(data,indent=2)+'\n')
def write(path,data):path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)
def macho(platform,metadata=(),filetype=6):
 # Thin arm64, one LC_BUILD_VERSION, zero tools; suffix is inert data, never loaded.
 header=struct.pack('<8I',0xfeedfacf,0x100000c,0,filetype,1,24,0,0)
 command=struct.pack('<6I',0x32,24,2 if platform=='iphoneos'else 7,15<<16,18<<16,0)
 return header+command+b''.join(s.encode()+b'\0'for s in metadata)
def files(path):return {str(p.relative_to(path)):sha(p)for p in sorted(path.rglob('*'))if p.is_file()}

class Fixture:
 def __init__(self,base,platform='iphonesimulator'):
  self.base=base.resolve();self.snapshot=self.base/'snapshot';self.platform=platform
  self.product=self.snapshot/('HostProducts/'+('Release-'if platform=='iphoneos'else'Debug-')+platform)
  self.app=self.product/'RPGMR Session Audit.app'
  self.images=self.snapshot/('DeviceSessionFrameworks'if platform=='iphoneos'else'SessionFrameworks')
  self.build_path=self.base/'build-receipt.json'
  self.binding_path=self.images/'receipt.json'
  self.host=self.app/'Frameworks/RPGMRNativeHost.framework/RPGMRNativeHost'
  self.linked_host=self.product/'RPGMRNativeHost.framework/RPGMRNativeHost'
  self.host_source=self.snapshot/'ThirdParty/mkxp-z-apple-mobile/src/app_bridge.cpp'
  self.binding_source=self.snapshot/'ThirdParty/mkxp-z-apple-mobile/binding/binding-mri.cpp'
  self.enum_source=self.snapshot/'Sources/PlayerCore/CertifiedXPGameProfile.swift'
  write(self.host_source,('const char *mkxp_getHostCapabilities(void) { return "'+CAP+'"; }\n').encode())
  write(self.binding_source,('static const char rpgmrBindingCapabilities[] = "'+CAP+'";\n').encode())
  write(self.enum_source,b'public enum NativeEngineCapability: String {\n case fixture = "fixture_input"\n}\n')
  self.info={'CFBundleIdentifier':'com.alvarito.fgplay2.sessionaudit','CFBundleExecutable':'AuditHost','CFBundleSupportedPlatforms':[self.apple_platform],'CFBundleShortVersionString':'0.1.0','CFBundleVersion':'42'}
  write(self.app/'Info.plist',plistlib.dumps(self.info));write(self.app/'AuditHost',macho(platform,('audit-host',),2));write(self.app/'Assets/fixture.txt',b'owned synthetic app data\n')
  write(self.host,macho(platform,(CAP,)));write(self.linked_host,self.host.read_bytes());write(self.host.parent/'Info.plist',plistlib.dumps({'CFBundleExecutable':'RPGMRNativeHost'}))
  self.images.mkdir(parents=True,exist_ok=True)
  self.binding_inputs={str(self.binding_source):sha(self.binding_source),str(self.linked_host):sha(self.linked_host)}
  self.binding={'schema':1,'status':'built','bindingABI':3,'platform':platform,'inputsUnchanged':True,'inputSHA256':self.binding_inputs,'fingerprint':fingerprint(self.binding_inputs),'results':{}}
  (self.images/'binding-fingerprint.txt').write_text(self.binding['fingerprint']+'\n')
  for version in VERSIONS:
   name='RPGMRRuby'+version;fw=self.images/(name+'.framework');binary=fw/name
   write(binary,macho(platform,(CAP,self.binding['fingerprint'],COMMIT,version)))
   write(fw/'Info.plist',plistlib.dumps({'CFBundleExecutable':name,'CFBundleIdentifier':'com.alvarito.rpgmr.prototype.ruby'+version,'CFBundleSupportedPlatforms':[self.apple_platform]}))
   gate_names=GATES;gate_records={}
   for gate in sorted(gate_names):
    gp=self.images/(version+'-'+gate+'-link.json');write_json(gp,{'schemaVersion':1,'pass':True,'sha256':sha(binary),'scope':'synthetic static fixture; no linking or runtime claim'});gate_records[gate]=sha(gp)
   self.binding['results'][version]={'sha256':sha(binary),'gates':gate_records,'compileFlags':['-DRPGMR_NATIVE_ENGINE_COMMIT="'+COMMIT+'"','-DRPGMR_NATIVE_BINDING_SOURCE_FINGERPRINT="'+self.binding['fingerprint']+'"']}
  write_json(self.binding_path,self.binding)
  # Explicit fixture keys: independently assembled, not finalizer.snapshot_files().
  extras=['Resources/fixture.txt','MacResources/fixture.txt','IOSResources/fixture.txt','ThirdParty/vendor.txt','Scripts/build.py','Licenses/fixture.txt','Tests/unit.swift','project.yml','project.json','THIRD_PARTY_NOTICES.md','prototype-prepare-receipt.json','FGplay.xcodeproj/project.pbxproj','FGplay.xcodeproj/xcshareddata/xcschemes/Audit.xcscheme']
  for name in extras:write(self.snapshot/name,('synthetic '+name+'\n').encode())
  # Excluded names really exist; they must not be smuggled into the source map.
  for name in ['Tests/__pycache__/ignored.pyc','ThirdParty/.git/config','Scripts/output/ignored.txt']:write(self.snapshot/name,b'excluded fixture data')
  self.expected_input_paths=[self.host_source,self.binding_source,self.enum_source]+[self.snapshot/p for p in extras]
  self.inputs={str(p):sha(p)for p in self.expected_input_paths}
  self.build={'schemaVersion':1,'status':'built','inputsUnchanged':True,'snapshot':str(self.snapshot),'rootCommit':'b'*40,'mobileEngineCommit':COMMIT,'inputSHA256':self.inputs,'platforms':{platform:{'app':str(self.app),'appFiles':files(self.app),'bindingReceipt':str(self.binding_path),'bindingReceiptSHA256':sha(self.binding_path),'hostSHA256':sha(self.host)}}}
  self.save_build()
 @property
 def apple_platform(self):return 'iPhoneOS'if self.platform=='iphoneos'else'iPhoneSimulator'
 @property
 def output(self):return self.base/'packaged'
 def save_build(self):write_json(self.build_path,self.build)
 def save_binding(self):
  write_json(self.binding_path,self.binding);self.build['platforms'][self.platform]['bindingReceiptSHA256']=sha(self.binding_path);self.save_build()
 def update_app_manifest(self):self.build['platforms'][self.platform]['appFiles']=files(self.app);self.save_build()
 def save_info(self):write(self.app/'Info.plist',plistlib.dumps(self.info));self.update_app_manifest()
 def gate(self,version,gate,**change):
  p=self.images/(version+'-'+gate+'-link.json');d=json.loads(p.read_text());d.update(change);write_json(p,d);self.binding['results'][version]['gates'][gate]=sha(p);self.save_binding()

#!/usr/bin/env python3
"""Verify real exported symbols, including a hidden-symbol negative control.

Optional --product inspects an existing packaged app; no app/core build,
installation, simulator or game execution. The only compile is a tiny dylib.
"""
import argparse
import ctypes
import hashlib
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
VERIFY = ROOT / 'Scripts/ios-engine/verify-linked-native-engine.sh'
SYMBOLS = ('mkxp_getFrameTimingSnapshot','mkxp_setFrameDiagnosticsEnabled',
           'mkxp_setRuntimeDiagnosticContext','mkxp_setRuntimeEnvironment',
           'mkxp_updateDisplayTiming','mkxp_getObservedDisplayRate',
           'mkxp_recordRuntimeActivity','mkxp_requestKeyboardVisibility',
           'mkxp_recordRuntimeGCActivity','mkxp_takeRuntimeActivityWithCPU',
           'mkxp_setKeyboardPresented','mkxp_isKeyboardPresented')


def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--product',type=Path);a=ap.parse_args()
    out=a.output.resolve();out.mkdir(parents=True,exist_ok=False)
    before=VERIFY.read_bytes();calls=[];failure=None;proof={}
    def call(argv):
        r=subprocess.run([str(x) for x in argv],capture_output=True,text=True,timeout=30)
        calls.append({'argv':[str(x) for x in argv],'exit':r.returncode,'stdout':r.stdout,'stderr':r.stderr});r.check_returncode();return r.stdout
    try:
        body=before.decode().split('contains_symbol() {',1)[1].split('\n}\n',1)[0]
        source=out/'symbols.c';source.write_text('__attribute__((visibility("default"))) int mkxp_getFrameTimingSnapshot(void){return 21;}\n__attribute__((visibility("hidden"))) int mkxp_debugLogEnabled(void){return 1;}\n')
        dylib=out/'symbols.dylib';call(['xcrun','clang','-dynamiclib','-fvisibility=hidden',source,'-o',dylib])
        all_symbols=call(['xcrun','nm',dylib]);exports=call(['xcrun','nm','-gU',dylib])
        assert '_mkxp_debugLogEnabled' in all_symbols and '_mkxp_debugLogEnabled' not in exports
        assert '_mkxp_getFrameTimingSnapshot' in exports
        image=ctypes.CDLL(str(dylib));getattr(image,'mkxp_getFrameTimingSnapshot')
        try:getattr(image,'mkxp_debugLogEnabled')
        except AttributeError:pass
        else:raise AssertionError('dlsym found hidden negative symbol')
        (out/'mach-files').write_text(str(dylib)+'\n')
        shell=out/'check.sh';shell.write_text('set -eu\nmach_list="$1"\ncontains_symbol() {'+body+'\n}\ncontains_symbol mkxp_getFrameTimingSnapshot\nif contains_symbol mkxp_debugLogEnabled; then exit 9; fi\n')
        call(['/bin/sh',shell,out/'mach-files'])
        proof['localSymbolRejectedByRealVerifierAndDlsym']=True
        assert all(name in before.decode() for name in SYMBOLS),'Verifier missing contract21 symbol'
        assert 'rpgmr_session_set_gc_observer' in (ROOT/'Scripts/Support/isolated-mri-prototype/build-bindings.py').read_text(),'Binding exported-symbol list missing GC observer'
        proof['contract21VerificationCoverage']=True
        if a.product:
            product=a.product.resolve();paths=[product/'FGplay 2']+[p/p.stem for p in (product/'Frameworks').glob('*.framework')]
            exported={str(p):set(re.findall(r'\b_(\w+)\s*$',call(['xcrun','nm','-gU',p]),re.M)) for p in paths if p.is_file()}
            for name in SYMBOLS:assert any(name in names for names in exported.values()),'Missing product export '+name
            for version in (18,19,31):
                name='RPGMRRuby'+str(version);p=product/'Frameworks'/(name+'.framework')/name
                assert 'rpgmr_session_set_gc_observer' in exported.get(str(p),set()),'Missing GC observer export '+name
                assert 'rpgmr_session_set_gc_observer_v2' in exported.get(str(p),set()),'Missing GC CPU observer export '+name
            proof['product']=str(product)
            proof['productBinarySHA256']={str(p):hashlib.sha256(Path(p).read_bytes()).hexdigest() for p in exported}
            proof['allRequiredProductExportsPresent']=True
    except Exception as e:failure=repr(e)
    stable=VERIFY.read_bytes()==before
    receipt={'pass':failure is None and stable,'failure':failure,'proof':proof,'calls':calls,
             'verificationScriptSHA256':hashlib.sha256(before).hexdigest(),'verificationScriptStable':stable,
             'scope':'Tiny native export fixture plus read-only packaged Mach-O inspection; no app execution.'}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    print(json.dumps({'pass':receipt['pass'],'failure':failure,'receipt':str(out/'receipt.json')}))
    return 0 if receipt['pass'] else 1


if __name__=='__main__':raise SystemExit(main())

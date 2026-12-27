#!/usr/bin/env python3
"""Read-only production rbconfig relocation + captured stdlib tests; no app/device/network."""
import argparse, hashlib, json, shutil, subprocess, tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
SOURCE=ROOT/'IOSResources/Ruby/3.1.0/rbconfig.rb'
FIXTURE=ROOT/'Tests/Fixtures/PortableScriptLoader/rbconfig_relocation.rb'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--ruby',required=True);ap.add_argument('--stdlib',required=True,type=Path);ap.add_argument('--output',required=True,type=Path)
    a=ap.parse_args();a.output.mkdir(parents=True,exist_ok=False)
    provenance=json.loads((ROOT/'IOSResources/Ruby/provenance.json').read_text());before=sha(SOURCE)
    originals=[Path('/private/tmp/rpgmr-core54-'+platform+'-20261004-b/ruby31/rbconfig.rb') for platform in ('simulator','device')]
    hashes={str(p):sha(p) for p in originals}
    assert set(hashes.values())=={provenance['sourceSHA256']}
    assert before==provenance['runtimeSHA256']
    results=[]
    with tempfile.TemporaryDirectory(prefix='rpgmr-rbconfig-test-') as td:
        for location in ('First Bundle.app','relocated/nested/Second Bundle.app'):
            resource=Path(td)/location/'Ruby/3.1.0';resource.mkdir(parents=True);shutil.copyfile(SOURCE,resource/'rbconfig.rb')
            for case in ('relocation','truth','expansion','rubygems','timeout'):
                p=subprocess.run([a.ruby,'--disable-gems',str(FIXTURE),str(resource),str(a.stdlib.resolve()),case],capture_output=True,text=True,timeout=15)
                results.append(dict(location=location,case=case,exitCode=p.returncode,stdout=p.stdout,stderr=p.stderr))
                print(p.stdout.strip() or 'FAIL '+case,flush=True)
                if p.returncode:print(p.stderr,flush=True)
    receipt=dict(sourceSHA256=before,originalGeneratedHashes=hashes,sourceUnchanged=sha(SOURCE)==before,provenance=provenance,stdlibSource=str(a.stdlib.resolve()),results=results,passed=sha(SOURCE)==before and all(r['exitCode']==0 for r in results),limits='CLI Ruby3.1.3 only; host extension load paths retained. No final packaged app/runtime validation, no sockets/network, no game execution. Compiler metadata is inherited cross-build data and does not establish simulator compiler flags.')
    (a.output/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    raise SystemExit(0 if receipt['passed'] else 1)
if __name__=='__main__':main()

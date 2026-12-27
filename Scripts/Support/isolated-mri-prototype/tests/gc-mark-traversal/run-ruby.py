#!/usr/bin/env python3
"""Run marking sentinels in existing real MRI18 helper; never build engine/app."""
import argparse, hashlib, json, subprocess
from pathlib import Path
HERE = Path(__file__).resolve().parent
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--host', type=Path, required=True)
    parser.add_argument('--benchmark-fixture', type=Path, required=True)
    parser.add_argument('--core-receipt', action='append', type=Path, required=True)
    parser.add_argument('--simulator', required=True, help='An existing dedicated simulator already coordinated with other work.')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args(); output = args.output.resolve(); output.mkdir(parents=True, exist_ok=False)
    helper = args.host.resolve(); base_fixture = args.benchmark_fixture.resolve(); sentinel = HERE/'ruby-sentinels.rb'
    fixture = output/'fixture.rb'; fixture.write_text(base_fixture.read_text()+'\n'+sentinel.read_text()+'''
module GCFixture
  class << self
    alias original_verify verify
    def verify
      original_verify
      GCMarkSentinels.verify
    end
  end
end
GCFixture.verify
''')
    inputs = {str(helper): sha(helper), str(base_fixture): sha(base_fixture), str(sentinel): sha(sentinel), str(fixture): sha(fixture)}
    metadata = {'timingsExcluded': True, 'simulator': args.simulator, 'cases': []}
    inventory = json.loads(subprocess.check_output(['xcrun','simctl','list','devices','--json']))
    device = next(d for devices in inventory['devices'].values() for d in devices if d['udid']==args.simulator)
    booted_here = device['state']=='Shutdown'; metadata['initialDevice'] = device; metadata['bootedByThisRunner'] = booted_here
    if booted_here: subprocess.run(['xcrun','simctl','boot',args.simulator],check=True)
    subprocess.run(['xcrun','simctl','bootstatus',args.simulator,'-b'],check=True,timeout=60)
    try:
        for index, receipt_path in enumerate(args.core_receipt):
            receipt_path = receipt_path.resolve(); receipt = json.loads(receipt_path.read_text())
            core = Path(receipt['output'])/'ruby18-session-zone.dylib'; inputs[str(core)] = sha(core); inputs[str(receipt_path)] = sha(receipt_path)
            destination = output/('core-%d'%index); destination.mkdir()
            command = ['xcrun','simctl','spawn',args.simulator,str(helper),str(core),str(destination),str(fixture),'empty']
            with (destination/'stdout.log').open('wb') as stdout,(destination/'stderr.log').open('wb') as stderr:
                result = subprocess.run(command,stdout=stdout,stderr=stderr,timeout=120)
            stdout = (destination/'stdout.log').read_text(); private = (destination/'private-out').read_text()
            passed = result.returncode==0 and 'GC_RESULT PASS' in stdout and 'GC_LIFECYCLE PASS' in stdout and 'GC_MARK_REAL PASS' in private and 'GC_MARK_TOMBSTONES PASS' in private
            metadata['cases'].append({'receipt':str(receipt_path),'core':str(core),'argv':command,'exit':result.returncode,'sentinelsAndLifecyclePASS':passed})
            print('REAL_MRI18_MARKING',core,'PASS' if passed else 'FAIL',flush=True)
            if not passed: raise RuntimeError('Real marking sentinels failed: '+str(destination))
        metadata['inputsUnchanged'] = all(sha(Path(path))==digest for path,digest in inputs.items())
        metadata['inputPins'] = inputs
        if not metadata['inputsUnchanged']: raise RuntimeError('Inputs changed during run')
    finally:
        (output/'receipt.json').write_text(json.dumps(metadata,indent=2))
        if booted_here: subprocess.run(['xcrun','simctl','shutdown',args.simulator],check=True)
if __name__=='__main__': main()

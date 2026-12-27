#!/usr/bin/env python3
"""Generate a synthetic Ruby3.1 loose-loader project using captured stdlib/gems, no game Main."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / 'Tests/Fixtures/PortableScriptLoader'
PACK = "require 'zlib';s=File.binread(ARGV[1]);File.binwrite(ARGV[0],Marshal.dump([[0,'Main',Zlib::Deflate.deflate(s)]]));raise unless Zlib::Inflate.inflate(Marshal.load(File.binread(ARGV[0]))[0][2])==s"

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--output',type=Path,required=True)
    ap.add_argument('--libraries',type=Path,required=True,help='Read-only captured root containing stdlib and gems')
    ap.add_argument('--ruby',required=True)
    a=ap.parse_args();out=a.output.resolve();out.mkdir(parents=True,exist_ok=False)
    (out/'Data').mkdir();(out/'Scripts').mkdir()
    for name in ('stdlib','gems'):
        shutil.copytree(a.libraries/name,out/name)
    # Extract only our synthetic constant as data; never evaluate the test source.
    cases=(FIXTURE/'cases.rb').read_text()
    loader=cases.split("LOADER = <<'SOURCE'\n",1)[1].split('\nSOURCE\n',1)[0]+'\n'
    (out/'Scripts/ScriptLoader.rb').write_text(loader)
    shutil.copyfile(FIXTURE/'prerequisites.rb',out/'Scripts/Prerequisites.rb')
    bootstrap="SCRIPTS = ['Prerequisites']\neval(File.read('Scripts/ScriptLoader.rb'))\n"
    (out/'fixture-bootstrap.rb').write_text(bootstrap)
    (out/'Game.exe').write_bytes(b'SYNTHETIC NONEMPTY PACKAGE MARKER; NEVER EXECUTED\n')
    (out/'Game.ini').write_text('[Game]\nLibrary=RGSS104E.dll\nScripts=Data/Scripts.rxdata\nTitle=RPGMR Portable Loader Prerequisites\nRTP1=\nRTP2=\nRTP3=\n')
    for file in (out/'fixture-bootstrap.rb',out/'Scripts/ScriptLoader.rb',out/'Scripts/Prerequisites.rb'):
        subprocess.run([a.ruby,'-c',str(file)],check=True,capture_output=True,timeout=10)
    subprocess.run([a.ruby,'-e',PACK,str(out/'Data/Scripts.rxdata'),str(out/'fixture-bootstrap.rb')],check=True,capture_output=True,timeout=10)
    # Match the loose loader's load path without inventing socket/native APIs.
    loader_path=out/'Scripts/ScriptLoader.rb'
    loader_path.write_text("$:.push('stdlib')\n$:.push('gems')\n"+loader_path.read_text())
    files=[{'path':str(p.relative_to(out)), 'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(out.rglob('*')) if p.is_file()]
    receipt={'project':str(out),'profileRequired':'generic Ruby3.1 / generic_essentials_ruby30; do not use generic_xp_fixture Ruby1.8','files':files,'validation':'syntax + Marshal/Deflate roundtrip; real engine execution pending','userGameScriptsUsed':False,'librarySource':str(a.libraries.resolve())}
    (out/'fixture-receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    print(out)
if __name__=='__main__':main()

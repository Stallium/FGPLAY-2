#!/usr/bin/env python3
"""Generate seven synthetic RGSS1 projects, never replacing an existing directory.

Archives have window definitions before Main, so the real engine postload text
adapter is exercised. No simulated Unicode injection, fake clock or scale ACK.
"""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import zlib

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / 'Tests/Fixtures/RGSSFluency'
PACK = r'''
require 'zlib'
sources = ARGV[1..-1].map { |path| File.binread(path) }
records = sources.each_with_index.map { |source,index| [index,(index==0 ? 'Fixture Windows' : 'Main').b,Zlib::Deflate.deflate(source.b)] }
File.binwrite(ARGV[0],Marshal.dump(records))
roundtrip=Marshal.load(File.binread(ARGV[0]))
raise 'archive roundtrip failed' unless roundtrip.each_with_index.all? { |row,i| Zlib::Inflate.inflate(row[2])==sources[i] }
'''


def png():
    def chunk(kind, data):
        return struct.pack('>I',len(data))+kind+data+struct.pack('>I',zlib.crc32(kind+data)&0xffffffff)
    rows = b''.join(b'\0'+bytes((91,214,154,255))*16 for _ in range(16))
    return b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',16,16,8,6,0,0,0))+chunk(b'IDAT',zlib.compress(rows))+chunk(b'IEND',b'')


def main():
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--ruby',default='ruby');a=ap.parse_args()
    out=a.output.resolve();out.mkdir(parents=True,exist_ok=False)
    entries=[]
    for mode,fps in [(m,f) for m in ('legacy','modern') for f in (40,50,60)]+[('none',40)]:
        name='RPGMRFluency-'+(mode+'-'+str(fps) if mode!='none' else 'cadence-40-50-60')
        dest=out/name;(dest/'Data').mkdir(parents=True);(dest/'Graphics/Pictures').mkdir(parents=True)
        definitions="module RPGMRFluency; MODE = :%s; FPS = %d; end\n"%(mode,fps)
        (dest/'fixture-windows.rb').write_text(definitions+(FIXTURE/'windows.rb').read_text())
        (dest/'fixture-main.rb').write_bytes((FIXTURE/'main.rb').read_bytes())
        for path in (dest/'fixture-windows.rb',dest/'fixture-main.rb'):
            subprocess.run([a.ruby,'-c',str(path)],check=True,timeout=10,capture_output=True)
        subprocess.run([a.ruby,'-e',PACK,str(dest/'Data/Scripts.rxdata'),str(dest/'fixture-windows.rb'),str(dest/'fixture-main.rb')],check=True,timeout=10)
        (dest/'Game.ini').write_text('[Game]\nLibrary=RGSS102E.dll\nScripts=Data/Scripts.rxdata\nTitle='+name+'\nRTP1=\nRTP2=\nRTP3=\n')
        (dest/'Graphics/Pictures/fixture.png').write_bytes(png())
        hashes={str(p.relative_to(dest)):hashlib.sha256(p.read_bytes()).hexdigest() for p in dest.rglob('*') if p.is_file()}
        entries.append({'name':name,'path':str(dest),'mode':mode,'initialFPS':fps,'sha256':hashes})
        print(dest,flush=True)
    receipt={'fixtures':entries,'validation':'Ruby syntax + Marshal/Deflate roundtrip only; not executed by RGSS yet.',
             'nativeExecutionPending':True,'userGameDataUsed':False}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')


if __name__=='__main__':main()

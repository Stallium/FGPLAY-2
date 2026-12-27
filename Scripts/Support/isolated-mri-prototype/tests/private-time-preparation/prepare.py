#!/usr/bin/env python3
"""Generate a small calendar oracle; no Ruby/libc-time VM execution."""
from pathlib import Path
from datetime import datetime, timezone, timedelta
import json, hashlib

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[4] / 'output/bloque2-resume-2026-10-02/private-time-preparation'
SOURCES = Path('/tmp/rpgmr-isolated-mri-v29-private-io-sim-20261003')
DATES = [('epoch0', datetime(1970,1,1,tzinfo=timezone.utc)),
         ('winter2024', datetime(2024,1,15,12,tzinfo=timezone.utc)),
         ('summer2024', datetime(2024,7,15,12,tzinfo=timezone.utc))]
ZONES = [('utc0','UTC0',[0,0,0],['UTC','UTC','UTC']),
         ('fixed3','GMT-3',[10800]*3,['GMT']*3),
         ('dst','EST5EDT,M3.2.0/2,M11.1.0/2',[-18000,-18000,-14400],['EST','EST','EDT']),
         ('deleted-default2',None,[7200]*3,['GMT']*3)]

def main():
    OUT.mkdir(parents=True,exist_ok=True)
    # This preparation may update its own derived fixtures; never read user games.
    rows=[]
    for zone,tz,offsets,names in ZONES:
        for i,(sample,utc) in enumerate(DATES):
            local=utc+timedelta(seconds=offsets[i])
            fields=[local.year,local.month,local.day,local.hour,local.minute,local.second]
            sign='+' if offsets[i]>=0 else '-'; absolute=abs(offsets[i]); hh=absolute//3600; mm=(absolute%3600)//60
            rows.append({'id':zone+'-'+sample,'zone_case':zone,'tz':tz,'epoch':int(utc.timestamp()),
                         'utc_fields':[utc.year,utc.month,utc.day,utc.hour,utc.minute,utc.second],
                         'local_fields':fields,'utc_wday':(utc.weekday()+1)%7,'local_wday':(local.weekday()+1)%7,
                         'offset':offsets[i],'local_zone':names[i],'local_z':sign+'%02d%02d'%(hh,mm),
                         'dst':zone=='dst' and sample=='summer2024'})
    matrix={'status':'prepared-not-executed','oracle':'UTC datetime integer calendar arithmetic + explicit POSIX offsets at dates away from transitions; no host localtime/mktime or MRI oracle',
            'defaultTZRequired':'GMT-2','rows':rows,'pending':['Private time/locale initializer API and builder profile','MRI18 UTC %s measured separately: selected policy private mktime(struct tm), no oracle projected from19/31. UTC %Z/%z observations pending.','Locale charmap contract and NKF presence per accepted extension archive']}
    (OUT/'matrix.json').write_text(json.dumps(matrix,indent=2)+'\n')
    ruby='# Generated calendar literals; ASCII Ruby 1.8 syntax, no VM run.\nmodule RPGMRPrivateTimeData\n  CASES = [\n'
    for row in rows:
        parts=[]
        for k,v in row.items():
            literal='nil' if v is None else 'true' if v is True else 'false' if v is False else json.dumps(v)
            parts.append(json.dumps(k)+' => '+literal)
        ruby+='    { '+', '.join(parts)+' },\n'
    ruby+='  ]\nend\n'
    (OUT/'matrix-data.rb').write_text(ruby)
    sourcepaths=[SOURCES/'ruby18/time.c',SOURCES/'ruby18/config.h',SOURCES/'ruby19/time.c',SOURCES/'ruby19/strftime.c',
                 SOURCES/'ruby19/encoding.c',SOURCES/'ruby31/time.c',SOURCES/'ruby31/strftime.c',SOURCES/'ruby31/localeinit.c',
                 SOURCES/'ruby31/ext/nkf/nkf-utf8/nkf.c']
    receipt={'status':'prepared-not-executed','scope':'Source reading + Python calendar generation only; no native component rerun, Ruby, simulator, app or device',
             'sources':[{ 'path':str(p),'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in sourcepaths],
             'artifacts':{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in [OUT/'matrix.json',OUT/'matrix-data.rb',HERE/'fixture.rb',HERE/'prepare.py']},
             'matrixRows':len(rows),'runtimeAcceptance':False}
    (OUT/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    print(OUT/'receipt.json')

if __name__=='__main__':main()

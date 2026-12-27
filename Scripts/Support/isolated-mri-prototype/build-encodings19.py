#!/usr/bin/env python3
"""Build MRI19's own complete static encoding tables in a new private directory."""
import argparse, concurrent.futures, hashlib, json, re, shutil, subprocess
from pathlib import Path

def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ('ruby-root','output','base-extensions','base-initializer','zone-header'):
        p.add_argument('--'+name,type=Path,required=True)
    p.add_argument('--platform',choices=('iphoneos','iphonesimulator'),required=True)
    a=p.parse_args();src=a.ruby_root.resolve();out=a.output.resolve()
    if out.exists():p.error('Output must be new')
    out.mkdir();work=out/'sources';work.mkdir();logs=out/'logs';logs.mkdir();obj=out/'objects';obj.mkdir()
    inputs={str(f):sha(f) for directory in ('enc','tool','template','include','.ext/include') for f in (src/directory).rglob('*') if f.is_file()}
    for f in (a.base_extensions,a.base_initializer,a.zone_header):inputs[str(f.resolve())]=sha(f)
    receipt={'schema':1,'status':'building','platform':a.platform,'inputs':inputs,'commands':[]}
    def run(cmd,log):
        receipt['commands'].append({'argv':[str(x) for x in cmd],'cwd':str(work),'log':str(log)})
        with log.open('w') as stream:subprocess.run([str(x) for x in cmd],cwd=work,stdout=stream,stderr=subprocess.STDOUT,check=True)
    try:
        for directory in ('enc','tool','template'):shutil.copytree(src/directory,work/directory)
        ruby='/usr/bin/ruby'
        receipt['generatorRuby']=subprocess.check_output([ruby,'--version'],text=True).strip()
        run([ruby,'tool/generic_erb.rb','-c','-o','encdb.h','template/encdb.h.tmpl','enc'],logs/'encdb.log')
        for trans in sorted((work/'enc/trans').glob('*.trans')):
            run([ruby,'tool/transcode-tblgen.rb','-vo',trans.with_suffix('.c'),trans],logs/('generate-'+trans.stem+'.log'))
        run([ruby,'tool/generic_erb.rb','-c','-o','transdb.h','template/transdb.h.tmpl','enc/trans'],logs/'transdb.log')
        makefile=(src/'Makefile').read_text()
        def builtins(key):
            match=re.search(r'^'+key+r'\s*=\s*(.*)$',makefile,re.M)
            if not match:raise ValueError('Missing configured '+key)
            return set(re.findall(r'(\w+)\.\$\(OBJEXT\)',match[1]))
        builtin=builtins('BUILTIN_ENCOBJS')
        builtin_trans=builtins('BUILTIN_TRANSOBJS')
        if builtin!={'ascii','us_ascii','utf_8','unicode'} or builtin_trans!={'newline'}:
            raise ValueError('Unreviewed MRI19 built-in codec configuration')
        encs=[f for f in sorted((work/'enc').glob('*.c')) if f.stem not in builtin|{'encdb'}]
        trans=[f for f in sorted((work/'enc/trans').glob('*.c')) if f.stem not in builtin_trans|{'transdb'}]
        # Follow MRI's metadata -> concrete implementations order. Replicas are
        # lazy until their base has initialized. Built-ins already initialized
        # by core must never run again. All are MRI's
        # own source, not a replacement codec or a test-only UTF16 special case.
        ordered=[work/'enc/encdb.c']+encs+[work/'enc/trans/transdb.c']+trans
        declarations=['void rb_provide(const char *);'];calls=[]
        for f in ordered:
            if f in encs:
                match=re.findall(r'^OnigEncodingDefine\((\w+),',f.read_text(),re.M)
                if not match:match=re.findall(r'^Init_(\w+)\(void\)',f.read_text(),re.M)
                if not match:raise ValueError('Missing encoding initializer: '+str(f))
            else:match=[f.stem]
            # big5.c contains three independent concrete encoding initializers.
            for init in match:
                declarations.append('void Init_'+init+'(void);')
                feature=(f.relative_to(work).parent/(init+'.so')).as_posix()
                calls.append('    ruby_init_ext("'+feature+'", Init_'+init+');')
        calls += ['    rb_provide("enc/trans/'+name+'.so");' for name in sorted(builtin_trans)]
        base=a.base_initializer.read_text();marker='void Init_ext(void)\n{'
        if base.count(marker)!=1:raise ValueError('Unreviewed base initializer shape')
        initializer=work/'session-extinit19.c'
        initializer.write_text('\n'.join(declarations)+'\n'+base.replace(marker,marker+'\n'+'\n'.join(calls)))
        sdk=subprocess.check_output(['xcrun','--sdk',a.platform,'--show-sdk-path'],text=True).strip()
        target='arm64-apple-ios16.0'+('-simulator' if a.platform=='iphonesimulator' else '')
        flags=['xcrun','clang','-target',target,'-isysroot',sdk,'-std=gnu89','-O2','-fno-strict-aliasing','-fwrapv','-Wno-deprecated-non-prototype','-Wno-incompatible-function-pointer-types','-Wno-compound-token-split-by-macro','-DONIG_ENC_REGISTER=rb_enc_register','-include',str(a.zone_header.resolve())]
        flags+=['-I'+str(d) for d in (work,src,src/'include',src/'.ext/include/aarch64-darwin')]
        def compile(f):
            name=f.relative_to(work).as_posix().replace('/','_').replace('.c','.o');dest=obj/name
            run(flags+['-c',str(f),'-o',str(dest)],logs/(name+'.log'));return dest
        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:objects=list(pool.map(compile,ordered+[initializer]))
        archive=out/'libruby19-ext-with-encodings.a';shutil.copy2(a.base_extensions,archive)
        run(['xcrun','ar','d',archive,'extinit.o'],logs/'remove-old-initializer.log')
        run(['xcrun','ar','rcs',archive]+objects,logs/'archive.log')
        receipt.update(status='built',archive=str(archive),archiveSHA256=sha(archive),encodingCount=len(encs),transcoderCount=len(trans),builtinEncodings=sorted(builtin),builtinTranscoders=sorted(builtin_trans),generated={str(f.relative_to(work)):sha(f) for f in ordered+[initializer,work/'encdb.h',work/'transdb.h']})
    except Exception as e:
        receipt.update(status='failed',error=str(e));raise
    finally:
        receipt['inputsUnchanged']=all(sha(Path(path))==digest for path,digest in inputs.items())
        (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    if not receipt['inputsUnchanged']:raise ValueError('Inputs changed')
    print(archive)
if __name__=='__main__':main()

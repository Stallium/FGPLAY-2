#!/usr/bin/env python3
"""Bounded real-source Font default lifetime tests; real host MRI, no engine/app."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import time

ROOT = Path(__file__).resolve().parents[2]
FIX = ROOT / 'Tests/Fixtures/NativeFontDefaults'
OLD = ROOT / 'output/bloque2-resume-2026-10-03/rbdata-root/font-before'
ENGINES = ['mkxp-z-apple-mobile', 'mkxp-z']


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def extract(text, pattern):
    match = re.search(pattern, text, re.M)
    if not match:
        raise ValueError('Missing source span: ' + pattern)
    opening = text.index('{', match.start())
    tokens = re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[{}]')
    depth = 0
    for token in tokens.finditer(text, opening):
        if token.group() == '{':
            depth += 1
        elif token.group() == '}':
            depth -= 1
            if depth == 0:
                return text[match.start():token.end()]
    raise ValueError('Unclosed source span')


def generate(font, binding, util, previous):
    private = extract(font, r'^struct FontPrivate\s*\{') + ';'
    statics = re.search(r'^std::string FontPrivate::defaultName[\s\S]*?^std::vector<std::string> FontPrivate::initialDefaultNames;', font, re.M).group()
    ctor = extract(font, r'^Font::Font\(const std::vector<std::string> \*names,')
    dtor = extract(font, r'^Font::~Font\(\)')
    reset = extract(font, r'^void Font::initDefaults\(')
    publish = extract(font, r'^void Font::initDefaultDynAttribs\(')
    stub = '''
void Font::setName(const std::vector<std::string> &names) { p->name=names.empty()?"":names.front(); }
void Font::setDefaultName(const std::vector<std::string> &names,const SharedFontState &) { FontPrivate::defaultName=names.empty()?"":names.front(); }
'''
    body = '\n'.join([private, statics, ctor, dtor, reset, publish, stub])
    oldreset = extract(previous, r'^void Font::initDefaults\(')
    wrapper = extract(util, r'^template <rb_data_type_t \*rbType> static VALUE classAllocate\(')
    wrapper += '\n' + extract(util, r'^static inline void setPrivateData\(')
    helper = extract(binding, r'^static Color \*createDefaultFontColor\(')
    init = re.search(r'  Color \*defaultColor = createDefaultFontColor\([\s\S]*?  Font::initDefaultDynAttribs\(defaultColor, defaultOutColor\);', binding).group()
    # callback adapter supplies only klass; the exact product block remains untouched.
    init = 'VALUE klass=fontClass;\n' + init
    return {'font.inc': body, 'negative-font.inc': body.replace(reset, oldreset),
            'wrapper.inc': wrapper, 'helper.inc': helper, 'binding-init.inc': init}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--workdir', type=Path, required=True)
    parser.add_argument('--ruby', type=Path, default=Path('/opt/homebrew/opt/ruby/bin/ruby'))
    args = parser.parse_args()
    out = args.workdir.resolve()
    if out.exists():
        raise ValueError('New output required')
    out.mkdir(parents=True)
    sources = [Path(__file__).resolve()] + list(FIX.glob('*'))
    for engine in ENGINES:
        for base in [ROOT, OLD]:
            sources += [base / 'ThirdParty' / engine / rel for rel in
                        ['src/display/font.cpp', 'src/display/font.h', 'binding/font-binding.cpp']]
        sources.append(ROOT / 'ThirdParty' / engine / 'binding/binding-util.h')
    before = {str(p): sha(p) for p in sources}
    frozen = out / 'frozen'
    for p in sources:
        dest = frozen / p.relative_to(ROOT)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(p, dest)
    receipt = {'status': 'running', 'sourcePins': before, 'results': [], 'generatedPins': {},
               'limits': [
                   'FontPrivate, default statics, constructor/destructor, reset/publish, helper and allocation/setPrivateData bodies are extracted unchanged.',
                   'Color value/heap accounting, TTF/SharedFontState/font lookup are explicit dependency stubs; no actual font rendering.',
                   'RAPI340 and RAPI187 branches execute against real MRI3.4, not Ruby1.8 binary ABI validation.',
                   'Bootstrap uses ruby_sysinit, ruby_init, ruby_options(--disable-gems -e nil), ruby_exec_node; GC.count must increase.',
                   'Only the default-color prefix of fontBindingInit is executed, not unrelated names/properties.',
                   'ASan/UBSan instruments fixture and native Color; Homebrew MRI itself is uninstrumented. LeakSanitizer disabled; native Color registry is zero after removable class roots dropped and real GC; frozen-second retains one color through an explicitly preserved Font constant and allows at most that root after cleanup.',
                   'Old-reset negative retains borrowed colors alive and rejects stale default pointer without UAF; current tests actually free old borrowed values before reset.'
               ]}
    def save():
        (out / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    save()
    def run(cmd, log, expected=0, required=None, env=None):
        started=time.monotonic()
        try:
            process=subprocess.run(cmd, capture_output=True, text=True, timeout=15, env=env)
            code=process.returncode; text=process.stdout+process.stderr
        except subprocess.TimeoutExpired as error:
            code='timeout'; text=str(error)
        log.write_text(text)
        okay=code==expected and (required is None or required in text)
        receipt['results'].append({'name': log.stem, 'command': cmd, 'exit': code, 'expectedExit': expected,
                                   'pass': okay, 'seconds':time.monotonic()-started, 'log':str(log)})
        save()
        if not okay:
            raise RuntimeError('Failed '+str(log))
        return text
    try:
        ruby_info=run([str(args.ruby), '-rrbconfig', '-rjson', '-e',
                       'puts JSON.generate(RbConfig::CONFIG.slice("rubyhdrdir","rubyarchhdrdir","libdir","LIBRUBYARG_SHARED","RUBY_PROGRAM_VERSION"))'],out/'ruby-info.log')
        config=json.loads(ruby_info)
        receipt['rubyConfig']=config; receipt['rubyExecutableSHA256']=sha(args.ruby.resolve())
        fixture_copy=frozen / FIX.relative_to(ROOT)
        mri_cases=['rgss1','rgss2','rgss3','wrapper-first','wrapper-second','native-first','native-second',
                   'ivar-first','ivar-second','frozen-first','frozen-second']
        for engine in ENGINES:
            current=frozen / 'ThirdParty' / engine
            old=frozen / OLD.relative_to(ROOT) / 'ThirdParty' / engine
            generated=generate((current/'src/display/font.cpp').read_text(),
                               (current/'binding/font-binding.cpp').read_text(),
                               (current/'binding/binding-util.h').read_text(),(old/'src/display/font.cpp').read_text())
            for mode, flags in [('plain',[]),('asan-ubsan',['-fsanitize=address,undefined'])]:
                dest=out/engine/mode; dest.mkdir(parents=True)
                for name, contents in generated.items():
                    path=dest/name; path.write_text(contents+'\n'); receipt['generatedPins'][str(path)]=sha(path)
                compiler=['xcrun','clang++','-std=c++17','-O1','-g','-Wall','-Wextra','-Wno-deprecated-declarations',
                          '-Wno-missing-field-initializers','-fno-omit-frame-pointer','-I'+str(fixture_copy),'-I'+str(dest)]+flags
                run(compiler+[str(fixture_copy/'reset.cpp'),'-o',str(dest/'reset')],dest/'compile-reset.log')
                env=dict(os.environ, ASAN_OPTIONS='detect_leaks=0:abort_on_error=1', UBSAN_OPTIONS='halt_on_error=1')
                run([str(dest/'reset'),'reset'],dest/'reset.log',required='PASS reset',env=env)
                negative_dir=dest/'negative'; negative_dir.mkdir()
                (negative_dir/'font.inc').write_text(generated['negative-font.inc']+'\n')
                # Include lookup must select old reset, retaining all other current dependencies.
                negcmd=[item if item!='-I'+str(dest) else '-I'+str(negative_dir) for item in compiler]
                run(negcmd+[str(fixture_copy/'reset.cpp'),'-o',str(dest/'negative-reset')],dest/'compile-negative.log')
                run([str(dest/'negative-reset'),'negative'],dest/'negative-reset.log',expected=1,
                    required='FAIL reset must publish temporary colors before next constructor',env=env)
                for rapi in [340,187]:
                    binary=dest/('mri-'+str(rapi))
                    cmd=compiler+['-DRAPI_FULL='+str(rapi),'-I'+config['rubyhdrdir'],'-I'+config['rubyarchhdrdir'],
                                  str(fixture_copy/'mri.cpp'),'-L'+config['libdir'],config['LIBRUBYARG_SHARED'],
                                  '-Wl,-rpath,'+config['libdir'],'-o',str(binary)]
                    run(cmd,dest/('compile-mri-'+str(rapi)+'.log'))
                    for case in mri_cases:
                        run([str(binary),case],dest/('mri-'+str(rapi)+'-'+case+'.log'),required='PASS '+case,env=env)
                receipt.setdefault('binaryPins',{}).update({str(p):sha(p) for p in dest.iterdir() if p.is_file() and p.name in ['reset','negative-reset','mri-340','mri-187']})
        receipt['status']='pass'
    except Exception as error:
        receipt['status']='failed'; receipt['error']=str(error)
    finally:
        receipt['sourcePinsAfter']={str(p):sha(p) for p in sources}
        receipt['inputsUnchanged']=before==receipt['sourcePinsAfter']
        if not receipt['inputsUnchanged']:
            receipt['status']='failed'
        save()
    print(json.dumps({'status':receipt['status'],'checks':len(receipt['results']), 'receipt':str(out/'receipt.json')}))
    return 0 if receipt['status']=='pass' else 1


if __name__=='__main__':
    raise SystemExit(main())

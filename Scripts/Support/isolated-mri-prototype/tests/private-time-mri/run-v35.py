#!/usr/bin/env python3
"""Directed v35 private TIME + preserved STDIO/syscall/select/domain A/B, no app/game/device."""
import argparse, difflib, importlib.util, json, platform, re, shutil, subprocess
from pathlib import Path
HERE = Path(__file__).resolve().parent
STDIO = HERE.parent / 'stdio-mri'
PREP = HERE.parent / 'private-time-preparation'
MATRIX = HERE.parents[4] / 'output/bloque2-resume-2026-10-02/private-time-preparation/matrix-data.rb'
DOMAIN = HERE.parent / 'signal-domain-mri'
PROTOTYPE = HERE.parent.parent
spec = importlib.util.spec_from_file_location('domain_runner', DOMAIN / 'run.py')
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
sha, call = m.sha, m.call
BUILD_PIN = 'f80f57f7d97e9b8be345cbc9b3757bb91e912f685d942b9b02778d37c294554c'
BROKER_PIN = '3b5d4a3439935fd56bd940386a143fd7438445a20adb3098498b56a22374d2d6'
BROKER_HEADER_PIN = '43ee21d670430c023afa8c372c86cf792e7edc56384ebb5a7488adb6750b6774'
LIB_PINS = {'18': 'abcdd728962f3e9aa80a0b286cf99311ee32cc8beee6fa1a571e7fa8dcd81d55',
            '19': '2b44ed98b0385849b2921e3b1ee3ddfe434d509bf7420c210620d4977c831603',
            '31': '128599c53305ad740c40fa183daff46f687c5af4029b70cccd8da11df22fff2d'}

def gatedDomainControl(control):
    """Test-only observations; native disarm is still performed by real MRI cleanup."""
    changes = [
        ('int(*finish)(void);} DomainAPI;', 'int(*finish)(void);unsigned(*pending)(void);int(*complete)(void);} DomainAPI;'),
        ('REQUIRE(domain.initialize&&domain.enter&&domain.leave&&domain.finish);',
         'domain.pending=dlsym(image,"rpgmr_session_signals_pending_workers");domain.complete=dlsym(image,"rpgmr_session_cleanup_complete");\n'
         '    REQUIRE(domain.initialize&&domain.enter&&domain.leave&&domain.finish&&domain.pending&&domain.complete);\n'
         '    unsigned freshPending=domain.pending();int freshComplete=domain.complete();\n'
         '    report_printf("DOMAIN_IMAGE_GATES cycle=%d stage=before-ruby-init pending=%u cleanupComplete=%d\\n",cycle,freshPending,freshComplete);\n'
         '    REQUIRE(!freshPending&&!freshComplete);'),
        ('    int result=api->cleanup(0);',
         '    unsigned beforePending=domain.pending();int beforeComplete=domain.complete();\n'
         '    report_printf("DOMAIN_IMAGE_GATES cycle=%d stage=before-cleanup pending=%u cleanupComplete=%d\\n",cycle,beforePending,beforeComplete);\n'
         '    REQUIRE(!beforeComplete);\n'
         '    int result=api->cleanup(0);\n'
         '    unsigned afterPending=domain.pending();int afterComplete=domain.complete();\n'
         '    report_printf("DOMAIN_IMAGE_GATES cycle=%d stage=after-cleanup pending=%u cleanupComplete=%d result=%d\\n",cycle,afterPending,afterComplete,result);\n'
         '    REQUIRE(!afterPending&&afterComplete==1);'),
        ('    REQUIRE(api->dispose_tls);api->dispose_tls();',
         '    unsigned disposePending=domain.pending();int disposeComplete=domain.complete();\n'
         '    report_printf("DOMAIN_IMAGE_GATES cycle=%d stage=before-dispose pending=%u cleanupComplete=%d\\n",cycle,disposePending,disposeComplete);\n'
         '    REQUIRE(!disposePending&&disposeComplete==1);\n'
         '    REQUIRE(api->dispose_tls);api->dispose_tls();'),
    ]
    for old,new in changes:
        if control.count(old)!=1:raise ValueError('v35 domain seam missing/ambiguous: '+old)
        control=control.replace(old,new)
    return control

def hostSource(original):
    generated = m.transform(original)
    replacements = [
        ('REQUIRE(reporter>=3);REQUIRE(argc==5);', 'REQUIRE(reporter>=3);REQUIRE(argc==4);'),
        ('\n    char *workers=source(argv[4],0);REQUIRE(workers);', ''),
        ('\n        if(!failed&&!evalStep(&api,workers,"workers-loaded"))failed=1;', ''),
        ('\n        if(!failed&&!evalStep(&api,"RPGMRWorkersFixture.run; RPGMRWorkersFixture.live","workers-run"))failed=1;', ''),
        ('const char *steps[]={"fresh","input"', 'const char *steps[]={"fresh","time-only","private-io-extra","input"')]
    for old, new in replacements:
        if generated.count(old) != 1: raise ValueError('Extraction anchor missing/ambiguous: ' + old)
        generated = generated.replace(old, new)
    anchor = 'threadDumpEnabled=0;laterFD=-1;'
    if generated.count(anchor) != 1: raise ValueError('Host limit anchor missing/ambiguous')
    generated = generated.replace(anchor, '''struct rlimit selectLimit;REQUIRE(!getrlimit(RLIMIT_NOFILE,&selectLimit));
    REQUIRE(selectLimit.rlim_cur>128 && F_DUPFD==0);
    report_printf("PRIVATE_IO_SELECT_CONFIG minFD=128 fdLimit=%llu F_DUPFD=%d changeHostLimit=0\\n",(unsigned long long)selectLimit.rlim_cur,F_DUPFD);
    REQUIRE(!setenv("RPGMR_PRIVATE_IO_SELECT_MIN_FD","128",1));
    threadDumpEnabled=0;laterFD=-1;''')
    seams = [
      ('typedef struct StreamBaseline {','#include "host-time-control.h"\ntypedef struct StreamBaseline {'),
      ('return clean;\n}\nstatic int initializeEnvironment', 'return clean&&hostTimeGate(stage);\n}\nstatic int initializeEnvironment'),
      ('#include "domain-control.h"','#include "time-control.h"\n#include "domain-control.h"'),
      ('threadDumpEnabled=0;laterFD=-1;', 'REQUIRE(setlocale(LC_ALL,"C"));setControlledHostTZ("UTC0",0,"before-baseline");\n    threadDumpEnabled=0;laterFD=-1;'),
      ('baselineResource=metrics("host-baseline",0);','REQUIRE(hostTimeGate("before-resource-baseline"));baselineResource=metrics("host-baseline",0);'),
      ('REQUIRE(initializeEnvironment(image));int initResult=stdioInit(descriptors);','setControlledHostTZ("UTC0",0,"before-environment-snapshot");\n        REQUIRE(initializeEnvironment(image));int initResult=stdioInit(descriptors);'),
      ('REQUIRE(initialize(&api,&stackStart));', 'REQUIRE(hostTimeGate("before-time-init"));beginPrivateTime(image,cycle);REQUIRE(hostTimeGate("after-time-init"));\n        setControlledHostTZ("GMT+7",-25200,"after-private-time-init");REQUIRE(hostTimeGate("after-host-TZ-write"));\n        REQUIRE(initialize(&api,&stackStart));'),
    ]
    for old,new in seams:
        if generated.count(old)!=1:raise ValueError('Time seam missing/ambiguous: '+old)
        generated=generated.replace(old,new)
    return generated

def inspect(result, work):
    text = Path(result['stdout']).read_text(errors='replace')
    expected_steps = {'fixture-loaded', 'fresh', 'time-only', 'private-io-extra', 'input', 'output', 'dup', 'fcntl',
                      'reopen-path', 'reopen-existing', 'reopen-io', 'gc', 'close'}
    result['evals'] = re.findall(r'^STDIO_EVAL stage=(\S+) state=(\d+)$', text, re.M)
    result['unloads'] = re.findall(r'^UNLOAD cycle=(\d+) dlclose=0 noLoad=0 rubyImages=0$', text, re.M)
    result['resources'] = re.findall(r'^RESOURCE_GATE cycle=(\d+) clean=(\d+) .+$', text, re.M)
    result['host_gates'] = re.findall(r'^HOST_STDIO_GATE stage=(\S+) clean=(\d+) .+$', text, re.M)
    result['owner_context'] = re.findall(r'^HOST_SIGNAL_CONTEXT_GATE stage=after-domain-owner-restore clean=(\d) .+$', text, re.M)
    result['mask_final'] = re.findall(r'^HOST_MASK_RESULT (PASS|FAIL) mainDiffs=(\d+) peerDiffs=(\d+) workerResult=(\d+) restoredMain=0 restoredPeer=0$', text, re.M)
    result['mask_checkpoints'] = re.findall(r'^HOST_MASK_GATE stage=(\S+) mainClean=(\d) peerClean=(\d) mainDiffs=(\d+) peerDiffs=(\d+) mainChecks=(\d+) peerChecks=(\d+) restoredMain=0 restoredPeer=0$', text, re.M)
    result['kernel_slots'] = re.findall(r'^KERNEL_SLOT_GATE stage=(\S+) clean=(\d) changed=(\d+) slots=(\d+) brokerValid=(\d) restoreGlobalCalls=0$', text, re.M)
    result['domain_begin'] = re.findall(r'^DOMAIN_BEGIN cycle=(\d) token=(\d+) initialize=0 enter=0 beforeRubyInit=1 ownerCurrent=1 leases=1$', text, re.M)
    result['quiescence'] = re.findall(r'^DOMAIN_QUIESCENCE cycle=(\d) nativeThreadsClean=1 ownerOnlyLease=1 leases=1 cleanup=0$', text, re.M)
    result['finish'] = re.findall(r'^DOMAIN_FINISH cycle=(\d) leave=0 finish=0 brokerFinish=0 leases=0 joinedWorkers=1 restoreGlobalCalls=0$', text, re.M)
    result['cleanup'] = re.findall(r'^STDIO_CLEANUP cycle=(\d) result=0 restoreHost=0$', text, re.M)
    result['destroy'] = re.findall(r'^PRIVATE_STDIO_DESTROY cycle=(\d) result=0 afterZoneDispose=1$', text, re.M)
    result['init'] = re.findall(r'^PRIVATE_STDIO_INIT cycle=(\d) result=0 beforeRubyInit=1 fdFresh=1$', text, re.M)
    result['environment_init'] = len(re.findall(r'^PRIVATE_ENV_INIT result=0 callerCopyReleased=1$', text, re.M))
    result['forbidden_restorations_absent'] = not re.search(r'HOST_SIGNALS_RESTORED|HOST_SIGNAL_MASK_FIXTURE_MUTATED|HOST_SCOPE_RESTORED', text)
    result['sessions'] = []
    extra = {'private-time-snapshot-TZ', 'extra-fresh-global', 'extra-fresh-constant', 'extra-logical-stdio', 'extra-syscall-getpid', 'extra-syscall-write',
             'extra-syscall-no-output', 'extra-select-stdin', 'extra-select-high-fd', 'extra-select-pipe-write',
             'extra-select-mixed-stdin', 'extra-select-mixed-high', 'extra-select-pipe-read', 'extra-select-high-closed', 'extra-regular-file-write', 'extra-select-host-config'}
    expected = {'session-in': b'alpha\nbeta\nRAW-TAIL\n', 'session-out': b'WRITE|RAW|ALIAS|DUP|',
                'path-reopen': b'PATH|', 'existing-reopen': b'REPLACED|', 'io-reopen': b'IO|GC|', 'gc-file': b'99',
                'regular-leftover': b'LEFTOVER-BYTE'}
    for session in ['A', 'B']:
        directory = work / session
        p = directory / 'ruby-results'; log = p.read_text(errors='replace') if p.exists() else ''
        checks = re.findall(r'^STDIO_CHECK (\S+) (PASS|FAIL)$', log, re.M)
        matches = {name: (directory / name).exists() and (directory / name).read_bytes() == value for name, value in expected.items()}
        error = (directory / 'session-err').read_bytes() if (directory / 'session-err').exists() else b''
        matches['session-err'] = bool(re.fullmatch(rb'PRIVATE-ERR\|RPGMR_ZONE pending_blocks=[0-9]+ pending_bytes=[0-9]+\n', error))
        result['sessions'].append({'session': session, 'checks': checks, 'file_matches': matches,
                                   'oracles': re.findall(r'^PRIVATE_IO_ORACLE (.+)$', log, re.M),
                                   'pass': len(checks) >= 55 and all(v == 'PASS' for _, v in checks) and extra <= {name for name, _ in checks} and all(matches.values())})
    host_expected = {'host-in': b'HOST_INPUT', 'host-out': b'HOST_OUT_BASE', 'host-err': b'HOST_ERR_BASE',
                     'host-open-during': b'HOST_LATER', 'host-open-live-image': b'LIVE'}
    result['host_files'] = {name: (work/name).exists() and (work/name).read_bytes() == value for name, value in host_expected.items()}
    result['pass'] = bool(result['exit_code'] == 0 and not result['timeout']
        and re.search(r'^STDIO_RESULT PASS .*restoreStdioCalls=0 restoreEnvironmentCalls=0$', text, re.M)
        and result['unloads'] == ['0', '1'] and result['resources'] == [('0', '1'), ('1', '1')]
        and len(result['host_gates']) == 36 and all(v == '1' for _, v in result['host_gates'])
        and result['owner_context'] == ['1', '1'] and result['mask_final'] == [('PASS', '0', '0', '0')]
        and len(result['mask_checkpoints']) == 36 and all(x[1:5] == ('1', '1', '0', '0') for x in result['mask_checkpoints'])
        and len(result['kernel_slots']) == 45 and all(x[1] == '1' and x[2] == '0' and int(x[3]) >= 20 and x[4] == '1' for x in result['kernel_slots'])
        and len(result['domain_begin']) == 2 and [x[0] for x in result['domain_begin']] == ['0', '1'] and len({x[1] for x in result['domain_begin']}) == 2
        and result['quiescence'] == result['finish'] == result['cleanup'] == result['destroy'] == result['init'] == ['0', '1']
        and result['environment_init'] == 2 and result['forbidden_restorations_absent']
        and len(result['evals']) == 26 and {s for s, _ in result['evals']} == expected_steps and all(v == '0' for _, v in result['evals'])
        and all(s['pass'] for s in result['sessions']) and all(result['host_files'].values()))
    result['host_time'] = re.findall(r'^HOST_TIME_GATE stage=(\S+) clean=(\d) expectedTZ=(\S+) offset=(-?\d+) locale=(\S+) codeset=(\S+) restoreHostTimeCalls=0$',text,re.M)
    result['time_init'] = re.findall(r'^PRIVATE_TIME_INIT cycle=(\d) abi=1 result=0 afterEnvironmentAndStdio=1 beforeRuby=1 callerCopiesFreed=1 default=GMT-2 locale=C$',text,re.M)
    result['time_destroy'] = re.findall(r'^PRIVATE_TIME_DESTROY cycle=(\d) result=0 afterRubyAndJoins=1 beforeEnvironmentAndZone=1 priorBuffers=(\d+) finalBuffers=0$',text,re.M)
    result['time_sessions'] = []
    for session in ['A','B']:
        path=work/session/'time-results.tsv';lines=path.read_text(errors='replace').splitlines() if path.exists() else []
        checks=[line for line in lines if line.startswith('TIME_CHECK_PASS\t')]
        failures=[line for line in lines if line.startswith('TIME_CHECK_FAIL\t') or line.startswith('TIME_ASSERTIONS_FAIL\t')]
        summary=[line for line in lines if line.startswith('TIME_ASSERTIONS_PASS\t')]
        expectedCount=206 if work.name=='MRI18' else 267 if work.name=='MRI19' else 269
        nkfUnavailable=[line for line in lines if line.startswith('TIME_OBSERVATION\tNKF-unavailable\t')]
        nkfExplicit=[line for line in checks if line.split('\t')[1]=='NKF-explicit-UTF8']
        legacy=work.name in ['MRI18','MRI19']
        capability={'status':'known-package-gap' if legacy else 'required-tested','required':not legacy,'available':not legacy,'observations':nkfUnavailable,'isPassingNKFGate':not legacy and len(nkfExplicit)==1}
        capabilityExact=(len(nkfUnavailable)==1 and not nkfExplicit) if legacy else (not nkfUnavailable and len(nkfExplicit)==1)
        passed=len(checks)==expectedCount and not failures and len(summary)==1 and capabilityExact
        result['time_sessions'].append({'session':session,'checks':len(checks),'expectedChecks':expectedCount,'failures':failures,'summary':summary,'observations':[line for line in lines if line.startswith('TIME_OBSERVATION\t')],'nkfCapability':capability,'pass':passed})
    result['original_private_io_gates_pass']=result['pass']
    result['pass']=bool(result['pass'] and len(result['host_time'])==47 and all(x[1]=='1' and x[4]=='C' for x in result['host_time']) and result['time_init']==['0','1'] and [x[0] for x in result['time_destroy']]==['0','1'] and all(s['pass'] for s in result['time_sessions']))
    result['image_gates'] = re.findall(r'^DOMAIN_IMAGE_GATES cycle=(\d) stage=(\S+) pending=(\d+) cleanupComplete=(\d)(?: result=(-?\d+))?$', text, re.M)
    expectedStages=['before-ruby-init','before-cleanup','after-cleanup','before-dispose']
    result['explicit_image_gates_pass'] = bool(len(result['image_gates'])==8 and
        [(x[0],x[1]) for x in result['image_gates']]==[(str(c),stage) for c in range(2) for stage in expectedStages] and
        all(x[3]==('0' if x[1] in ['before-ruby-init','before-cleanup'] else '1') and
            (x[2]=='0' if x[1]!='before-cleanup' else True) and
            (x[4]=='0' if x[1]=='after-cleanup' else not x[4]) for x in result['image_gates']))
    result['pass'] = bool(result['pass'] and result['explicit_image_gates_pass'])
    return result

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--build-receipt', type=Path, required=True); ap.add_argument('--output', type=Path, required=True)
    ap.add_argument('--execute-confirmed', action='store_true')
    ap.add_argument('--versions',nargs='+',choices=['18','19','31'],default=['18','19','31'])
    a = ap.parse_args()
    if not a.execute_confirmed: ap.error('Root build SHA and simulator coordination required')
    if a.output.exists(): ap.error('New evidence directory required')
    bp = a.build_receipt.resolve(); b = json.loads(bp.read_text())
    if sha(bp) != BUILD_PIN or b.get('status') != 'built' or b.get('platform') != 'iphonesimulator': ap.error('Exact accepted v35 receipt required')
    if b.get('originalsHashUnchanged') is not True or b.get('prototypeInputsUnchanged') is not True: ap.error('Build originals or inputs changed')
    if any(b.get(k) != 1 for k in ['environmentIsolationABI', 'standardStreamsABI', 'workerSignalMaskABI', 'privateSignalDomainABI','privateTimeLocaleABI']): ap.error('All four private ABI contracts required')
    broker = PROTOTYPE / 'app/session-signal-broker.c'; header = PROTOTYPE / 'app/session-signal-broker.h'
    if sha(broker) != BROKER_PIN or sha(header) != BROKER_HEADER_PIN: ap.error('Accepted broker2 identity mismatch')
    out = a.output.resolve(); out.mkdir(parents=True); frozen = out / 'frozen'; frozen.mkdir()
    sources = [Path(__file__).resolve(), STDIO/'private-io-extra.rb', STDIO/'fixture.rb', STDIO/'host.c', DOMAIN/'run.py',
               DOMAIN/'domain-control.h', DOMAIN/'host-mask.h', STDIO/'run.py', HERE.parent/'mri-fixture-host.c', broker, header, bp, HERE/'time-fixture.rb', PREP/'time-control.h', MATRIX, HERE/'step.rb', HERE/'host-time-control.h']
    before = {str(p): sha(p) for p in sources}
    for p in sources:
        name = 'private-time-fixture.rb' if p == HERE/'time-fixture.rb' else 'base-domain-run.py' if p == DOMAIN/'run.py' else 'base-stdio-run.py' if p == STDIO/'run.py' else 'base-stdio-host.c' if p == STDIO/'host.c' else 'core-build-receipt.json' if p == bp else p.name
        shutil.copy2(p, frozen / name)
    for name, digest in b['inputSHA256'].items():
        p = bp.parent/'inputs'/name
        if sha(p) != digest: ap.error('Frozen input mismatch ' + name)
        before[str(p)] = sha(p)
        target = frozen/'build-inputs'/name; target.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(p, target)
    shutil.copy2(bp.parent/'inputs/session-signal-domain.h', frozen/'session-signal-domain.h')
    for version, expected in LIB_PINS.items():
        record = b['results'][version]; lib = Path(record['dylib'])
        if record['dylibSHA256'] != expected or sha(lib) != expected: ap.error('Library identity mismatch ' + version)
        before[str(lib)] = sha(lib)
        for suffix in ['environment', 'stdio', 'signal-mask', 'signal-domain', 'time']:
            p = bp.parent/('ruby' + version + '-' + suffix + '-link.json')
            link = json.loads(p.read_text())
            if not link.get('pass') or link['sha256'] != expected: ap.error('Link proof mismatch ' + str(p))
            if suffix=='signal-domain':
                expectedNames=set(('sigaction','signal','sigprocmask','pthread_create','pthread_join','pthread_detach','pthread_cancel','pthread_kill','kill','killpg','raise')) | {'rpgmr_session_signals_'+n for n in ('initialize','enter','leave','disarm','finish','pending_workers')}
                if set(link.get('checks',{}))!=expectedNames or not all(x.get('pass') for x in link['checks'].values()):ap.error('PRIVATE11/PUBLIC6 signal-domain gate required')
            before[str(p)] = sha(p); shutil.copy2(p, frozen/p.name)
    domainInput=(bp.parent/'inputs/session-signal-domain.c').read_text()
    if not re.search(r'int rpgmr_session_signals_disarm\(void\)\s*\{.*?pendingWorkers.*?return fail\(EBUSY\).*?state, 3',domainInput,re.S):ap.error('Required in-core pendingWorkers disarm barrier missing')
    for version in a.versions:
        patch=(bp.parent/'inputs'/('ruby'+version+'.patch')).read_text()
        if 'rpgmr_session_cleanup_result' not in patch or 'rpgmr_session_signals_disarm()) return EXIT_FAILURE' not in patch:ap.error('Core cleanup completion/disarm hooks missing '+version)
    if sha(PREP/'time-control.h')!='b545a2c95fb31dfd2dedd8163785782889ccd86540da273111c0b531c5de2cbf':ap.error('Root time-control pin mismatch')
    # Root helper copied; one exact seam, no change to original helper/runtime.
    control=(DOMAIN/'domain-control.h').read_text();anchor='    REQUIRE(api->dispose_tls);api->dispose_tls();'
    if control.count(anchor)!=1:ap.error('Time teardown seam missing/ambiguous')
    modified=control.replace(anchor,'    REQUIRE(hostTimeGate("before-time-destroy"));finishPrivateTime(cycle);REQUIRE(hostTimeGate("after-time-destroy"));\n'+anchor)
    modified=gatedDomainControl(modified)
    (frozen/'domain-control.h').write_text(modified)
    (frozen/'domain-time-seam.diff').write_text(''.join(difflib.unified_diff(control.splitlines(True),modified.splitlines(True),fromfile='original-domain-control.h',tofile='test-only-domain-control.h')))
    original = (STDIO/'host.c').read_text(); generated = hostSource(original)
    (frozen/'generated-host.c').write_text(generated)
    (frozen/'host-transform.diff').write_text(''.join(difflib.unified_diff(original.splitlines(True), generated.splitlines(True), fromfile='stdio-host.c', tofile='private-io-host.c')))
    (frozen/'combined-fixture.rb').write_text((STDIO/'fixture.rb').read_text() + '\n' + (STDIO/'private-io-extra.rb').read_text() + '\n' + MATRIX.read_text() + '\n' + (HERE/'time-fixture.rb').read_text() + '\n' + (HERE/'step.rb').read_text())
    host = out/'private-io-host'
    compilation = call(['xcrun', '--sdk', 'iphonesimulator', 'clang', '-target', platform.machine()+'-apple-ios18.0-simulator', '-O0', '-g', '-Wall', '-Wextra', frozen/'generated-host.c', frozen/'session-signal-broker.c', '-o', host], out/'host-build')
    calls, results, failure, booted = [], [], None, False
    try:
        if compilation['exit_code'] or compilation['timeout']: raise RuntimeError('Host compilation failed')
        devices = json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
        device = next(d for group in devices['devices'].values() for d in group if d['udid'] == m.module.SIMULATOR)
        if device['state'] != 'Shutdown': raise RuntimeError('Owned simulator not Shutdown; refuse takeover')
        boot = call(['xcrun','simctl','boot',m.module.SIMULATOR], out/'simulator-boot'); calls.append(boot); booted = boot['exit_code'] == 0
        if not booted or boot['timeout']: raise RuntimeError('Boot failed')
        ready = call(['xcrun','simctl','bootstatus',m.module.SIMULATOR,'-b'], out/'simulator-ready',60); calls.append(ready)
        if ready['exit_code'] or ready['timeout']: raise RuntimeError('Readiness failed')
        for version in a.versions:
            work = out/('MRI'+version); work.mkdir(); record = b['results'][version]
            raw = call(['xcrun','simctl','spawn',m.module.SIMULATOR,host,record['dylib'],work,frozen/'combined-fixture.rb'], work/'process',30)
            result = inspect(raw, work); result['version'] = version; result['dylibSHA256'] = record['dylibSHA256']; results.append(result)
            print(('PASS' if result['pass'] else 'FAIL') + ' MRI'+version, flush=True)
            if not result['pass']: raise RuntimeError('First failure preserved; no further dialect execution')
    except Exception as error: failure = repr(error)
    finally:
        if booted: calls.append(call(['xcrun','simctl','shutdown',m.module.SIMULATOR],out/'simulator-shutdown'))
    finalDevices=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','-j']))
    finalDevice=next(d for group in finalDevices['devices'].values() for d in group if d['udid']==m.module.SIMULATOR)
    (out/'simulator-final-state.json').write_text(json.dumps(finalDevice,indent=2)+'\n')
    unchanged = {p: {'before': h, 'after': sha(Path(p)), 'unchanged': h == sha(Path(p))} for p,h in before.items()}
    passed = not failure and finalDevice["state"]=="Shutdown" and len(results)==len(a.versions) and all(r['pass'] for r in results) and all(x['unchanged'] for x in unchanged.values()) and all(c['exit_code']==0 and not c['timeout'] for c in calls)
    receipt = {'status': 'pass' if passed else 'fail', 'scope': 'pureMRI v35 A/B directed private IO; no app/game/device',
               'selectedVersions': a.versions, 'failure': failure, 'build_receipt': str(bp), 'build_receipt_sha256': sha(bp), 'broker_sha256': BROKER_PIN,
               'sources': unchanged, 'frozen': {str(p.relative_to(frozen)): sha(p) for p in frozen.rglob('*') if p.is_file()}, 'host_sha256': sha(host),
               'compilation': compilation, 'simulator': m.module.SIMULATOR, 'simulator_calls': calls, 'results': results,
               'limits': ['Broker installed once at disposable host startup; no global ENV/STDIO/disposition/MAIN/peer restore',
                          'Only owner mask/altstack restored after domain leave, existing lifecycle gate',
                          'FD128 tests high ordinary FD within measured soft limit256 and MRI18 fixed fd_set capacity; no limit change or FD>1023 test',
                          'Regular File writes tracked in MRI18; other dialect IO implementation differs',
                          'A/B only per dialect, no mixed app sessions/performance/full FILE creator or syscall support claim',
                          'Host directly observes before cleanup and after cleanup/before disposal, not the instant before internal disarm',
                          'Complete=1 is a separate core receipt; actual cleanup exit status is recorded independently; native thread count remains secondary observation']}
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n'); print(out/'receipt.json'); return 0 if passed else 1

if __name__ == '__main__': raise SystemExit(main())

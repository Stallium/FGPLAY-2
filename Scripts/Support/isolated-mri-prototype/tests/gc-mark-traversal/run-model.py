#!/usr/bin/env python3
"""Extract actual MRI18 marking bodies; compare mark sequence to stock st_foreach."""
import argparse, hashlib, json, re, shutil, subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
NAMES = ['mark_tbl', 'mark_set', 'mark_hash', 'mark_entry', 'mark_key', 'mark_keyvalue']
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def extract(source, name):
    match = re.search(r'static (?:void|int)\s*\n' + name + r'\([^\n]+\)\n', source)
    if not match: raise ValueError('Function missing: ' + name)
    start = source.index('{', match.end()); depth = 0
    for index in range(start, len(source)):
        if source[index] == '{': depth += 1
        elif source[index] == '}':
            depth -= 1
            if not depth: return source[match.start():index+1]
    raise ValueError('Unclosed function: ' + name)
def receipt(path):
    path = path.resolve(); value = json.loads(path.read_text())
    return path, value

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline-receipt', type=Path, required=True)
    parser.add_argument('--candidate-receipt', type=Path, required=True)
    parser.add_argument('--negative-receipt', type=Path, help='Optional known pre-snapshot candidate B; expect one mark_hash mutation divergence.')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args(); output = args.output.resolve(); output.mkdir(parents=True, exist_ok=False)
    baseline_path, baseline = receipt(args.baseline_receipt)
    cached = baseline['cachedPatchedSourceFiles']['18']['gc.c']; original = Path(cached['path'])
    if sha(original) != cached['sha256']: raise ValueError('Original cached source drifted')
    versions = {'A': original}; records = {'A': {'receipt': str(baseline_path), 'receiptSHA256': sha(baseline_path), 'gcPath': str(original), 'gcSHA256': sha(original), 'sourceKind': 'original-cache'}}
    inputs = {str(original): sha(original)}
    for label, selected in [('B', args.negative_receipt), ('C', args.candidate_receipt)]:
        if selected is None: continue
        selected_path, selected_data = receipt(selected)
        source = Path(selected_data['output']) / 'ruby18/gc.c'
        expected = selected_data['sourceFingerprints']['files']['18']['gc.c']['after']
        if sha(source) != expected: raise ValueError('Patched source differs from receipt: ' + label)
        versions[label] = source; inputs[str(source)] = sha(source)
        records[label] = {'receipt': str(selected_path), 'receiptSHA256': sha(selected_path), 'gcPath': str(source), 'gcSHA256': sha(source), 'sourceKind': 'patched-core-receipt'}
    for name in ['st.c', 'st.h', 'defines.h']:
        source = original.parent / name; inputs[str(source)] = sha(source); shutil.copy2(source, output/name)
    config = Path(baseline['output']) / 'ruby18/config.h'; inputs[str(config)] = sha(config); shutil.copy2(config, output/'config.h')
    original_entry = re.search(r'struct st_table_entry\s*{([^}]+)}', (output/'st.c').read_text()).group(1)
    candidate_header = versions['C'].parent/'st.h'; inputs[str(candidate_header)] = sha(candidate_header)
    candidate_entry = re.search(r'struct st_table_entry\s*{([^}]+)}', candidate_header.read_text()).group(1)
    normalize = lambda text: re.sub(r'\s+', '', text)
    if normalize(original_entry) != normalize(candidate_entry): raise ValueError('st_table_entry field layout changed')
    parts = []
    for label, source in versions.items():
        text = source.read_text()
        parts.append('\n'.join('#define ' + name + ' ' + label + '_' + name for name in NAMES))
        if label == 'A': parts.extend(extract(text, name) for name in NAMES[3:])
        parts.extend(extract(text, name) for name in NAMES[:3])
        parts.append('\n'.join('#undef ' + name for name in NAMES))
    suffix = (HERE/'harness-suffix.c.in').read_text().replace('@@LABELS@@', ''.join(versions))
    suffix = suffix.replace('@@VARIANTS@@', ','.join('{' + ','.join(label+'_'+name for name in NAMES[:3]) + '}' for label in versions))
    generated = output/'mark-table-model.c'; generated.write_text((HERE/'harness-prefix.c.in').read_text() + '\n'.join(parts) + '\n' + suffix)
    command = ['clang', '-O2', '-g', '-Wno-deprecated-non-prototype', '-Wno-incompatible-function-pointer-types', '-Wno-implicit-int', str(generated), '-o', str(output/'mark-table-model')]
    compile_result = subprocess.run(command, capture_output=True)
    (output/'compile.stdout').write_bytes(compile_result.stdout); (output/'compile.stderr').write_bytes(compile_result.stderr)
    metadata = {'sources': records, 'inputPins': inputs, 'entryFieldLayoutEqual': True, 'compile': {'argv': command, 'exit': compile_result.returncode}, 'scope': 'C model with gc_mark stub, not Ruby collector execution'}
    if not compile_result.returncode:
        run = subprocess.run([str(output/'mark-table-model')], capture_output=True)
        (output/'model.stdout').write_bytes(run.stdout); (output/'model.stderr').write_bytes(run.stderr)
        metadata['run'] = {'exit': run.returncode}; print(run.stdout.decode().splitlines()[-1])
    metadata['inputsUnchanged'] = all(sha(Path(path)) == digest for path, digest in inputs.items())
    (output/'receipt.json').write_text(json.dumps(metadata, indent=2))
    if compile_result.returncode or metadata.get('run', {}).get('exit') or not metadata['inputsUnchanged']: raise SystemExit(2)
if __name__ == '__main__': main()

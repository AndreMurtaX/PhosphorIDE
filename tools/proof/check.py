"""check.py <phosphor> <folder> -- runs what the AI left in <folder>, outside of the assistant.

It says where to look, and not what is good: `good` in requests.json is for who judges.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

host, out = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
here = os.path.dirname(os.path.abspath(__file__))


def words(data):
    return (data or b'').decode('utf-8', 'replace')


for r in json.load(open(os.path.join(here, 'requests.json'), encoding='utf-8')):
    path = os.path.join(out, r['id'] + '.bas')
    if not os.path.exists(path):
        print(r['id'], 'MISSING')
        continue
    copy = tempfile.mkdtemp(dir=out)
    program = os.path.join(copy, 'program.bas')
    shutil.copy(path, program)
    fence = ['--sandbox', copy, '--no-network']
    said = []
    if 'steps' in r:
        shots = os.path.join(out, r['id'] + '-shots')
        x = subprocess.run([host, 'look', program, '--to', shots, '--do', r['steps'], '--for', '25', *fence],
                           capture_output=True, cwd=copy, timeout=60)
        said.append('code %d %s' % (x.returncode, words(x.stdout + x.stderr)[:400]))
    for given, wants in r.get('runs', []):
        try:
            x = subprocess.run([host, *fence, '--no-clipboard', program], input=given.encode(),
                               capture_output=True, cwd=copy, timeout=15)
            text, code = words(x.stdout + x.stderr), x.returncode
        except subprocess.TimeoutExpired as e:
            text, code = words(e.stdout)[:3000], 'TIME'
        # '!' before what must not be there
        bad = [w for w in wants if bool(re.search(w.lstrip('!'), text)) == w.startswith('!')]
        said.append('%s code %s missing %s' % ('SEE' if bad or code != 0 else 'OK ', code, bad))
        with open(os.path.join(out, r['id'] + '.out'), 'a', encoding='utf-8') as f:
            f.write('--- %r\n%s\n' % (given, text))
    print(r['id'], ' | '.join(said))
    shutil.rmtree(copy)

#!/usr/bin/env python3
"""Run the IBM W0 printer diagnostics and reject reported failures."""
import pathlib
import subprocess
import sys
import tempfile

binary = pathlib.Path(sys.argv[1]).resolve()
deck = pathlib.Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else pathlib.Path(__file__).resolve().parent / 'i7010' / 'diag.bin'
with tempfile.TemporaryDirectory() as directory:
    work = pathlib.Path(directory)
    script = work / 'printer.ini'
    script.write_text(f'''set cpu 80k prot float pri
attach mta0 -r -q -f p7b "{deck}"
attach lp -n -q "{work / 'printer.lst'}"
expect "OPTION?" send "W0\\r"; continue
expect "OPTION?" reset
expect "REQ.SPACE SUPPRESS TAD" send "1\\r"; continue
boot mta0
set ch1 urec=lp
continue
quit
''')
    result = subprocess.run([str(binary), str(script)], input='', capture_output=True, text=True, timeout=60)
    print(result.stdout, end='')
    print(result.stderr, end='', file=sys.stderr)
    assert result.returncode == 0, 'Simulator failed'
    assert 'W001 COMPLETE' in result.stdout, 'W001 did not finish'
    assert 'W002  EOJ' in result.stdout, 'W002 did not finish'
    assert 'FAILED' not in result.stdout, 'Printer diagnostic reported a failure'
    print('PASS: W001 and W002 printer diagnostics')

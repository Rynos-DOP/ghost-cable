"""Alternate execution order. Use separate processes for peak RSS."""
from pathlib import Path
import csv, statistics, subprocess, sys, tempfile, hashlib
def trial(tool, folder):
    for file in ('capture.wav','out.wav','out.mp3'):
        (folder/file).unlink(missing_ok=True)
    rows=subprocess.check_output([tool,folder,'120'],text=True)
    return {row[0]:list(map(float,row[1:])) for row in csv.reader(rows.splitlines())}
def digest(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f,'sha256').hexdigest()
tools=sys.argv[1:]
assert len(tools)==2
runs=[[],[]]
with tempfile.TemporaryDirectory() as d:
    folders=[Path(d)/str(i) for i in range(2)]
    for i,folder in enumerate(folders):
        folder.mkdir()
        trial(tools[i],folder)
    for j in range(10):
        for i in (j%2,1-j%2):
            runs[i].append(trial(tools[i],folders[i]))
    for name in ['capture.wav','out.wav','out.mp3']:
        print(name,*[digest(f/name) for f in folders])
    for phase in ['capture','wav','mp3']:
        for i in range(2):
            rows=[r[phase] for r in runs[i]]
            print(phase,tools[i],'wall, cpu, peak MiB',*[round(statistics.median(c),6) for c in zip(*rows)])

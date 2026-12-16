import hashlib, pathlib, subprocess, sys, tempfile
with tempfile.TemporaryDirectory() as d:
    subprocess.run([sys.argv[1], d, "7200"],check=True)
    f=pathlib.Path(d)/"capture.wav"
    assert f.stat().st_size==44+7200*48000*8
    with f.open('rb') as stream:
        print(hashlib.file_digest(stream,"sha256").hexdigest())

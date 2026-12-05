import urllib.request, tarfile, io, hashlib, base64, json
from pathlib import Path
meta = json.load(urllib.request.urlopen('https://registry.npmjs.org/@supabase/supabase-js/2.120.0', timeout=30))
data = urllib.request.urlopen(meta['dist']['tarball'], timeout=30).read()
assert 'sha512-' + base64.b64encode(hashlib.sha512(data).digest()).decode() == meta['dist']['integrity']
with tarfile.open(fileobj=io.BytesIO(data), mode='r:gz') as archive:
    js = archive.extractfile('package/dist/umd/supabase.js').read()
    license_text = archive.extractfile('package/LICENSE').read()
destination = Path(__file__).resolve().parents[1] / 'public' / 'vendor'
destination.mkdir(exist_ok=True)
(destination / 'supabase.js').write_bytes(js)
(destination / 'supabase.LICENSE').write_bytes(license_text)
print('Supabase 2.120.0 downloaded; npm SHA-512 verified; bytes:', len(js))

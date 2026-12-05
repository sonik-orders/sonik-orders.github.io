"""Vendor the pinned browser PDF generator; verify npm integrity before writing."""
import urllib.request,tarfile,io,hashlib,base64,json
from pathlib import Path
version='4.2.1'
meta=json.load(urllib.request.urlopen('https://registry.npmjs.org/jspdf/'+version,timeout=30))
data=urllib.request.urlopen(meta['dist']['tarball'],timeout=30).read()
expected='sha512-YyAXyvnmjTbR4bHQRLzex3CuINCDlQnBqoSYyjJwTP2x9jDLuKDzy7aKUl0hgx3uhcl7xzg32agn5vlie6HIlQ=='
assert meta['dist']['integrity']==expected
assert 'sha512-'+base64.b64encode(hashlib.sha512(data).digest()).decode()==expected
target=Path(__file__).resolve().parents[1]/'public'/'vendor'
with tarfile.open(fileobj=io.BytesIO(data),mode='r:gz') as archive:
    (target/'jspdf.umd.min.js').write_bytes(archive.extractfile('package/dist/jspdf.umd.min.js').read())
    (target/'jspdf.LICENSE').write_bytes(archive.extractfile('package/LICENSE').read())
print('jsPDF',version,'vendored; SHA-512 verified.')

#!/usr/bin/env python3
"""Fail closed on unreviewed publication files; never scan personal folders."""
import hashlib,io,json,re,zipfile
from pathlib import Path,PurePosixPath

ROOT=Path(__file__).resolve().parents[1]
if not __debug__: raise RuntimeError('Publication checks require Python assertions enabled')
# These patterns identify values, not the presence of a setting name in code.
SECRET=re.compile(rb'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|github_pat_[A-Za-z0-9_]{20,}|ghp_[A-Za-z0-9]{30,}|sk-proj-[A-Za-z0-9_-]{30,}')
PRIVATE_NAMES={'.DS_Store','desktop-boxes.json','quick-folders.json','appearance.json','window-state.json','github-pending.local.json'}
PRIVATE_SUFFIXES={'.key','.pem','.p12','.pfx','.mobileprovision','.log','.db','.sqlite','.sqlite3','.dylib','.dSYM'}

def check_bytes(name,data):
    p=PurePosixPath(name)
    assert not p.is_absolute() and '..' not in p.parts, 'Unsafe publication path'
    assert p.name not in PRIVATE_NAMES and not p.name.startswith('.env'), 'Local data file in publication: '+name
    assert p.suffix not in PRIVATE_SUFFIXES, 'Private/local file type in publication: '+name
    assert not re.search(rb'/Users/[a-zA-Z0-9_.-]+/Library/Containers/|nt_qq_[a-fA-F0-9]{16,}',data), 'Personal container path: '+name
    assert not SECRET.search(data), 'Potential credential in publication: '+name
    assert str(Path.home()).encode() not in data, 'Personal home path in publication: '+name
    assert b'/Documents/\xe6\xa1\x8c\xe9\x9d\xa2\xe6\x96\x87\xe4\xbb\xb6\xe5\xa4\xb9\xe4\xbb\xac/' not in data, 'Personal document path in publication: '+name
    if p.suffix in {'.docx','.xlsx','.pptx'}:
        assert str(p).startswith('Resources/NewFileTemplates/'), 'Only reviewed blank Office templates may be published'
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            for item in z.infolist():
                assert not item.is_dir() or item.file_size==0
                if not item.is_dir(): check_bytes('template/'+item.filename,z.read(item))

def approved(root=ROOT):
    names=json.loads((root/'Scripts/public-source-files.json').read_text())['files']
    assert len(names)==len(set(names))
    for name in names:
        p=PurePosixPath(name)
        assert not p.is_absolute() and '..' not in p.parts
    return set(names)

def source_files(root=ROOT):
    root=root.resolve()
    pins=json.loads((root/'Scripts/public-source-files.json').read_text()).get('resourceSHA256',{})
    result={}
    for name in sorted(approved(root)):
        path=root/('README-GITHUB.md' if name=='README.md' and (root/'README-GITHUB.md').is_file() else name)
        assert not any(p.is_symlink() for p in [path,*path.parents]), 'Linked public source: '+name
        assert path.is_file(), 'Missing public source: '+name
        data=path.read_bytes()
        # The upstream ignored benchmark embeds a contributor's local image path.
        # Keep the vendored build input intact but export only an opt-in fixture.
        if name=='Vendor/Cardinal/fs-icon/src/lib.rs':
            data=re.sub(rb'(?m)^        let dir = "/Users/[^"\n]+/Library/Containers/[^"\n]+";$',
                        b'        let Some(dir) = std::env::var_os("CARDINAL_TEST_IMAGE_DIR") else { return };', data)
        check_bytes(name,data)
        if name in pins: assert hashlib.sha256(data).hexdigest()==pins[name], 'Unreviewed resource replacement: '+name
        result[name]=data
    return result

def source_zip(path,root=ROOT):
    expected=approved(root);actual={}
    with zipfile.ZipFile(path) as z:
        for item in z.infolist():
            if item.is_dir(): continue
            assert item.filename.startswith('WindowNest/'), 'Unexpected archive root'
            name=item.filename[len('WindowNest/'):]
            assert name not in actual and ((item.external_attr>>16)&0o170000)!=0o120000, 'Duplicate or symlink in archive'
            assert name in expected or name=='SOURCE-MANIFEST.json', 'Unreviewed source file: '+name
            actual[name]=z.read(item);check_bytes(name,actual[name])
    manifest=json.loads(actual.pop('SOURCE-MANIFEST.json'))
    assert set(actual)==expected and set(manifest)==expected, 'Source inventory differs'
    assert all(hashlib.sha256(b).hexdigest()==manifest[n] for n,b in actual.items()), 'Source digest mismatch'
    return len(actual)

def app_bundle(app,root=ROOT):
    app=app.resolve();root=root.resolve()
    assert not any(p.is_symlink() for p in app.rglob('*')), 'App bundle contains a linked resource'
    fixed={'Contents/Info.plist','Contents/_CodeSignature/CodeResources','Contents/MacOS/WindowNest','Contents/Helpers/WindowNestCardinal','Contents/Resources/AppIcon.icns','Contents/Resources/install-update.sh','Contents/Resources/Licenses/Cardinal-MIT.txt'}
    expected=set(fixed)
    resources={}
    for name in approved(root):
        if name.startswith('Licenses/'): resources['Contents/Resources/'+name]=root/name
        if name=='Resources/PaperFlick.wav': resources['Contents/'+name]=root/name
        if name.startswith(('Resources/FileTypeIcons/','Resources/NewFileTemplates/')): resources['Contents/'+name]=root/name
    expected.update(resources)
    actual={str(p.relative_to(app)) for p in app.rglob('*') if p.is_file()}
    assert actual==expected, 'Unexpected/missing app resource paths: '+str(sorted(actual.symmetric_difference(expected)))
    for name in sorted(actual):
        p=app/name;assert not any(x.is_symlink() for x in [p,*p.parents]), 'Linked app resource'
        data=p.read_bytes();check_bytes(name.removeprefix('Contents/'),data)
        if name in resources: assert data==resources[name].read_bytes(), 'Resource differs from reviewed source: '+name
    return len(actual)

if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser();parser.add_argument('--source-zip',type=Path);parser.add_argument('--app',type=Path);args=parser.parse_args()
    count=len(source_files())
    if args.source_zip: source_zip(args.source_zip)
    if args.app: app_bundle(args.app)
    print(f'Publication privacy gate passed: {count} explicitly approved source files; no personal directories accessed')

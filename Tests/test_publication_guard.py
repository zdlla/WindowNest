#!/usr/bin/env python3
import importlib.util,json,tempfile,zipfile
from pathlib import Path
spec=importlib.util.spec_from_file_location('guard',Path(__file__).resolve().parents[1]/'Scripts/publication_guard.py')
g=importlib.util.module_from_spec(spec);spec.loader.exec_module(g)
def rejected(action):
    try: action()
    except (AssertionError,KeyError): return
    raise AssertionError('Publication gate did not reject unsafe fixture')
with tempfile.TemporaryDirectory(prefix='WindowNest-PublicationTest-') as d:
    root=Path(d);(root/'Scripts').mkdir();(root/'Sources').mkdir()
    manifest=root/'Scripts/public-source-files.json';main=root/'Sources/Main.swift'
    manifest.write_text(json.dumps({'files':['Sources/Main.swift']}));main.write_text('print("synthetic")')
    manifest.write_text(json.dumps({'files':['Sources/Main.swift'],'resourceSHA256':{'Sources/Main.swift':'0'*64}}));rejected(lambda:g.source_files(root))
    manifest.write_text(json.dumps({'files':['Sources/Main.swift']}))
    (root/'Sources/unreviewed.txt').write_text('must never be read or exported')
    assert set(g.source_files(root))=={'Sources/Main.swift'}
    main.write_text('gh'+'p_'+'A'*40);rejected(lambda:g.source_files(root))
    main.write_text(str(Path.home())+'/synthetic-private-path');rejected(lambda:g.source_files(root))
    main.unlink();main.symlink_to(root/'Sources/unreviewed.txt');rejected(lambda:g.source_files(root));main.unlink()
    (root/'.env.local').write_text('synthetic');manifest.write_text(json.dumps({'files':['.env.local']}));rejected(lambda:g.source_files(root))
    manifest.write_text(json.dumps({'files':['Sources/Main.swift']}));main.write_text('print("synthetic")')
    z=root/'bad.zip'
    with zipfile.ZipFile(z,'w') as archive: archive.writestr('WindowNest/desktop-boxes.json','{}')
    rejected(lambda:g.source_zip(z,root))
print('Passed exact file allowlist, credential/home-path denial, symlink rejection, environment-file denial and unexpected ZIP entry checks')

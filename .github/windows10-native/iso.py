from pathlib import Path
import sys
import pycdlib

assets = Path(sys.argv[1])
iso = pycdlib.PyCdlib()
iso.new(interchange_level=3, joliet=3, vol_ident='PLATFORMQA')
for index, path in enumerate(sorted(assets.rglob('*')), 1):
    relative = path.relative_to(assets)
    joliet = '/' + relative.as_posix()
    directories = [part.upper() for part in relative.parts[:-1]]
    if path.is_dir():
        iso.add_directory(iso_path='/' + '/'.join(directories + [path.name.upper()]), joliet_path=joliet)
    else:
        stub = f'F{index:05d}.DAT;1'
        iso.add_file(str(path), iso_path='/' + '/'.join(directories + [stub]), joliet_path=joliet)
iso.write(sys.argv[2])
iso.close()

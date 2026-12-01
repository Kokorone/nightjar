"""Package an Xcode device build for subsequent signing, without modifying it."""
import argparse
import plistlib
import shutil
import stat
import zipfile
from pathlib import Path


def package(app: Path, output: Path) -> None:
    if app.name != 'Nightjar.app' or not app.is_dir():
        raise ValueError('Expected a built Nightjar.app directory')
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    executable = app / info['CFBundleExecutable']
    if not executable.is_file():
        raise ValueError('Missing app executable; refusing to package a source shell')
    if info.get('CFBundleSupportedPlatforms') != ['iPhoneOS']:
        raise ValueError('The app must be built for iPhoneOS, not the simulator')
    # Arm64 Mach-O (little endian MH_MAGIC_64, CPU_TYPE_ARM64).
    header = executable.read_bytes()[:8]
    if header != bytes.fromhex('cffaedfe0c000001'):
        raise ValueError('Expected a native arm64 Mach-O executable')
    output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(app.rglob('*')):
            if path.is_symlink():
                raise ValueError(f'Unexpected symlink in app: {path}')
            if path.is_file():
                item = zipfile.ZipInfo('Payload/Nightjar.app/' + path.relative_to(app).as_posix())
                item.create_system = 3
                mode = 0o755 if path == executable else 0o644
                item.external_attr = (stat.S_IFREG | mode) << 16
                item.compress_type = zipfile.ZIP_DEFLATED
                with path.open('rb') as source, archive.open(item, 'w') as target:
                    shutil.copyfileobj(source, target)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    package(args.app, args.output)

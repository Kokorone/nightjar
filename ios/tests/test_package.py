import importlib.util
import plistlib
import stat
import tempfile
import unittest
import zipfile
from pathlib import Path

spec = importlib.util.spec_from_file_location('package_ipa', Path(__file__).parents[1] / 'package.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class PackagingTests(unittest.TestCase):
    def make_app(self, root, platform='iPhoneOS'):
        app = root / 'Nightjar.app'
        app.mkdir()
        (app / 'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleExecutable': 'Nightjar', 'CFBundleSupportedPlatforms': [platform],
        }))
        (app / 'Nightjar').write_bytes(bytes.fromhex('cffaedfe0c000001') + b'fixture')
        return app

    def test_payload_and_executable_permission(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            module.package(self.make_app(root), root / 'test.ipa')
            with zipfile.ZipFile(root / 'test.ipa') as archive:
                item = archive.getinfo('Payload/Nightjar.app/Nightjar')
                self.assertTrue((item.external_attr >> 16) & stat.S_IXUSR)
                self.assertIn('Payload/Nightjar.app/Info.plist', archive.namelist())

    def test_simulator_and_missing_executable_are_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            app = self.make_app(root, 'iPhoneSimulator')
            with self.assertRaisesRegex(ValueError, 'simulator'):
                module.package(app, root / 'test.ipa')
            (app / 'Nightjar').unlink()
            with self.assertRaisesRegex(ValueError, 'executable'):
                module.package(app, root / 'test.ipa')

    def test_wrong_architecture_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            app = self.make_app(root)
            (app / 'Nightjar').write_bytes(bytes.fromhex('cffaedfe07000001'))
            with self.assertRaisesRegex(ValueError, 'arm64'):
                module.package(app, root / 'test.ipa')


if __name__ == '__main__':
    unittest.main()

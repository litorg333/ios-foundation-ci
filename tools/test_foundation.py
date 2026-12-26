"""Offline checks of the final archive gate. Fixtures are not builds."""
import hashlib
from pathlib import Path
import plistlib
import tempfile
import unittest
import zipfile

from verify_simulator import verify


class ArchiveTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name)

    def fixture(self, platform="iPhoneSimulator", binary=b"fixture", profile=False):
        path = self.directory / "Telegram-simulator.zip"
        with zipfile.ZipFile(path, "w") as archive:
            info = dict(CFBundleSupportedPlatforms=[platform],
                        CFBundleIdentifier="org.example.SimulatorCheck",
                        CFBundleExecutable="Telegram")
            archive.writestr("Telegram.app/Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            archive.writestr("Telegram.app/Telegram", binary)
            if profile:
                archive.writestr("Telegram.app/embedded.mobileprovision", b"fixture")
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        (self.directory / "SHA256SUMS").write_text(f"{digest}  {path.name}\n")
        return digest

    def test_archive(self):
        expected = self.fixture()
        self.assertEqual(verify(self.directory), expected)

    def test_checksum(self):
        self.fixture()
        (self.directory / "SHA256SUMS").write_text("invalid")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            verify(self.directory)

    def test_reject_device_empty_and_provisioned(self):
        for options in (dict(platform="iPhoneOS"), dict(binary=b""), dict(profile=True)):
            with self.subTest(options=options), self.assertRaises(ValueError):
                self.fixture(**options)
                verify(self.directory)


if __name__ == "__main__":
    unittest.main()

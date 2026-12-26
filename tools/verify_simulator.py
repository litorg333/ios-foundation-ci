"""Check the simulator archive without extracting or launching the application."""
import hashlib
import plistlib
from pathlib import Path
import sys
import zipfile


def verify(directory):
    archive = directory / "Telegram-simulator.zip"
    if not archive.stat().st_size:
        raise ValueError("Empty simulator archive")
    with archive.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    if (directory / "SHA256SUMS").read_text().strip() != f"{digest}  {archive.name}":
        raise ValueError("Unexpected simulator archive SHA-256")

    with zipfile.ZipFile(archive) as bundle:
        if bundle.testzip() is not None:
            raise ValueError("Corrupt zip entry")
        if any(name.endswith(".mobileprovision") for name in bundle.namelist()):
            raise ValueError("Unexpected provisioning profile")
        info = plistlib.loads(bundle.read("Telegram.app/Info.plist"))
        if info.get("CFBundleSupportedPlatforms") != ["iPhoneSimulator"]:
            raise ValueError("Expected an iOS Simulator bundle")
        if info.get("CFBundleIdentifier") != "org.example.SimulatorCheck":
            raise ValueError("Unexpected bundle identifier")
        if info.get("CFBundleExecutable") != "Telegram" or not bundle.getinfo("Telegram.app/Telegram").file_size:
            raise ValueError("Missing Telegram binary")
    return digest


if __name__ == "__main__":
    print("Verified simulator archive SHA-256", verify(Path(sys.argv[1])))

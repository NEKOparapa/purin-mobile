import base64
import hashlib
import tempfile
import unittest
from pathlib import Path

from release import bump_version, check_previous, latest_from_legacy, make_manifests, read_version


class VersionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.pubspec = Path(temp.name) / "pubspec.yaml"

    def test_semver_and_build_are_updated_together(self):
        self.pubspec.write_bytes(b'name: sample\r\nversion: "0.9.9+18" # Android\r\n')
        for target, expected in (("patch", "0.9.10+19"), ("minor", "0.10.0+20"),
                                 ("major", "1.0.0+21"), ("3.2.1", "3.2.1+22")):
            with self.subTest(target=target):
                self.assertEqual(bump_version(self.pubspec, target), expected)
                self.assertEqual(self.pubspec.read_bytes(),
                                 f'name: sample\r\nversion: "{expected}" # Android\r\n'.encode())

    def test_invalid_versions_leave_pubspec_intact(self):
        for label, target in (("1.3.0+12", "1.3.0"), ("1.3.0+12", "1.2.99"),
                              ("1.3.0+12", "2.0.0-beta"), ("1.3.0+2100000000", "patch"),
                              ("1.3.0+00", "patch")):
            with self.subTest(label=label, target=target):
                original = f"version: {label}\n".encode()
                self.pubspec.write_bytes(original)
                with self.assertRaises(ValueError):
                    bump_version(self.pubspec, target)
                self.assertEqual(self.pubspec.read_bytes(), original)
        with self.assertRaises(ValueError):
            read_version("version: 1.0.0+7\nversion: malformed\n")

    def test_manifest_binds_apk_bytes_to_version_build_and_certificate(self):
        apk = self.pubspec.parent / "Purin-android.apk"
        apk.write_bytes(b"some apk content")
        cert = "f3" * 32
        legacy, latest = make_manifests("0.0.2", 9, apk, cert)
        self.assertEqual(legacy, {
            "version": "0.0.2", "build": 9, "apk": "Purin-android.apk",
            "sha256": hashlib.sha256(apk.read_bytes()).hexdigest(),
            "size": 16, "certificateSha256": cert,
        })
        digest = base64.b64encode(hashlib.sha512(apk.read_bytes()).digest()).decode("ascii")
        self.assertEqual(latest,
                         f'version: "0.0.2"\nfiles:\n  - url: "Purin-android.apk"\n'
                         f'    sha512: "{digest}"\n    size: 16\npath: "Purin-android.apk"\n'
                         f'sha512: "{digest}"\nbuild: 9\ncertificateSha256: "{cert}"\n')
        # Older JSON feeds did not carry an APK filename.
        del legacy["apk"]
        self.assertEqual(latest_from_legacy(apk, legacy), latest)
        for change in ({"size": 99}, {"sha256": "0" * 64}):
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, "does not match"):
                latest_from_legacy(apk, dict(legacy, **change))
        with self.assertRaises(ValueError):
            make_manifests("0.0.2", 9, apk, "")
        apk.write_bytes(b"")
        with self.assertRaises(ValueError):
            make_manifests("0.0.2", 9, apk, cert)

    def test_upgrades_require_higher_semver_build_and_the_same_certificate(self):
        previous = dict(version="0.0.9", build=8, certificateSha256="f3" * 32)
        current = dict(previous, version="0.0.10", build=9)
        check_previous(current, previous)
        for change in ({"version": "0.0.9"}, {"version": "0.0.1"}, {"build": 8},
                       {"build": 5}, {"certificateSha256": "2d" * 32}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                check_previous(dict(current, **change), previous)


if __name__ == "__main__":
    unittest.main()

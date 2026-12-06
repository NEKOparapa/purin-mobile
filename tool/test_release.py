import base64
import hashlib
import tempfile
import unittest
from pathlib import Path

from release import bump_version, check_previous, check_published, make_manifest, read_version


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
        latest = make_manifest("0.0.2", 9, apk, cert)
        digest = base64.b64encode(hashlib.sha512(apk.read_bytes()).digest()).decode("ascii")
        self.assertEqual(latest, {
            "version": "0.0.2", "build": 9, "certificateSha256": cert,
            "files": [{"url": "Purin-android.apk", "sha512": digest, "size": 16}],
        })
        with self.assertRaises(ValueError):
            make_manifest("0.0.2", 9, apk, "")
        apk.write_bytes(b"")
        with self.assertRaises(ValueError):
            make_manifest("0.0.2", 9, apk, cert)

    def test_published_release_must_match_version_signer_and_actual_download(self):
        apk = self.pubspec.parent / "Purin-android.apk"
        apk.write_bytes(b"first build")
        published = make_manifest("1.0.0", 10, apk, "12" * 32)
        rebuilt = dict(published, files=[{"url": apk.name, "sha512": "a different build"}])
        check_published(rebuilt, published, apk)
        for change in ({"version": "2.0.0"}, {"build": 11}, {"certificateSha256": "AB" * 32}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                check_published(rebuilt, dict(published, **change), apk)
        apk.write_bytes(b"damaged APK")
        with self.assertRaises(ValueError):
            check_published(rebuilt, published, apk)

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

"""Manage the stable Flutter version and Android release manifest (Python 3.11+)."""

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import tempfile


PUBSPEC = Path(__file__).resolve().parents[1] / "pubspec.yaml"
NUMBER = r"(?:0|[1-9][0-9]*)"
SEMVER = rf"{NUMBER}\.{NUMBER}\.{NUMBER}"
VERSION_FIELD = re.compile(
    rf"""^version:[ \t]*(?P<quote>["']?)(?P<label>(?P<version>{SEMVER})\+(?P<build>[1-9][0-9]*))(?P=quote)[ \t]*(?:\#[^\r\n]*)?\r?$""",
    re.MULTILINE,
)
MAX_BUILD = 2_100_000_000


def read_version(text):
    matches = list(VERSION_FIELD.finditer(text))
    if len(matches) != 1 or len(re.findall(r"^version:", text, re.MULTILINE)) != 1:
        raise ValueError("Expected one pubspec version in X.Y.Z+N format")
    version = matches[0]["version"]
    build = int(matches[0]["build"])
    if build > MAX_BUILD:
        raise ValueError("Android versionCode exceeds 2100000000")
    return version, build


def version_numbers(version):
    if not re.fullmatch(SEMVER, version):
        raise ValueError(f"Invalid stable version: {version}")
    return tuple(map(int, version.split(".")))


def bump_version(path, target):
    original = path.read_bytes().decode("utf-8")
    current, build = read_version(original)
    parts = list(version_numbers(current))
    if target in ("major", "minor", "patch"):
        index = ("major", "minor", "patch").index(target)
        parts[index] += 1
        parts[index + 1:] = [0] * (2 - index)
        target = ".".join(map(str, parts))
    if version_numbers(target) <= version_numbers(current) or build == MAX_BUILD:
        raise ValueError("The new version and Android build number must increase")
    label = f"{target}+{build + 1}"
    start, end = VERSION_FIELD.search(original).span("label")
    updated = original[:start] + label + original[end:]
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        temp_path = Path(temp.name)
    try:
        temp_path.write_bytes(updated.encode("utf-8"))
        temp_path.chmod(path.stat().st_mode)
        os.replace(temp_path, path)
    finally:
        temp_path.unlink(missing_ok=True)
    return label


def make_manifest(version, build, apk, certificate):
    version_numbers(version)
    if type(build) is not int or not 1 <= build <= MAX_BUILD:
        raise ValueError("Invalid Android build number")
    if not isinstance(certificate, str) or not re.fullmatch(r"[a-f0-9]{64}", certificate):
        raise ValueError("Expected a SHA-256 signing certificate digest")
    with apk.open("rb") as source:
        size = os.fstat(source.fileno()).st_size
        digest = base64.b64encode(hashlib.file_digest(source, "sha512").digest()).decode("ascii")
    if size == 0:
        raise ValueError("The APK is empty")
    return dict(version=version, build=build, certificateSha256=certificate,
                files=[dict(url=apk.name, sha512=digest, size=size)])


def check_previous(current, previous):
    if (version_numbers(current["version"]) <= version_numbers(previous["version"])
            or current["build"] <= previous["build"]):
        raise ValueError("Release version and Android versionCode must increase")
    if current["certificateSha256"] != previous["certificateSha256"]:
        raise ValueError("Release signing certificate differs from the previous APK")


def check_published(built, published, apk):
    for field in ("version", "build", "certificateSha256"):
        if built[field] != published[field]:
            raise ValueError(f"Published {field} differs from the tagged build")
    expected = make_manifest(built["version"], built["build"], apk, built["certificateSha256"])
    if published["files"] != expected["files"]:
        raise ValueError("Published APK does not match latest.yml")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    bump = commands.add_parser("bump", help="Update pubspec.yaml and increment the Android build number")
    bump.add_argument("target", help="major, minor, patch or a higher X.Y.Z")
    info = commands.add_parser("info", help="Read the Flutter version and build number")
    info.add_argument("--tag", help="Require the specified Git tag to match the Flutter version")
    manifest = commands.add_parser("manifest", help="Write latest.yml to stdout")
    manifest.add_argument("apk", type=Path)
    manifest.add_argument("--certificate", required=True, help="APK signing certificate SHA-256")
    compare = commands.add_parser("check-previous", help="Check version and certificate continuity")
    compare.add_argument("current", type=Path)
    compare.add_argument("previous", type=Path)
    verify = commands.add_parser("check-published", help="Verify the existing release against the tagged build")
    verify.add_argument("built", type=Path)
    verify.add_argument("published", type=Path)
    verify.add_argument("apk", type=Path)
    args = parser.parse_args()
    try:
        if args.action == "bump":
            print(bump_version(PUBSPEC, args.target))
            return
        if args.action == "info":
            version, build = read_version(PUBSPEC.read_text(encoding="utf-8"))
            if args.tag is not None and args.tag != f"v{version}":
                raise ValueError(f"Tag {args.tag!r} does not match pubspec version v{version}")
            print(json.dumps(dict(version=version, build=build)))
            return

        # Only release CI needs PyYAML. Local version bumps use the standard library.
        import yaml
        if args.action == "manifest":
            version, build = read_version(PUBSPEC.read_text(encoding="utf-8"))
            result = make_manifest(version, build, args.apk, args.certificate)
            print(yaml.safe_dump(result, sort_keys=False), end="")
        elif args.action == "check-previous":
            check_previous(yaml.safe_load(args.current.read_text()), yaml.safe_load(args.previous.read_text()))
        elif args.action == "check-published":
            check_published(yaml.safe_load(args.built.read_text()), yaml.safe_load(args.published.read_text()), args.apk)
    except (ValueError, OSError, KeyError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()

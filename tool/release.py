"""Manage the stable Flutter version and Android release manifest (Python 3.11+)."""

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import sys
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


def make_manifests(version, build, apk, certificate):
    version_numbers(version)
    if type(build) is not int or not 1 <= build <= MAX_BUILD:
        raise ValueError("Invalid Android build number")
    if not isinstance(certificate, str) or not re.fullmatch(r"[a-f0-9]{64}", certificate):
        raise ValueError("Expected a SHA-256 signing certificate digest")
    sha256, sha512 = hashlib.sha256(), hashlib.sha512()
    size = 0
    with apk.open("rb") as source:
        while chunk := source.read(1024 * 1024):
            size += len(chunk)
            sha256.update(chunk)
            sha512.update(chunk)
    if size == 0:
        raise ValueError("The APK is empty")
    legacy = dict(version=version, build=build, apk=apk.name, sha256=sha256.hexdigest(),
                  size=size, certificateSha256=certificate)
    # JSON-quoted strings are valid YAML scalars, even for numeric-looking digests.
    name = json.dumps(apk.name)
    digest = json.dumps(base64.b64encode(sha512.digest()).decode("ascii"))
    latest = (
        f"version: {json.dumps(version)}\n"
        f"files:\n  - url: {name}\n    sha512: {digest}\n    size: {size}\n"
        f"path: {name}\nsha512: {digest}\n"
        f"build: {build}\ncertificateSha256: {json.dumps(certificate)}\n"
    )
    return legacy, latest


def latest_from_legacy(apk, previous):
    legacy, latest = make_manifests(previous["version"], previous["build"], apk,
                                    previous["certificateSha256"])
    if previous["sha256"] != legacy["sha256"] or previous["size"] != legacy["size"]:
        raise ValueError("Published APK does not match the legacy manifest digest and size")
    return latest


def check_previous(current, previous):
    if (version_numbers(current["version"]) <= version_numbers(previous["version"])
            or current["build"] <= previous["build"]):
        raise ValueError("Release version and Android versionCode must increase")
    if current["certificateSha256"] != previous["certificateSha256"]:
        raise ValueError("Release signing certificate differs from the previous APK")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    bump = commands.add_parser("bump", help="Update pubspec.yaml and increment the Android build number")
    bump.add_argument("target", help="major, minor, patch or a higher X.Y.Z")
    info = commands.add_parser("info", help="Read the Flutter version and build number")
    info.add_argument("--tag", help="Require the specified Git tag to match the Flutter version")
    manifest = commands.add_parser("manifest", help="Write mobile-update.json content to stdout")
    manifest.add_argument("apk", type=Path)
    manifest.add_argument("--certificate", required=True, help="APK signing certificate SHA-256")
    manifest.add_argument("--latest", type=Path, help="Also write the canonical latest.yml")
    manifest.add_argument("--pubspec", type=Path, default=PUBSPEC)
    backfill = commands.add_parser("latest-from-legacy", help="Generate latest.yml from a verified published APK and its JSON manifest")
    backfill.add_argument("apk", type=Path)
    backfill.add_argument("legacy", type=Path)
    compare = commands.add_parser("check-previous", help="Check version and certificate continuity")
    compare.add_argument("current", type=Path)
    compare.add_argument("previous", type=Path)
    args = parser.parse_args()
    try:
        if args.action == "bump":
            print(bump_version(PUBSPEC, args.target))
        elif args.action == "latest-from-legacy":
            previous = json.loads(args.legacy.read_text(encoding="utf-8"))
            sys.stdout.buffer.write(latest_from_legacy(args.apk, previous).encode("utf-8"))
        elif args.action == "check-previous":
            check_previous(json.loads(args.current.read_text()), json.loads(args.previous.read_text()))
        else:
            pubspec = args.pubspec if args.action == "manifest" else PUBSPEC
            version, build = read_version(pubspec.read_text(encoding="utf-8"))
            if args.action == "info":
                if args.tag is not None and args.tag != f"v{version}":
                    raise ValueError(f"Tag {args.tag!r} does not match pubspec version v{version}")
                result = dict(version=version, build=build)
            else:
                result, latest = make_manifests(version, build, args.apk, args.certificate)
                if args.latest:
                    args.latest.write_text(latest, encoding="utf-8", newline="\n")
            print(json.dumps(result, indent=2))
    except (ValueError, OSError, KeyError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()

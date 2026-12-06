import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:yaml/yaml.dart';

enum UpdateStatus {
  idle,
  checking,
  current,
  unpublished,
  available,
  downloading,
  permission,
  ready,
  opened,
  error,
}

final mobileUpdates = MobileUpdates();

const _repo = 'https://github.com/NEKOparapa/purin-mobile/releases';
const _channel = MethodChannel('dev.purin/updates');
final _stable = RegExp(r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$');
const _timeout = Duration(seconds: 25);

class _AndroidRelease {
  _AndroidRelease(
    this.version,
    this.build,
    this.fileName,
    this.size,
    this.algorithm,
    this.hash,
  ) {
    if (!_stable.hasMatch(version) ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*\.apk$').hasMatch(fileName) ||
        build < 1 ||
        build > 2100000000 ||
        size < 1) {
      throw const FormatException('Invalid mobile release');
    }
  }

  factory _AndroidRelease.fromYaml(String body) {
    final manifest = loadYaml(body) as YamlMap;
    final files = manifest['files'] as YamlList;
    final file = files.whereType<YamlMap>().singleWhere(
      (file) => file['url'] == 'Purin-android.apk',
    );
    final encoded = file['sha512'] as String;
    final digest = base64Decode(encoded);
    if (digest.length != 64 ||
        base64Encode(digest) != encoded ||
        (manifest.containsKey('path') && manifest['path'] != file['url']) ||
        (manifest.containsKey('sha512') && manifest['sha512'] != encoded)) {
      throw const FormatException('Invalid APK entry in latest.yml');
    }
    return _AndroidRelease(
      manifest['version'] as String,
      manifest['build'] as int,
      file['url'] as String,
      file['size'] as int,
      sha512,
      Digest(digest).toString(),
    );
  }

  factory _AndroidRelease.fromLegacyJson(String body) {
    final manifest = jsonDecode(body) as Map<String, dynamic>;
    final hash = manifest['sha256'] as String;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid APK SHA-256');
    }
    return _AndroidRelease(
      manifest['version'] as String,
      manifest['build'] as int,
      manifest['apk'] as String? ?? 'android.apk',
      manifest['size'] as int,
      sha256,
      hash,
    );
  }

  final String version, fileName, hash;
  final Hash algorithm;
  final int build, size;
  Uri get apk => Uri.parse('$_repo/download/v$version/$fileName');
}

int _compareStoreVersions(String left, String right) {
  List<int> parts(String value) {
    if (!RegExp(r'^\d+(?:\.\d+){0,2}$').hasMatch(value)) {
      throw const FormatException('Invalid App Store version');
    }
    return [...value.split('.').map(int.parse), 0, 0];
  }

  final a = parts(left), b = parts(right);
  for (var i = 0; i < 3; i++) {
    final diff = a[i].compareTo(b[i]);
    if (diff != 0) return diff;
  }
  return 0;
}

class MobileUpdates extends ChangeNotifier {
  MobileUpdates({
    String? platform,
    this.clientFactory = http.Client.new,
    this.cacheDirectory = getTemporaryDirectory,
  }) : _platform = platform ?? Platform.operatingSystem;

  final String _platform;
  final http.Client Function() clientFactory;
  final Future<Directory> Function() cacheDirectory;

  bool get isAndroid => _platform == 'android';
  bool get supported => isAndroid || _platform == 'ios';
  UpdateStatus status = UpdateStatus.idle;
  String? version, latest;
  int? build;
  double? progress;
  _AndroidRelease? _release;
  int? _storeId;
  Future<void>? _pending;

  void _set(UpdateStatus value) {
    status = value;
    notifyListeners();
  }

  Future<void> _run(Future<void> Function(http.Client) action) {
    if (!supported) return Future.value();
    return _pending ??= Future.microtask(() async {
      final client = clientFactory();
      try {
        await action(client);
      } catch (_) {
        _set(UpdateStatus.error);
      } finally {
        client.close();
      }
    }).whenComplete(() => _pending = null);
  }

  Future<String?> _readText(
    http.Client client,
    Uri uri, {
    bool allowMissing = false,
  }) async {
    final response = await client
        .send(http.Request('GET', uri))
        .timeout(_timeout);
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      if (allowMissing && response.statusCode == 404) return null;
      throw HttpException('HTTP ${response.statusCode}');
    }
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(_timeout)) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const FormatException('Oversized response');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  Future<_AndroidRelease?> _readAndroidRelease(http.Client client) async {
    final latest = await _readText(
      client,
      Uri.parse('$_repo/latest/download/latest.yml'),
      allowMissing: true,
    );
    if (latest != null) return _AndroidRelease.fromYaml(latest);
    final legacy = await _readText(
      client,
      Uri.parse('$_repo/latest/download/mobile-update.json'),
      allowMissing: true,
    );
    return legacy == null ? null : _AndroidRelease.fromLegacyJson(legacy);
  }

  Future<void> check() => _run((client) async {
    _release = null;
    _storeId = null;
    latest = null;
    progress = null;
    _set(UpdateStatus.checking);
    final info = await _channel.invokeMapMethod<String, dynamic>(
      'installedVersion',
    );
    version = info!['version'] as String;
    build = info['build'] as int;
    if (isAndroid) {
      final release = await _readAndroidRelease(client);
      if (release == null) {
        _set(UpdateStatus.unpublished);
        return;
      }
      // Android upgrades by versionCode, including migrations that reset the display version.
      if (release.build > build!) {
        _release = release;
        latest = release.version;
      }
    } else {
      final bundle = info['bundleId'] as String;
      final country = info['country'] as String?;
      final body = await _readText(
        client,
        Uri.https('itunes.apple.com', '/lookup', {
          'bundleId': bundle,
          'country':
              country != null && RegExp(r'^[A-Za-z]{2}$').hasMatch(country)
              ? country.toLowerCase()
              : 'us',
          'entity': 'software',
        }),
      );
      final json = jsonDecode(body!) as Map<String, dynamic>;
      final apps = (json['results'] as List)
          .whereType<Map<String, dynamic>>()
          .where(
            (item) =>
                item['bundleId'] == bundle && item['wrapperType'] == 'software',
          );
      if (apps.isEmpty) {
        _set(UpdateStatus.unpublished);
        return;
      }
      final app = apps.first;
      final storeVersion = app['version'] as String;
      if (_compareStoreVersions(storeVersion, version!) > 0) {
        final id = app['trackId'] as int;
        if (id <= 0) throw const FormatException('Invalid App Store ID');
        _storeId = id;
        latest = storeVersion;
      }
    }
    _set(latest == null ? UpdateStatus.current : UpdateStatus.available);
  });

  Future<void> update() => _run((client) async {
    if (_storeId != null) {
      final opened = await _channel.invokeMethod<bool>('openStore', {
        'id': _storeId,
      });
      if (opened != true) throw StateError('App Store unavailable');
      _set(UpdateStatus.opened);
      return;
    }
    final release = _release;
    if (release == null) return;
    final dir = Directory('${(await cacheDirectory()).path}/updates');
    await dir.create(recursive: true);
    final apk = File('${dir.path}/android.apk');
    progress = null;
    _set(UpdateStatus.downloading);
    if (!await _matches(apk, release)) {
      final partial = File('${apk.path}.part');
      try {
        await _download(client, release, partial);
        if (!await _matches(partial, release)) {
          throw const FormatException('APK checksum mismatch');
        }
        await partial.rename(apk.path);
      } finally {
        if (await partial.exists()) await partial.delete();
      }
    }
    _set(UpdateStatus.ready);
    final result = await _channel.invokeMethod<String>('installApk', {
      'path': apk.path,
      'build': release.build,
    });
    if (result == 'permission') {
      _set(UpdateStatus.permission);
    } else if (result == 'opened') {
      _set(UpdateStatus.opened);
    } else {
      throw StateError('Installer unavailable');
    }
  });

  Future<bool> _matches(File file, _AndroidRelease release) async =>
      await file.exists() &&
      await file.length() == release.size &&
      (await release.algorithm.bind(file.openRead()).first).toString() ==
          release.hash;

  Future<void> _download(
    http.Client client,
    _AndroidRelease release,
    File file,
  ) async {
    final response = await client
        .send(http.Request('GET', release.apk))
        .timeout(_timeout);
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    var received = 0, lastPercent = -1;
    final sink = file.openWrite();
    try {
      await sink.addStream(
        response.stream.timeout(_timeout).map((chunk) {
          received += chunk.length;
          if (received > release.size) {
            throw const FormatException('Unexpected APK size');
          }
          final percent = received * 100 ~/ release.size;
          if (percent != lastPercent) {
            lastPercent = percent;
            progress = received / release.size;
            notifyListeners();
          }
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
  }
}

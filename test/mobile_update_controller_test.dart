import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:purin_mobile/data/app_updates.dart';

const _releases = 'https://github.com/NEKOparapa/purin-mobile/releases';
const _manifestUrl = '$_releases/latest/download/latest.yml';
const _legacyUrl = '$_releases/latest/download/mobile-update.json';
const _apkUrl = '$_releases/download/v0.0.1/Purin-android.apk';
const _bundle = 'dev.purin.mobile';
final _apk = utf8.encode('verified APK fixture');

http.Response _manifest({
  int build = 2,
  String apk = 'Purin-android.apk',
  String? checksum,
}) {
  final hash = checksum ?? base64Encode(sha512.convert(_apk).bytes);
  return http.Response('''
version: 0.0.1
files:
  - url: $apk
    sha512: "$hash"
    size: ${_apk.length}
path: $apk
sha512: "$hash"
build: $build
''', 200);
}

http.Response _legacyManifest({String? apk}) => http.Response(
  jsonEncode({
    'version': '0.0.1',
    'build': 2,
    'apk': ?apk,
    'size': _apk.length,
    'sha256': sha256.convert(_apk).toString(),
  }),
  200,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.purin/updates');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory cache;
  late List<MethodCall> nativeCalls;
  late List<Uri> requests;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('purin-update-test-');
    requests = [];
    nativeCalls = [];
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await cache.delete(recursive: true);
  });

  MobileUpdates controller({
    String platform = 'android',
    required http.Response Function(Uri) respond,
    Map<String, Object?> installed = const {'version': '0.1.0', 'build': 1},
    Object? Function(MethodCall)? nativeAction,
  }) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      nativeCalls.add(call);
      return call.method == 'installedVersion'
          ? installed
          : nativeAction?.call(call);
    });
    final updates = MobileUpdates(
      platform: platform,
      clientFactory: () => MockClient((request) async {
        requests.add(request.url);
        return respond(request.url);
      }),
      cacheDirectory: () async => cache,
    );
    addTearDown(updates.dispose);
    return updates;
  }

  test(
    'Android upgrades by build and reuses the verified APK after permission is granted',
    () async {
      final outcomes = ['permission', 'opened'].iterator;
      final updates = controller(
        respond: (url) => url.toString() == _manifestUrl
            ? _manifest()
            : http.Response.bytes(_apk, 200),
        nativeAction: (_) => outcomes.moveNext() ? outcomes.current : null,
      );
      await updates.check();
      expect(updates.version, '0.1.0');
      expect(updates.latest, '0.0.1');
      expect(updates.status, UpdateStatus.available);
      await Future.wait([updates.update(), updates.update()]);
      expect(updates.status, UpdateStatus.permission);
      await updates.update();
      expect(updates.status, UpdateStatus.opened);
      expect(requests.map((url) => url.toString()), [_manifestUrl, _apkUrl]);
      expect(nativeCalls.map((call) => call.method), [
        'installedVersion',
        'installApk',
        'installApk',
      ]);
      final first = nativeCalls[1].arguments as Map;
      expect(first['build'], 2);
      final apk = File('${cache.path}/updates/android.apk');
      expect(
        await FileSystemEntity.identical(first['path'] as String, apk.path),
        isTrue,
      );
      expect(await apk.readAsBytes(), _apk);
      expect(nativeCalls[2].arguments, first);
    },
  );

  for (final name in [null, 'Purin-android.apk']) {
    test(
      'Android supports a legacy SHA-256 feed with APK name $name',
      () async {
        final updates = controller(
          respond: (url) => switch (url.toString()) {
            _manifestUrl => http.Response('', 404),
            _legacyUrl => _legacyManifest(apk: name),
            _ => http.Response.bytes(_apk, 200),
          },
          nativeAction: (_) => 'opened',
        );
        await updates.check();
        await updates.update();
        expect(updates.status, UpdateStatus.opened);
        expect(requests.map((url) => url.toString()), [
          _manifestUrl,
          _legacyUrl,
          '$_releases/download/v0.0.1/${name ?? 'android.apk'}',
        ]);
      },
    );
  }

  test('a malformed SHA-512 does not downgrade to the legacy feed', () async {
    final updates = controller(respond: (_) => _manifest(checksum: 'AAAA'));
    await updates.check();
    expect(updates.status, UpdateStatus.error);
    await updates.update();
    expect(requests.single.toString(), _manifestUrl);
  });

  test(
    'Android only downloads an APK filename from the release directory',
    () async {
      final updates = controller(
        respond: (_) => _manifest(apk: '../other.apk'),
      );
      await updates.check();
      expect(updates.status, UpdateStatus.error);
      await updates.update();
      expect(requests.single.toString(), _manifestUrl);
    },
  );

  test('Android does not install an equal or older build', () async {
    var remote = 2;
    final updates = controller(
      installed: {'version': '0.0.0', 'build': 2},
      respond: (_) => _manifest(build: remote),
    );
    for (remote in [2, 1]) {
      await updates.check();
      expect(updates.status, UpdateStatus.current);
      await updates.update();
    }
    expect(requests.map((url) => url.toString()), [_manifestUrl, _manifestUrl]);
    expect(nativeCalls.map((call) => call.method), [
      'installedVersion',
      'installedVersion',
    ]);
  });

  for (final truncated in [false, true]) {
    test(
      'Android rejects ${truncated ? "an incomplete APK" : "an APK with the wrong digest"}',
      () async {
        final bytes = truncated ? _apk.sublist(1) : _apk.reversed.toList();
        final updates = controller(
          respond: (url) => url.toString() == _manifestUrl
              ? _manifest()
              : http.Response.bytes(bytes, 200),
        );
        await updates.check();
        await updates.update();
        expect(updates.status, UpdateStatus.error);
        expect(nativeCalls.map((call) => call.method), ['installedVersion']);
        expect(await Directory('${cache.path}/updates').list().isEmpty, isTrue);
      },
    );
  }

  test(
    'missing Android release and unreachable release server are distinct states',
    () async {
      var response = _manifest();
      final updates = controller(respond: (_) => response);
      await updates.check();
      expect(updates.status, UpdateStatus.available);
      response = http.Response('', 404);
      await updates.check();
      expect(updates.status, UpdateStatus.unpublished);
      expect(updates.latest, isNull);
      await updates.update();
      response = http.Response('unavailable', 503);
      await updates.check();
      expect(updates.status, UpdateStatus.error);
      expect(requests.map((url) => url.toString()), [
        _manifestUrl,
        _manifestUrl,
        _legacyUrl,
        _manifestUrl,
      ]);
      expect(
        nativeCalls.every((call) => call.method == 'installedVersion'),
        isTrue,
      );
    },
  );

  test(
    'iOS looks up the installed bundle in its storefront and opens its exact app',
    () async {
      final updates = controller(
        platform: 'ios',
        installed: {
          'bundleId': _bundle,
          'country': 'CN',
          'version': '1.9.9',
          'build': 17,
        },
        respond: (_) => http.Response(
          jsonEncode({
            'results': [
              {
                'bundleId': 'other.bundle',
                'wrapperType': 'software',
                'version': '9',
                'trackId': 1,
              },
              {
                'bundleId': _bundle,
                'wrapperType': 'track',
                'version': '9',
                'trackId': 2,
              },
              {
                'bundleId': _bundle,
                'wrapperType': 'software',
                'version': '1.10',
                'trackId': 12345,
              },
            ],
          }),
          200,
        ),
        nativeAction: (_) => true,
      );
      await updates.check();
      expect(updates.status, UpdateStatus.available);
      expect(updates.latest, '1.10');
      expect(requests.single.origin, 'https://itunes.apple.com');
      expect(requests.single.path, '/lookup');
      expect(requests.single.queryParameters, {
        'bundleId': _bundle,
        'country': 'cn',
        'entity': 'software',
      });
      await updates.update();
      expect(updates.status, UpdateStatus.opened);
      expect(nativeCalls.map((call) => call.method), [
        'installedVersion',
        'openStore',
      ]);
      expect(nativeCalls.last.arguments, {'id': 12345});
    },
  );

  test(
    'iOS handles a missing listing and equivalent version without opening the store',
    () async {
      final entry = {
        'bundleId': _bundle,
        'wrapperType': 'software',
        'version': '2.1',
        'trackId': 42,
      };
      var results = <Map<String, Object>>[
        {'bundleId': 'other.bundle', 'wrapperType': 'software'},
      ];
      final updates = controller(
        platform: 'ios',
        installed: {'bundleId': _bundle, 'version': '2.1.0', 'build': 20},
        respond: (_) => http.Response(jsonEncode({'results': results}), 200),
      );
      await updates.check();
      expect(updates.status, UpdateStatus.unpublished);
      expect(requests.single.queryParameters['country'], 'us');
      results = [entry];
      await updates.check();
      expect(updates.status, UpdateStatus.current);
      await updates.update();
      expect(nativeCalls.map((call) => call.method), [
        'installedVersion',
        'installedVersion',
      ]);
    },
  );
}

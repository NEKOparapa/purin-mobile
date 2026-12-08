import 'dart:io';
import 'package:flutter/services.dart';
import 'agent_api.dart';

export 'signal_perceptions.dart';

class MobileSignals {
  static const _channel = MethodChannel('dev.purin/mobile_signals');
  void onLocationReady(Future<void> Function()? handler) {
    if (!Platform.isIOS) return;
    _channel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              if (call.method == 'locationReady') await handler();
            },
    );
  }

  Future<String> pairingName() async {
    try {
      final value = await _channel.invokeMethod<String>('deviceName');
      final name = value
          ?.replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f]'), '')
          .trim();
      if (name != null && name.isNotEmpty) {
        return String.fromCharCodes(name.runes.take(80));
      }
    } on PlatformException {
      return Connection.defaultDeviceName;
    } on MissingPluginException {
      return Connection.defaultDeviceName;
    }
    return Connection.defaultDeviceName;
  }

  static const unavailable = {
    'location': 'unsupported',
    'usage': 'unsupported',
    'backgroundLocation': false,
  };

  bool get _mobile => Platform.isAndroid || Platform.isIOS;

  Future<Json> configure(
    String scope,
    bool location,
    bool usage, {
    bool network = false,
  }) async {
    if (!_mobile) return unavailable;
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'configure',
      {
        'scope': scope,
        'location': location,
        'usage': usage,
        'network': location && network,
      },
    );
    return result ?? unavailable;
  }

  Future<void> request(String source) =>
      _channel.invokeMethod<void>('request', {'source': source});

  Future<void> settings(String source) =>
      _channel.invokeMethod<void>('settings', {'source': source});

  Future<List<Json>> read(String scope) async {
    final result = await _channel.invokeListMethod<dynamic>('read', {
      'scope': scope,
    });
    return [for (final item in result ?? []) Json.from(item as Map)];
  }

  Future<void> ack(String scope, List<String> ids) =>
      _channel.invokeMethod<void>('ack', {'scope': scope, 'ids': ids});
}

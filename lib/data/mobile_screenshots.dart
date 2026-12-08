import 'dart:io';
import 'package:flutter/services.dart';
import 'agent_api.dart';

class MobileScreenshots {
  static const _channel = MethodChannel('dev.purin/screenshots');

  String get platform => Platform.operatingSystem;
  bool get supported => platform == 'android';

  void onChange(void Function()? callback) {
    if (!supported) return;
    _channel.setMethodCallHandler(
      callback == null
          ? null
          : (call) async {
              if (call.method == 'changed') callback();
            },
    );
  }

  Future<Json> configure(String scope, bool enabled) async {
    if (!supported) return {'access': 'unsupported', 'pending': 0};
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'configure',
      {'scope': scope, 'enabled': enabled},
    );
    return result ?? {'access': 'unsupported', 'pending': 0};
  }

  Future<void> request() => _channel.invokeMethod<void>('request');

  Future<Json?> visitFrame(String scope, String id) =>
      _channel.invokeMapMethod<String, dynamic>('visitFrame', {
        'scope': scope,
        'id': id,
      });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'agent_api.dart';
import 'device_inbox.dart' show noticeChannel;

class MaterialFile {
  MaterialFile.fromJson(Json item)
    : id = item['id'] as String,
      name = item['name'] as String,
      size = item['size'] as int,
      digest = item['sha256'] as String {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        size < 0 ||
        name.isEmpty ||
        name == '..' ||
        name == '.' ||
        name.contains(RegExp(r'[/\\\x00-\x1f:]'))) {
      throw const FormatException('无效的附件');
    }
  }
  final String id, name, digest;
  final int size;
}

enum TransferState { idle, running, verifying, saving, saved, paused, failed }

class MaterialDownload extends ChangeNotifier {
  MaterialDownload(
    this.connection,
    this.materialId,
    this.file, {
    this.cache = getTemporaryDirectory,
    this.export = _export,
  });
  final Connection connection;
  final String materialId;
  final MaterialFile file;
  final Future<Directory> Function() cache;
  final Future<bool> Function(File) export;
  TransferState state = TransferState.idle;
  int received = 0;
  bool _stopped = false, _disposed = false;
  HttpClient? _client;
  bool get busy =>
      state == TransferState.running ||
      state == TransferState.verifying ||
      state == TransferState.saving;

  static Future<bool> _export(File source) async =>
      await noticeChannel.invokeMethod<bool>('exportAttachment', source.path) ??
      false;

  void pause() {
    if (state == TransferState.running) {
      _stopped = true;
      _client?.close(force: true);
    }
  }

  void _set(TransferState next) {
    state = next;
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    if (_disposed || busy) return;
    _stopped = false;
    _set(TransferState.running);
    try {
      if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(materialId)) {
        throw const FormatException();
      }
      final key = sha256.convert(
        utf8.encode(
          jsonEncode([connection.scope, materialId, file.id, file.digest]),
        ),
      );
      final dir = Directory('${(await cache()).path}/purin-materials/$key');
      await dir.create(recursive: true);
      final target = File('${dir.path}/${file.name}');
      final length = await target.exists() ? await target.length() : 0;
      final offset = length > file.size
          ? 0
          : length == file.size && length > 0
          ? length - 1
          : length;
      if (_stopped) throw StateError('paused');
      final client = _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12);
      final request = await client.getUrl(
        Uri.parse(
          '${connection.url}/v1/for-you/materials/$materialId/files/${file.id}',
        ),
      );
      request.followRedirects = false;
      connection.identify(request.headers);
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${connection.token}',
      );
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      received = response.statusCode == 200 ? 0 : offset;
      if (response.headers.value('x-content-sha256') != file.digest ||
          response.contentLength != file.size - received ||
          (response.statusCode != 200 &&
              (response.statusCode != 206 ||
                  response.headers.value(HttpHeaders.contentRangeHeader) !=
                      'bytes $offset-${file.size - 1}/${file.size}'))) {
        throw const HttpException('Invalid download');
      }
      final out = await target.open(mode: FileMode.append);
      try {
        await out.truncate(received);
        await out.setPosition(received);
        final watch = Stopwatch()..start();
        await for (final data in response.timeout(
          const Duration(seconds: 40),
        )) {
          if (_stopped || received + data.length > file.size) {
            throw StateError('interrupted');
          }
          await out.writeFrom(data);
          received += data.length;
          if (watch.elapsedMilliseconds >= 180) {
            _set(TransferState.running);
            watch.reset();
          }
        }
      } finally {
        await out.close();
      }
      if (received != file.size || _stopped) throw StateError('incomplete');
      _set(TransferState.verifying);
      if ((await sha256.bind(target.openRead()).first).toString() !=
          file.digest) {
        await target.delete();
        received = 0;
        throw const FormatException('Invalid file digest');
      }
      if (_disposed) return;
      _set(TransferState.saving);
      if (await export(target)) {
        try {
          await target.delete();
          await dir.delete();
        } on FileSystemException {
          // A cache eviction or a second transfer must not undo a successful export.
        }
        _set(TransferState.saved);
      } else {
        _set(TransferState.paused);
      }
    } catch (_) {
      _set(_stopped ? TransferState.paused : TransferState.failed);
    } finally {
      _client?.close(force: true);
      _client = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    pause();
    super.dispose();
  }
}

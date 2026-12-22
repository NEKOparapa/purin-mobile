import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purin_mobile/data/agent_api.dart';
import 'package:purin_mobile/data/material_download.dart';

void main() {
  test('下载中断后从断点继续，校验签名摘要后才允许保存', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final conn = Connection(
      'http://127.0.0.1:${server.port}',
      'android',
      'test',
    );
    final cache = await Directory.systemTemp.createTemp('purin-file-test-');
    addTearDown(() => cache.delete(recursive: true));
    final data = List.generate(80000, (i) => i % 239);
    final file = MaterialFile.fromJson({
      'name': '样例.zip',
      'id': 'b' * 32,
      'size': data.length,
      'sha256': sha256.convert(data).toString(),
    });
    final headers = <String?>[];
    final first = Completer<void>();
    var corrupt = false;
    server.listen((req) async {
      expect(req.headers.value('authorization'), 'Bearer test');
      expect(req.headers.value('x-device-id'), 'android');
      expect(req.uri.path, '/v1/for-you/materials/m1/files/${file.id}');
      final res = req.response;
      headers.add(req.headers.value('range'));
      final offset = headers.last == null
          ? 0
          : int.parse(headers.last!.substring(6, headers.last!.length - 1));
      res.headers.set('x-content-sha256', file.digest);
      res.contentLength = data.length - offset;
      if (offset != 0) {
        res.statusCode = 206;
        res.headers.set(
          'content-range',
          'bytes $offset-${data.length - 1}/${data.length}',
        );
      }
      if (headers.length == 1) {
        res.add(data.sublist(0, 20000));
        await res.flush();
        first.complete();
        return;
      }
      res.add(
        corrupt ? List.filled(data.length - offset, 7) : data.sublist(offset),
      );
      await res.close();
    });
    final exported = <List<int>>[];
    final download = MaterialDownload(
      conn,
      'm1',
      file,
      cache: () async => cache,
      export: (f) async {
        exported.add(await f.readAsBytes());
        return true;
      },
    );
    addTearDown(download.dispose);
    final active = download.start();
    await first.future.timeout(const Duration(seconds: 4));
    for (var i = 0; i < 100 && download.received < 20000; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    download.pause();
    await active.timeout(const Duration(seconds: 5));
    expect(download.state, TransferState.paused);
    expect(exported, isEmpty);
    await download.start();
    expect(headers, [null, 'bytes=20000-']);
    expect(download.state, TransferState.saved);
    expect(exported.single, data);
    corrupt = true;
    await download.start();
    expect(download.state, TransferState.failed);
    expect(exported, hasLength(1));
    expect(download.received, 0);
  });
}

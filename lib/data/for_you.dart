import 'package:flutter/foundation.dart';

import 'agent_api.dart';
import 'material_download.dart';

class SupportMaterial {
  SupportMaterial.fromJson(Json item)
    : id = item['id'] as String,
      name = item['name'] as String,
      summary = item['summary'] as String,
      created = DateTime.parse(item['created_at'] as String).toLocal(),
      version = item['version'] as int? ?? 1,
      archived = item['archived'] == true,
      read = item['read'] == true;

  final String id, name, summary;
  final DateTime created;
  final int version;
  final bool archived;
  bool read;

  String get title {
    final stem = name.replaceFirst(
      RegExp(r'\.(md|txt|csv|json)$', caseSensitive: false),
      '',
    );
    return stem.isEmpty ? name : stem;
  }
}

class MaterialAnnotation {
  MaterialAnnotation.fromJson(Json data)
    : id = data['id'] as String,
      text = data['text'] as String,
      quote = data['quote'] as String,
      version = data['version'] as int,
      materialVersion = data['material_version'] as int,
      updated = DateTime.parse(data['updated_at'] as String).toLocal();

  final String id, text, quote;
  final int version, materialVersion;
  final DateTime updated;
}

class SupportFocus {
  SupportFocus.fromJson(Json item)
    : id = item['id'] as String,
      goal = item['goal'] as String,
      next = item['next_step'] as String,
      version = item['version'] as int,
      standalone = item['standalone'] == true,
      paused = item['status'] == 'paused';

  final String id, goal, next;
  final int version;
  final bool paused, standalone;
}

class ForYouFeed extends ChangeNotifier {
  ForYouFeed(this.api);
  final _downloads = <String, MaterialDownload>{};
  MaterialDownload download(String id, MaterialFile file) => _downloads
      .putIfAbsent(file.id, () => MaterialDownload(_connection!, id, file));

  void _stopDownloads() {
    for (final item in _downloads.values) {
      item.dispose();
    }
    _downloads.clear();
  }

  final AgentApi api;
  List<SupportMaterial> materials = [];
  List<SupportFocus> focuses = [];
  bool loaded = false, failed = false, enabled = false;
  bool get unread => materials.any((item) => !item.read && !item.archived);
  Connection? _connection;
  Object? get connectionKey => _connection;
  int _revision = 0;
  bool _disposed = false;
  DateTime? _lastRefresh;

  void connect(Connection conn) {
    _stopDownloads();
    _revision++;
    _connection = conn;
    materials = [];
    focuses = [];
    loaded = failed = enabled = false;
    _lastRefresh = null;
  }

  Future<void> refresh({bool periodic = false}) async {
    final conn = _connection;
    if (conn == null || _disposed) return;
    final now = DateTime.now();
    if (periodic &&
        _lastRefresh != null &&
        now.difference(_lastRefresh!) < const Duration(seconds: 60)) {
      return;
    }
    _lastRefresh = now;
    final ticket = ++_revision;
    try {
      final result = await api.request(conn, 'for-you');
      if (_disposed || ticket != _revision) return;
      final files = (result['materials'] as List)
          .cast<Json>()
          .map(SupportMaterial.fromJson)
          .toList();
      final work = (result['focuses'] as List)
          .cast<Json>()
          .map(SupportFocus.fromJson)
          .toList();
      materials = files;
      focuses = work;
      enabled = result['enabled'] == true;
      loaded = true;
      failed = false;
    } catch (_) {
      if (_disposed || ticket != _revision) return;
      failed = true;
    }
    notifyListeners();
  }

  String _id(String value) {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(value)) {
      throw const FormatException();
    }
    return value;
  }

  Future<({String text, List<MaterialFile> files})> open(
    SupportMaterial material,
  ) async {
    final conn = _connection!;
    final result = await api.request(
      conn,
      'for-you/materials/${_id(material.id)}/read',
      body: {},
    );
    if (_disposed || conn != _connection) {
      throw StateError('Connection changed');
    }
    final content = result['content'] as String;
    if (result['version'] != null && result['version'] != material.version) {
      throw StateError('Material changed');
    }
    final attachments = (result['attachments'] as List? ?? const [])
        .cast<Json>()
        .map(MaterialFile.fromJson)
        .toList();
    _revision++;
    for (final item in materials) {
      if (item.id == material.id) item.read = true;
    }
    notifyListeners();
    return (text: content, files: attachments);
  }

  Future<List<MaterialAnnotation>> annotations(
    SupportMaterial file, {
    required Object? connectionKey,
    Json? change,
  }) async {
    final conn = _connection;
    if (_disposed ||
        conn == null ||
        conn != connectionKey ||
        !materials.any((m) => m.id == file.id && m.version == file.version)) {
      throw StateError('Material changed');
    }
    final result = await api.request(
      conn,
      'for-you/materials/${_id(file.id)}/annotations',
      body: change == null ? null : {'change': change},
    );
    if (_disposed || conn != _connection) {
      throw StateError('Connection changed');
    }
    return (result['annotations'] as List)
        .cast<Json>()
        .map(MaterialAnnotation.fromJson)
        .toList();
  }

  Future<void> toggle(Object entry) async {
    final conn = _connection!;
    final path = switch (entry) {
      SupportMaterial m =>
        'materials/${_id(m.id)}/${m.archived ? "restore" : "archive"}',
      SupportFocus f =>
        'focuses/${_id(f.id)}/${f.version}/${f.paused ? "resume" : "pause"}',
      _ => throw ArgumentError(),
    };
    try {
      await api.request(conn, 'for-you/$path', body: {});
    } finally {
      if (!_disposed && conn == _connection) await refresh();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopDownloads();
    super.dispose();
  }
}

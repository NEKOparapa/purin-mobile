import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart'
    show ChangeNotifier, ThemeMode, ValueNotifier;
import '../l10n/app_language.dart';
import 'agent_api.dart';
import 'mobile_terminal_tools.dart';
import 'mobile_connectors.dart';
import 'device_inbox.dart';
import 'for_you.dart';
import 'chat_history.dart';
import 'mobile_store.dart';
import 'mobile_signals.dart';
import 'mobile_screenshots.dart';
import 'question.dart';

class MobileSession extends ChangeNotifier {
  MobileSession(
    this.store,
    this.api, {
    MobileSignals? signals,
    MobileScreenshots? screenshots,
    MobileConnectors? connectors,
  }) : signals = signals ?? MobileSignals(),
       screenshots = screenshots ?? MobileScreenshots(),
       connectors = connectors ?? MobileConnectors();
  final MobileStore store;
  String? installation;
  final AgentApi api;
  late final inbox = DeviceInbox(api);
  late final forYou = ForYouFeed(api);
  final MobileSignals signals;
  final MobileScreenshots screenshots;
  final MobileConnectors connectors;
  bool connectorSupported(MobileConnector item) =>
      item.platform == connectors.platform;
  bool connectorEnabled(MobileConnector item) =>
      connectorSupported(item) && _tools.selected.contains(item);
  bool connectorGranted(MobileConnector item) =>
      connectorSupported(item) && _tools.access[item.key] == true;

  Future<String?> setMobileConnector(MobileConnector item, bool enabled) async {
    final conn = connection;
    if (!connectorSupported(item)) {
      return language.value.text('此连接器仅可在 {0} 设备上启用。', [item.platform.label]);
    }
    if (!canEnableConnectors || conn == null) {
      return language.value.text('请先通过 HTTPS 或本机回环地址连接服务。');
    }
    if (enabled && !await connectors.authorize(item, conn.scope)) {
      return item == MobileConnector.sms
          ? language.value.text('系统未授予短信读取权限。部分安装渠道限制此权限。')
          : connectors.platform == ConnectorPlatform.ios
          ? language.value.text('尚未获得授权，可在 iPhone 的「设置 → 隐私与安全性」中调整。')
          : language.value.text('尚未获得系统授权。');
    }
    String? issue;
    await _run(() async {
      if (connection != conn) {
        issue = language.value.text('连接已更改，请重试。');
        return;
      }
      final previous = _tools.toJson();
      if (enabled) {
        _tools.selected.add(item);
      } else {
        _tools.disableConnector(item);
      }
      try {
        await _save();
      } catch (_) {
        _tools = MobileTerminalTools(previous, connectors.platform);
        issue = language.value.text('无法保存连接器设置，请重试。');
        return;
      }
      try {
        if (!enabled && item == MobileConnector.files) {
          await connectors.releaseFolder(conn.scope);
        }
      } finally {
        _notify();
        await _pollConnectors();
        issue = _tools.error;
      }
    });
    return issue;
  }

  late var _tools = MobileTerminalTools({}, connectors.platform);
  bool get canEnableConnectors =>
      connectors.platform != ConnectorPlatform.unsupported &&
      connection != null &&
      secureToolConnection(connection!);
  String? get connectorError => _tools.error;
  bool screenshotsEnabled = false;
  int pendingScreenshots = 0;
  String screenshotAccess = 'unsupported';
  String? screenshotError;
  final language = ValueNotifier(AppLanguage.chinese);

  Future<void> restoreLanguage() async {
    try {
      final saved = await store.readLanguage();
      if (!_disposed) language.value = saved;
    } catch (_) {
      if (!_disposed) language.value = AppLanguage.chinese;
    }
  }

  Future<void> setLanguage(AppLanguage next) async {
    await store.saveLanguage(next);
    if (!_disposed) language.value = next;
  }

  final themeMode = ValueNotifier(ThemeMode.light);

  Future<void> restoreTheme() async {
    try {
      final mode = await store.readTheme();
      if (!_disposed) {
        themeMode.value = mode == ThemeMode.dark
            ? ThemeMode.dark
            : ThemeMode.light;
      }
    } catch (e) {
      // A missing or unreadable appearance preference must not block startup.
      if (!_disposed) themeMode.value = ThemeMode.light;
    }
  }

  Future<void> setTheme(ThemeMode mode) async {
    final next = mode == ThemeMode.dark ? ThemeMode.dark : ThemeMode.light;
    await store.saveTheme(next);
    if (!_disposed) themeMode.value = next;
  }

  Connection? connection;
  String? _systemDeviceName;
  var _history = ChatHistory();
  bool get chatHistoryLoaded => _history.loaded;
  List<Json> _serverMessages = [];
  List<Json> _outgoing = [];
  final Map<String, Json> _answers = {};
  Future<List<Json>>? _readingDialogue;
  Timer? _answerTimer;
  DateTime? _answerStart;
  ({String id, String? job})? get pendingIslandReply {
    for (final entry in _outgoing.reversed) {
      if (const {'sending', 'queued', 'running'}.contains(entry['status'])) {
        return (id: entry['id'] as String, job: entry['job'] as String?);
      }
    }
    return null;
  }

  List<PendingQuestion> questions = [];
  List<Json> get messages {
    if (_outgoing.isEmpty && _answers.isEmpty) return _serverMessages;
    final byEvent = {
      for (final m in _outgoing)
        if (m['event_id'] != null) m['event_id']: m,
    };
    final serverIds = {for (final m in _serverMessages) m['id']};
    return [
      for (final row in _serverMessages)
        if (byEvent.containsKey(row['id']))
          {...row, 'status': byEvent[row['id']]!['status']}
        else
          row,
      for (final m in _outgoing)
        if (!serverIds.contains(m['event_id'])) m,
      ..._answers.values,
    ];
  }

  List<Json> pending = [];
  bool collecting = false;
  bool locationEnabled = false;
  bool networkEnabled = false;
  bool get usageEnabled => collecting && screenshots.platform == 'android';
  String locationAccess = 'unsupported', usageAccess = 'unsupported';
  bool backgroundLocation = false;
  bool backgroundUsage = false;
  int _pendingUsage = 0;
  int get pendingCollectionCount => pending.length + _pendingUsage;
  String? signalError;
  final _unacknowledged = <String>{};
  String? lastLocationLabel, lastUsageLabel;
  bool ready = false;
  String? error;
  String? collectionError;
  String? lastActivity;
  String? lastUpload;
  String _page = '主页';
  bool _foreground = true;
  bool _disposed = false;
  bool _syncing = false;
  Future<void> _tail = Future.value();
  Timer? _timer;

  // All changes to the outbox, chat and active deviceId share one ordered writer.
  Future<void> _run(Future<void> Function() action) {
    return _tail = _tail.then((_) async {
      if (_disposed) return;
      try {
        await action();
      } catch (e) {
        error = e.toString();
      } finally {
        _notify();
      }
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    signals.onLocationReady(
      () => _run(() async {
        if (!ready || connection == null || !locationEnabled) return;
        await _readSignals();
        await _flushCollection();
      }),
    );
    screenshots.onChange(() => unawaited(_run(_configureScreenshots)));
    await _run(() async {
      try {
        installation = await store.installationId();
        var saved = await store.connection();
        if (saved != null) {
          if (saved.installation != installation) {
            saved = Connection(
              saved.url,
              saved.deviceId,
              saved.token,
              installation: installation,
              name: saved.deviceName,
              followsSystemName: saved.followsSystemName,
            );
            await store.saveConnection(saved);
          }
          await _load(saved);
        } else {
          await _refreshSignals();
          await _configureScreenshots();
        }
      } finally {
        ready = true;
      }
    });
    _armTimer();
    if (connection != null) {
      _observe();
      await sync();
    }
  }

  Future<void> _load(Connection value) async {
    final saved = await store.history(value.scope);
    final outbox = List<Json>.from(
      saved['pending'] ?? [],
    ).where((event) => event['path'] == 'perceptions').toList();
    _history = ChatHistory();
    _serverMessages = [];
    _answers.clear();
    _answerTimer?.cancel();
    _readingDialogue = null;
    _outgoing = List<Json>.from(saved['outgoing'] ?? [])
        .where(
          (row) =>
              row['role'] == 'user' &&
              row['event_id'] == null &&
              ['sending', 'unsent'].contains(row['status']),
        )
        .toList();
    for (final entry in _outgoing) {
      if (entry['status'] == 'sending' && entry['job'] == null) {
        entry['status'] = 'unsent';
      }
    }
    pending = outbox;
    _tools = MobileTerminalTools(
      saved['terminalTools'] as Json? ?? {},
      connectors.platform,
    );
    collecting = saved['foregroundActivityEnabled'] == true;
    locationEnabled = saved['locationEnabled'] == true;
    networkEnabled = saved['networkEnabled'] == true;
    screenshotsEnabled =
        screenshots.supported && saved['screenshotsEnabled'] == true;
    screenshotError = null;
    lastUsageLabel = saved['lastUsageLabel'];
    lastLocationLabel = saved['locationFixLabel'];
    _unacknowledged
      ..clear()
      ..addAll(List<String>.from(saved['nativeReceipts'] ?? []));
    lastActivity = saved['lastActivity'];
    lastUpload = saved['lastUpload'];
    collectionError = null;
    questions = [];
    connection = value;
    inbox.connect(value);
    forYou.connect(value);
    await _refreshSignals();
    await _configureScreenshots();
  }

  // Verify credentials without acknowledging or consuming any output.
  Future<bool> configure(Connection value) async {
    var ok = false;
    await _run(() async {
      await api.request(value, 'devices/self', body: {});
      await store.saveConnection(value);
      await _load(value);
      error = null;
      ok = true;
    });
    if (ok) {
      _armTimer();
      _observe();
      unawaited(sync());
    }
    return ok;
  }

  Future<void> _save() => store.saveHistory(connection!.scope, {
    'outgoing': _outgoing.where((entry) => entry['event_id'] == null).toList(),
    'pending': pending,
    'terminalTools': _tools.toJson(),
    'foregroundActivityEnabled': collecting,
    'locationEnabled': locationEnabled,
    'networkEnabled': networkEnabled,
    'screenshotsEnabled': screenshotsEnabled,
    'lastUsageLabel': lastUsageLabel,
    'locationFixLabel': lastLocationLabel,
    'nativeReceipts': _unacknowledged.toList(),
    'lastActivity': lastActivity,
    'lastUpload': lastUpload,
  });

  void _armTimer() {
    _timer?.cancel();
    if (!_disposed && _foreground && connection != null) {
      _timer = Timer.periodic(const Duration(seconds: 4), (_) => sync());
    }
  }

  void foreground(bool active) {
    if (_foreground == active) return;
    _foreground = active;
    inbox.foreground = active;
    if (active) unawaited(inbox.refreshPermission());
    _armTimer();
    _observe();
    if (active && connection != null) unawaited(sync());
  }

  void page(String name) {
    if (_page == name) return;
    _page = name;
    _observe();
  }

  Future<void> send(
    String text, {
    List<String> images = const [],
    List<String> imageNames = const [],
    List<Json> documents = const [],
    Connection? expectedConnection,
  }) async {
    final target = expectedConnection ?? connection;
    if (target == null) throw StateError(language.value.text('请先连接设备'));
    if (images.length + documents.length > 4 ||
        images.length != imageNames.length) {
      throw FormatException(language.value.text('每条消息最多可添加 4 个附件'));
    }
    final message = text.trim();
    if (message.isEmpty && images.isEmpty && documents.isEmpty) return;
    var saved = false;
    await _run(() async {
      if (connection != target) {
        throw StateError(language.value.text('设备连接已更改，请重新发送'));
      }
      final entry = <String, dynamic>{
        'id': newEventId(),
        'role': 'user',
        'text': message.isNotEmpty
            ? message
            : documents.isNotEmpty
            ? language.value.text('请阅读附件。')
            : language.value.text('请描述图片内容。'),
        if (images.isNotEmpty) 'images': images,
        if (imageNames.isNotEmpty) 'image_names': imageNames,
        if (documents.isNotEmpty) 'documents': documents,
        'status': 'sending',
      };
      _outgoing.add(entry);
      try {
        await _save();
      } catch (_) {
        _outgoing.remove(entry);
        rethrow;
      }
      saved = true;
      _notify();
      await _submit(entry);
    });
    if (!saved) throw StateError(error ?? language.value.text('消息未保存，请重试'));
  }

  Future<void> retry(Json entry) => _run(() async {
    if (_outgoing.contains(entry) && entry['job'] == null) await _submit(entry);
  });

  Future<void> _refreshQuestions(Connection conn) async {
    final page = await api.request(conn, 'questions?status=pending&limit=20');
    final raw = (page['items'] as List? ?? const []).cast<Json>();
    questions = [for (final row in raw) PendingQuestion.fromJson(row)];
  }

  Future<void> answerQuestion(
    String id, {
    List<String> selectedOptions = const [],
    String answerText = '',
  }) async {
    final conn = connection;
    if (conn == null) throw StateError(language.value.text('请先连接设备'));
    if (_answers.containsKey(id)) return;
    final text = [
      selectedOptions.join('、'),
      answerText.trim(),
    ].where((part) => part.isNotEmpty).join('\n');
    if (text.isEmpty) throw StateError(language.value.text('请至少选择一个选项或填写回答内容'));
    // Transient bubble only. It must never be retried as an ordinary POST /messages.
    _answers[id] = {
      'id': '$id:answered',
      'role': 'user',
      'answer_to': id,
      'text': text,
      'status': 'sending',
      'occurred_at': DateTime.now().toUtc().toIso8601String(),
    };
    _notify();
    try {
      final item = await api.request(
        conn,
        'questions/${Uri.encodeComponent(id)}/answer',
        body: {
          'selected_options': selectedOptions,
          'answer_text': answerText.trim(),
        },
      );
      if (_disposed || connection != conn) return;
      _answers[id]?['status'] = 'queued';
      _resolveCard(id, item);
      _answerStart = DateTime.now();
      _answerTimer?.cancel();
      unawaited(_followAnswers(conn));
    } catch (e) {
      if (_disposed || connection != conn) return;
      _answers.remove(id);
      _notify();
      unawaited(sync());
      if (e is ApiError && e.status == 409) {
        throw StateError(language.value.text('该提问已在其他设备处理'));
      }
      if (e is ApiError && e.status == 400) {
        throw StateError(language.value.text('请至少选择一个选项或填写回答内容'));
      }
      rethrow;
    }
  }

  void _resolveCard(String id, Json item) {
    questions = questions.where((q) => q.id != id).toList();
    _serverMessages = [
      for (final row in _serverMessages)
        if (row['question']?['id'] == id) {...row, 'question': item} else row,
    ];
    _notify();
  }

  Future<void> _followAnswers(Connection conn) async {
    if (_disposed || connection != conn || !_foreground) return;
    try {
      await _readDialogue(conn);
    } on Exception {
      // Transient network failures are retried by the normal sync as well.
    }
    if (_disposed || connection != conn || !_foreground) return;
    final seconds = DateTime.now().difference(_answerStart!).inSeconds;
    if (seconds >= 30) {
      _answers.removeWhere((_, row) => row['status'] == 'queued');
      _notify();
      return;
    }
    if (_answers.isEmpty &&
        !_serverMessages.any(
          (row) =>
              row['answer_to'] != null &&
              const {'running', 'queued'}.contains(row['status']),
        )) {
      return;
    }
    _answerTimer?.cancel();
    _answerTimer = Timer(
      Duration(milliseconds: seconds < 8 ? 450 : 1100),
      () => _followAnswers(conn),
    );
  }

  Future<void> dismissQuestion(String id) async {
    final conn = connection;
    if (conn == null) throw StateError(language.value.text('请先连接设备'));
    try {
      final item = await api.request(
        conn,
        'questions/${Uri.encodeComponent(id)}/dismiss',
        body: const {},
      );
      if (_disposed || connection != conn) return;
      _resolveCard(id, item);
      unawaited(sync());
    } on ApiError catch (e) {
      if (e.status == 409 && !_disposed && connection == conn) {
        unawaited(sync());
        questions = questions.where((q) => q.id != id).toList();
        _notify();
        throw StateError(language.value.text('该提问已在其他设备处理'));
      }
      rethrow;
    }
  }

  Future<void> _submit(Json entry) async {
    try {
      final result = await api.request(
        connection!,
        (entry['images'] as List?)?.isNotEmpty == true
            ? 'messages/images'
            : 'messages',
        body: {
          'message_id': entry['id'],
          'text': entry['text'],
          for (final key in ['images', 'image_names', 'documents'])
            if (entry[key] != null) key: entry[key],
        },
      );
      entry['event_id'] = result['event_id'] as String;
      entry['job'] = result['job_id'] as String?;
      entry['status'] = 'queued';
      error = null;
    } catch (e) {
      entry['status'] = 'unsent';
      error = e.toString();
    }
    await _save();
  }

  Future<void> sync() async {
    if (connection == null || _disposed) return;
    // A slow history or media upload must not delay time-sensitive reminders.
    if (_foreground) {
      unawaited(inbox.poll());
      unawaited(forYou.refresh(periodic: true));
    }
    if (_syncing) return;
    _syncing = true;
    try {
      await _run(() async {
        final conn = connection!;
        await _refreshSignals();
        await _readSignals();
        await _configureScreenshots();
        try {
          await _refreshChat(conn);
          await _refreshQuestions(conn);
          final outputs = await api.request(conn, 'outputs?limit=100');
          for (final row in (outputs['outputs'] as List).cast<Json>()) {
            if (row['status'] == 'pending' &&
                _serverMessages.any(
                  (m) =>
                      m['id'] == row['output_id'] && m['role'] == 'assistant',
                )) {
              await api.request(
                conn,
                'outputs/${Uri.encodeComponent(row['output_id'])}/ack',
                body: {},
              );
            }
          }
          final systemName = _systemDeviceName;
          final updated = systemName == null
              ? null
              : conn.withSystemName(systemName);
          if (updated != null) {
            if (updated.deviceName != conn.deviceName) {
              await api.request(updated, 'devices/self', body: {});
            }
            await store.saveConnection(updated);
            connection = updated;
            inbox.connection = updated;
          }
          error = null;
        } finally {
          await _flushCollection();
        }
      });
      if (connectors.platform != ConnectorPlatform.unsupported && _foreground) {
        await _run(_pollConnectors);
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _pollConnectors() async {
    final conn = connection;
    if (conn == null) return;
    await _tools.poll(
      api,
      conn,
      connectors,
      _save,
      () => _foreground && !_disposed,
    );
  }

  Future<void> _readDialogue(Connection conn) async {
    final read = _readingDialogue ??= _history.read(api, conn);
    try {
      final rows = await read;
      if (_disposed ||
          connection != conn ||
          !identical(_readingDialogue, read)) {
        return;
      }
      for (final row in rows) {
        _answers.remove(row['answer_to']);
      }
      _serverMessages = rows;
      _notify();
    } finally {
      if (identical(_readingDialogue, read)) _readingDialogue = null;
    }
  }

  Future<void> _refreshChat(Connection conn) async {
    await _readDialogue(conn);
    final rows = _serverMessages;
    if (_outgoing.isEmpty) return;
    final eventIds = {for (final row in rows) row['id']};
    final accepted = {
      for (final row in rows)
        if (row['role'] == 'user' && row['device_id'] == conn.deviceId)
          row['message_id'],
    };
    var changed = false;
    for (final entry in _outgoing.toList()) {
      final eventId = entry['event_id'];
      if (eventId == null) {
        if (!accepted.contains(entry['id'])) continue;
      } else if (eventIds.contains(eventId) && entry['job'] != null) {
        // Preserve delivery feedback for our own running jobs while the
        // server event is present. A backend reset retires it immediately.
        if (!['queued', 'running'].contains(entry['status'])) continue;
        try {
          final job = Uri.encodeComponent(entry['job'] as String);
          final result = await api.request(conn, 'jobs/$job');
          final status = result['status'] as String;
          if (status != 'completed') {
            if (status != entry['status']) {
              entry['status'] = status;
              changed = true;
            }
            continue;
          }
        } on ApiError catch (e) {
          if (e.status != 404) rethrow;
        }
      }
      _outgoing.remove(entry);
      changed = true;
    }
    if (changed) await _save();
  }

  Future<void> _refreshSignals() async {
    try {
      final status = await signals.configure(
        connection?.scope ?? '',
        locationEnabled,
        usageEnabled,
        network: networkEnabled,
      );
      locationAccess = status['location'] ?? 'unsupported';
      _systemDeviceName = status['systemDeviceName'] as String?;
      usageAccess = status['usage'] ?? 'unsupported';
      backgroundLocation = status['backgroundLocation'] == true;
      backgroundUsage = status['usageServiceRunning'] == true;
      _pendingUsage = status['usagePending'] as int? ?? 0;
      if (status['locationLatest'] case final String raw) {
        final fix = LocationFix.fromRecord(jsonDecode(raw) as Json);
        if (fix != null) {
          lastLocationLabel = language.value.text('定位误差约 {0} 米', [
            fix.accuracy.ceil(),
          ]);
        }
      }
      if (usageEnabled && usageAccess == 'granted') {
        if (status['usageLatest'] case final String latest) {
          final usage = AppUsage.fromRecord(jsonDecode(latest) as Json);
          if (usage != null) lastUsageLabel = usage.description;
        }
        if (status['usageUploadedAt'] case final int millis) {
          final uploaded = DateTime.fromMillisecondsSinceEpoch(millis);
          final previous = DateTime.tryParse(lastUpload ?? '');
          if (previous == null || uploaded.isAfter(previous)) {
            lastUpload = uploaded.toIso8601String();
          }
        }
      }
      // Reconcile with OS revocation before any upload, including a restart offline.
      final count = pending.length;
      bool changed = false;
      if (locationAccess != 'granted' && locationAccess != 'disabled') {
        pending.removeWhere((e) => e['source'] == 'location');
        if (lastLocationLabel != null) {
          lastLocationLabel = null;
          changed = true;
        }
      }
      if (usageAccess != 'granted') {
        pending.removeWhere((e) => e['source'] == 'usage');
      }
      if ((pending.length != count || changed) && connection != null) {
        await _save();
      }
      signalError = null;
    } catch (e) {
      locationAccess = usageAccess = 'unknown';
      backgroundLocation = false;
      backgroundUsage = false;
      _pendingUsage = 0;
      signalError = language.value.text('无法读取系统采集状态：{0}', [e]);
    }
  }

  Future<void> setNetworkEnabled(bool enabled) => _run(() async {
    if (connection == null || (enabled && !locationEnabled)) return;
    networkEnabled = enabled;
    await _save();
    await _refreshSignals();
  });

  Future<void> setSignalEnabled(String source, bool enabled) => _run(() async {
    if (connection == null || !['usage', 'location'].contains(source)) return;
    if (source == 'location') {
      locationEnabled = enabled;
      if (!enabled) lastLocationLabel = null;
    } else {
      collecting = enabled;
      lastActivity = null;
      if (!enabled) {
        lastUsageLabel = null;
        collectionError = null;
        pending.removeWhere(
          (e) => e['body']?['state_key'] == 'mobile.app_activity',
        );
      }
      if (!enabled && screenshots.supported && screenshotsEnabled) {
        screenshotsEnabled = false;
      }
    }
    if (!enabled) pending.removeWhere((e) => e['source'] == source);
    await _save();
    await _refreshSignals();
    if (source == 'usage') await _configureScreenshots();
    if (!enabled) return;
    if (source == 'usage') {
      await _recordActivity(_activity, DateTime.now().toUtc());
    }
    final access = source == 'location' ? locationAccess : usageAccess;
    if (access == 'denied') await _requestSignal(source);
    await _readSignals();
    await _flushCollection();
  });

  Future<void> _configureScreenshots() async {
    if (!screenshots.supported) {
      screenshotAccess = 'unsupported';
      pendingScreenshots = 0;
      return;
    }
    try {
      final requiresUsage = !usageEnabled;
      final result = await screenshots.configure(
        connection?.scope ?? '',
        screenshotsEnabled && !requiresUsage,
      );
      screenshotAccess = requiresUsage
          ? 'usageRequired'
          : result['access'] as String;
      pendingScreenshots = result['pending'] as int? ?? 0;
    } catch (e) {
      screenshotAccess = 'unavailable';
      pendingScreenshots = 0;
      screenshotError = language.value.text('无法连接系统截屏服务：{0}', [e]);
    }
  }

  Future<void> setScreenshots(bool enabled) async {
    if (!screenshots.supported) return;
    if (!enabled) {
      screenshotsEnabled = false;
      // Stop the native producer without waiting for an unrelated inbox request.
      unawaited(_configureScreenshots());
    }
    await _run(() async {
      if (connection == null) return;
      screenshotsEnabled = enabled;
      screenshotError = null;
      await _save();
      await _configureScreenshots();
      if (enabled && screenshotAccess == 'ready') {
        await _requestScreenshotSession();
      }
    });
  }

  Future<void> startScreenshotCapture() => _run(() async {
    if (connection == null || !screenshots.supported || !screenshotsEnabled) {
      return;
    }
    await _requestScreenshotSession();
  });

  Future<void> _requestScreenshotSession() async {
    screenshotError = null;
    try {
      await screenshots.request();
      await _configureScreenshots();
    } catch (e) {
      screenshotError = language.value.text('未能开始共享屏幕：{0}', [e]);
    }
  }

  Future<void> _requestSignal(String source) async {
    try {
      await signals.request(source);
      await _refreshSignals();
    } catch (e) {
      signalError = language.value.text('无法请求系统权限：{0}', [e]);
    }
  }

  Future<void> requestSignalAccess(String source) => _run(() async {
    if (connection == null ||
        (source == 'usage' ? !usageEnabled : !locationEnabled)) {
      return;
    }
    await _requestSignal(source);
    await _readSignals();
    await _flushCollection();
  });

  Future<void> openSignalSettings(String source) => _run(() async {
    try {
      await signals.settings(source);
    } catch (e) {
      signalError = language.value.text('无法打开系统设置：{0}', [e]);
    }
  });

  Future<void> _readSignals() async {
    final scope = connection?.scope;
    final location = locationEnabled && locationAccess == 'granted';
    final usage = usageEnabled && usageAccess == 'granted';
    if (scope == null || (!location && !usage)) return;
    try {
      final rows = await signals.read(scope);
      if (rows.isEmpty && _unacknowledged.isEmpty) return;
      for (final row in rows) {
        final id = row['id'] as String;
        if (_unacknowledged.contains(id)) continue;
        if (row['hasVisitScreenshot'] == true) {
          if (!usage || !screenshotsEnabled) continue;
          final observation = AppUsage.fromRecord(row);
          final frame = await screenshots.visitFrame(scope, id);
          final conn = connection;
          if (frame == null ||
              observation == null ||
              conn == null ||
              conn.scope != scope ||
              !screenshotsEnabled) {
            continue;
          }
          final receipt = await api.uploadAppVisit(
            conn,
            observation.perception,
            frame,
          );
          if (receipt['event_id'] is! String) {
            throw FormatException(language.value.text('截图缺少活动回执'));
          }
          lastUsageLabel = observation.description;
          _unacknowledged.add(id);
          continue;
        }
        _unacknowledged.add(id);
        final at = DateTime.fromMillisecondsSinceEpoch(
          row['at'] as int,
          isUtc: true,
        );
        if (location && row['source'] == 'location') {
          final fix = LocationFix.fromRecord(row);
          if (fix != null) {
            lastLocationLabel = language.value.text('定位误差约 {0} 米', [
              fix.accuracy.ceil(),
            ]);
            pending.add({
              'source': 'location',
              'path': 'perceptions',
              'body': fix.perception(id, at),
            });
          }
        } else if (usage && row['source'] == 'usage') {
          final observation = AppUsage.fromRecord(row);
          if (observation != null) {
            lastUsageLabel = observation.description;
            pending.add({
              'source': 'usage',
              'path': AppUsage.path,
              'body': observation.perception,
            });
          }
        }
      }
      // Commit the outbox and its receipts in one write before releasing native rows.
      await _save();
      await signals.ack(scope, _unacknowledged.toList());
      _unacknowledged.clear();
      await _save();
    } catch (e) {
      signalError = language.value.text('采集记录同步失败：{0}', [e]);
    }
  }

  String get _activity => _foreground ? '前台 · $_page' : '后台';
  void _observe() {
    if (!collecting || connection == null) return;
    final scope = connection!.scope;
    final activity = _activity;
    final observedAt = DateTime.now().toUtc();
    unawaited(
      _run(() async {
        if (collecting && connection?.scope == scope) {
          await _recordActivity(activity, observedAt);
        }
      }),
    );
  }

  Future<void> _recordActivity(String activity, DateTime observedAt) async {
    if (lastActivity == activity) return;
    lastActivity = activity;
    pending.add({
      'path': 'perceptions',
      'body': {
        'state_key': 'mobile.app_activity',
        'value': activity,
        'event_id': newEventId(),
        'occurred_at': observedAt.toIso8601String(),
      },
    });
    await _save();
    _notify();
    await _flushCollection();
  }

  Future<void> _flushCollection() async {
    if (pending.any((item) => item.containsKey('source'))) {
      await _refreshSignals();
    }
    for (final item in pending.toList()) {
      if (item['source'] == 'usage' &&
          (!usageEnabled || usageAccess != 'granted')) {
        continue;
      }
      if (item['source'] == 'location' &&
          (!locationEnabled || locationAccess != 'granted')) {
        continue;
      }
      try {
        await api.request(connection!, item['path'], body: item['body']);
        pending.remove(item);
        lastUpload = DateTime.now().toLocal().toIso8601String();
        await _save();
        collectionError = null;
      } catch (e) {
        collectionError = e.toString();
        break;
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _answerTimer?.cancel();
    signals.onLocationReady(null);
    screenshots.onChange(null);
    _timer?.cancel();
    language.dispose();
    themeMode.dispose();
    inbox.dispose();
    forYou.dispose();
    super.dispose();
  }
}

// Run by Purin/tools/check_clients.py using the standalone Dart SDK.
import 'dart:convert';
import 'dart:io';
import 'package:purin_mobile/data/agent_api.dart';
import 'package:purin_mobile/data/chat_history.dart';
import 'package:purin_mobile/data/question.dart';
import 'package:purin_mobile/data/signal_perceptions.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> main() async {
  final url = Platform.environment['PURIN_TEST_URL'];
  check(url != null, 'Run through the backend tools/check_clients.py fixture');
  final connection = Connection(url!, 'mobile-test', 'test-token-mobile-test');
  // An API suffix used as a service root used to produce /v1/v1/... and HTTP 404.
  for (final suffix in ['/v1', '/v1/', '/unexpected/path']) {
    var rejected = false;
    try {
      Connection('$url$suffix', 'mobile-test', 'test-token-mobile-test');
    } on FormatException {
      rejected = true;
    }
    check(rejected, 'Non-root service address must be rejected: $suffix');
  }
  check(
    Connection('$url/', 'mobile-test', 'token').url == url,
    'A trailing slash must normalize to the service root',
  );
  final api = AgentApi();
  final body = {'message_id': 'mobile-smoke-message', 'text': 'mobile hello'};
  final receipt = await api.request(connection, 'messages', body: body);
  final online = await api.onlineDevices(connection);
  check(
    online.any((item) => item.deviceId == 'mobile-test' && item.isCurrent),
    'Online devices endpoint must include the authenticated current device',
  );
  final duplicate = await api.request(connection, 'messages', body: body);
  check(
    duplicate['duplicate'] == true && duplicate['job_id'] == receipt['job_id'],
    'Message retries must be idempotent',
  );
  Json job = {};
  for (var attempt = 0; attempt < 100; attempt++) {
    job = await api.request(connection, 'jobs/${receipt['job_id']}');
    if (job['status'] == 'completed') break;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  check(job['status'] == 'completed', 'Mobile job must complete');
  final output = (job['outputs'] as List).first as Json;
  check(output['text'] == 'smoke reply', 'Output response shape changed');
  await api.request(connection, 'outputs/${output['output_id']}/ack', body: {});
  final history = await ChatHistory().read(api, connection);
  check(
    history.any((row) => row['text'] == 'mobile hello'),
    'Missing mobile input',
  );
  check(
    history.any((row) => row['text'] == 'desktop hello'),
    'Shared conversation was lost',
  );

  final endMs = DateTime.now().millisecondsSinceEpoch;
  final ended = DateTime.fromMillisecondsSinceEpoch(endMs, isUtc: true);
  final location = LocationFix.fromRecord({
    'lat': 31.2304,
    'lon': 121.4737,
    'accuracy': 12.0,
  })!;
  final fix = await api.request(
    connection,
    'perceptions',
    body: location.perception('mobile-perception', ended),
  );
  check(fix['event_id'] is String, 'Location upload failed');
  final usage = AppUsage.fromRecord({
    'id': 'mobile-visit-screenshot',
    'label': 'Contract Test',
    'package': 'dev.purin.test',
    'start': endMs - const Duration(minutes: 10).inMilliseconds,
    'end': endMs,
  })!;
  final visit = await api.uploadAppVisit(connection, usage.perception, {
    'at': endMs,
    'jpeg': base64Decode(Platform.environment['PURIN_TEST_JPEG']!),
  });
  check(visit['event_id'] is String, 'App visit screenshot upload failed');

  final page = await api.request(connection, 'notifications?limit=20');
  final notice = (page['items'] as List).cast<Json>().firstWhere(
    (row) => row['title'] == 'smoke-mobile-test',
  );
  await api.request(
    connection,
    'notifications/${notice['id']}/received',
    body: {},
  );
  await api.request(connection, 'notifications/${notice['id']}/read', body: {});
  final questions = await api.request(
    connection,
    'questions?status=pending&limit=20',
  );
  final question = (questions['items'] as List)
      .cast<Json>()
      .map(PendingQuestion.fromJson)
      .firstWhere((row) => row.title == 'smoke-mobile-test');
  check(question.options.contains('继续'), 'Question options changed');
  final answered = await api.request(
    connection,
    'questions/${question.id}/answer',
    body: {
      'selected_options': ['继续'],
      'answer_text': '',
    },
  );
  check(answered['status'] == 'answered', 'Question answer was not saved');
  try {
    await api.request(
      Connection(url, 'mobile-test', 'incorrect'),
      'outputs?limit=1',
    );
    throw StateError('Invalid credentials were accepted');
  } on ApiError catch (error) {
    check(
      error.status == 401,
      'Unexpected authentication status: ${error.status}',
    );
  }
  stdout.writeln(
    'Mobile: chat, shared history, perception, visit JPEG, notifications, questions OK',
  );
}

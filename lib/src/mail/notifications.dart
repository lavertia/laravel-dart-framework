import 'dart:convert';

import '../database/connection.dart';
import '../database/migrations.dart';
import '../database/query.dart';
import '../database/schema.dart';
import '../queue/contract.dart';
import 'mail.dart';

final class CreateNotifications extends Migration {
  const CreateNotifications();
  @override
  String get name => '0008_create_notifications';
  @override
  Future<void> up(DatabaseSession tx) async {
    final schema = Schema(tx);
    await schema.create('notifications', (t) {
      t.id();
      t.string('recipient', length: 128);
      t.string('notification_id', length: 128);
      t.string('title', length: 200);
      t.text('body');
      t.bigInteger('created_at_ms');
      t.bigInteger('read_at_ms', nullable: true);
      t.unique(['recipient', 'notification_id']);
    });
    await schema.index('notifications_recipient_idx', 'notifications', [
      'recipient',
      'read_at_ms',
      'created_at_ms',
    ]);
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('notifications');
}

final class NotificationMessage {
  NotificationMessage({
    required this.recipient,
    required this.title,
    required this.body,
    String? id,
    this.email,
  }) : id = QueueRules.id(id ?? jobRandomId()) {
    QueueRules.id(recipient);
    if (title.isEmpty ||
        title.length > 200 ||
        title.contains(RegExp(r'[\r\n\x00]')) ||
        utf8.encode(body).length > 16384)
      throw ArgumentError('Invalid notification.');
    if (email != null) MailMessage.validateAddress(email!);
  }
  final String id, recipient, title, body;
  final String? email;
}

abstract interface class NotificationChannel {
  Future<void> send(NotificationMessage message);
}

final class MailChannel implements NotificationChannel {
  const MailChannel(this.transport);
  final MailTransport transport;
  @override
  Future<void> send(NotificationMessage message) {
    final email = message.email;
    if (email == null)
      throw ArgumentError('Mail notification requires recipient email.');
    return transport.send(
      MailMessage(to: email, subject: message.title, text: message.body),
    );
  }
}

final class DatabaseChannel implements NotificationChannel {
  DatabaseChannel(this.connection, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final DatabaseConnection Function() connection;
  final DateTime Function() _clock;
  QueryBuilder _recipient(String recipient) => QueryBuilder(
    connection(),
    'notifications',
  ).where('recipient', QueueRules.id(recipient));

  @override
  Future<void> send(NotificationMessage message) async {
    final db = connection(), dialect = dialectOf(db);
    final params = List.generate(6, (i) => dialect.parameter(i + 1)).join(', ');
    await db.execute(
      'INSERT INTO notifications (recipient, notification_id, title, body, created_at_ms, read_at_ms) VALUES (' +
          params +
          ')' +
          (dialect == SqlDialect.mysql
              ? ' ON DUPLICATE KEY UPDATE notification_id = notification_id'
              : ' ON CONFLICT (recipient, notification_id) DO NOTHING'),
      parameters: [
        message.recipient,
        message.id,
        message.title,
        message.body,
        _clock().millisecondsSinceEpoch,
        null,
      ],
    );
  }

  /// Caller must derive recipient from authenticated identity, not input.
  Future<List<Row>> inbox(
    String recipient, {
    bool unreadOnly = false,
    int limit = 50,
  }) {
    var q = _recipient(recipient);
    if (unreadOnly) q = q.where('read_at_ms', null);
    return q
        .orderBy('created_at_ms', descending: true)
        .orderBy('id', descending: true)
        .limit(QueueRules.limit(limit))
        .get();
  }

  Future<bool> markRead(String recipient, String id) async =>
      await _recipient(recipient)
          .where('notification_id', QueueRules.id(id))
          .where('read_at_ms', null)
          .update({'read_at_ms': _clock().millisecondsSinceEpoch}) ==
      1;
  Future<int> unreadCount(String recipient) =>
      _recipient(recipient).where('read_at_ms', null).count();
}

/// Ordered explicit channels; a failure may leave earlier channels delivered.
/// Database channel deduplicates stable IDs; SMTP delivery is not exactly once.
final class NotificationService {
  NotificationService(Iterable<NotificationChannel> channels)
    : channels = List.unmodifiable(channels) {
    if (this.channels.isEmpty || this.channels.length > 8)
      throw ArgumentError('Invalid channels.');
  }
  final List<NotificationChannel> channels;
  Future<void> send(NotificationMessage message) async {
    for (final channel in channels) {
      await channel.send(message);
    }
  }
}

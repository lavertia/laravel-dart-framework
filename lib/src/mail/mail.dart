import 'dart:convert';

import 'package:mailer/mailer.dart' as smtp;
import 'package:mailer/smtp_server.dart';

import '../config.dart';
import '../container.dart';
import '../provider.dart';

final class MailMessage {
  MailMessage({
    required this.to,
    required this.subject,
    required this.text,
    this.html,
  }) {
    validateAddress(to);
    if (subject.isEmpty ||
        subject.length > 200 ||
        subject.contains(RegExp(r'[\r\n\x00]')) ||
        utf8.encode(text).length > 262144 ||
        (html != null && utf8.encode(html!).length > 262144)) {
      throw ArgumentError('Invalid mail content.');
    }
  }
  final String to, subject, text;
  final String? html;
  static void validateAddress(String value) {
    if (value.length > 191 ||
        !RegExp(
          r"^[A-Za-z0-9.!#$%&'*+/=?^_{}|~-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$",
        ).hasMatch(value)) {
      throw ArgumentError('Invalid mail address.');
    }
  }
}

abstract interface class MailTransport {
  Future<void> send(MailMessage message);
}

final class MailFailure implements Exception {
  const MailFailure();
  @override
  String toString() => 'Mail delivery failed or unavailable.';
}

final class SmtpConfig {
  SmtpConfig({
    required this.host,
    required this.from,
    this.port = 587,
    this.username,
    this.password,
    this.implicitTls = false,
    this.allowInsecureLoopback = false,
    this.maxConcurrent = 4,
  }) {
    MailMessage.validateAddress(from);
    if (host.isEmpty ||
        port < 1 ||
        port > 65535 ||
        maxConcurrent < 1 ||
        maxConcurrent > 32 ||
        (username == null) != (password == null) ||
        (username != null && (username!.isEmpty || password!.isEmpty)) ||
        (allowInsecureLoopback &&
            (!['127.0.0.1', '::1', 'localhost'].contains(host) ||
                username != null ||
                implicitTls)))
      throw const FormatException('Invalid SMTP configuration.');
  }
  final String host, from;
  final String? username, password;
  final int port, maxConcurrent;
  final bool implicitTls, allowInsecureLoopback;

  factory SmtpConfig.fromEnvironment(Environment env, {bool local = false}) {
    final mode = env.string('MAIL_TLS', fallback: 'starttls');
    if (!['starttls', 'implicit', 'local'].contains(mode) ||
        (mode == 'local' && !local)) {
      throw const FormatException(
        'MAIL_TLS must be starttls or implicit; local is development-only.',
      );
    }
    return SmtpConfig(
      host: env.string('MAIL_HOST', fallback: '127.0.0.1'),
      from: env.string('MAIL_FROM', fallback: ''),
      port: env.integer('MAIL_PORT', fallback: 587),
      username: env.get('MAIL_USERNAME'),
      password: env.get('MAIL_PASSWORD'),
      implicitTls: mode == 'implicit',
      allowInsecureLoopback: mode == 'local',
    );
  }
}

final class SmtpTransport implements MailTransport {
  SmtpTransport(this.config);
  final SmtpConfig config;
  int _active = 0;

  @override
  Future<void> send(MailMessage message) async {
    if (_active >= config.maxConcurrent) throw const MailFailure();
    _active++;
    try {
      final outgoing = smtp.Message()
        ..from = smtp.Address(config.from)
        ..recipients.add(message.to)
        ..subject = message.subject
        ..text = message.text
        ..html = message.html;
      await smtp.send(
        outgoing,
        SmtpServer(
          config.host,
          port: config.port,
          username: config.username,
          password: config.password,
          ssl: config.implicitTls,
          allowInsecure: config.allowInsecureLoopback,
          ignoreBadCertificate: false,
        ),
        timeout: const Duration(seconds: 15),
      );
    } catch (_) {
      // Never expose SMTP responses, recipients, or message contents.
      throw const MailFailure();
    } finally {
      _active--;
    }
  }
}

/// Explicit test double; do not use to retain production recovery secrets.
final class MemoryMailTransport implements MailTransport {
  final messages = <MailMessage>[];
  @override
  Future<void> send(MailMessage message) async {
    if (messages.length >= 100) throw const MailFailure();
    messages.add(message);
  }
}

final class MailServiceProvider extends ServiceProvider {
  const MailServiceProvider(this.transport);
  final MailTransport transport;
  @override
  void register(Container container, AppConfig config) =>
      container.instance<MailTransport>(transport);
}

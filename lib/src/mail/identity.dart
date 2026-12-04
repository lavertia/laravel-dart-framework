import '../auth/identity.dart';
import 'mail.dart';

/// Proof goes only to the configured mail recipient. Do not log this message,
/// enqueue its raw contents or put the proof in a server-side URL.
final class IdentityMailer {
  IdentityMailer(this.transport, String applicationUrl)
    : applicationUrl = Uri.parse(applicationUrl) {
    final u = this.applicationUrl;
    if (u.scheme != 'https' ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        u.hasQuery ||
        u.hasFragment) {
      throw ArgumentError(
        'Identity mail requires a fixed HTTPS application URL.',
      );
    }
  }
  final MailTransport transport;
  final Uri applicationUrl;

  Future<void> deliver(IdentityNotice notice) {
    final verify = notice.purpose == IdentityPurpose.verify;
    return transport.send(
      MailMessage(
        to: notice.email,
        subject: verify ? 'Verify your email' : 'Reset your password',
        text:
            (verify ? 'Verify your email' : 'Reset your password') +
            ' at ' +
            applicationUrl.toString() +
            '. Enter this one-time code and choose a new password:\n\n' +
            notice.token +
            '\n\nIf you did not request this, ignore this message.',
      ),
    );
  }
}

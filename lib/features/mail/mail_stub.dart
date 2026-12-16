import 'mail_models.dart';

/// Version web : un navigateur ne peut pas ouvrir de connexion IMAP. Les e-mails sont dans l'appli (Android, PC).
class MailService {
  static const supported = false;
  static Future<void> check(MailAccount a) async => throw UnsupportedError('web');
  static Future<MailAccount?> discover(String email, String password) async => null;
  static Future<List<MailItem>> inbox(MailAccount a, {int count = 40, String? query}) async => [];
  static Future<MailBatch> list(MailAccount a, {String folder = 'inbox', int count = 40, String? query, int? before}) async =>
      const MailBatch(<MailItem>[], null);
  static Future<Set<String>> folders(MailAccount a) async => {'inbox'};
  static Future<(int, List<MailItem>)> newSince(MailAccount a, int? lastUid) async => (lastUid ?? 0, <MailItem>[]);
  static Future<List<(String, String, int)>> frequentRecipients(MailAccount a, {int scan = 150}) async => [];
  static Future<MailItem> open(MailAccount a, MailItem m) async => m;
  static Future<void> act(MailAccount a, List<MailItem> items, String action) async => throw UnsupportedError('web');
  static Future<void> send(MailAccount a,
          {required List<String> to,
          List<String> cc = const [], required String subject, required String body, List<MailAttachment> files = const [], MailItem? replyTo}) async =>
      throw UnsupportedError('web');
}

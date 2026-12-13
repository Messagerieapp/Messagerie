/// Hors navigateur : rien (Android et PC ont leurs propres notifications).
class WebNotify {
  static bool get supported => false;
  static bool get tabHidden => false;
  static Future<void> askOnce() async {}
  static void show(String title, String body, {String? tag, void Function()? onClick}) {}
  static void setTitleCount(int unread) {}
}

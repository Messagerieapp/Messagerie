package fr.louis.modevoiture;

/** Un message à lire. Rien n'est écrit sur le téléphone. */
final class MessageVoiture {
  final String who, text, room, event;
  final int notif;
  final boolean canReply, test;

  MessageVoiture(String who, String text, String room, String event, int notif, boolean canReply, boolean test) {
    this.who = who;
    this.text = text;
    this.room = room;
    this.event = event;
    this.notif = notif;
    this.canReply = canReply;
    this.test = test;
  }

  String aloud() {
    return "Message de " + who + ". " + text;
  }
}

package fr.louis.modevoiture;

import android.content.Context;

/** Lit la file l'un après l'autre. Avec [Reponse] : propose de répondre après chaque message. */
final class Lecteur {
  interface Reponse {
    void show(MessageVoiture m);

    void ask(MessageVoiture m, Voix voix, Runnable then);
  }

  private final Context ctx;
  private final Reponse reponse;
  private final Voix voix;
  private Runnable end;
  private boolean closed = false;

  Lecteur(Context c, Reponse r) {
    ctx = c.getApplicationContext();
    reponse = r;
    voix = new Voix(ctx);
  }

  void run(Runnable whenDone) {
    end = whenDone;
    step();
  }

  private void step() {
    if (closed) return;
    MessageVoiture m = Voiture.next();
    if (m == null) {
      close();
      return;
    }
    // un appel a commencé, ou la voiture n'est plus reliée : on se tait
    if (!m.test && (Voiture.inCall(ctx) || !Voiture.inCar(ctx))) {
      step();
      return;
    }
    if (reponse != null) reponse.show(m);
    voix.say(m.aloud(), () -> {
      if (closed) return;
      if (reponse != null && m.canReply) reponse.ask(m, voix, this::step);
      else step();
    });
  }

  /** Tout arrêter (bouton Fermer) : les messages en attente ne sont pas lus. */
  void stop() {
    if (closed) return;
    while (Voiture.next() != null) { /* file vidée */ }
    close();
  }

  private void close() {
    if (closed) return;
    closed = true;
    voix.close();
    if (end != null) end.run();
  }
}

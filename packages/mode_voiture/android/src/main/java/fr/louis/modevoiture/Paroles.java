package fr.louis.modevoiture;

import java.text.Normalizer;
import java.util.Locale;

/** « Oui » et « non », dits de plusieurs façons. Dans le doute : ni l'un ni l'autre, donc rien ne part. */
final class Paroles {
  private Paroles() {}

  private static String clean(String s) {
    return Normalizer.normalize(s, Normalizer.Form.NFD).replaceAll("\\p{M}", "").toLowerCase(Locale.ROOT)
        .replaceAll("[^a-z ]", " ").replaceAll("\\s+", " ").trim();
  }

  static boolean isYes(String s) {
    return clean(s).matches("(oui|ouais|ok|okay|d accord|vas y|envoie|envoyer|parfait|c est bon)( (oui|ok|merci|envoie|vas y|c est bon|s il te plait|parfait))*");
  }

  static boolean isNo(String s) {
    return clean(s).matches("(non|rien|stop|annule|annuler|laisse|ignore|pas maintenant|plus tard)( (non|merci|tomber|c est bon|pas maintenant|plus tard))*");
  }
}

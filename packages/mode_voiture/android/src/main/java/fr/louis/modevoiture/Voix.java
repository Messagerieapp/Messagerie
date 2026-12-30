package fr.louis.modevoiture;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.os.Build;
import android.speech.tts.TextToSpeech;
import android.speech.tts.UtteranceProgressListener;
import java.util.Locale;

/** Voix du téléphone, en français. La musique baisse pendant la lecture. Toujours une fin, même en cas de panne. */
final class Voix {
  private final AudioManager am;
  private final AudioAttributes attrs = new AudioAttributes.Builder()
      .setUsage(AudioAttributes.USAGE_ASSISTANT)
      .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
      .build();
  private AudioFocusRequest focus;
  private TextToSpeech tts;
  private Boolean ready;
  private Runnable onReady;
  private Runnable after;
  private int turn = 0;

  Voix(Context c) {
    am = (AudioManager) c.getSystemService(Context.AUDIO_SERVICE);
    tts = new TextToSpeech(c.getApplicationContext(), status -> Voiture.main.post(() -> init(status)));
  }

  private void init(int status) {
    if (tts == null || ready != null) return;
    ready = status == TextToSpeech.SUCCESS;
    if (ready) {
      tts.setLanguage(Locale.FRANCE);
      tts.setAudioAttributes(attrs);
      tts.setOnUtteranceProgressListener(new UtteranceProgressListener() {
        @Override public void onStart(String id) {}
        @Override public void onDone(String id) { ended(id); }
        @Override public void onError(String id) { ended(id); }
      });
    }
    Runnable r = onReady;
    onReady = null;
    if (r != null) r.run();
  }

  private void ended(String id) {
    Voiture.main.post(() -> { if (id.equals("" + turn)) finish(); });
  }

  private void finish() {
    turn++;
    Runnable r = after;
    after = null;
    if (r != null) r.run();
  }

  void say(String text, Runnable then) {
    if (ready == null) {
      onReady = () -> say(text, then);
      Voiture.main.postDelayed(() -> { if (ready == null) init(TextToSpeech.ERROR); }, 6000);
      return;
    }
    if (!ready || tts == null) {
      then.run();
      return;
    }
    after = then;
    int mine = ++turn;
    takeFocus();
    if (tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "" + mine) != TextToSpeech.SUCCESS) {
      finish();
      return;
    }
    // filet : environ 12 caractères par seconde, avec de la marge
    Voiture.main.postDelayed(() -> { if (turn == mine) finish(); }, 8000 + text.length() * 120L);
  }

  private void takeFocus() {
    if (am == null || focus != null && Build.VERSION.SDK_INT >= 26) return;
    if (Build.VERSION.SDK_INT >= 26) {
      focus = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).setAudioAttributes(attrs).build();
      am.requestAudioFocus(focus);
    } else {
      am.requestAudioFocus(null, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK);
    }
  }

  void close() {
    turn++;
    after = null;
    onReady = null;
    if (am != null) {
      if (Build.VERSION.SDK_INT >= 26) {
        if (focus != null) am.abandonAudioFocusRequest(focus);
      } else {
        am.abandonAudioFocus(null);
      }
    }
    focus = null;
    if (tts != null) tts.shutdown();
    tts = null;
  }
}

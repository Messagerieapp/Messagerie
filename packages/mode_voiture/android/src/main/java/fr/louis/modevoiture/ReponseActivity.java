package fr.louis.modevoiture;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.speech.RecognitionListener;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;
import android.view.Gravity;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.Locale;

/** Bandeau en bas de l'écran pendant la lecture : le GPS reste visible derrière. Rien à toucher. */
public class ReponseActivity extends Activity implements Lecteur.Reponse {
  static boolean shown = false;

  private interface Heard {
    void on(String text); // null : rien entendu
  }

  private TextView title, state;
  private Lecteur lecteur;
  private SpeechRecognizer rec;
  private int listenId = 0;

  @Override
  protected void onCreate(Bundle b) {
    super.onCreate(b);
    shown = true;
    if (LectureService.running) { // la lecture simple a déjà pris le relais
      finish();
      return;
    }
    if (Build.VERSION.SDK_INT >= 27) {
      setShowWhenLocked(true);
      setTurnScreenOn(true);
    }
    getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        | WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL);
    float dp = getResources().getDisplayMetrics().density;
    int pad = (int) (20 * dp);
    LinearLayout box = new LinearLayout(this);
    box.setOrientation(LinearLayout.VERTICAL);
    box.setPadding(pad, pad, pad, pad * 2);
    GradientDrawable bg = new GradientDrawable();
    bg.setColor(Color.rgb(28, 28, 30));
    float r = 24 * dp;
    bg.setCornerRadii(new float[] {r, r, r, r, 0, 0, 0, 0});
    box.setBackground(bg);
    title = line(22, Color.WHITE);
    state = line(17, Color.rgb(190, 190, 195));
    Button close = new Button(this);
    close.setText("Fermer");
    close.setTextSize(18);
    close.setMinHeight((int) (60 * dp));
    close.setOnClickListener(v -> { if (lecteur != null) lecteur.stop(); });
    box.addView(title);
    box.addView(state);
    box.addView(close, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
    setContentView(box);
    getWindow().setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    getWindow().setGravity(Gravity.BOTTOM);
    lecteur = new Lecteur(this, this);
    lecteur.run(this::finish);
  }

  private TextView line(int size, int color) {
    TextView t = new TextView(this);
    t.setTextSize(size);
    t.setTextColor(color);
    t.setPadding(0, 0, 0, (int) (8 * getResources().getDisplayMetrics().density));
    return t;
  }

  @Override
  public void show(MessageVoiture m) {
    // le texte n'est pas affiché : l'écran peut être verrouillé
    title.setText("Message de " + m.who);
    state.setText("Lecture…");
  }

  @Override
  public void ask(MessageVoiture m, Voix voix, Runnable then) {
    voix.say("Tu veux répondre ? Dis ta réponse, ou non.", () -> dictate(m, voix, then, true));
  }

  private void dictate(MessageVoiture m, Voix voix, Runnable then, boolean again) {
    listen(text -> {
      if (text == null || Paroles.isNo(text)) {
        then.run();
        return;
      }
      state.setText("« " + text + " »");
      voix.say("J'envoie : " + text + ". Oui ou non ?", () -> listen(answer -> {
        if (answer != null && Paroles.isYes(answer)) {
          state.setText("Envoi…");
          Envoi.send(this, m, text, ok -> voix.say(ok
              ? (m.test ? "C'est un essai, rien n'est envoyé." : "Envoyé.")
              : "Le message n'est pas parti. Tu pourras répondre depuis l'appli.", then));
        } else if (answer != null && again) {
          voix.say("D'accord. Redis ta réponse, ou non.", () -> dictate(m, voix, then, false));
        } else {
          voix.say("Rien n'est envoyé.", then);
        }
      }));
    });
  }

  private void listen(Heard heard) {
    if (isFinishing() || isDestroyed()) return;
    state.setText("Je t'écoute…");
    int id = ++listenId;
    Heard once = text -> {
      if (id != listenId) return;
      listenId++;
      stopListening();
      heard.on(text);
    };
    try {
      micro(true);
      rec = SpeechRecognizer.createSpeechRecognizer(this);
      rec.setRecognitionListener(new RecognitionListener() {
        @Override public void onResults(Bundle b) {
          ArrayList<String> l = b.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION);
          String t = l == null || l.isEmpty() ? "" : l.get(0).trim();
          once.on(t.isEmpty() ? null : t);
        }
        @Override public void onError(int e) { once.on(null); }
        @Override public void onReadyForSpeech(Bundle b) {}
        @Override public void onBeginningOfSpeech() {}
        @Override public void onRmsChanged(float v) {}
        @Override public void onBufferReceived(byte[] b) {}
        @Override public void onEndOfSpeech() {}
        @Override public void onPartialResults(Bundle b) {}
        @Override public void onEvent(int t, Bundle b) {}
      });
      rec.startListening(new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
          .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
          .putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.FRANCE.toLanguageTag())
          .putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, getPackageName()));
      Voiture.main.postDelayed(() -> once.on(null), 30000);
    } catch (Exception e) {
      Voiture.main.post(() -> once.on(null));
    }
  }

  private void stopListening() {
    if (rec != null) {
      try {
        rec.destroy();
      } catch (Exception ignored) {
      }
      rec = null;
    }
    micro(false);
  }

  private static void micro(boolean busy) {
    try {
      if (Voiture.micro != null) Voiture.micro.busy(busy);
    } catch (Throwable ignored) {
    }
  }

  @Override
  protected void onDestroy() {
    listenId++;
    if (rec != null) stopListening();
    if (lecteur != null) lecteur.stop();
    super.onDestroy();
  }
}

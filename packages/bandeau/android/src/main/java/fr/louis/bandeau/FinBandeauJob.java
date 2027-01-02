package fr.louis.bandeau;

import android.app.job.JobParameters;
import android.app.job.JobService;
import android.os.Handler;
import android.os.Looper;

/** Garde l'appli éveillée jusqu'à la fin du bandeau (une minute au plus), puis le replie. */
public class FinBandeauJob extends JobService {
    @Override
    public boolean onStartJob(JobParameters p) {
        final int id = p.getExtras().getInt("id");
        final long at = p.getExtras().getLong("at");
        long ms = Math.max(0, Math.min(at - System.currentTimeMillis(), 60_000));
        new Handler(Looper.getMainLooper()).postDelayed(() -> {
            Bandeau.fin(getApplicationContext(), id, at);
            jobFinished(p, false);
        }, ms);
        return true;
    }

    @Override
    public boolean onStopJob(JobParameters p) {
        return false; // remplacée par un message plus récent, ou arrêtée par Android : le minuteur de l'appli reste
    }
}

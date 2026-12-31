package fr.louis.messagerie

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import java.io.File

/**
 * Vidéo trop lourde pour un réseau (Messenger : 25 Mo) : nouvelle version juste sous la limite, faite par la puce
 * vidéo du téléphone. La définition ne baisse que si la durée l'impose. L'original n'est jamais touché.
 * Trop longue pour rester regardable, format inconnu, puce occupée… → null : l'appli envoie alors un lien.
 */
@OptIn(UnstableApi::class)
object VideoShrink {
    private const val AUDIO_BPS = 256_000L

    /** Débit vidéo minimum acceptable, et petit côté de l'image correspondant. */
    private val STEPS = listOf(4_000_000L to 1080, 1_800_000L to 720, 900_000L to 540, 450_000L to 480)

    /** À appeler sur le fil principal ; [done] reçoit le chemin de la version allégée, ou null. */
    fun start(ctx: Context, path: String, max: Long, progress: (Double) -> Unit, done: (String?) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        Thread {
            val info = try { read(path) } catch (_: Throwable) { null }
            main.post {
                if (info == null || max <= 0) done(null)
                else encode(ctx, main, path, info, max, (max * 0.93 * 8000 / info.ms).toLong() - AUDIO_BPS, true, progress, done)
            }
        }.start()
    }

    private class Info(val ms: Long, val w: Int, val h: Int)

    private fun read(path: String): Info? {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            fun n(k: Int) = r.extractMetadata(k)?.toLongOrNull() ?: 0L
            val ms = n(MediaMetadataRetriever.METADATA_KEY_DURATION)
            val w = n(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH).toInt()
            val h = n(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT).toInt()
            if (ms <= 0 || w <= 0 || h <= 0) return null
            val turned = n(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) % 180 != 0L
            return if (turned) Info(ms, h, w) else Info(ms, w, h)
        } finally {
            try { r.release() } catch (_: Throwable) {}
        }
    }

    private fun encode(ctx: Context, main: Handler, path: String, info: Info, max: Long, bps: Long, again: Boolean,
                       progress: (Double) -> Unit, done: (String?) -> Unit) {
        val side = STEPS.firstOrNull { bps >= it.first }?.second
        if (side == null) { done(null); return }
        val dir = File(ctx.cacheDir, "video-allegee").apply { mkdirs() }
        // restes d'un envoi interrompu
        dir.listFiles()?.forEach { if (System.currentTimeMillis() - it.lastModified() > 24 * 3600_000L) it.delete() }
        val out = File(dir, "v${System.nanoTime()}.mp4")
        var over = false
        fun finish(result: String?) {
            if (over) return
            over = true
            if (result == null) out.delete()
            done(result)
        }
        try {
            val small = minOf(info.w, info.h)
            val effects = mutableListOf<Effect>()
            if (small > side) {
                val h = (info.h.toLong() * side / small).toInt()
                effects.add(Presentation.createForHeight(h - h % 2))
            }
            val item = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(path))))
                .setEffects(Effects(emptyList<AudioProcessor>(), effects))
                .build()
            // couleurs HDR du téléphone converties : lisibles partout, comme dans Messenger
            val composition = Composition.Builder(EditedMediaItemSequence.Builder(item).build())
                .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
                .build()
            val transformer = Transformer.Builder(ctx)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(
                    DefaultEncoderFactory.Builder(ctx)
                        .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(minOf(bps, 12_000_000L).toInt()).build())
                        .build())
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        val size = out.length()
                        when {
                            size in 1..max -> finish(out.absolutePath)
                            // la puce a dépassé le débit demandé : un seul nouvel essai, plus serré
                            again && size > max && !over -> {
                                over = true
                                out.delete()
                                encode(ctx, main, path, info, max, bps * max / size * 85 / 100, false, progress, done)
                            }
                            else -> finish(null)
                        }
                    }

                    override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) = finish(null)
                })
                .build()
            transformer.start(composition, out.absolutePath)
            val holder = ProgressHolder()
            main.post(object : Runnable {
                override fun run() {
                    if (over) return
                    if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) progress(holder.progress / 100.0)
                    main.postDelayed(this, 400)
                }
            })
        } catch (_: Throwable) {
            finish(null)
        }
    }
}

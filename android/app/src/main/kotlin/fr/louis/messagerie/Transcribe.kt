package fr.louis.messagerie

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import org.json.JSONObject
import org.vosk.LibVosk
import org.vosk.LogLevel
import org.vosk.Model
import org.vosk.Recognizer
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteOrder
import java.util.zip.ZipInputStream

/**
 * Vocal → texte, entièrement sur le téléphone : décodage du fichier audio (WhatsApp, Messenger, SMS…),
 * puis le modèle vocal français déjà utilisé par « Ok Claude » (téléchargé une fois s'il manque).
 */
object Transcribe {
    private const val MODEL_URL = "https://alphacephei.com/vosk/models/vosk-model-small-fr-0.22.zip"
    private const val MAX_SECONDS = 600
    @Volatile private var model: Model? = null

    @Synchronized
    fun run(ctx: Context, path: String): String {
        val m = model(ctx)
        val pcm = decode(path)
        val rec = Recognizer(m, 16000f)
        try {
            val parts = mutableListOf<String>()
            val chunk = 8000
            var i = 0
            while (i < pcm.size) {
                val n = minOf(chunk, pcm.size - i)
                if (rec.acceptWaveForm(pcm.copyOfRange(i, i + n), n)) {
                    JSONObject(rec.result).optString("text").takeIf { it.isNotBlank() }?.let { parts.add(it) }
                }
                i += n
            }
            JSONObject(rec.finalResult).optString("text").takeIf { it.isNotBlank() }?.let { parts.add(it) }
            val text = parts.joinToString(" ").trim()
            return if (text.isEmpty()) "" else text.replaceFirstChar { it.uppercase() }
        } finally {
            try { rec.close() } catch (_: Throwable) {}
        }
    }

    private fun model(ctx: Context): Model {
        model?.let { return it }
        // même dossier que « Ok Claude » : un seul téléchargement pour les deux
        val dir = File(ctx.filesDir, "vosk-fr")
        if (!File(root(dir), "am").exists()) download(ctx, dir)
        LibVosk.setLogLevel(LogLevel.WARNINGS)
        return Model(root(dir).absolutePath).also { model = it }
    }

    private fun root(dir: File): File =
        dir.listFiles()?.firstOrNull { it.isDirectory && File(it, "am").exists() } ?: dir

    private fun download(ctx: Context, dir: File) {
        val hs = ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.hs", null)?.trimEnd('/')
        var last: Throwable? = null
        for (u in listOfNotNull(hs?.let { "$it/app/vosk-fr.zip" }, MODEL_URL)) {
            try {
                val tmp = File(ctx.cacheDir, "vosk-t.zip")
                val c = URL(u).openConnection() as HttpURLConnection
                c.connectTimeout = 20_000; c.readTimeout = 60_000
                if (c.responseCode >= 400) throw IllegalStateException("model HTTP ${c.responseCode}")
                c.inputStream.use { input -> tmp.outputStream().use { input.copyTo(it) } }
                dir.deleteRecursively(); dir.mkdirs()
                ZipInputStream(tmp.inputStream()).use { zip ->
                    while (true) {
                        val e = zip.nextEntry ?: break
                        val f = File(dir, e.name)
                        if (!f.canonicalPath.startsWith(dir.canonicalPath)) continue
                        if (e.isDirectory) f.mkdirs() else {
                            f.parentFile?.mkdirs()
                            f.outputStream().use { zip.copyTo(it) }
                        }
                    }
                }
                tmp.delete()
                if (!File(root(dir), "am").exists()) throw IllegalStateException("model incomplet")
                return
            } catch (e: Throwable) {
                last = e
            }
        }
        throw IllegalStateException("model: ${last?.message}")
    }

    /** Fichier audio → PCM 16 bits mono 16 kHz (octets little-endian). */
    private fun decode(path: String): ByteArray {
        val ex = MediaExtractor()
        ex.setDataSource(path)
        val track = (0 until ex.trackCount).firstOrNull {
            ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: throw IllegalStateException("pas de piste audio")
        ex.selectTrack(track)
        val fmt = ex.getTrackFormat(track)
        val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(fmt, null, null, 0)
        codec.start()
        var rate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val mono = ShortList()
        val info = MediaCodec.BufferInfo()
        var inDone = false
        var outDone = false
        try {
            while (!outDone) {
                if (!inDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        val n = ex.readSampleData(buf, 0)
                        if (n < 0) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inDone = true
                        } else {
                            codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                } else if (o >= 0) {
                    val b = codec.getOutputBuffer(o)!!
                    b.position(info.offset)
                    b.limit(info.offset + info.size)
                    val sb = b.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                    val ch = channels.coerceAtLeast(1)
                    while (sb.remaining() >= ch) {
                        var sum = 0
                        repeat(ch) { sum += sb.get() }
                        mono.add((sum / ch).toShort())
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outDone = true
                    if (mono.size > rate.toLong() * MAX_SECONDS) outDone = true
                }
            }
        } finally {
            try { codec.stop() } catch (_: Throwable) {}
            codec.release()
            ex.release()
        }
        // rééchantillonnage linéaire vers 16 kHz
        val src = mono.size
        val outLen = (src.toLong() * 16000 / rate).toInt()
        val out = ByteArrayOutputStream(outLen * 2)
        val ratio = rate / 16000.0
        for (i in 0 until outLen) {
            val pos = i * ratio
            val a = pos.toInt().coerceAtMost(src - 1)
            val b = (a + 1).coerceAtMost(src - 1)
            val frac = pos - a
            val v = (mono[a] * (1 - frac) + mono[b] * frac).toInt()
            out.write(v and 0xff)
            out.write((v shr 8) and 0xff)
        }
        return out.toByteArray()
    }

    private class ShortList {
        private var data = ShortArray(1 shl 16)
        var size = 0
            private set
        fun add(v: Short) {
            if (size == data.size) data = data.copyOf(size * 2)
            data[size++] = v
        }
        operator fun get(i: Int): Short = data[i]
    }
}

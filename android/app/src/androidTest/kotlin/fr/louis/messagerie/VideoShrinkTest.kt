package fr.louis.messagerie

import android.media.MediaMetadataRetriever
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class VideoShrinkTest {
    private fun run(asset: String, max: Long): Triple<File?, String, Int> {
        val ins = InstrumentationRegistry.getInstrumentation()
        val src = File(ins.targetContext.cacheDir, asset)
        ins.context.assets.open(asset).use { i -> src.outputStream().use { i.copyTo(it) } }
        val l = CountDownLatch(1)
        var out: String? = null
        var steps = 0
        val t = System.currentTimeMillis()
        ins.runOnMainSync { VideoShrink.start(ins.targetContext, src.path, max, { steps++ }, { out = it; l.countDown() }) }
        assertTrue("pas de réponse", l.await(8, TimeUnit.MINUTES))
        val f = out?.let { File(it) }
        var d = "null"
        if (f != null) {
            val r = MediaMetadataRetriever(); r.setDataSource(f.path)
            fun g(k: Int) = r.extractMetadata(k)
            d = "${g(18)}x${g(19)} rot=${g(24)} ms=${g(9)} audio=${g(16)}"
        }
        Log.i("ESSAI", "$asset ${src.length()} max=$max -> ${f?.length()} $d etapes=$steps en ${System.currentTimeMillis() - t} ms")
        return Triple(f, d, steps)
    }

    @Test fun paysage() { val (f, d, s) = run("a.mp4", 12_000_000); assertNotNull(f); assertTrue(f!!.length() <= 12_000_000); assertTrue(d, d.contains("audio=yes")); assertTrue(s > 0) }
    @Test fun portraitReduit() { val (f, d, _) = run("b.mp4", 5_000_000); assertNotNull(f); assertTrue(f!!.length() <= 5_000_000); assertTrue(d, d.contains("audio=yes")) }
    @Test fun tropLong() { assertNull(run("a.mp4", 1_000_000).first) }
    @Test fun illisible() { assertNull(run("c.mp4", 1_000_000).first) }
}

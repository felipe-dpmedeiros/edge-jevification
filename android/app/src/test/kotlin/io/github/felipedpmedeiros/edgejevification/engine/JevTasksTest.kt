package io.github.felipedpmedeiros.edgejevification.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The photo tasks and the files they write: six edits in PNG, three animated effects in GIF. */
class JevTasksTest {
    @Test fun theAnimatedEffectsAreCaptionlessAndReadTheDenseHeads() {
        assertEquals(setOf("gif3d", "giffocus", "giflight"), JevTasks.ANIMATED)
        assertEquals(9, JevTasks.ALL.size)
        assertTrue(JevTasks.ALL.containsAll(JevTasks.EDITS))
        assertTrue(JevTasks.CAPTIONLESS.containsAll(JevTasks.ANIMATED))
        // The drawing and the depth map still take the caption of the wanted image.
        assertFalse("hed" in JevTasks.CAPTIONLESS)
        assertFalse("depth" in JevTasks.CAPTIONLESS)
        // Depth reads them too: with an ordinary photo, the engine estimates its depth first.
        assertEquals(JevTasks.ANIMATED + "depth", JevTasks.DENSE)
        for (task in JevTasks.ANIMATED) assertTrue(JevTasks.isAnimated(task))
        for (task in JevTasks.EDITS) assertFalse(JevTasks.isAnimated(task))
        assertFalse(JevTasks.isAnimated(null))
    }

    @Test fun anAnimatedEffectWritesAGifAndEverythingElseAPng() {
        assertEquals("gif", JevTasks.extension("gif3d"))
        assertEquals("gif", JevTasks.extension("giffocus"))
        assertEquals("gif", JevTasks.extension("giflight"))
        assertEquals("png", JevTasks.extension("anime"))
        assertEquals("png", JevTasks.extension("depth"))
        assertEquals("png", JevTasks.extension(null))
    }

    @Test fun theGalleryListsPngsAndGifsOnly() {
        assertTrue(JevTasks.isGalleryFile("jeveration-1764633600000-42.png"))
        assertTrue(JevTasks.isGalleryFile("jeveration-gif3d-1764633600000-42.gif"))
        assertTrue(JevTasks.isGalleryFile("IMPORTED.GIF"))
        assertFalse(JevTasks.isGalleryFile("jeveration-gif3d-1764633600000-42.json"))
        assertFalse(JevTasks.isGalleryFile("jeveration-1764633600000-42.png.part"))
        assertFalse(JevTasks.isGalleryFile("gif"))
    }

    @Test fun exportAndShareKeepTheRealTypeAndExtension() {
        assertEquals("image/gif", JevTasks.mimeType("jeveration-giffocus-1-2.gif"))
        assertEquals("image/png", JevTasks.mimeType("jeveration-anime-1-2.png"))
        assertEquals("EdgeJevification-jeveration-giflight-1-2.gif", JevTasks.exportName("EdgeJevification", "jeveration-giflight-1-2.gif"))
        assertEquals("EdgeJevification-jeveration-1-2.png", JevTasks.exportName("EdgeJevification", "jeveration-1-2.png"))
    }

    @Test fun theGalleryNamesAnAnimationByItsEffect() {
        assertEquals("Foto 3D (GIF)", JevTasks.label("gif3d"))
        assertEquals("Foco (GIF)", JevTasks.label("giffocus"))
        assertEquals("Luz (GIF)", JevTasks.label("giflight"))
        assertEquals("Profundidade virando imagem", JevTasks.label("depth"))
    }

    @Test fun aMissingAddOnFileAsksForTheDownloadAgain() {
        val dense = JevTasks.missingFileMessage("JEV_DENSE_MISSING: não achei /data/x/jev-dense.gguf (baixe de novo o complemento de editar fotos)")!!
        assertTrue(dense, "jev-dense.gguf" in dense)
        assertTrue(dense, "Editar fotos" in dense)
        assertTrue(dense, "Modelos" in dense)
        // The engine's path stays out of the message.
        assertFalse(dense, "/data/x" in dense)
        assertTrue(JevTasks.missingFileMessage("JEV_SOURCE_MISSING: não achei jev-source.gguf")!!.contains("jev-source.gguf"))
        assertTrue(JevTasks.missingFileMessage("  JEV_VISION_MISSING")!!.contains("torre de visão"))
        assertNull(JevTasks.missingFileMessage("falha na animação"))
        assertNull(JevTasks.missingFileMessage(""))
    }
}

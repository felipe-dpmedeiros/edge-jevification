package io.github.felipedpmedeiros.edgejevification.engine.catalog

import io.github.felipedpmedeiros.edgejevification.engine.ArtifactKind
import io.github.felipedpmedeiros.edgejevification.engine.ModelArtifact
import io.github.felipedpmedeiros.edgejevification.engine.ModelCatalog
import io.github.felipedpmedeiros.edgejevification.engine.ModelFamily
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Jeveration card: its two packs, the edit add-on, the pinned files and the contract with Flutter. */
class CatalogV2Test {
    private class FakeState(private val ready: Set<String> = emptySet()) : InstallState {
        override fun isValidated(artifact: ModelArtifact) = artifact.cacheKey in ready
        override fun partialBytes(artifact: ModelArtifact) = 0L
        override val downloadingPackId: String? = null
        override val downloadPhase: String? = null
        override val downloadError: String? = null
        override val downloadedBytes = 0L
        override val bytesPerSecond = 0L
        override val freeStorageBytes = 10_000_000_000L
    }

    @Test fun oneCardWithOneLockedOnePassRecipe() {
        val card = ImageCards.builtIn.single()
        assertEquals(ImageCards.JEVERATION, card.id)
        assertEquals(ModelFamily.JEVERATION, card.family)
        assertEquals(CatalogStatus.RECOMMENDED, card.status)
        val recipe = card.recipes.single()
        assertTrue(recipe.locked)
        assertEquals(1, recipe.steps)
        assertEquals(1, recipe.maxSteps)
        assertEquals(setOf(Capability.TEXT_TO_IMAGE), card.capabilities)
        val plain = ImageCards.resolve(ModelSelection(ImageCards.JEVERATION, recipe.id))!!.pack
        assertEquals(ModelCatalog.JEVERATION_ID, plain.id)
        assertFalse(plain.supportsEditing)
        assertEquals(listOf(512), plain.sizes)
    }

    @Test fun editAddOnUnlocksPhotoEditsWithVisionAndSourceBranch() {
        val card = ImageCards.jeveration
        val edit = card.addOns.single()
        assertEquals(AddOns.VISION, edit.id)
        assertEquals(setOf(Capability.REFERENCE_EDIT), edit.unlocks)
        assertEquals(listOf(ModelCatalog.jevVision, ModelCatalog.jevSourceBranch), edit.artifacts)
        val pack = ImageCards.resolve(ModelSelection(ImageCards.JEVERATION, card.defaultRecipe.id, addOns = setOf(AddOns.VISION)))!!.pack
        assertEquals(ModelCatalog.JEVERATION_EDIT_ID, pack.id)
        assertTrue(pack.supportsEditing)
        assertEquals(ModelCatalog.jeveration.artifacts + ModelCatalog.jevVision + ModelCatalog.jevSourceBranch, pack.artifacts)
        assertTrue(Capability.REFERENCE_EDIT in ImageCards.capabilitiesOf(ImageCards.variantsOf(card.id).first { it.pack.id == pack.id }))
    }

    @Test fun everyFileIsPinnedAndFoundByItsKind() {
        val pack = ModelCatalog.jeverationEdit
        assertEquals(5, pack.artifacts.size)
        assertEquals(ArtifactKind.entries.toSet(), pack.artifacts.map { it.kind }.toSet())
        for (artifact in pack.artifacts) {
            assertEquals(64, artifact.sha256.length)
            assertTrue(artifact.bytes > 0)
            assertNotNull(pack.artifact(artifact.kind))
        }
        assertEquals("https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf", ModelCatalog.jevBackbone.url)
        assertTrue(ModelCatalog.jevHeads.url.startsWith("https://github.com/"))
        assertTrue(ModelCatalog.jevHeads.url.endsWith("/releases/download/weights-v1/jev-heads.gguf"))
        // ~4.3 GB to generate, ~0.4 GB more to edit.
        assertEquals(4_284_694_048L, ModelCatalog.jeveration.totalBytes)
        assertEquals(4_669_950_496L, pack.totalBytes)
    }

    @Test fun payloadTellsDartWhatTheControlsNeed() {
        @Suppress("UNCHECKED_CAST")
        val card = (CatalogV2.payload(FakeState())["cards"] as List<Map<String, Any?>>).single()
        assertEquals(ImageCards.JEVERATION, card["id"])
        assertEquals("jeveration", card["family"])
        assertEquals(listOf(512), card["sizes"])
        assertEquals(listOf("text_to_image"), card["capabilities"])
        @Suppress("UNCHECKED_CAST")
        val variants = card["variants"] as List<Map<String, Any?>>
        assertEquals(2, variants.size)
        for (variant in variants) {
            assertEquals(false, variant["installed"])
            assertEquals(variant["totalBytes"], variant["missingBytes"])
        }
    }

    @Test fun installedFilesCountTowardTheEditPack() {
        val ready = ModelCatalog.jeveration.artifacts.map { it.cacheKey }.toSet()
        @Suppress("UNCHECKED_CAST")
        val variants = ((CatalogV2.payload(FakeState(ready))["cards"] as List<Map<String, Any?>>).single()["variants"]) as List<Map<String, Any?>>
        val plain = variants.first { it["packId"] == ModelCatalog.JEVERATION_ID }
        val edit = variants.first { it["packId"] == ModelCatalog.JEVERATION_EDIT_ID }
        assertEquals(true, plain["installed"])
        assertEquals(false, edit["installed"])
        assertEquals(ModelCatalog.jevVision.bytes + ModelCatalog.jevSourceBranch.bytes, (edit["missingBytes"] as Number).toLong())
    }
}

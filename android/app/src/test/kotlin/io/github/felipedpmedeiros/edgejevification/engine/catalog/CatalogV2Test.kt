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

    @Test fun oneCardWithTheOnePassAndTheRefinedModes() {
        val card = ImageCards.builtIn.single()
        assertEquals(ImageCards.JEVERATION, card.id)
        assertEquals(ModelFamily.JEVERATION, card.family)
        assertEquals(CatalogStatus.RECOMMENDED, card.status)
        assertEquals(setOf(Capability.TEXT_TO_IMAGE), card.capabilities)
        assertEquals(listOf(ImageCards.INSTANT, ImageCards.REFINED), card.recipes.map { it.id })
        // The paper's single pass is the default; "Refinado" is one more pass, chosen by the person.
        val instant = card.defaultRecipe
        assertEquals(ImageCards.INSTANT, instant.id)
        assertTrue(instant.locked)
        assertEquals(1, instant.steps)
        assertEquals(1, instant.maxSteps)
        val refined = card.recipe(ImageCards.REFINED)!!
        assertTrue(refined.locked)
        assertEquals(2, refined.steps)
        assertEquals(2, refined.maxSteps)
        // Both modes run on the same files: choosing the other one downloads nothing.
        for (recipe in card.recipes) {
            val plain = ImageCards.resolve(ModelSelection(ImageCards.JEVERATION, recipe.id))!!.pack
            assertEquals(ModelCatalog.JEVERATION_ID, plain.id)
            assertFalse(plain.supportsEditing)
            assertEquals(listOf(512), plain.sizes)
            val edit = ImageCards.resolve(ModelSelection(ImageCards.JEVERATION, recipe.id, addOns = setOf(AddOns.VISION)))!!.pack
            assertEquals(ModelCatalog.JEVERATION_EDIT_ID, edit.id)
        }
        // A pack id alone (an old setting, a gallery sidecar) opens the single pass.
        assertEquals(ImageCards.INSTANT, ImageCards.aliasOf(ModelCatalog.JEVERATION_ID)!!.recipeId)
        assertEquals(ImageCards.INSTANT, ImageCards.aliasOf(ModelCatalog.JEVERATION_EDIT_ID)!!.recipeId)
    }

    @Test fun refinementPassesComeFromTheModeAndNeverExceedIt() {
        val plain = ModelCatalog.JEVERATION_ID
        assertEquals(0, ImageCards.refinePassesFor(plain, steps = 1))
        assertEquals(1, ImageCards.refinePassesFor(plain, steps = 2))
        assertEquals(1, ImageCards.refinePassesFor(ModelCatalog.JEVERATION_EDIT_ID, steps = 2))
        // No steps, or a number that is not a pass count: the single pass.
        assertEquals(0, ImageCards.refinePassesFor(plain, steps = null))
        assertEquals(0, ImageCards.refinePassesFor(plain, steps = 0))
        // A stray number (another model's steps) does not become extra passes.
        assertEquals(1, ImageCards.refinePassesFor(plain, steps = 30))
        // The explicit form wins and is limited the same way.
        assertEquals(0, ImageCards.refinePassesFor(plain, steps = 2, refine = 0))
        assertEquals(1, ImageCards.refinePassesFor(plain, steps = 1, refine = 5))
        assertEquals(0, ImageCards.refinePassesFor("unknown-pack", steps = 2))
    }

    @Test fun editAddOnUnlocksPhotoEditsWithVisionSourceBranchAndDenseHeads() {
        val card = ImageCards.jeveration
        val edit = card.addOns.single()
        assertEquals(AddOns.VISION, edit.id)
        assertEquals(setOf(Capability.REFERENCE_EDIT), edit.unlocks)
        assertEquals(listOf(ModelCatalog.jevVision, ModelCatalog.jevSourceBranch, ModelCatalog.jevDense), edit.artifacts)
        val pack = ImageCards.resolve(ModelSelection(ImageCards.JEVERATION, card.defaultRecipe.id, addOns = setOf(AddOns.VISION)))!!.pack
        assertEquals(ModelCatalog.JEVERATION_EDIT_ID, pack.id)
        assertTrue(pack.supportsEditing)
        assertEquals(
            ModelCatalog.jeveration.artifacts + ModelCatalog.jevVision + ModelCatalog.jevSourceBranch + ModelCatalog.jevDense,
            pack.artifacts,
        )
        assertTrue(Capability.REFERENCE_EDIT in ImageCards.capabilitiesOf(ImageCards.variantsOf(card.id).first { it.pack.id == pack.id }))
    }

    @Test fun everyFileIsPinnedAndFoundByItsKind() {
        val pack = ModelCatalog.jeverationEdit
        assertEquals(6, pack.artifacts.size)
        assertEquals(ArtifactKind.entries.toSet(), pack.artifacts.map { it.kind }.toSet())
        for (artifact in pack.artifacts) {
            assertEquals(64, artifact.sha256.length)
            assertTrue(artifact.bytes > 0)
            assertNotNull(pack.artifact(artifact.kind))
        }
        assertEquals("https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf", ModelCatalog.jevBackbone.url)
        assertEquals("https://huggingface.co/felipedpm/Jeveration-GGUF/resolve/218ebd49ec606eea9f1940dfe1386c75f2967ef3/jev-heads.gguf", ModelCatalog.jevHeads.url)
        // The dense heads came in a later commit of the same repository; the earlier files keep their revision.
        assertEquals("https://huggingface.co/felipedpm/Jeveration-GGUF/resolve/cf3dbf7ca3a6992a1546c8c7f721b4b733527020/jev-dense.gguf", ModelCatalog.jevDense.url)
        assertEquals(42_213_632L, ModelCatalog.jevDense.bytes)
        assertEquals("c4c0270a4d0695c58ba052f9a0509fa05b81abf31bdf5ad0a7f22cc53b6d453b", ModelCatalog.jevDense.sha256)
        // ~4.3 GB to generate, ~0.43 GB more to edit and animate.
        assertEquals(4_284_694_048L, ModelCatalog.jeveration.totalBytes)
        assertEquals(4_712_164_128L, pack.totalBytes)
    }

    @Test fun payloadTellsDartWhatTheControlsNeed() {
        @Suppress("UNCHECKED_CAST")
        val card = (CatalogV2.payload(FakeState())["cards"] as List<Map<String, Any?>>).single()
        assertEquals(ImageCards.JEVERATION, card["id"])
        assertEquals("jeveration", card["family"])
        assertEquals(listOf(512), card["sizes"])
        assertEquals(listOf("text_to_image"), card["capabilities"])
        @Suppress("UNCHECKED_CAST")
        val recipes = card["recipes"] as List<Map<String, Any?>>
        assertEquals(listOf("instant", "refined"), recipes.map { it["id"] })
        assertEquals(listOf(1, 2), recipes.map { it["steps"] })
        @Suppress("UNCHECKED_CAST")
        val variants = card["variants"] as List<Map<String, Any?>>
        // Two modes, each with and without the photo add-on, over the same two packs.
        assertEquals(4, variants.size)
        assertEquals(setOf(ModelCatalog.JEVERATION_ID, ModelCatalog.JEVERATION_EDIT_ID), variants.map { it["packId"] }.toSet())
        for (variant in variants) {
            assertEquals(false, variant["installed"])
            assertEquals(variant["totalBytes"], variant["missingBytes"])
        }
        // The files are the same for both modes: every one of them is still "base" or the photo add-on.
        @Suppress("UNCHECKED_CAST")
        val components = card["components"] as List<Map<String, Any?>>
        assertEquals(6, components.size)
        assertEquals(setOf(listOf("base"), listOf("addOn:vision")), components.map { it["roles"] }.toSet())
    }

    @Test fun installedFilesCountTowardTheEditPack() {
        val ready = ModelCatalog.jeveration.artifacts.map { it.cacheKey }.toSet()
        @Suppress("UNCHECKED_CAST")
        val variants = ((CatalogV2.payload(FakeState(ready))["cards"] as List<Map<String, Any?>>).single()["variants"]) as List<Map<String, Any?>>
        val plain = variants.first { it["packId"] == ModelCatalog.JEVERATION_ID }
        val edit = variants.first { it["packId"] == ModelCatalog.JEVERATION_EDIT_ID }
        assertEquals(true, plain["installed"])
        assertEquals(false, edit["installed"])
        assertEquals(
            ModelCatalog.jevVision.bytes + ModelCatalog.jevSourceBranch.bytes + ModelCatalog.jevDense.bytes,
            (edit["missingBytes"] as Number).toLong(),
        )
    }

    @Test fun anEarlierEditAddOnOnlyMissesTheDenseHeads() {
        // Installed before the animated effects: everything but jev-dense.gguf. Downloading the add-on again fetches
        // only that file.
        val ready = (ModelCatalog.jeveration.artifacts + ModelCatalog.jevVision + ModelCatalog.jevSourceBranch).map { it.cacheKey }.toSet()
        @Suppress("UNCHECKED_CAST")
        val variants = ((CatalogV2.payload(FakeState(ready))["cards"] as List<Map<String, Any?>>).single()["variants"]) as List<Map<String, Any?>>
        val edit = variants.first { it["packId"] == ModelCatalog.JEVERATION_EDIT_ID }
        assertEquals(false, edit["installed"])
        assertEquals(ModelCatalog.jevDense.bytes, (edit["missingBytes"] as Number).toLong())
    }
}

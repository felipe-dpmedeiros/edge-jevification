package io.github.felipedpmedeiros.edgejevification.engine.catalog

import io.github.felipedpmedeiros.edgejevification.engine.ArtifactKind
import io.github.felipedpmedeiros.edgejevification.engine.ImagePack
import io.github.felipedpmedeiros.edgejevification.engine.ModelArtifact

/** O que o catálogo v2 precisa saber do disco e do download, sem depender do Android. */
internal interface InstallState {
    fun isValidated(artifact: ModelArtifact): Boolean

    /** Bytes já no disco de um arquivo ainda incompleto (o `.part`), ou 0. */
    fun partialBytes(artifact: ModelArtifact): Long

    /** O pacote que o serviço de download está baixando agora, se houver. */
    val downloadingPackId: String?
    val downloadPhase: String?
    val downloadError: String?
    val downloadedBytes: Long
    val bytesPerSecond: Long
    val freeStorageBytes: Long
}

/**
 * O contrato `imageCatalogV2` com o Flutter: cartões, opções e o estado de instalação de cada
 * combinação e de cada componente. Um mapa simples, para atravessar o canal sem conversão.
 */
internal object CatalogV2 {
    const val VERSION = 2

    fun payload(state: InstallState): Map<String, Any?> {
        val variants = ImageCards.variants()
        val cards = ImageCards.cards()
        // Quem usa cada arquivo: um componente baixado para um cartão serve a outro.
        val usersOf = HashMap<String, MutableSet<String>>()
        for (variant in variants) for (artifact in variant.pack.artifacts) {
            usersOf.getOrPut(artifact.cacheKey) { linkedSetOf() } += variant.card.id
        }
        return linkedMapOf(
            "version" to VERSION,
            "cards" to cards.map { card -> cardMap(card, variants.filter { it.card.id == card.id }, usersOf, state) },
            "aliases" to aliases(variants),
            "freeStorageBytes" to state.freeStorageBytes,
            "download" to state.downloadingPackId?.let { id ->
                linkedMapOf(
                    "packId" to id,
                    "phase" to state.downloadPhase,
                    "downloadedBytes" to state.downloadedBytes,
                    "bytesPerSecond" to state.bytesPerSecond,
                    "error" to state.downloadError,
                )
            },
        )
    }

    /** Ids de pacote → escolha v2: sidecars e ajustes salvos com o id do pacote continuam valendo. */
    private fun aliases(variants: List<CardVariant>): Map<String, Any?> {
        val out = linkedMapOf<String, Any?>()
        for (variant in variants) {
            if (out.containsKey(variant.pack.id)) continue
            val selection = ImageCards.aliasOf(variant.pack.id) ?: continue
            out[variant.pack.id] = selectionMap(selection)
        }
        return out
    }

    fun selectionMap(selection: ModelSelection): Map<String, Any?> = linkedMapOf(
        "card" to selection.cardId,
        "recipe" to selection.recipeId,
        "encoder" to selection.encoderId,
        "precision" to selection.precisionId,
        "addOns" to selection.addOns.sorted(),
    )

    private fun cardMap(
        card: ModelCard,
        variants: List<CardVariant>,
        usersOf: Map<String, Set<String>>,
        state: InstallState,
    ): Map<String, Any?> {
        val base = variants.firstOrNull { it.recipe.id == card.defaultRecipe.id && it.addOns.isEmpty() } ?: variants.first()
        val components = LinkedHashMap<String, Pair<ModelArtifact, MutableSet<String>>>()
        for (variant in variants) {
            val role = when {
                variant.addOns.isNotEmpty() -> null
                variant.encoderId != Encoders.DEFAULT -> "encoder:${variant.encoderId}"
                // A precisão preferida é a receita; as outras têm arquivos próprios para baixar e apagar.
                variant.recipe.packGroup != base.recipe.packGroup ->
                    if (variant.precisionId == variant.recipe.precisions.first()) "recipe:${variant.recipe.id}"
                    else "recipe:${variant.recipe.id}:${variant.precisionId}"
                variant.precisionId != base.precisionId -> "precision:${variant.precisionId}"
                else -> "base"
            }
            for (artifact in variant.pack.artifacts) {
                val entry = components.getOrPut(artifact.cacheKey) { artifact to linkedSetOf() }
                if (role != null) entry.second += role
            }
        }
        for (addOn in card.addOns) for (artifact in addOn.artifacts) {
            components.getOrPut(artifact.cacheKey) { artifact to linkedSetOf() }.second += "addOn:${addOn.id}"
        }
        // Um arquivo que a receita padrão usa é "base", mesmo que outras receitas também o usem.
        for (artifact in base.pack.artifacts) components[artifact.cacheKey]?.second?.let { roles ->
            roles.removeAll { it != "base" }
            roles += "base"
        }
        val sizes = base.pack.sizes
        return linkedMapOf(
            "id" to card.id,
            "name" to card.name,
            "role" to card.role.name.lowercase(),
            "status" to card.status.name.lowercase(),
            "summary" to card.summary,
            "family" to card.family.name.lowercase(),
            "custom" to card.custom,
            "license" to linkedMapOf(
                "name" to card.license.name,
                "commercial" to card.license.commercial.name.lowercase(),
                "note" to card.license.note,
                "attribution" to card.license.attribution,
            ),
            "capabilities" to card.capabilities.map { it.name.lowercase() },
            "sizes" to sizes,
            "defaultResolution" to base.pack.defaultResolution,
            "recipes" to card.recipes.map { recipe ->
                linkedMapOf(
                    "id" to recipe.id,
                    "label" to recipe.label,
                    "summary" to recipe.summary,
                    "kind" to recipe.kind.name.lowercase(),
                    "steps" to recipe.steps,
                    "maxSteps" to recipe.maxSteps,
                    "locked" to recipe.locked,
                    "status" to recipe.status.name.lowercase(),
                    "precisions" to recipe.precisions,
                    "precisionNotes" to recipe.precisionNotes,
                    "referenceSeconds" to recipe.referenceSeconds.mapKeys { it.key.toString() },
                )
            },
            "encoders" to card.encoders.map { encoder ->
                linkedMapOf("id" to encoder.id, "label" to encoder.label, "summary" to encoder.summary)
            },
            "addOns" to card.addOns.map { addOn ->
                linkedMapOf(
                    "id" to addOn.id,
                    "label" to addOn.label,
                    "summary" to addOn.summary,
                    "bytes" to addOn.artifacts.sumOf(ModelArtifact::bytes),
                    "unlocks" to addOn.unlocks.map { it.name.lowercase() },
                )
            },
            "variants" to variants.map { variant -> variantMap(variant, state) },
            "components" to components.values.map { (artifact, roles) ->
                linkedMapOf(
                    "kind" to artifact.kind.name,
                    "label" to componentLabel(artifact.kind),
                    "repo" to artifact.repoId,
                    "file" to artifact.cacheFilename,
                    "revision" to artifact.revision,
                    "bytes" to artifact.bytes,
                    "ready" to state.isValidated(artifact),
                    "roles" to roles.toList(),
                    "sharedWith" to (usersOf[artifact.cacheKey].orEmpty() - card.id).toList(),
                )
            },
        )
    }

    private fun variantMap(variant: CardVariant, state: InstallState): Map<String, Any?> {
        val pack = variant.pack
        val unique = pack.artifacts.distinctBy { it.cacheKey }
        val missing = unique.filterNot(state::isValidated)
        val installed = missing.isEmpty()
        val downloading = state.downloadingPackId == pack.id
        val present = unique.sumOf { if (state.isValidated(it)) it.bytes else state.partialBytes(it) }
        return linkedMapOf(
            "recipe" to variant.recipe.id,
            "encoder" to variant.encoderId,
            "precision" to variant.precisionId,
            "addOns" to variant.addOns.sorted(),
            "packId" to pack.id,
            "installed" to installed,
            "installing" to downloading,
            "totalBytes" to pack.totalBytes,
            "missingBytes" to missing.sumOf(ModelArtifact::bytes) - missing.sumOf(state::partialBytes),
            "progress" to if (pack.totalBytes <= 0) 0.0 else (present.toDouble() / pack.totalBytes).coerceIn(0.0, 1.0),
            "capabilities" to ImageCards.capabilitiesOf(variant).map { it.name.lowercase() },
        )
    }

    private fun componentLabel(kind: ArtifactKind): String = when (kind) {
        ArtifactKind.TEXT_ENCODER -> "Backbone (Qwen3.5-4B)"
        ArtifactKind.TEXT_ENCODER_VISION -> "Torre de visão"
        ArtifactKind.LORA -> "Adaptador LoRA"
        ArtifactKind.CHECKPOINT -> "Cabeça e decodificador"
        ArtifactKind.DECODER_SOURCE -> "Ramo da foto (edição)"
        ArtifactKind.DENSE_HEADS -> "Profundidade e normais (GIFs)"
    }

    /** Usado pelo teste: o pacote que uma escolha resolve, ou nulo. */
    fun packFor(selection: ModelSelection): ImagePack? = ImageCards.resolve(selection)?.pack
}

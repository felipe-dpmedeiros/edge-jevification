package io.github.felipedpmedeiros.edgejevification.engine.catalog

import io.github.felipedpmedeiros.edgejevification.engine.ArtifactKind
import io.github.felipedpmedeiros.edgejevification.engine.ImagePack
import io.github.felipedpmedeiros.edgejevification.engine.ModelArtifact
import io.github.felipedpmedeiros.edgejevification.engine.ModelCatalog
import io.github.felipedpmedeiros.edgejevification.engine.ModelFamily

/**
 * Catálogo v2: o que a pessoa vê e escolhe. Um cartão por modelo, e o que seriam pacotes
 * separados (a torre de visão da edição de fotos, por exemplo) vira opção do cartão.
 *
 * O motor continua recebendo um [ImagePack]: cada combinação de opções resolve para um pacote, e
 * os ids antigos viram apelidos dessas combinações. Por isso nada muda nos arquivos baixados, nos
 * sidecars da galeria nem no worker.
 */
internal enum class Capability {
    TEXT_TO_IMAGE,
    /** "Editar esta foto": a foto entra como referência e o modelo pinta a imagem nova a partir dela. */
    REFERENCE_EDIT,
    /** "Usar como base": a foto é a imagem inicial e a força diz quanto muda. */
    IMG2IMG,
    /** "Combinar fotos": duas ou três referências. */
    MULTI_REFERENCE,
    MASKED_FILL,
    OBJECT_REMOVE,
    OUTPAINT,
    TRANSPARENCY,
    LEGIBLE_TEXT,
    DETAIL_CONTROL,
    LIVE_PREVIEW,
    FAST_FINAL_DECODE,
}

internal enum class CatalogStatus { RECOMMENDED, AVAILABLE, EXPERIMENTAL }

internal enum class CardRole { FAST, BALANCED, QUALITY }

internal enum class RecipeKind { TURBO, QUALITY, DISTILLED }

internal enum class Commercial { YES, NO, CONDITIONAL }

internal data class LicenseInfo(
    val name: String,
    val commercial: Commercial,
    val note: String? = null,
    val attribution: String? = null,
)

/**
 * Um modo de velocidade do cartão. Os passos pertencem à receita: trocar de modelo nunca leva
 * passos de um modelo para outro. [packGroup] diz qual família de pacotes ela usa: receitas do
 * mesmo grupo compartilham os arquivos.
 */
internal data class Recipe(
    val id: String,
    val label: String,
    val summary: String,
    val kind: RecipeKind,
    val steps: Int,
    val maxSteps: Int,
    /** Passos fixos: a pessoa não escolhe (no Jeveration cada modo tem as suas passadas: uma, ou duas no "Refinado"). */
    val locked: Boolean,
    val packGroup: String,
    val status: CatalogStatus,
    /** A primeira é a preferida: trocar para esta receita sempre começa nela. */
    val precisions: List<String> = listOf(Precisions.DEFAULT),
    /** O que muda em cada precisão, quando a receita tem mais de uma (vai para a escolha na tela). */
    val precisionNotes: Map<String, String> = emptyMap(),
    /** Segundos medidos no celular de teste (4× Cortex-A78), por lado do quadrado. Vazio = nunca medido. */
    val referenceSeconds: Map<Int, Int> = emptyMap(),
)

internal data class EncoderVariant(
    val id: String,
    val label: String,
    val summary: String,
)

internal data class AddOn(
    val id: String,
    val label: String,
    val summary: String,
    val artifacts: List<ModelArtifact>,
    val unlocks: Set<Capability>,
)

internal data class ModelCard(
    val id: String,
    val name: String,
    val role: CardRole,
    val summary: String,
    val family: ModelFamily,
    val recipes: List<Recipe>,
    val encoders: List<EncoderVariant>,
    val addOns: List<AddOn>,
    val capabilities: Set<Capability>,
    val license: LicenseInfo,
    val status: CatalogStatus,
    val custom: Boolean = false,
) {
    val defaultRecipe: Recipe get() = recipes.first()
    fun recipe(id: String?): Recipe? = recipes.firstOrNull { it.id == id }
    fun addOn(id: String): AddOn? = addOns.firstOrNull { it.id == id }
}

/** A escolha da pessoa. É isto que substitui o `modelId` solto. */
internal data class ModelSelection(
    val cardId: String,
    val recipeId: String,
    val encoderId: String = Encoders.DEFAULT,
    val precisionId: String = Precisions.DEFAULT,
    val addOns: Set<String> = emptySet(),
)

/** Uma combinação concreta de opções e o pacote que o motor recebe para ela. */
internal data class CardVariant(
    val card: ModelCard,
    val recipe: Recipe,
    val encoderId: String,
    val precisionId: String,
    val addOns: Set<String>,
    val pack: ImagePack,
) {
    val selection: ModelSelection
        get() = ModelSelection(card.id, recipe.id, encoderId, precisionId, addOns)
}

internal object Encoders {
    const val DEFAULT = "default"
}

internal object Precisions {
    const val DEFAULT = "q4_0"
}

internal object AddOns {
    const val VISION = "vision"
}

internal object ImageCards {
    const val JEVERATION = "jeveration"

    /** O modo de uma passada (o do paper) e o de duas, que revê os códigos de menor confiança. */
    const val INSTANT = "instant"
    const val REFINED = "refined"

    private val defaultEncoder = EncoderVariant(Encoders.DEFAULT, "Padrão", "O encoder oficial do modelo.")

    /**
     * Edição do Jeveration: a torre de visão do Qwen3.5-4B e o ramo de origem do decodificador. Destrava "Editar esta
     * foto" com as seis tarefas do paper; "Usar como base" e "Combinar" não existem (não há passos de difusão para partir
     * de uma foto).
     */
    val jevEditAddOn = AddOn(
        id = AddOns.VISION,
        label = "Editar fotos",
        summary = "Torre de visão do Qwen3.5-4B: anime, Ghibli, aquarela e colorir a partir de uma foto, desenho ou profundidade virando imagem, e GIFs animados da foto (Foto 3D, Foco e Luz).",
        artifacts = listOf(ModelCatalog.jevVision, ModelCatalog.jevSourceBranch, ModelCatalog.jevDense),
        unlocks = setOf(Capability.REFERENCE_EDIT),
    )

    /**
     * Jeveration: sem passos de difusão. No modo "Instantâneo" uma passada decide os 128 códigos (é o paper); no
     * "Refinado" uma segunda passada revê a metade de que a cabeça tinha menos certeza. Os `steps` da receita são as
     * passadas, e os dois modos usam os mesmos arquivos. É o único cartão deste app.
     */
    val jeveration = ModelCard(
        id = JEVERATION,
        name = "Jeveration",
        role = CardRole.FAST,
        summary = "Imagem de 512 px em ~11 s, prompts em inglês. Sem passos de difusão: dá para ver o modelo pensando, escolhendo e pintando. O modo Refinado revê a escolha numa segunda passada.",
        family = ModelFamily.JEVERATION,
        recipes = listOf(
            Recipe(
                id = INSTANT, label = "Instantâneo",
                summary = "Uma passada: 32 camadas pensam, uma cabeça escolhe 128 códigos, 24 camadas pintam. Sem passos, CFG ou prompt negativo.",
                kind = RecipeKind.DISTILLED, steps = 1, maxSteps = 1, locked = true,
                packGroup = "base", status = CatalogStatus.AVAILABLE,
                referenceSeconds = mapOf(512 to 11),
            ),
            Recipe(
                id = REFINED, label = "Refinado",
                summary = "Duas passadas: o modelo revê a metade dos códigos de que tinha menos certeza e decide de novo. Acerta mais a estrutura (mãos, bichos, objetos).",
                kind = RecipeKind.QUALITY, steps = 2, maxSteps = 2, locked = true,
                packGroup = "base", status = CatalogStatus.AVAILABLE,
                referenceSeconds = mapOf(512 to 17),
            ),
        ),
        encoders = listOf(defaultEncoder),
        addOns = listOf(jevEditAddOn),
        capabilities = setOf(Capability.TEXT_TO_IMAGE),
        license = LicenseInfo(
            name = "Apache-2.0",
            commercial = Commercial.YES,
            note = "Pesos do Jeveration e backbone Qwen3.5-4B sob Apache-2.0. Qualidade de rascunho; entende só inglês.",
        ),
        status = CatalogStatus.RECOMMENDED,
    )

    val builtIn: List<ModelCard> = listOf(jeveration)

    private fun pack(id: String): ImagePack = ModelCatalog.builtIn.first { it.id == id }

    /** Tabela de resolução: cada combinação de opções do cartão e o pacote dela. */
    private val table: List<CardVariant> by lazy {
        val rows = mutableListOf<CardVariant>()
        fun add(card: ModelCard, addOns: Set<String>, packId: String) {
            card.recipes.forEach { recipe ->
                rows += CardVariant(card, recipe, Encoders.DEFAULT, Precisions.DEFAULT, addOns, pack(packId))
            }
        }
        add(jeveration, emptySet(), ModelCatalog.JEVERATION_ID)
        add(jeveration, setOf(AddOns.VISION), ModelCatalog.JEVERATION_EDIT_ID)
        rows
    }

    fun variants(): List<CardVariant> = table

    fun cards(): List<ModelCard> = builtIn

    fun card(id: String?): ModelCard? = cards().firstOrNull { it.id == id }

    /** Todas as combinações de um cartão. */
    fun variantsOf(cardId: String): List<CardVariant> = variants().filter { it.card.id == cardId }

    /**
     * Passadas de refinamento de um pedido, depois da primeira: os `steps` da receita menos um (o "Refinado" tem 2), ou
     * [refine] quando quem chama manda explícito. Nunca mais do que as receitas do pacote oferecem, para um número
     * solto (passos de outro modelo, um ajuste antigo) não virar passadas a mais.
     */
    fun refinePassesFor(packId: String, steps: Int?, refine: Int? = null): Int {
        val most = variants().filter { it.pack.id == packId }.maxOfOrNull { it.recipe.maxSteps } ?: 1
        return (refine ?: ((steps ?: 1) - 1)).coerceIn(0, maxOf(0, most - 1))
    }

    /**
     * O pacote que o motor recebe para uma escolha, ou nulo se a combinação não existe (um
     * complemento que o cartão não tem, uma precisão que a receita não oferece).
     */
    fun resolve(selection: ModelSelection): CardVariant? = variants().firstOrNull {
        it.card.id == selection.cardId &&
            it.recipe.id == selection.recipeId &&
            it.encoderId == selection.encoderId &&
            it.precisionId == selection.precisionId &&
            it.addOns == selection.addOns
    }

    /** O id de um pacote como escolha do catálogo v2: a primeira combinação que resolve para ele. */
    fun aliasOf(packId: String?): ModelSelection? =
        variants().firstOrNull { it.pack.id == packId }?.selection

    /** Os complementos que a combinação pede além dos arquivos da receita. */
    fun addOnArtifacts(card: ModelCard, addOns: Set<String>): List<ModelArtifact> =
        addOns.mapNotNull(card::addOn).flatMap { it.artifacts }

    /**
     * Capacidade efetiva de uma combinação: as do cartão, mais as que um complemento destrava (a
     * torre de visão destrava a edição de fotos).
     */
    fun capabilitiesOf(variant: CardVariant): Set<Capability> =
        variant.card.capabilities + variant.addOns.mapNotNull(variant.card::addOn).flatMap { it.unlocks }
}

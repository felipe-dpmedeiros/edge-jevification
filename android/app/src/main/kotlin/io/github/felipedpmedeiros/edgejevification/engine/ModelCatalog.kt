package io.github.felipedpmedeiros.edgejevification.engine

/**
 * What a file is for. The engine finds each file of a pack by its kind:
 *  - [TEXT_ENCODER]: the Qwen3.5-4B backbone (GGUF, run by llama.cpp);
 *  - [LORA]: the Jeveration adapter of the backbone (llama.cpp LoRA GGUF);
 *  - [CHECKPOINT]: the rest of Jeveration (decision tokens, image head, codebook, ViT decoder, CLIP text tower);
 *  - [TEXT_ENCODER_VISION]: the Qwen3.5-4B vision tower (mmproj), only for photo edits;
 *  - [DECODER_SOURCE]: the decoder's source-image branch, only for photo edits;
 *  - [DENSE_HEADS]: the dense heads (depth and surface normals), only for photo edits: the animated GIFs, and depth
 *    from an ordinary photo.
 */
internal enum class ArtifactKind { TEXT_ENCODER, TEXT_ENCODER_VISION, LORA, CHECKPOINT, DECODER_SOURCE, DENSE_HEADS }

/** A pinned download from the Hugging Face Hub: exact revision, byte size and SHA-256. */
internal data class ModelArtifact(
    val kind: ArtifactKind,
    /** Hugging Face repository. */
    val repoId: String,
    val filename: String,
    /** Hugging Face commit. */
    val revision: String,
    val bytes: Long,
    val sha256: String,
) {
    val cacheFilename: String
        get() = filename.substringAfterLast('/').substringAfterLast('\\')
    val url: String get() = "https://huggingface.co/$repoId/resolve/$revision/$filename"
    val cacheKey: String get() = "$repoId@$revision/$cacheFilename"
}

/** Anything the download service installs: a set of pinned files. */
internal interface DownloadablePack {
    val id: String
    val shortName: String
    val artifacts: List<ModelArtifact>
    val totalBytes: Long
}

/**
 * Jeveration (arXiv 2611.24738) is not a diffusion model: a Qwen3.5-4B backbone reads the prompt and 128 decision tokens,
 * a head picks 128 image codes and a ViT decoder paints 512 × 512 in one pass. Its engine (liblumenjev.so) runs in its
 * own worker process.
 */
internal enum class ModelFamily { JEVERATION }

internal data class ImagePack(
    override val id: String,
    val name: String,
    override val shortName: String,
    val description: String,
    val tier: String,
    val family: ModelFamily,
    override val artifacts: List<ModelArtifact>,
    val license: String,
    val sizes: List<Int>,
    val defaultResolution: Int,
    val defaultSteps: Int,
    val cfgScale: Float,
    val supportsEditing: Boolean,
    val maxSteps: Int = 1,
    val lockedSampling: Boolean = true,
) : DownloadablePack {
    override val totalBytes: Long get() = artifacts.sumOf(ModelArtifact::bytes)
    fun artifact(kind: ArtifactKind): ModelArtifact? = artifacts.firstOrNull { it.kind == kind }
}

internal object ModelCatalog {
    const val JEVERATION_ID = "jeveration-512"
    const val JEVERATION_EDIT_ID = "jeveration-512-edit"

    /** The pack the app opens on. */
    const val FAST_ID = JEVERATION_ID

    /**
     * Where the converted Jeveration weights are published: a Hugging Face repository whose model card credits the
     * original model, pinned to one commit so that a later upload never changes what installed apps download.
     */
    private const val WEIGHTS_REPO = "felipedpm/Jeveration-GGUF"
    private const val WEIGHTS_REVISION = "218ebd49ec606eea9f1940dfe1386c75f2967ef3"

    /**
     * The commit that added the dense heads (`jev-dense.gguf`). The files published before it keep their own revision,
     * so a phone that already has them does not download them again.
     */
    private const val DENSE_WEIGHTS_REVISION = "cf3dbf7ca3a6992a1546c8c7f721b4b733527020"

    private fun convertedWeights(
        kind: ArtifactKind,
        filename: String,
        bytes: Long,
        sha256: String,
        revision: String = WEIGHTS_REVISION,
    ) = ModelArtifact(
        kind = kind,
        repoId = WEIGHTS_REPO,
        filename = filename,
        revision = revision,
        bytes = bytes,
        sha256 = sha256,
    )

    /** unsloth's Qwen3.5-4B Q4_K_M, as published; the Jeveration adapter is applied at run time. */
    val jevBackbone = ModelArtifact(
        kind = ArtifactKind.TEXT_ENCODER,
        repoId = "unsloth/Qwen3.5-4B-GGUF",
        filename = "Qwen3.5-4B-Q4_K_M.gguf",
        revision = "e87f176479d0855a907a41277aca2f8ee7a09523",
        bytes = 2_740_937_888L,
        sha256 = "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4",
    )

    /**
     * Converted from the official `jeveration.pt` by `tools/jev_convert.py`: the rank-256 LoRA of the backbone in the
     * llama.cpp adapter format, in Q8_0 (F16 doubles the backbone's time on a phone CPU).
     */
    val jevLora = convertedWeights(
        ArtifactKind.LORA, "jev-lora.gguf", 518_089_568L,
        "14e0b9d449a64a4c7ad47d57d9737a69d37db53b8a17513690d8e302c24123ca",
    )

    /**
     * Converted from `jeveration.pt`, `decoder512.pt`, the TA-TiTok codebook and the CLIP ViT-L/14-336 text tower:
     * decision tokens, image head, codebook, 24-layer ViT decoder and the decoder's text encoder.
     */
    val jevHeads = convertedWeights(
        ArtifactKind.CHECKPOINT, "jev-heads.gguf", 1_025_666_592L,
        "15fa80e348cf87127b1b28b30b0db907ed6d2bedac17440ce1a8eee735f255f0",
    )

    /** The source-image branch of `source_decoder512.pt` (the rest of that file is `decoder512.pt`). */
    val jevSourceBranch = convertedWeights(
        ArtifactKind.DECODER_SOURCE, "jev-source.gguf", 18_361_888L,
        "cc44e772b169dc51ea3b93676009e7e40f258269ebb02749578b26dfc706db9c",
    )

    /**
     * The dense heads of `jeveration.pt` (`tools/jev_convert.py --dense-pt`): 432 spatial queries (a 24 × 18 grid over
     * the photo) and the depth and surface-normal heads. They feed the animated effects (3D photo, focus, light) and let
     * depth → image start from an ordinary photo.
     */
    val jevDense = convertedWeights(
        ArtifactKind.DENSE_HEADS, "jev-dense.gguf", 42_213_632L,
        "c4c0270a4d0695c58ba052f9a0509fa05b81abf31bdf5ad0a7f22cc53b6d453b",
        revision = DENSE_WEIGHTS_REVISION,
    )

    /** Qwen3.5-4B vision tower (mmproj, Q8_0), for photo edits: a 512 × 512 photo becomes 256 tokens. */
    val jevVision = ModelArtifact(
        kind = ArtifactKind.TEXT_ENCODER_VISION,
        repoId = "ggml-org/Qwen3.5-4B-GGUF",
        filename = "mmproj-Qwen3.5-4B-Q8_0.gguf",
        revision = "8d43d974efc48399cb58957ad49c8b26bf5a109c",
        bytes = 366_894_560L,
        sha256 = "5a5ba634d46f9888599963bfc52194eadf099e1efdbee46d71957d911cf62654",
    )

    val jeveration = ImagePack(
        id = JEVERATION_ID,
        name = "Jeveration · 512 px",
        shortName = "Jeveration",
        description = "Gera a imagem sem difusão: o Qwen3.5-4B lê o prompt e 128 tokens de decisão, uma cabeça escolhe 128 códigos e um decodificador ViT pinta 512 × 512. Cerca de 11 s num celular com 4 núcleos rápidos (17 s com a segunda passada do modo Refinado), prompts em inglês. Pico de ~4 GB de RAM.",
        tier = "fast",
        family = ModelFamily.JEVERATION,
        artifacts = listOf(jevBackbone, jevLora, jevHeads),
        license = "Apache-2.0",
        sizes = listOf(512),
        defaultResolution = 512,
        defaultSteps = 1,
        cfgScale = 1f,
        supportsEditing = false,
    )

    /**
     * The same pack and the photo-edit files. Six fixed tasks from the paper (anime, Ghibli and watercolor styles;
     * colorize; an edge drawing or a depth map with a caption), not free-form instructions, and three animated GIFs
     * made from the depth and normals the dense heads decide for the photo.
     */
    val jeverationEdit = jeveration.copy(
        id = JEVERATION_EDIT_ID,
        name = "Jeveration · 512 px · edição",
        shortName = "Jeveration Edit",
        description = "${jeveration.description} Com a torre de visão: anime, Ghibli e aquarela a partir de uma foto, colorir foto em preto e branco, desenho ou profundidade virando imagem (vale uma foto comum), e três GIFs animados da foto (Foto 3D, Foco e Luz). ~30 s na primeira edição de uma foto; outras versões da mesma foto, ~12 s; o primeiro GIF de uma foto, cerca de 1 min, e outro efeito na mesma foto, de 1 a 25 s.",
        artifacts = jeveration.artifacts + jevVision + jevSourceBranch + jevDense,
        supportsEditing = true,
    )

    val builtIn: List<ImagePack> = listOf(jeveration, jeverationEdit)

    val packs: List<ImagePack> get() = builtIn

    /** Everything the download service may install. */
    val allPacks: List<ImagePack> get() = packs

    fun find(id: String?): ImagePack? = allPacks.firstOrNull { it.id == id }

    fun findDownloadable(id: String?): DownloadablePack? = find(id)

    fun require(id: String?): ImagePack = find(id) ?: throw io.github.felipedpmedeiros.edgejevification.AiHostException(
        "UNKNOWN_MODEL",
        "Modelo de imagem desconhecido: $id",
    )
}

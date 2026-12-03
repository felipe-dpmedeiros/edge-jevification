package io.github.felipedpmedeiros.edgejevification.engine

import java.util.Locale

/**
 * What Jeveration does with a photo, and the file each request writes. No Android types: the app ([ImageEngine]), the
 * worker ([LumenJevWorkerService]) and the unit tests read the same rules.
 *
 *  - The six edit tasks of the checkpoint (jeveration/config.py) make a new image, a PNG.
 *  - The three animated effects come from the dense heads (depth and surface normals) and become a looping GIF:
 *    `gif3d` (the camera drifts with parallax), `giffocus` (the focus travels near → far → back) and `giflight`
 *    (a light sweeps across the scene).
 */
internal object JevTasks {
    /** The edit tasks of the checkpoint. */
    val EDITS = setOf("anime", "ghibli", "watercolor", "colorize", "hed", "depth")

    /** The animated effects: the engine writes a looping 512 × 512 GIF of 2.4 s. */
    val ANIMATED = setOf("gif3d", "giffocus", "giflight")

    val ALL = EDITS + ANIMATED

    /** No caption needed: the styles, colorize and the animated effects (the engine ignores the text in those). */
    val CAPTIONLESS = setOf("anime", "ghibli", "watercolor", "colorize") + ANIMATED

    /**
     * The tasks that read `jev-dense.gguf`: the animated effects, and depth, which estimates the depth of an ordinary
     * photo (not a depth map) before it makes the image.
     */
    val DENSE = ANIMATED + "depth"

    fun isAnimated(task: String?): Boolean = task in ANIMATED

    /** Extension of the file the engine writes for the task (null = text to image). */
    fun extension(task: String?): String = if (isAnimated(task)) "gif" else "png"

    /** What the gallery shows for a request without text. */
    fun label(task: String): String = when (task) {
        "anime" -> "Anime (foto)"
        "ghibli" -> "Estilo Ghibli (foto)"
        "watercolor" -> "Aquarela (foto)"
        "colorize" -> "Colorir foto"
        "hed" -> "Desenho virando imagem"
        "depth" -> "Profundidade virando imagem"
        "gif3d" -> "Foto 3D (GIF)"
        "giffocus" -> "Foco (GIF)"
        "giflight" -> "Luz (GIF)"
        else -> task
    }

    // ------------------------------------------------------------------------------------------
    // Gallery files
    // ------------------------------------------------------------------------------------------

    /** What the engine writes into the gallery folder: the PNG of an image or edit, the GIF of an animated effect. */
    private val OUTPUT_EXTENSIONS = setOf("png", "gif")

    private fun extensionOf(name: String): String = name.substringAfterLast('.', "").lowercase(Locale.ROOT)

    fun isGalleryFile(name: String): Boolean = extensionOf(name) in OUTPUT_EXTENSIONS

    fun isGif(name: String): Boolean = extensionOf(name) == "gif"

    /** The type the system sees on export and share. */
    fun mimeType(name: String): String = if (isGif(name)) "image/gif" else "image/png"

    /** The name in the system gallery: the folder as a prefix and the real extension (a GIF does not become `.png`). */
    fun exportName(folder: String, name: String): String {
        val base = name.substringBeforeLast('.')
        return "$folder-$base.${if (isGif(name)) "gif" else "png"}"
    }

    /**
     * The message for the errors in which the engine says a file of the photo-edit add-on is missing (the text starts
     * with `JEV_DENSE_MISSING`, `JEV_SOURCE_MISSING` or `JEV_VISION_MISSING`), or null for any other error.
     */
    fun missingFileMessage(error: String): String? {
        val text = error.trim()
        val file = when {
            text.startsWith("JEV_DENSE_MISSING") -> "jev-dense.gguf, com a profundidade e as normais"
            text.startsWith("JEV_SOURCE_MISSING") -> "jev-source.gguf, o ramo da foto"
            text.startsWith("JEV_VISION_MISSING") -> "a torre de visão"
            else -> return null
        }
        return "Falta um arquivo de \"Editar fotos\" neste aparelho ($file). Baixe o complemento de novo em Modelos."
    }
}

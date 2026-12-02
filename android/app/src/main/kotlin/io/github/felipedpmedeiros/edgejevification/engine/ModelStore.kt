package io.github.felipedpmedeiros.edgejevification.engine

import android.content.Context
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest

/**
 * On-disk layout and validation of pinned model files.
 *
 * Layout (kept byte-compatible with the previous llmedge cache so existing downloads are reused):
 *
 *     files/hf-models/<repoId with '/' → '_'>/<revision>/<basename>
 *     files/hf-models/<repoId with '/' → '_'>/<revision>/<basename>.validated   (sha256\nlength\nmtime)
 */
internal class ModelStore(context: Context) {
    private val appContext = context.applicationContext
    val root: File get() = File(appContext.filesDir, "hf-models")
    val outputDir: File get() = File(appContext.filesDir, "generated").apply { mkdirs() }

    fun fileFor(artifact: ModelArtifact): File {
        val name = artifact.cacheFilename
        // Subpasta é permitida — o YuE2 exige `sidecars/` — mas sair da pasta do pacote não é.
        require(name.isNotBlank() && !name.startsWith('/') && !name.contains("..") && !name.contains('\\')) {
            "Nome de artefato inválido: ${artifact.filename}"
        }
        return File(File(File(root, artifact.repoId.replace("/", "_")), artifact.revision), name)
    }

    fun partFileFor(artifact: ModelArtifact): File = File(fileFor(artifact).path + ".part")

    fun markerFor(artifact: ModelArtifact): File {
        val file = fileFor(artifact)
        return File(file.parentFile, "${file.name}.validated")
    }

    /** True when the file exists with the exact pinned size and a matching validation marker. */
    fun isValidated(artifact: ModelArtifact): Boolean {
        val file = fileFor(artifact)
        if (!file.isFile || file.length() != artifact.bytes) return false
        val marker = markerFor(artifact)
        if (!marker.isFile) return false
        val lines = runCatching { marker.readLines() }.getOrNull() ?: return false
        return lines.size >= 3 &&
            lines[0].trim().equals(artifact.sha256, ignoreCase = true) &&
            lines[1].trim().toLongOrNull() == file.length() &&
            lines[2].trim().toLongOrNull() == file.lastModified()
    }

    fun writeMarker(artifact: ModelArtifact) {
        val file = fileFor(artifact)
        markerFor(artifact).writeText("${artifact.sha256}\n${file.length()}\n${file.lastModified()}\n")
    }

    fun isInstalled(pack: ImagePack): Boolean = pack.artifacts.all(::isValidated)

    /** Versão por artefatos, para pacotes que não são de imagem (áudio, por exemplo). */
    fun isInstalled(artifacts: List<ModelArtifact>): Boolean = artifacts.all(::isValidated)

    fun presentBytes(artifacts: List<ModelArtifact>): Long = artifacts.sumOf { artifact ->
        val file = fileFor(artifact)
        if (file.exists()) minOf(file.length(), artifact.bytes) else 0L
    }

    fun installedBytes(pack: ImagePack): Long = installedBytes(pack.artifacts)

    fun installedBytes(artifacts: List<ModelArtifact>): Long =
        artifacts.sumOf { if (isValidated(it)) it.bytes else 0L }

    /** Bytes already present for a pack, counting partial downloads (for progress display). */
    fun presentBytes(pack: ImagePack): Long = pack.artifacts.sumOf { artifact ->
        when {
            isValidated(artifact) -> artifact.bytes
            partFileFor(artifact).isFile -> partFileFor(artifact).length().coerceAtMost(artifact.bytes)
            else -> 0L
        }
    }

    /** Full SHA-256 of a file; slow (GB-scale). Used by explicit integrity checks and after downloads. */
    fun sha256Of(file: File, onProgress: ((Long) -> Unit)? = null, isCancelled: () -> Boolean = { false }): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { stream ->
            val buffer = ByteArray(1 shl 20)
            var total = 0L
            while (true) {
                if (isCancelled()) throw InterruptedException("Verificação cancelada.")
                val read = stream.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
                total += read
                onProgress?.invoke(total)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    fun revalidate(artifact: ModelArtifact, isCancelled: () -> Boolean = { false }): Boolean {
        val file = fileFor(artifact)
        if (!file.isFile || file.length() != artifact.bytes) return false
        val hash = sha256Of(file, isCancelled = isCancelled)
        val ok = hash.equals(artifact.sha256, ignoreCase = true)
        if (ok) writeMarker(artifact) else markerFor(artifact).delete()
        return ok
    }

    /** Removes files of a pack that are not shared with other installed packs. */
    fun delete(pack: ImagePack): Long {
        val shared = ModelCatalog.packs.filter { it.id != pack.id }.flatMap { it.artifacts }.map { it.cacheKey }.toSet()
        var freed = 0L
        for (artifact in pack.artifacts) {
            if (artifact.cacheKey in shared) continue
            val file = fileFor(artifact)
            if (file.isFile) {
                freed += file.length()
                file.delete()
            }
            markerFor(artifact).delete()
            partFileFor(artifact).delete()
        }
        return freed
    }

    /**
     * Apaga estes arquivos, com marcador e parcial. Quem chama decide o que pode sair: o catálogo
     * v2 mantém o que outro cartão instalado usa.
     */
    fun deleteArtifacts(artifacts: Collection<ModelArtifact>): Long {
        var freed = 0L
        for (artifact in artifacts.distinctBy { it.cacheKey }) {
            val file = fileFor(artifact)
            if (file.isFile) {
                freed += file.length()
                file.delete()
            }
            markerFor(artifact).delete()
            partFileFor(artifact).delete()
        }
        return freed
    }

    /** Legacy artifacts from earlier releases that are no longer referenced by any pack. */
    fun orphanFiles(): List<File> {
        val known = ModelCatalog.allPacks.flatMap { it.artifacts }.map { fileFor(it).absolutePath }.toSet()
        if (!root.isDirectory) return emptyList()
        return root.walkTopDown()
            .filter { it.isFile && !it.name.endsWith(".validated") && !it.name.endsWith(".part") }
            .filter { it.absolutePath !in known }
            .toList()
    }
}

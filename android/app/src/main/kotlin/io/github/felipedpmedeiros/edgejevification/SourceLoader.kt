package io.github.felipedpmedeiros.edgejevification

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.net.Uri
import android.webkit.MimeTypeMap
import androidx.exifinterface.media.ExifInterface
import io.flutter.FlutterInjector
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.util.UUID

internal data class SourceSpec(val kind: String, val value: String)

internal class SourceLoader(internal val context: Context) {
    companion object {
        const val MAX_IMAGE_PIXELS = 32_000_000L
        private const val MAX_SOURCE_BYTES = 128L * 1024L * 1024L
        private const val DEMO_ASSET = "assets/images/greenhouse_demo.png"
    }

    fun parseSource(arguments: Map<*, *>): SourceSpec {
        val raw = arguments["source"] as? Map<*, *>
            ?: throw AiHostException("INVALID_SOURCE", "O descritor source é obrigatório.")
        return parseSourceMap(raw)
    }

    fun parseSourceMap(raw: Map<*, *>): SourceSpec {
        val kind = raw["kind"] as? String
            ?: throw AiHostException("INVALID_SOURCE", "source.kind é obrigatório.")
        val value = raw["value"] as? String
            ?: throw AiHostException("INVALID_SOURCE", "source.value é obrigatório.")
        if (value.isBlank()) {
            throw AiHostException("INVALID_SOURCE", "source.value não pode ser vazio.")
        }
        if (kind !in setOf("asset", "file", "path", "content")) {
            throw AiHostException(
                "INVALID_SOURCE",
                "source.kind deve ser asset, file, path ou content.",
            )
        }
        return SourceSpec(kind, value)
    }

    fun decodeOriented(source: SourceSpec): Bitmap {
        val bytes = readSourceBytes(source)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= 0) {
            throw AiHostException("DECODE_FAILED", "O arquivo não contém uma imagem compatível.")
        }
        val pixels = width.toLong() * height.toLong()
        if (pixels > MAX_IMAGE_PIXELS) {
            throw AiHostException(
                "IMAGE_TOO_LARGE",
                "A imagem tem $width × $height pixels; o limite local é 32 MP para preservar os pixels sem reduzir silenciosamente.",
            )
        }

        val options = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
            ?: throw AiHostException("DECODE_FAILED", "Não foi possível decodificar a imagem.")

        val orientation = try {
            ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        return applyExifOrientation(decoded, orientation)
    }

    fun copyContentUriToCache(uri: Uri): File {
        val directory = cacheDirectory("imports")
        val mime = context.contentResolver.getType(uri)
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
            ?.takeIf { it.matches(Regex("[A-Za-z0-9]{1,8}")) }
            ?: "img"
        val destination = File(
            directory,
            "pick-${System.currentTimeMillis()}-${UUID.randomUUID()}.$extension",
        )
        try {
            val input = context.contentResolver.openInputStream(uri)
                ?: throw AiHostException("PICK_READ_FAILED", "Não foi possível abrir a imagem escolhida.")
            input.use { source ->
                FileOutputStream(destination).use { output ->
                    copyLimited(source, output)
                }
            }
            return destination
        } catch (error: AiHostException) {
            destination.delete()
            throw error
        } catch (error: Exception) {
            destination.delete()
            throw AiHostException(
                "PICK_READ_FAILED",
                "Não foi possível copiar a imagem escolhida para o cache privado.",
                error,
            )
        }
    }

    fun savePng(bitmap: Bitmap, folder: String, prefix: String): File {
        val destination = File(
            cacheDirectory(folder),
            "$prefix-${System.currentTimeMillis()}-${UUID.randomUUID()}.png",
        )
        try {
            FileOutputStream(destination).use { output ->
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) {
                    throw AiHostException("SAVE_FAILED", "O Android não conseguiu codificar o PNG.")
                }
            }
            return destination
        } catch (error: AiHostException) {
            destination.delete()
            throw error
        } catch (error: Exception) {
            destination.delete()
            throw AiHostException("SAVE_FAILED", "Não foi possível salvar o PNG no cache privado.", error)
        }
    }

    private fun readSourceBytes(source: SourceSpec): ByteArray {
        val input = try {
            when (source.kind) {
                "asset" -> {
                    val assetName = if (source.value == "demo") DEMO_ASSET else source.value
                    val lookupKey = FlutterInjector.instance()
                        .flutterLoader()
                        .getLookupKeyForAsset(assetName)
                    context.assets.open(lookupKey)
                }
                "file", "path" -> {
                    val file = File(source.value)
                    if (!file.isFile) {
                        throw AiHostException("SOURCE_NOT_FOUND", "A imagem não existe: ${source.value}")
                    }
                    if (file.length() > MAX_SOURCE_BYTES) {
                        throw AiHostException("SOURCE_TOO_LARGE", "O arquivo excede o limite local de 128 MB.")
                    }
                    file.inputStream()
                }
                "content" -> context.contentResolver.openInputStream(Uri.parse(source.value))
                    ?: throw AiHostException("SOURCE_NOT_FOUND", "O conteúdo selecionado não está mais disponível.")
                else -> throw AiHostException("INVALID_SOURCE", "Tipo de fonte não suportado.")
            }
        } catch (error: AiHostException) {
            throw error
        } catch (error: Exception) {
            throw AiHostException("SOURCE_NOT_FOUND", "Não foi possível abrir a imagem solicitada.", error)
        }
        return input.use(::readLimited)
    }

    private fun readLimited(input: InputStream): ByteArray {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            total += read
            if (total > MAX_SOURCE_BYTES) {
                throw AiHostException("SOURCE_TOO_LARGE", "O arquivo excede o limite local de 128 MB.")
            }
            output.write(buffer, 0, read)
        }
        return output.toByteArray()
    }

    private fun copyLimited(input: InputStream, output: FileOutputStream) {
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            total += read
            if (total > MAX_SOURCE_BYTES) {
                throw AiHostException("SOURCE_TOO_LARGE", "O arquivo excede o limite local de 128 MB.")
            }
            output.write(buffer, 0, read)
        }
    }

    private fun cacheDirectory(folder: String): File {
        val directory = File(context.cacheDir, "edgejev/$folder")
        if (!directory.exists() && !directory.mkdirs()) {
            throw AiHostException("CACHE_UNAVAILABLE", "Não foi possível criar o cache privado do editor.")
        }
        return directory
    }

    private fun applyExifOrientation(bitmap: Bitmap, orientation: Int): Bitmap {
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> {
                matrix.setRotate(180f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
            else -> return bitmap
        }
        return try {
            val oriented = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            if (oriented !== bitmap) bitmap.recycle()
            oriented
        } catch (error: Exception) {
            bitmap.recycle()
            throw AiHostException("ORIENTATION_FAILED", "Não foi possível aplicar a orientação EXIF.", error)
        }
    }
}

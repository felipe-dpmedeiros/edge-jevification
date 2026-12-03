package io.github.felipedpmedeiros.edgejevification.engine

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream

/**
 * An independent decoder for the tests: the JDK's ImageIO. javax.imageio and java.awt are in the JDK that runs the unit
 * tests but not in the android.jar that compiles them, hence the reflection.
 */
internal object JdkGif {
    class Frame(val width: Int, val height: Int, val argb: IntArray)

    fun read(gif: ByteArray): List<Frame> {
        val int = Int::class.javaPrimitiveType
        val imageIo = Class.forName("javax.imageio.ImageIO")
        val readers = imageIo.getMethod("getImageReadersByFormatName", String::class.java).invoke(null, "gif") as Iterator<*>
        val reader = requireNotNull(readers.next())
        val stream = imageIo.getMethod("createImageInputStream", Any::class.java).invoke(null, ByteArrayInputStream(gif))
        val readerClass = Class.forName("javax.imageio.ImageReader")
        readerClass.getMethod("setInput", Any::class.java).invoke(reader, stream)
        val count = readerClass.getMethod("getNumImages", Boolean::class.javaPrimitiveType).invoke(reader, true) as Int
        val read = readerClass.getMethod("read", int)
        return (0 until count).map { index ->
            val image = requireNotNull(read.invoke(reader, index))
            val type = image.javaClass
            val width = type.getMethod("getWidth").invoke(image) as Int
            val height = type.getMethod("getHeight").invoke(image) as Int
            val argb = type.getMethod("getRGB", int, int, int, int, IntArray::class.java, int, int)
                .invoke(image, 0, 0, width, height, null, 0, width) as IntArray
            Frame(width, height, argb)
        }
    }
}

/**
 * A strict GIF reader for the tests: global palette, one image per frame, and an LZW stream that must start with the
 * clear code, end with the end-of-information code right after the last pixel, and use the code widths a decoder
 * expects (it grows the width when its next free entry reaches 2^width, up to 12 bits).
 */
internal object StrictGif {
    class Parsed(val width: Int, val height: Int, val loops: Boolean, val delays: List<Int>, val frames: List<ByteArray>)

    fun parse(gif: ByteArray): Parsed {
        var at = 0
        fun u8() = gif[at++].toInt() and 0xFF
        fun u16() = u8() or (u8() shl 8)
        check(String(gif, 0, 6, Charsets.US_ASCII) == "GIF89a") { "cabeçalho" }
        at = 6
        val width = u16()
        val height = u16()
        val packed = u8()
        at += 2
        if (packed and 0x80 != 0) at += 3 * (1 shl ((packed and 7) + 1))
        var loops = false
        val delays = ArrayList<Int>()
        val frames = ArrayList<ByteArray>()
        while (true) {
            when (val block = u8()) {
                0x21 -> {
                    val label = u8()
                    var first = true
                    while (true) {
                        val length = u8()
                        if (length == 0) break
                        if (first && label == 0xF9) delays += (gif[at + 1].toInt() and 0xFF) or ((gif[at + 2].toInt() and 0xFF) shl 8)
                        if (first && label == 0xFF && String(gif, at, length, Charsets.US_ASCII) == "NETSCAPE2.0") loops = true
                        first = false
                        at += length
                    }
                }
                0x2C -> {
                    at += 4
                    check(u16() == width && u16() == height) { "quadro do tamanho da tela" }
                    check(u8() == 0) { "sem paleta local, sem entrelaçar" }
                    val minCodeSize = u8()
                    val data = ByteArrayOutputStream()
                    while (true) {
                        val length = u8()
                        if (length == 0) break
                        data.write(gif, at, length)
                        at += length
                    }
                    frames += decode(data.toByteArray(), minCodeSize, width * height)
                }
                0x3B -> return Parsed(width, height, loops, delays, frames)
                else -> error("bloco inesperado $block")
            }
        }
    }

    private fun decode(data: ByteArray, minCodeSize: Int, pixels: Int): ByteArray {
        val clear = 1 shl minCodeSize
        val end = clear + 1
        var bitPos = 0
        fun read(size: Int): Int {
            var code = 0
            for (bit in 0 until size) {
                val byte = bitPos ushr 3
                check(byte < data.size) { "o fluxo acabou antes do código de fim" }
                if ((data[byte].toInt() ushr (bitPos and 7)) and 1 != 0) code = code or (1 shl bit)
                bitPos++
            }
            return code
        }
        val prefix = IntArray(4096)
        val suffix = IntArray(4096)
        val firstOf = IntArray(4096)
        val lengthOf = IntArray(4096)
        for (i in 0 until clear) {
            suffix[i] = i
            firstOf[i] = i
            lengthOf[i] = 1
        }
        val out = ByteArray(pixels)
        var written = 0
        fun emit(code: Int) {
            val length = lengthOf[code]
            check(written + length <= pixels) { "mais pixels que a imagem" }
            var c = code
            for (k in length - 1 downTo 0) {
                out[written + k] = suffix[c].toByte()
                c = prefix[c]
            }
            written += length
        }
        var codeSize = minCodeSize + 1
        var available = end + 1
        var old = -1
        check(read(codeSize) == clear) { "o fluxo deve começar com o código de limpar" }
        while (true) {
            val code = read(codeSize)
            if (code == clear) {
                codeSize = minCodeSize + 1
                available = end + 1
                old = -1
                continue
            }
            if (code == end) break
            check(written < pixels) { "dados depois do último pixel" }
            if (old == -1) {
                check(code < clear) { "o primeiro código depois de limpar precisa ser literal" }
                emit(code)
                old = code
                continue
            }
            check(code <= available) { "código $code além da tabela ($available)" }
            if (available < 4096) {
                prefix[available] = old
                suffix[available] = if (code == available) firstOf[old] else firstOf[code]
                firstOf[available] = firstOf[old]
                lengthOf[available] = lengthOf[old] + 1
                available++
                if (available == (1 shl codeSize) && codeSize < 12) codeSize++
            }
            emit(code)
            old = code
        }
        check(written == pixels) { "a imagem tem $pixels pixels, o fluxo deu $written" }
        // Nothing but padding after the end code.
        check((bitPos + 7) / 8 == data.size) { "bytes sobrando depois do código de fim" }
        return out
    }
}

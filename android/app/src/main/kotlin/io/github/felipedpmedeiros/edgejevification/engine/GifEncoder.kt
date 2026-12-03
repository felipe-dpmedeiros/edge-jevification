package io.github.felipedpmedeiros.edgejevification.engine

import java.io.ByteArrayOutputStream

/**
 * A small GIF89a encoder for [FakeJevEngine]: a looping animation with one fixed 256-color palette (a 6 × 7 × 6 color
 * cube, ordered dithering) and the LZW the format asks for. No Android types, so a unit test decodes what it writes.
 * The real engine has its own (native/lumenjev/src/jev_gif.cpp).
 */
internal object GifEncoder {
    private const val MIN_CODE_SIZE = 8
    private const val CLEAR = 1 shl MIN_CODE_SIZE
    private const val END = CLEAR + 1
    private const val MAX_BITS = 12
    private const val MAX_CODES = 1 shl MAX_BITS

    private const val RED_LEVELS = 6
    private const val GREEN_LEVELS = 7
    private const val BLUE_LEVELS = 6

    /** 4 × 4 Bayer thresholds: the dither pattern stays put from frame to frame, so it does not crawl. */
    private val BAYER = intArrayOf(0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5)

    /** The palette, as RGB triplets: the 252 colors of the cube, then black for the four unused entries. */
    val palette: ByteArray = ByteArray(256 * 3).also { table ->
        for (r in 0 until RED_LEVELS) for (g in 0 until GREEN_LEVELS) for (b in 0 until BLUE_LEVELS) {
            val index = (r * GREEN_LEVELS + g) * BLUE_LEVELS + b
            table[index * 3] = level(r, RED_LEVELS).toByte()
            table[index * 3 + 1] = level(g, GREEN_LEVELS).toByte()
            table[index * 3 + 2] = level(b, BLUE_LEVELS).toByte()
        }
    }

    private fun level(step: Int, levels: Int): Int = step * 255 / (levels - 1)

    /**
     * The GIF of [frames] (ARGB pixels, row by row, [width] × [height] each), [delayCs] hundredths of a second per frame,
     * looping forever.
     */
    fun encode(frames: List<IntArray>, width: Int, height: Int, delayCs: Int): ByteArray {
        require(frames.isNotEmpty()) { "GIF sem quadros" }
        require(width in 1..0xFFFF && height in 1..0xFFFF) { "tamanho inválido: ${width}x$height" }
        val out = ByteArrayOutputStream(width * height * frames.size / 2)
        out.write("GIF89a".toByteArray(Charsets.US_ASCII))
        // Logical screen: global table of 256 colors (size field 7), 8 bits per primary.
        short(out, width)
        short(out, height)
        out.write(0xF7)
        out.write(0)
        out.write(0)
        out.write(palette)
        // NETSCAPE2.0: loop forever.
        out.write(byteArrayOf(0x21, 0xFF.toByte(), 0x0B))
        out.write("NETSCAPE2.0".toByteArray(Charsets.US_ASCII))
        out.write(byteArrayOf(0x03, 0x01, 0x00, 0x00, 0x00))
        val indices = ByteArray(width * height)
        for (frame in frames) {
            require(frame.size >= width * height) { "quadro menor que ${width}x$height" }
            // Graphic control: leave the frame in place (every frame covers the whole canvas), no transparency.
            out.write(byteArrayOf(0x21, 0xF9.toByte(), 0x04, 0x04))
            short(out, delayCs.coerceIn(2, 0xFFFF))
            out.write(0)
            out.write(0)
            // Image descriptor: the whole canvas, global palette, not interlaced.
            out.write(0x2C)
            short(out, 0)
            short(out, 0)
            short(out, width)
            short(out, height)
            out.write(0)
            quantize(frame, width, height, indices)
            lzw(indices, out)
        }
        out.write(0x3B)
        return out.toByteArray()
    }

    /** The palette entry of each pixel, with ordered dithering. */
    internal fun quantize(frame: IntArray, width: Int, height: Int, indices: ByteArray) {
        for (y in 0 until height) {
            val row = y * width
            for (x in 0 until width) {
                val pixel = frame[row + x]
                val threshold = BAYER[(y and 3) * 4 + (x and 3)]
                val r = channel(pixel shr 16 and 255, RED_LEVELS, threshold)
                val g = channel(pixel shr 8 and 255, GREEN_LEVELS, threshold)
                val b = channel(pixel and 255, BLUE_LEVELS, threshold)
                indices[row + x] = ((r * GREEN_LEVELS + g) * BLUE_LEVELS + b).toByte()
            }
        }
    }

    /** The cube level of one channel: the value plus a threshold in (-0.5, 0.5) of a step, rounded down. */
    private fun channel(value: Int, levels: Int, threshold: Int): Int {
        val scaled = value * (levels - 1) * 16 + (threshold * 2 + 1) * 255 / 2
        return (scaled / (255 * 16)).coerceIn(0, levels - 1)
    }

    private fun short(out: ByteArrayOutputStream, value: Int) {
        out.write(value and 0xFF)
        out.write(value shr 8 and 0xFF)
    }

    /**
     * Variable-width LZW of one frame, in sub-blocks of up to 255 bytes. The code width grows when the next free entry
     * no longer fits (the moment the decoder grows it, one entry behind the encoder); a full table (4096 entries) is
     * cleared.
     */
    private fun lzw(indices: ByteArray, out: ByteArrayOutputStream) {
        out.write(MIN_CODE_SIZE)
        val writer = BlockWriter(out)
        val table = CodeTable()
        var codeSize = MIN_CODE_SIZE + 1
        var next = END + 1
        fun emit(code: Int) {
            writer.write(code, codeSize)
            if (next >= (1 shl codeSize) && codeSize < MAX_BITS) codeSize++
        }
        emit(CLEAR)
        var prefix = indices[0].toInt() and 0xFF
        for (i in 1 until indices.size) {
            val symbol = indices[i].toInt() and 0xFF
            val key = (prefix shl 8) or symbol
            val found = table.get(key)
            if (found >= 0) {
                prefix = found
                continue
            }
            emit(prefix)
            if (next < MAX_CODES) {
                table.put(key, next++)
            } else {
                writer.write(CLEAR, codeSize)
                table.clear()
                codeSize = MIN_CODE_SIZE + 1
                next = END + 1
            }
            prefix = symbol
        }
        emit(prefix)
        writer.write(END, codeSize)
        writer.finish()
    }

    /** Open addressing over (prefix code, next symbol) → code, without boxing. */
    private class CodeTable {
        private val keys = IntArray(SIZE) { -1 }
        private val values = IntArray(SIZE)

        fun clear() = keys.fill(-1)

        fun get(key: Int): Int {
            var slot = hash(key)
            while (true) {
                val stored = keys[slot]
                if (stored == -1) return -1
                if (stored == key) return values[slot]
                slot = (slot + 1) and MASK
            }
        }

        fun put(key: Int, value: Int) {
            var slot = hash(key)
            while (keys[slot] != -1) slot = (slot + 1) and MASK
            keys[slot] = key
            values[slot] = value
        }

        private fun hash(key: Int): Int = (key * -0x61c88647) ushr (32 - BITS)

        companion object {
            private const val BITS = 14
            private const val SIZE = 1 shl BITS
            private const val MASK = SIZE - 1
        }
    }

    /** Codes packed least significant bit first, in sub-blocks of up to 255 bytes, then the empty block. */
    private class BlockWriter(private val out: ByteArrayOutputStream) {
        private val block = ByteArray(255)
        private var count = 0
        private var bits = 0
        private var pending = 0

        fun write(code: Int, size: Int) {
            bits = bits or (code shl pending)
            pending += size
            while (pending >= 8) {
                byte(bits and 0xFF)
                bits = bits ushr 8
                pending -= 8
            }
        }

        fun finish() {
            if (pending > 0) byte(bits and 0xFF)
            bits = 0
            pending = 0
            flushBlock()
            out.write(0)
        }

        private fun byte(value: Int) {
            block[count++] = value.toByte()
            if (count == block.size) flushBlock()
        }

        private fun flushBlock() {
            if (count == 0) return
            out.write(count)
            out.write(block, 0, count)
            count = 0
        }
    }
}

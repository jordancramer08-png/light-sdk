package com.thelightphone.reader.data

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * The cover pictures kept in cache folders: a book's small one for the Library rows and its
 * larger one for Book Details (CLAUDE.md 6), and a comic's row cover (CLAUDE.md 12). Sizes are
 * pixels on the 1080 × 1240 screen. [fills] = the picture fills its box (the row crops the
 * overflow); otherwise it fits inside it. [jpeg] = saved as JPEG (comic art makes big PNGs).
 */
enum class CoverSize(val fileName: String, val widthPx: Int, val heightPx: Int, val fills: Boolean, val jpeg: Boolean = false) {
    /** Drawn about 150 × 225 px at the left of a Library book row. */
    SMALL("cover-small.png", 150, 225, fills = true),

    /** Drawn up to about 480 × 720 px at the top of Book Details (and Comic Details, decoded when it opens). */
    LARGE("cover-large.png", 480, 720, fills = false),

    /** Drawn about 224 × 336 px at the left of a comics row. */
    COMIC_ROW("cover-row.jpg", 240, 360, fills = true, jpeg = true),
}

/** The covers saved for a book. */
val BOOK_COVER_SIZES = listOf(CoverSize.SMALL, CoverSize.LARGE)

/**
 * Turns a cover's bytes (JPEG, PNG, … as found in the EPUB or the CBZ) into cover pictures. Uses
 * Android's BitmapFactory, so it only runs on the phone; LibraryStore takes it as a
 * parameter so its tests can use a stand-in.
 */
object CoverImages {

    /**
     * Writes the pictures of [sizes] (small and large, for a book) into [folder]. False if the
     * bytes aren't a picture Android can read.
     */
    fun save(bytes: ByteArray, folder: File, sizes: List<CoverSize> = BOOK_COVER_SIZES): Boolean {
        val largest = sizes.maxByOrNull { it.widthPx } ?: return false
        val decoded = decodeAtLeast(bytes, largest) ?: return false
        try {
            for (size in sizes) {
                val scaled = scaledFor(decoded, size)
                try {
                    File(folder, size.fileName).outputStream().use {
                        if (size.jpeg) scaled.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, it)
                        else scaled.compress(Bitmap.CompressFormat.PNG, 100, it)
                    }
                } finally {
                    if (scaled !== decoded) scaled.recycle()
                }
            }
        } finally {
            decoded.recycle()
        }
        return true
    }

    /** Only the row cover: a comic's first page, for its row in the comics list. */
    fun saveComicRow(bytes: ByteArray, folder: File): Boolean = save(bytes, folder, listOf(CoverSize.COMIC_ROW))

    /**
     * The large cover as a picture, not saved: Comic Details decodes a comic's first page when
     * it opens, so no extra file is kept per comic. Null if the bytes aren't a readable picture.
     */
    fun decodeLarge(bytes: ByteArray): Bitmap? {
        val decoded = decodeAtLeast(bytes, CoverSize.LARGE) ?: return null
        val scaled = scaledFor(decoded, CoverSize.LARGE)
        if (scaled !== decoded) decoded.recycle()
        return scaled
    }

    /**
     * Decodes the picture at a fraction of its size (inSampleSize, a power of 2) that is still
     * at least as big as [size], so a huge cover never fills the phone's memory.
     */
    private fun decodeAtLeast(bytes: ByteArray, size: CoverSize): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val options = BitmapFactory.Options().apply {
            inSampleSize = sampleSize(bounds.outWidth, bounds.outHeight, size.widthPx, size.heightPx)
        }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    }

    /**
     * The large cover fits inside its box; the row covers fill theirs (the row crops the
     * overflow), so all look sharp. Never scaled up.
     */
    private fun scaledFor(bitmap: Bitmap, size: CoverSize): Bitmap {
        val widthRatio = size.widthPx.toFloat() / bitmap.width
        val heightRatio = size.heightPx.toFloat() / bitmap.height
        val ratio = if (size.fills) max(widthRatio, heightRatio) else min(widthRatio, heightRatio)
        if (ratio >= 1f) return bitmap
        val width = (bitmap.width * ratio).roundToInt().coerceAtLeast(1)
        val height = (bitmap.height * ratio).roundToInt().coerceAtLeast(1)
        return Bitmap.createScaledBitmap(bitmap, width, height, true)
    }
}

/** JPEG quality for comic row covers: small files, no visible loss at row size. */
private const val JPEG_QUALITY = 85

/**
 * The largest power of 2 that shrinks a [width] × [height] picture while keeping it at least
 * [minWidth] wide and [minHeight] tall (1 when it's already small).
 */
fun sampleSize(width: Int, height: Int, minWidth: Int, minHeight: Int): Int {
    var sample = 1
    while (width / (sample * 2) >= minWidth && height / (sample * 2) >= minHeight) sample *= 2
    return sample
}

package com.thelightphone.reader.data

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.thelightphone.reader.THUMBNAIL_HEIGHT_PX
import com.thelightphone.reader.THUMBNAIL_WIDTH_PX
import com.thelightphone.reader.comics.fittedSize
import java.io.File

/**
 * The page grid's thumbnails (CLAUDE.md 12, "Page grid"): a page made small enough to fit
 * [THUMBNAIL_WIDTH_PX] × [THUMBNAIL_HEIGHT_PX], saved as a JPEG in the comic's cache folder.
 * Uses Android's BitmapFactory, so it only runs on the phone. Call it off the main thread.
 */
object ComicThumbnails {

    /**
     * The page's thumbnail from its [bytes]: decoded at a fraction of its size (inSampleSize, a
     * power of 2, never the full page), then scaled down to fit the box. Two bytes a pixel
     * (RGB_565), half the memory of the full colors. Null if the bytes aren't a readable picture.
     */
    fun make(bytes: ByteArray): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= 0) return null
        val (fitWidth, fitHeight) = fittedSize(width, height, THUMBNAIL_WIDTH_PX, THUMBNAIL_HEIGHT_PX)
        val options = BitmapFactory.Options().apply {
            inSampleSize = sampleSize(width, height, fitWidth, fitHeight)
            inPreferredConfig = Bitmap.Config.RGB_565
        }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: return null
        if (decoded.width <= fitWidth && decoded.height <= fitHeight) return decoded
        val scaled = Bitmap.createScaledBitmap(decoded, fitWidth, fitHeight, true)
        if (scaled !== decoded) decoded.recycle()
        return scaled
    }

    /** Writes [bitmap] to [file] as a JPEG. False if it couldn't be written. */
    fun save(bitmap: Bitmap, file: File): Boolean =
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, THUMBNAIL_JPEG_QUALITY, it) }

    /** A thumbnail saved before, read back (RGB_565). Null if the file is missing or can't be read. */
    fun read(file: File): Bitmap? {
        if (!file.isFile) return null
        val options = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.RGB_565 }
        return BitmapFactory.decodeFile(file.path, options)
    }
}

/** JPEG quality for thumbnails: small files (about 10–20 KB), no visible loss at grid size. */
private const val THUMBNAIL_JPEG_QUALITY = 80

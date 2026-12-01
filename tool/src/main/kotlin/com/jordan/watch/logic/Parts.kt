package com.jordan.watch.logic

import kotlinx.serialization.Serializable

/**
 * One part of a video too long for the phone's player in one file (Session 23). The PC
 * script cuts it into parts of about 2 hours (video.part01.mp4, movie.part02.mp4,
 * S01E01.part03.mp4) and lists them in the json's "parts", in order. [startSec] is where the
 * part starts on the whole video's timeline.
 */
@Serializable
data class VideoPart(
    val file: String,
    val startSec: Double = 0.0,
    val durationSec: Double = 0.0,
    val bytes: Long? = null,
)

/** One part as the player uses it: its file name, and where it starts and how long it is (ms). */
data class PlayPart(val file: String, val startMs: Long, val durationMs: Long)

/**
 * The sums for playing parts as one video: the seek bar, resume point and chapters use the
 * whole video's time; the player is given one part and a time inside it.
 */
object Parts {

    private val partName = Regex("""^(.+)\.part(\d{1,3})$""", RegexOption.IGNORE_CASE)

    /** The parts of a title, or its one [file] as a single part (length 0 = not known). */
    fun of(parts: List<VideoPart>, file: String): List<PlayPart> {
        val listed = parts.filter { it.file.isNotBlank() }
        if (listed.size < 2) return listOf(PlayPart(listed.firstOrNull()?.file ?: file, 0L, ((listed.firstOrNull()?.durationSec ?: 0.0) * 1000).toLong()))
        return listed.sortedBy { it.startSec }.map { PlayPart(it.file, (it.startSec * 1000).toLong(), (it.durationSec * 1000).toLong()) }
    }

    /** The whole video's length: where the last part starts plus its length. */
    fun totalMs(parts: List<PlayPart>): Long = parts.lastOrNull()?.let { it.startMs + it.durationMs } ?: 0L

    /** Which part [wholeMs] falls in (the first one before 0, the last one after the end). */
    fun indexAt(parts: List<PlayPart>, wholeMs: Long): Int =
        parts.indexOfLast { it.startMs <= wholeMs }.coerceAtLeast(0)

    /** The part [wholeMs] falls in, and the time inside that part. */
    fun toPart(parts: List<PlayPart>, wholeMs: Long): Pair<Int, Long> {
        val index = indexAt(parts, wholeMs)
        val part = parts.getOrNull(index) ?: return 0 to wholeMs.coerceAtLeast(0L)
        val inside = (wholeMs - part.startMs).coerceAtLeast(0L)
        return index to if (part.durationMs > 0) inside.coerceAtMost(part.durationMs) else inside
    }

    /** The whole video's time of [insideMs] into part [index]. */
    fun toWhole(parts: List<PlayPart>, index: Int, insideMs: Long): Long =
        (parts.getOrNull(index)?.startMs ?: 0L) + insideMs.coerceAtLeast(0L)

    /** "Part 2 of 8", or null for a video in one file. */
    fun label(index: Int, count: Int): String? = if (count > 1) "Part ${index + 1} of $count" else null

    /** The part after [index], or null after the last one. */
    fun next(index: Int, count: Int): Int? = (index + 1).takeIf { it < count }

    /** The part number in a file name without extension ("S01E01.part02" -> 2), or null. */
    fun partNumber(nameWithoutExtension: String): Int? =
        partName.matchEntire(nameWithoutExtension)?.groupValues?.get(2)?.toIntOrNull()

    /** The name without ".partNN" ("S01E01.part02" -> "S01E01"; "S01E01" stays). */
    fun baseName(nameWithoutExtension: String): String =
        partName.matchEntire(nameWithoutExtension)?.groupValues?.get(1) ?: nameWithoutExtension

    /** A later part's file (part 2 and on): not a title of its own when scanning a season. */
    fun isLaterPart(nameWithoutExtension: String): Boolean = (partNumber(nameWithoutExtension) ?: 1) > 1

    /** The whole video's file name, for finding its .srt files: "video.part01.mp4" -> "video.mp4". */
    fun wholeFileName(fileName: String): String {
        val dot = fileName.lastIndexOf('.')
        if (dot <= 0) return fileName
        return baseName(fileName.substring(0, dot)) + fileName.substring(dot)
    }
}

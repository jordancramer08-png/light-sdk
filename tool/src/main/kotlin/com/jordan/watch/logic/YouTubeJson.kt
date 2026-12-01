package com.jordan.watch.logic

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import kotlin.math.abs

/** One chapter of a YouTube video: where it starts (seconds) and its name. */
@Serializable
data class Chapter(val startSec: Int = 0, val title: String = "")

/** One YouTube video, from video.json (written by the PC script). Only id and title are certain. */
@Serializable
data class YouTubeVideo(
    val schema: Int = 1,
    /** "yt/<videoId>": the key for resume, watched marks and the Watchlist. */
    val id: String,
    val videoId: String = "",
    val title: String,
    val channel: String = "",
    /** "2026-05-01", or null / "0000-00-00" when the PC could not find it. */
    val uploadDate: String? = null,
    val description: String = "",
    val chapters: List<Chapter> = emptyList(),
    val durationSec: Int? = null,
    val width: Int? = null,
    val height: Int? = null,
    val videoCodec: String? = null,
    val audioCodec: String? = null,
    val thumb: String? = "thumb.jpg",
    val file: String? = null,
    val bytes: Long? = null,
    /** Language codes of the sidecar .srt files ("en", "es"). */
    val subtitles: List<String> = emptyList(),
    val sentAt: String? = null,
    /** A video too long for the phone in one file: its parts in order ([file] is the first). */
    val parts: List<VideoPart> = emptyList(),
) {
    /** The upload date as "2026-05-01", or null when unknown. */
    val uploadDay: String?
        get() = uploadDate?.trim()?.takeIf { UPLOAD_DAY.matches(it) && !it.startsWith("0000") }

    /** Length in whole minutes (rounded up, at least 1), or null when unknown. */
    val durationMin: Int?
        get() = durationSec?.takeIf { it > 0 }?.let { (it + 59) / 60 }
}

/** "2026-05-01". (Not inside the class: a serializable class keeps a public companion.) */
private val UPLOAD_DAY = Regex("""\d{4}-\d{2}-\d{2}""")

/** One channel, from channel.json. */
@Serializable
data class YouTubeChannel(
    val schema: Int = 1,
    /** "yt-channel/<Channel>". */
    val id: String,
    val title: String,
)

/**
 * Reads the json files the PC script writes for YouTube. A missing or broken file never
 * crashes: the video falls back to what its folder name says
 * ("2026-05-01 - Title (VIDEOID)"), the channel to its folder name.
 */
object YouTubeJson {

    const val CHANNEL_PREFIX = "yt-channel/"
    const val VIDEO_PREFIX = "yt/"

    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }
    private val folderName = Regex("""^(\d{4}-\d{2}-\d{2}) - (.*) \(([A-Za-z0-9_-]{11})\)$""")

    /** [folder] is `.../YouTube/<Channel>/<day - Title (ID)>`; [channelTitle] fills in a missing channel. */
    fun readVideo(folder: File, channelTitle: String): YouTubeVideo {
        parseOrNull(AtomicFile.readTextOrNull(File(folder, "video.json")), YouTubeVideo.serializer())?.let {
            return if (it.channel.isBlank()) it.copy(channel = channelTitle) else it
        }
        val match = folderName.matchEntire(folder.name.trim())
        val day = match?.groupValues?.get(1)
        val title = match?.groupValues?.get(2) ?: folder.name.trim()
        val videoId = match?.groupValues?.get(3) ?: folder.name.trim()
        return YouTubeVideo(id = VIDEO_PREFIX + videoId, videoId = videoId, title = title, channel = channelTitle, uploadDate = day)
    }

    /** [folder] is `.../YouTube/<Channel>`. */
    fun readChannel(folder: File): YouTubeChannel {
        parseOrNull(AtomicFile.readTextOrNull(File(folder, "channel.json")), YouTubeChannel.serializer())?.let {
            if (it.title.isNotBlank()) return it
        }
        return YouTubeChannel(id = CHANNEL_PREFIX + folder.name, title = folder.name)
    }

    /** The "file" video.json names, or null when the json is missing, broken or names none. */
    fun videoFileName(jsonFile: File): String? =
        parseOrNull(AtomicFile.readTextOrNull(jsonFile), YouTubeVideo.serializer())?.file?.takeIf { it.isNotBlank() }

    private fun <T> parseOrNull(text: String?, serializer: KSerializer<T>): T? {
        if (text == null) return null
        return try {
            json.decodeFromString(serializer, text)
        } catch (e: Exception) {
            null
        }
    }
}

/** The chapter sums: cleaning the list, tick marks on the seek bar, the current chapter, jumps. */
object Chapters {

    /** Pressing "previous chapter" this far into a chapter goes to its start, not the one before. */
    private const val RESTART_WITHIN_MS = 3_000L

    /** Sorted, no negatives, no repeats, none past the end (when the length is known). */
    fun clean(chapters: List<Chapter>, durationSec: Int?): List<Chapter> =
        chapters.filter { it.startSec >= 0 && (durationSec == null || durationSec <= 0 || it.startSec < durationSec) }
            .sortedBy { it.startSec }
            .distinctBy { it.startSec }

    /** Where each chapter after the first begins, 0..1 along the seek bar (for the tick marks). */
    fun tickFractions(chapters: List<Chapter>, durationMs: Long): List<Float> {
        if (durationMs <= 0) return emptyList()
        return chapters.map { it.startSec * 1000L }
            .filter { it > 0 && it < durationMs }
            .map { it.toFloat() / durationMs }
    }

    /** The chapter playing at [positionMs], or null before the first one starts. */
    fun at(chapters: List<Chapter>, positionMs: Long): Chapter? =
        chapters.lastOrNull { it.startSec * 1000L <= positionMs }

    /**
     * Where "next chapter" (+1) or "previous chapter" (-1) goes, in ms, or null when there is
     * nowhere to go. Previous restarts the current chapter when more than 3 s into it.
     */
    fun jumpTarget(chapters: List<Chapter>, positionMs: Long, direction: Int): Long? {
        if (chapters.isEmpty()) return null
        if (direction > 0) return chapters.firstOrNull { it.startSec * 1000L > positionMs }?.let { it.startSec * 1000L }
        val current = at(chapters, positionMs) ?: return 0L
        val start = current.startSec * 1000L
        if (positionMs - start > RESTART_WITHIN_MS) return start
        return chapters.lastOrNull { it.startSec * 1000L < start }?.let { it.startSec * 1000L } ?: 0L
    }

    /** "1:05  Chapter name" lines for the detail page. */
    fun lines(chapters: List<Chapter>): List<String> =
        chapters.map { PlayerMath.timeLabel(it.startSec * 1000L) + "  " + it.title.ifBlank { "Chapter" } }
}

/** The speed a channel's new videos start at. */
object ChannelSpeed {

    /** What tapping the channel's Speed button steps through. */
    val choices: List<Float> = listOf(1.0f, 1.25f, 1.5f, 1.75f, 2.0f)

    /** The next choice after [current], going back to the first after the last. */
    fun next(current: Float): Float {
        val snapped = Speed.snap(current)
        val index = choices.indexOfFirst { abs(it - snapped) < 0.001f }
        return choices[(index + 1) % choices.size]
    }
}

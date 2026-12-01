package com.jordan.watch.logic

/**
 * Why a file can't be played, in a few plain words for under "Can't play this file.", and the
 * text written to the error log (/sdcard/Watch/.logs/player-errors.txt) that
 * Watch-Why-Wont-It-Play.cmd shows on the PC. Each log entry starts with
 * "<date> <time>  <title id>  <reason>" (the PC script looks for that line).
 */
object PlayErrors {

    const val FILE_MISSING = "File missing"
    const val OUT_OF_MEMORY = "Out of memory"
    const val CUT_OFF = "Cut off"
    const val BAD_INDEX = "Bad index"
    const val NO_PERMISSION = "No permission to read it"
    const val UNKNOWN_TYPE = "Not a video Watch knows"
    const val CANT_DECODE_PICTURE = "The phone can't decode the picture"
    const val CANT_DECODE_SOUND = "The phone can't decode the sound"
    const val SOUND_OUTPUT = "Sound output failed"

    /** Keep the log under this many characters; older entries go first. */
    const val LOG_MAX_CHARS = 200_000

    /**
     * The short reason. [codeName] is the player's error code name ("ERROR_CODE_IO_UNSPECIFIED")
     * or null when the player never got the file; [detail] is every cause, one per line.
     * [fileBytes] / [sentBytes]: the file's size now and the size the PC sent (null = unknown).
     */
    fun reason(codeName: String?, detail: String, fileExists: Boolean, fileBytes: Long = 0L, sentBytes: Long? = null): String {
        if (!fileExists) return FILE_MISSING
        if ("OutOfMemoryError" in detail) return OUT_OF_MEMORY
        if (sentBytes != null && sentBytes > 0 && fileBytes in 0 until sentBytes) return CUT_OFF
        val code = codeName.orEmpty()
        return when {
            code == "ERROR_CODE_IO_FILE_NOT_FOUND" -> FILE_MISSING
            code == "ERROR_CODE_IO_NO_PERMISSION" -> NO_PERMISSION
            code == "ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE" || "EOFException" in detail -> CUT_OFF
            code == "ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED" || "UnrecognizedInputFormatException" in detail -> UNKNOWN_TYPE
            code.startsWith("ERROR_CODE_PARSING_") || "ParserException" in detail -> BAD_INDEX
            code.startsWith("ERROR_CODE_DECOD") -> if ("Audio" in detail) CANT_DECODE_SOUND else CANT_DECODE_PICTURE
            code.startsWith("ERROR_CODE_AUDIO_TRACK") -> SOUND_OUTPUT
            code.isNotEmpty() -> "Unknown error (${code.removePrefix("ERROR_CODE_").lowercase().replace('_', ' ')})"
            else -> "Unknown error"
        }
    }

    /** What to do next, one short line under the reason. */
    fun hint(reason: String): String = when (reason) {
        OUT_OF_MEMORY -> "The video is too long for the phone in one piece. Send it again with Watch-Phone-Sync: it goes in parts."
        FILE_MISSING, CUT_OFF, BAD_INDEX -> "Send it again with Watch-Phone-Sync."
        NO_PERMISSION -> "Run Watch-Phone-Sync, option 5."
        else -> "Run Watch-Why-Wont-It-Play on the PC for more."
    }

    /**
     * One log entry. [whenText] = "2026-12-01 10:15:00"; [lines] = more lines (file, size,
     * memory, the player's detail), each indented by two spaces. Ends with a blank line.
     */
    fun logEntry(whenText: String, id: String, reason: String, lines: List<String>): String = buildString {
        append(whenText).append("  ").append(id.ifBlank { "?" }).append("  ").append(reason).append('\n')
        lines.flatMap { it.lines() }.filter { it.isNotBlank() }.forEach { append("  ").append(it.trimEnd()).append('\n') }
        append('\n')
    }

    /** The log with [entry] added at the end; when it gets too long, the oldest entries go. */
    fun appendTrimmed(old: String?, entry: String, maxChars: Int = LOG_MAX_CHARS): String {
        val all = old.orEmpty() + entry
        if (all.length <= maxChars) return all
        val cut = all.length - maxChars / 2
        val start = all.indexOf("\n\n", cut).takeIf { it >= 0 }?.plus(2) ?: (all.length - entry.length)
        return all.substring(start.coerceAtMost(all.length - entry.length))
    }

    /** "75.6 MB" / "7.2 GB" for the log. */
    fun sizeText(bytes: Long): String = when {
        bytes >= 1_000_000_000L -> String.format(java.util.Locale.US, "%.1f GB", bytes / 1e9)
        else -> String.format(java.util.Locale.US, "%.1f MB", bytes / 1e6)
    }
}

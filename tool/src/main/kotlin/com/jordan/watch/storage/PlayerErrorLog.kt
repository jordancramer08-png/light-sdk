package com.jordan.watch.storage

import com.jordan.watch.logic.AtomicFile
import com.jordan.watch.logic.PlayErrors
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * The player's error log: /sdcard/Watch/.logs/player-errors.txt. Every time Watch can't play a
 * file it adds an entry (title, file, size, memory, and the player's whole error).
 * Watch-Why-Wont-It-Play.cmd shows it on the PC and copies it to logs\. Hidden from the
 * library scan (the folder starts with "."), so it never shows up as a title.
 */
object PlayerErrorLog {

    val file: File = File(WatchPaths.root, ".logs/player-errors.txt")

    /** Adds one entry. Blocking (call it off the main thread); a failed write is ignored. */
    fun add(id: String, reason: String, title: String, video: File?, detail: String) {
        val runtime = Runtime.getRuntime()
        val usedMb = (runtime.totalMemory() - runtime.freeMemory()) / 1_000_000
        val lines = buildList {
            if (title.isNotBlank()) add("title: $title")
            if (video != null) add("file: ${video.path} (${if (video.isFile) PlayErrors.sizeText(video.length()) else "not there"})")
            add("memory: Watch may use ${runtime.maxMemory() / 1_000_000} MB; $usedMb MB in use")
            add(detail)
        }
        val now = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
        val entry = PlayErrors.logEntry(now, id, reason, lines)
        runCatching { AtomicFile.writeText(file, PlayErrors.appendTrimmed(AtomicFile.readTextOrNull(file), entry)) }
    }
}

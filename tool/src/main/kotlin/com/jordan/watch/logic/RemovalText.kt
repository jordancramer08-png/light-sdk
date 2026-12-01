package com.jordan.watch.logic

/**
 * The words of the "Remove from phone" screen. The app only hides the title and lists its id in
 * .state/remove-requests.json; the files are deleted by Watch-Phone-Sync.cmd on the PC, which
 * lists them and asks first (see [RemovalRepository]).
 */
object RemovalText {

    /** "Remove Up (2.1 GB) from the phone?"; a show: "Remove Bluey, every episode, from the phone?" */
    fun question(title: String, bytes: Long?, wholeShow: Boolean): String {
        val size = bytes?.takeIf { it > 0 }?.let { " (" + StorageMath.formatBytes(it) + ")" } ?: ""
        val what = if (wholeShow) "$title, every episode," else title
        return "Remove $what$size from the phone?"
    }

    const val EXPLAIN =
        "It disappears from Watch now, but its files stay on the phone and use space until you plug " +
            "the phone into the PC and run Watch-Phone-Sync.cmd. It lists them and asks before deleting.\n\n" +
            "Watched marks and places are kept, so it resumes if you send it again."
}

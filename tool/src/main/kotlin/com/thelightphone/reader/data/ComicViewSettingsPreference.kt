package com.thelightphone.reader.data

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import com.thelightphone.reader.comics.ComicViewSettings
import com.thelightphone.reader.comics.PanelMargin
import com.thelightphone.reader.comics.PanelTransition
import com.thelightphone.reader.comics.ReadingDirection
import com.thelightphone.reader.comics.SpreadSetting
import kotlinx.coroutines.flow.first

/**
 * Remembers the comic viewer's settings, in the tool's DataStore. Panel margin, Rotate spreads,
 * Reading direction and Spreads are kept per series (the comic's folder: keys
 * `comic_series:<folder>:<setting>`); Panel transition, Crop margins, Auto-advance, Group small
 * panels, Hide rest of page and Show whole page first / last for every comic. A series with
 * nothing saved yet starts with the margin last picked by hand (else None), the Rotate spreads
 * used last, left to right and spreads Auto.
 */
class ComicViewSettingsPreference(private val dataStore: DataStore<Preferences>) {

    /** The settings for a comic in [folder]; anything missing or unknown is that setting's default. */
    suspend fun load(folder: String): ComicViewSettings {
        val prefs = dataStore.data.first()
        return ComicViewSettings(
            margin = PanelMargin.fromSavedName(prefs[seriesKey(folder, "margin")] ?: prefs[MARGIN_PICKED]),
            transition = PanelTransition.fromSavedName(prefs[TRANSITION]),
            rotateSpreads = prefs[seriesFlag(folder, "rotate_spreads")] ?: prefs[ROTATE_SPREADS] ?: false,
            cropMargins = prefs[CROP_MARGINS] ?: true,
            direction = ReadingDirection.fromSavedName(prefs[seriesKey(folder, "direction")]),
            spreads = SpreadSetting.fromSavedName(prefs[seriesKey(folder, "spreads")]),
            autoAdvance = prefs[AUTO_ADVANCE] ?: false,
            groupSmallPanels = prefs[GROUP_SMALL_PANELS] ?: true,
            hideRestOfPage = prefs[HIDE_REST_OF_PAGE] ?: true,
            wholePageFirst = prefs[WHOLE_PAGE_FIRST] ?: false,
            wholePageLast = prefs[WHOLE_PAGE_LAST] ?: true,
            closeUps = prefs[CLOSE_UPS] ?: true,
            pageSections = prefs[PAGE_SECTIONS] ?: true,
        )
    }

    /**
     * Saves the series' settings for [folder], and the rest (and the latest Rotate spreads) for
     * every comic. [marginPicked]: the margin was just changed by hand, so a new series starts with it.
     */
    suspend fun save(folder: String, settings: ComicViewSettings, marginPicked: Boolean = false) {
        dataStore.edit { prefs ->
            prefs[seriesKey(folder, "margin")] = settings.margin.name
            prefs[seriesFlag(folder, "rotate_spreads")] = settings.rotateSpreads
            prefs[seriesKey(folder, "direction")] = settings.direction.name
            prefs[seriesKey(folder, "spreads")] = settings.spreads.name
            if (marginPicked) prefs[MARGIN_PICKED] = settings.margin.name
            prefs[TRANSITION] = settings.transition.name
            prefs[ROTATE_SPREADS] = settings.rotateSpreads
            prefs[CROP_MARGINS] = settings.cropMargins
            prefs[AUTO_ADVANCE] = settings.autoAdvance
            prefs[GROUP_SMALL_PANELS] = settings.groupSmallPanels
            prefs[HIDE_REST_OF_PAGE] = settings.hideRestOfPage
            prefs[WHOLE_PAGE_FIRST] = settings.wholePageFirst
            prefs[WHOLE_PAGE_LAST] = settings.wholePageLast
            prefs[CLOSE_UPS] = settings.closeUps
            prefs[PAGE_SECTIONS] = settings.pageSections
        }
    }

    private fun seriesKey(folder: String, name: String) = stringPreferencesKey(seriesKeyName(folder, name))
    private fun seriesFlag(folder: String, name: String) = booleanPreferencesKey(seriesKeyName(folder, name))

    companion object {
        /**
         * The margin last picked by hand. (The older key "comic_panel_margin" was written with
         * any change of any setting, so it isn't read: a series with nothing saved starts at None.)
         */
        private val MARGIN_PICKED = stringPreferencesKey("comic_panel_margin_picked")
        private val TRANSITION = stringPreferencesKey("comic_panel_transition")
        private val ROTATE_SPREADS = booleanPreferencesKey("comic_rotate_spreads")
        private val CROP_MARGINS = booleanPreferencesKey("comic_crop_margins")
        private val AUTO_ADVANCE = booleanPreferencesKey("comic_auto_advance")
        private val GROUP_SMALL_PANELS = booleanPreferencesKey("comic_group_panels")
        private val HIDE_REST_OF_PAGE = booleanPreferencesKey("comic_hide_rest_of_page")
        private val WHOLE_PAGE_FIRST = booleanPreferencesKey("comic_whole_page_first")
        private val WHOLE_PAGE_LAST = booleanPreferencesKey("comic_whole_page_last")
        private val CLOSE_UPS = booleanPreferencesKey("comic_close_ups")
        private val PAGE_SECTIONS = booleanPreferencesKey("comic_page_sections")

        /** Every per-series key starts with this. */
        const val SERIES_PREFIX = "comic_series:"

        fun seriesKeyName(folder: String, name: String) = "$SERIES_PREFIX$folder:$name"
    }
}

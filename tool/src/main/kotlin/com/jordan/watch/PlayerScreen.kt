package com.jordan.watch

import android.view.KeyEvent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import com.jordan.watch.logic.Aspect
import com.jordan.watch.logic.AudioOnly
import com.jordan.watch.logic.Browse
import com.jordan.watch.logic.AspectMode
import com.jordan.watch.logic.Chapter
import com.jordan.watch.logic.Chapters
import com.jordan.watch.logic.Cue
import com.jordan.watch.logic.CollectionOrders
import com.jordan.watch.logic.NextUp
import com.jordan.watch.logic.NextUpCountdown
import com.jordan.watch.logic.Parts
import com.jordan.watch.logic.PlayErrors
import com.jordan.watch.logic.PlayPart
import com.jordan.watch.logic.PlayerMath
import com.jordan.watch.logic.Resume
import com.jordan.watch.logic.SleepTimer
import com.jordan.watch.logic.Speed
import com.jordan.watch.logic.Subtitles
import com.jordan.watch.storage.PlayerErrorLog
import com.jordan.watch.storage.WatchLibrary
import com.jordan.watch.storage.WatchPaths
import com.jordan.watch.ui.BackTopBar
import com.jordan.watch.ui.CenteredMessage
import com.jordan.watch.ui.OneLine
import com.jordan.watch.ui.ThemedScreen
import com.jordan.watch.ui.VolumeKeyScreen
import com.jordan.watch.ui.quarterTurned
import com.thelightphone.sdk.SealedLightActivity
import com.thelightphone.sdk.ui.LightIcon
import com.thelightphone.sdk.ui.LightIconConfiguration
import com.thelightphone.sdk.ui.LightIcons
import com.thelightphone.sdk.ui.LightText
import com.thelightphone.sdk.ui.LightTextVariant
import com.thelightphone.sdk.ui.LightTheme
import com.thelightphone.sdk.ui.LightThemeColors
import com.thelightphone.sdk.ui.LightTouchableProgressBar
import com.thelightphone.sdk.ui.designVerticalPxToDp
import com.thelightphone.sdk.ui.gridUnitsAsDp
import com.thelightphone.sdk.ui.lightClickable
import com.thelightphone.sdk.video.DefaultLightVideo
import com.thelightphone.sdk.video.LightVideoError
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File

/** Which panel is open over the player (only one at a time). */
enum class PlayerPanel { NONE, SPEED, AUDIO, SUBTITLES, SLEEP, DETAILS }

/** Off, a track inside the video file, or a sidecar .srt (by its place in the list). */
sealed interface SubtitleChoice {
    data object Off : SubtitleChoice
    data class Embedded(val trackId: String) : SubtitleChoice
    data class Sidecar(val index: Int) : SubtitleChoice
}

/** A sidecar .srt file, already read. */
data class SidecarTrack(val name: String, val cues: List<Cue>)

/**
 * Full-screen player for one movie, episode or YouTube video, and the next ones after it
 * (videos have no "next": the chapter buttons and tick marks take their place). The app stays
 * portrait; with [FeatureFlags.ROTATED_PLAYER] on, the rotate button turns the whole player
 * (picture, controls and touches) 90 degrees without stopping it. Position and speed are
 * saved every 10 s while playing and at once on pause, seek, speed change and leaving.
 * The panels (speed, audio, subtitles, sleep, details) are in PlayerPanels.kt.
 * Audio only (behind [FeatureFlags.AUDIO_ONLY]) hands the sound to [AudioOnlySound] and shows
 * the page in AudioOnlyMode.kt; the controls below act on whichever one is playing.
 *
 * A video in parts (Session 23: too long for the phone's player in one file) plays as one: the
 * seek bar, chapters and the saved place use the whole video's time; the player is given one
 * part ([partIndex]) and moves on to the next by itself. "Part 2 of 8" shows under the seek bar.
 * When a file can't be played, the screen says why in a few words and the whole error goes to
 * /sdcard/Watch/.logs/player-errors.txt ([PlayerErrorLog]).
 */
class PlayerScreen(private val sealedActivity: SealedLightActivity, startId: String) : VolumeKeyScreen<Unit>(sealedActivity) {

    internal val player = DefaultLightVideo(sealedActivity).newPlayer()
    internal val playback = WatchLibrary.repositories.playback
    internal val settings = WatchLibrary.repositories.settings
    internal var id by mutableStateOf(startId)
    private var started = false
    private var cantPlay by mutableStateOf(false)
    /** Why it can't be played, in a few words (shown under "Can't play this file."). */
    private var cantPlayReason by mutableStateOf<String?>(null)
    private var loggedError: LightVideoError? = null
    private var turns by mutableIntStateOf(0)
    private var controlsShown by mutableStateOf(true)
    private var lastTouchMs by mutableLongStateOf(0L)
    internal var panel by mutableStateOf(PlayerPanel.NONE)
    private var dragFraction by mutableStateOf<Float?>(null)
    private var locked by mutableStateOf(false)
    private var lockHintShown by mutableStateOf(false)
    private var aspect by mutableStateOf(AspectMode.FIT)
    private var pinch by mutableFloatStateOf(1f)
    internal var subtitleChoice by mutableStateOf<SubtitleChoice>(SubtitleChoice.Off)
    internal var subtitleOffsetMs by mutableLongStateOf(0L)
    internal val sidecars = MutableStateFlow<List<SidecarTrack>>(emptyList())
    internal var sleepChoice by mutableStateOf<Int?>(null)
    internal var sleepEndsAt by mutableStateOf<Long?>(null)
    internal var nowMs by mutableLongStateOf(System.currentTimeMillis())
    private var nextUpStartedAt by mutableStateOf<Long?>(null)
    internal var fileBytes = 0L

    /** The title's parts (one for most titles), and which one the picture player has open. */
    internal var parts by mutableStateOf<List<PlayPart>>(emptyList())
    internal var partIndex by mutableIntStateOf(0)
    /** Where the open part starts on the whole video's time. */
    internal val partStartMs: Long get() = parts.getOrNull(partIndex)?.startMs ?: 0L
    private var videoDir: File? = null

    /** The chapters of the YouTube video now open (empty for movies and episodes). */
    private var chapters by mutableStateOf<List<Chapter>>(emptyList())

    /** The sound player while in Audio only, else null (the picture player is in charge). */
    private var sound by mutableStateOf<AudioOnlySound?>(null)
    /** Saving and the sleep timer in Audio only; not tied to the page, so it runs with the screen off. */
    private val audioScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var audioTicker: Job? = null
    private var audioEndHandled = false

    override fun willShow() {
        if (started) return
        started = true
        val s = settings.settings.value
        turns = PlayerMath.startTurns(s.startIn, s.lastOrientation, FeatureFlags.ROTATED_PLAYER)
        loadAspect()
        openCurrent(startInAudio = AudioOnly.startsInAudio(s.audioOnlyStart, isYouTube(), FeatureFlags.AUDIO_ONLY))
    }

    override fun willHide() {
        leaveAudioOnly(resumePicture = false)
        saveAndPause()
    }

    /** The screen turning off pauses the picture, but Audio only keeps playing (it is saved). */
    override fun onAppPause() = if (sound != null) save() else saveAndPause()

    override fun onScreenDestroy() {
        leaveAudioOnly(resumePicture = false)
        save()
        audioScope.cancel()
        player.release()
    }

    /** Headset and Bluetooth buttons: play/pause, and next/previous skip. Volume keys as everywhere. */
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        when (keyCode) {
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_HEADSETHOOK -> togglePlay()
            KeyEvent.KEYCODE_MEDIA_PLAY -> playActive()
            KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.KEYCODE_MEDIA_STOP -> saveAndPause()
            KeyEvent.KEYCODE_MEDIA_NEXT, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> skipBy(1)
            KeyEvent.KEYCODE_MEDIA_PREVIOUS, KeyEvent.KEYCODE_MEDIA_REWIND -> skipBy(-1)
            else -> return super.onKeyDown(keyCode, event)
        }
        return true
    }

    @Composable
    override fun Content() {
        sound?.let {
            AudioOnlyPage(it)
            return
        }
        val error by player.error.collectAsState()
        if (cantPlay || error != null) {
            LaunchedEffect(error) { error?.let(::logPlayerError) }
            val reason = cantPlayReason ?: error?.let { remember(it) { reasonFor(it) } } ?: PlayErrors.FILE_MISSING
            ThemedScreen {
                BackTopBar("", onBack = { goBack() })
                CantPlay(reason, Modifier.weight(1f))
            }
            return
        }
        val isPlaying by player.isPlaying.collectAsState()
        val ended by player.ended.collectAsState()
        AutoSave(isPlaying, ended)
        Clock()
        AutoHide(isPlaying)
        LightTheme(colors = LightThemeColors.Dark) {
            Box(Modifier.fillMaxSize().background(Color.Black)) {
                Box(Modifier.fillMaxSize().quarterTurned(turns), contentAlignment = Alignment.Center) {
                    Picture()
                    SubtitleLayer()
                    if (locked) LockLayer() else TouchLayer()
                    AnimatedVisibility(visible = controlsShown && !locked, enter = fadeIn(), exit = fadeOut()) {
                        Controls(isPlaying, ended)
                    }
                    if (nextUpStartedAt != null) NextUpOverlay()
                }
            }
        }
    }

    /** "Can't play this file." and, underneath, why in a few words and what to do. */
    @Composable
    private fun CantPlay(reason: String, modifier: Modifier) {
        Column(modifier.fillMaxWidth().padding(horizontal = 2f.gridUnitsAsDp()), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
            LightText(text = "Can't play this file.", variant = LightTextVariant.Subheading)
            Spacer(Modifier.height(0.5f.gridUnitsAsDp()))
            LightText(text = reason, variant = LightTextVariant.Copy)
            Spacer(Modifier.height(1f.gridUnitsAsDp()))
            LightText(text = PlayErrors.hint(reason), variant = LightTextVariant.Detail, lighten = true)
        }
    }

    @Composable
    private fun AutoHide(isPlaying: Boolean) {
        LaunchedEffect(controlsShown, lastTouchMs, isPlaying, panel, dragFraction) {
            if (controlsShown && isPlaying && panel == PlayerPanel.NONE && dragFraction == null) {
                delay(PlayerMath.CONTROLS_HIDE_MS)
                controlsShown = false
            }
        }
        LaunchedEffect(lockHintShown, lastTouchMs) {
            if (lockHintShown) {
                delay(PlayerMath.CONTROLS_HIDE_MS)
                lockHintShown = false
            }
        }
    }

    /** Ticks once a second for the sleep timer and the next-up countdown. */
    @Composable
    private fun Clock() {
        LaunchedEffect(Unit) {
            while (true) {
                nowMs = System.currentTimeMillis()
                if (SleepTimer.isDue(sleepEndsAt, nowMs)) sleepNow()
                val started = nextUpStartedAt
                if (started != null && NextUpCountdown.secondsLeft(started, nowMs) == 0) playNext()
                delay(CLOCK_TICK_MS)
            }
        }
    }

    /** The video, sized by Fit / Fill / Zoom and the pinch, cropped to the screen. */
    @Composable
    private fun Picture() {
        val (w, h) = player.videoSize.collectAsState().value
        BoxWithConstraints(Modifier.fillMaxSize().clipToBounds(), contentAlignment = Alignment.Center) {
            val boxW = constraints.maxWidth.toFloat()
            val boxH = constraints.maxHeight.toFloat()
            val (pw, ph) = Aspect.pictureSize(boxW, boxH, w, h, aspect, pinch)
            val modifier = with(LocalDensity.current) { Modifier.requiredSize(pw.toDp(), ph.toDp()) }
            player.Surface(modifier)
        }
    }

    /** Tap shows or hides the controls; double tap on the left/right half skips; pinch zooms. */
    @Composable
    private fun TouchLayer() {
        Box(
            Modifier.fillMaxSize()
                .pointerInput(Unit) {
                    detectTapGestures(
                        onTap = {
                            val show = !controlsShown
                            panel = PlayerPanel.NONE
                            poke()
                            controlsShown = show
                        },
                        onDoubleTap = { offset ->
                            skipBy(PlayerMath.doubleTapDirection(offset.x, size.width.toFloat()))
                        },
                    )
                }
                .pointerInput(Unit) {
                    detectTransformGestures { _, _, zoom, _ -> if (zoom != 1f) pinch = Aspect.clampPinch(pinch * zoom) }
                },
        )
        LaunchedEffect(pinch) {
            delay(PINCH_SAVE_DELAY_MS)
            saveAspect()
        }
    }

    /** While locked, touches do nothing except show the Unlock button for 3 s. */
    @Composable
    private fun LockLayer() {
        Box(
            Modifier.fillMaxSize().pointerInput(Unit) {
                detectTapGestures(onTap = {
                    lockHintShown = true
                    lastTouchMs = System.currentTimeMillis()
                })
            },
            contentAlignment = Alignment.BottomCenter,
        ) {
            if (lockHintShown) {
                Column(
                    Modifier.padding(bottom = 3f.gridUnitsAsDp()).background(Color.Black.copy(alpha = 0.7f)).padding(1f.gridUnitsAsDp()),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    LightText(text = "Controls are locked", variant = LightTextVariant.Detail, lighten = true)
                    PlayerTextButton("Unlock", underline = true) {
                        locked = false
                        lockHintShown = false
                        poke()
                    }
                }
            }
        }
    }

    @Composable
    private fun Controls(isPlaying: Boolean, ended: Boolean) {
        Column(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.55f))) {
            TopRow()
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                if (panel == PlayerPanel.NONE) CenterButtons(isPlaying, ended) else PanelArea()
            }
            SeekRow()
            ButtonRow(
                "Speed ${Speed.label(player.speed.collectAsState().value)}" to PlayerPanel.SPEED,
                "Audio" to PlayerPanel.AUDIO,
                "Subtitles" to PlayerPanel.SUBTITLES,
            )
            BottomRow()
            Spacer(Modifier.height(0.5f.gridUnitsAsDp()))
        }
    }

    @Composable
    private fun TopRow() {
        val title = remember(id) { titleText() }
        Row(Modifier.fillMaxWidth().padding(horizontal = 0.5f.gridUnitsAsDp()), verticalAlignment = Alignment.CenterVertically) {
            IconButton(LightIcons.BACK) { goBack() }
            OneLine(title, LightTextVariant.Detail, Modifier.weight(1f))
            PlayerTextButton("Details", underline = panel == PlayerPanel.DETAILS) { togglePanel(PlayerPanel.DETAILS) }
            if (FeatureFlags.ROTATED_PLAYER) IconButton(LightIcons.ROTATE, onClick = ::rotate)
        }
    }

    @Composable
    private fun CenterButtons(isPlaying: Boolean, ended: Boolean) {
        val (previous, next) = remember(id) { neighbours() }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2f.gridUnitsAsDp())) {
                SkipButton(-1)
                IconButton(if (isPlaying) LightIcons.PAUSE else LightIcons.PLAY, size = 4f) {
                    if (ended) restart() else togglePlay()
                }
                SkipButton(1)
            }
            Spacer(Modifier.height(1f.gridUnitsAsDp()))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(1.5f.gridUnitsAsDp())) {
                PlayerTextButton("‹ Previous", enabled = previous != null) { previous?.let(::playId) }
                PlayerTextButton("+90s") { skipAhead() }
                PlayerTextButton("Next ›", enabled = next != null) { next?.let(::playId) }
            }
            if (chapters.isNotEmpty()) {
                Spacer(Modifier.height(0.5f.gridUnitsAsDp()))
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(1.5f.gridUnitsAsDp())) {
                    PlayerTextButton("‹ Chapter") { jumpChapter(-1) }
                    PlayerTextButton("Chapter ›") { jumpChapter(1) }
                }
            }
        }
    }

    /** Tap skips back/forward by the setting; hold to scan, faster the longer it's held. */
    @Composable
    private fun SkipButton(direction: Int) {
        val scope = rememberCoroutineScope()
        val seconds = PlayerMath.skipSeconds(settings.settings.collectAsState().value.skipSeconds)
        val icon = if (direction < 0) LightIcons.SKIP_BACKWARD_FIFTEEN else LightIcons.SKIP_FORWARD_FIFTEEN
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Box(
                Modifier.size(4.5f.gridUnitsAsDp()).pointerInput(direction) {
                    detectTapGestures(
                        onPress = {
                            var scanned = false
                            val job: Job = scope.launch {
                                delay(PlayerMath.SCAN_START_MS)
                                val began = System.currentTimeMillis()
                                while (isActive) {
                                    scanned = true
                                    poke()
                                    val step = PlayerMath.scanStepMs(System.currentTimeMillis() - began)
                                    seekPicture(PlayerMath.skip(positionNow(), direction * step, durationNow()))
                                    delay(PlayerMath.SCAN_TICK_MS)
                                }
                            }
                            val released = tryAwaitRelease()
                            job.cancel()
                            poke()
                            if (scanned) save() else if (released) skipBy(direction)
                        },
                    )
                },
                contentAlignment = Alignment.Center,
            ) { LightIcon(icon, size = 3f) }
            LightText(text = "${seconds}s", variant = LightTextVariant.Fine, lighten = true)
        }
    }

    /**
     * Elapsed, the seek bar, remaining (on the whole video's time when it is in parts, with
     * "Part 2 of 8" between them). Dragging shows the time and seeks when the finger rests.
     */
    @Composable
    private fun SeekRow() {
        val inside by player.positionMs.collectAsState()
        val partDuration by player.durationMs.collectAsState()
        val position = partStartMs + inside
        val duration = wholeDuration(partDuration)
        val drag = dragFraction
        LaunchedEffect(drag) {
            if (drag == null) return@LaunchedEffect
            delay(SEEK_SETTLE_MS)
            seekPicture(PlayerMath.fractionToMs(drag, duration))
            dragFraction = null
            save()
        }
        val shownMs = drag?.let { PlayerMath.fractionToMs(it, duration) } ?: position
        Column(Modifier.fillMaxWidth().padding(horizontal = 1f.gridUnitsAsDp())) {
            if (drag != null) {
                LightText(
                    text = PlayerMath.timeLabel(shownMs),
                    variant = LightTextVariant.Subheading,
                    modifier = Modifier.align(Alignment.CenterHorizontally),
                )
            }
            LightTouchableProgressBar(
                colors = LightThemeColors.Dark,
                progress = if (duration > 0) shownMs.toFloat() / duration else 0f,
                onValueChange = {
                    dragFraction = it
                    poke()
                },
                modifier = Modifier.fillMaxWidth(),
            )
            ChapterTicks(duration)
            Row(Modifier.fillMaxWidth()) {
                LightText(text = PlayerMath.timeLabel(shownMs), variant = LightTextVariant.Fine)
                Spacer(Modifier.weight(1f))
                Parts.label(Parts.indexAt(parts, shownMs), parts.size)?.let { LightText(text = it, variant = LightTextVariant.Fine, lighten = true) }
                Spacer(Modifier.weight(1f))
                LightText(text = PlayerMath.remainingLabel(shownMs, duration), variant = LightTextVariant.Fine)
            }
            Chapters.at(chapters, shownMs)?.takeIf { it.title.isNotBlank() }?.let { OneLine(it.title, LightTextVariant.Fine, lighten = true) }
        }
    }

    /** A small tick under the seek bar where each chapter after the first starts. */
    @Composable
    private fun ChapterTicks(durationMs: Long) {
        val ticks = remember(chapters, durationMs) { Chapters.tickFractions(chapters, durationMs) }
        if (ticks.isEmpty()) return
        Row(Modifier.fillMaxWidth().height(0.6f.gridUnitsAsDp())) {
            var last = 0f
            ticks.forEach { fraction ->
                Spacer(Modifier.weight((fraction - last).coerceAtLeast(MIN_TICK_GAP)))
                Box(Modifier.width(3f.designVerticalPxToDp()).fillMaxHeight().background(Color.White))
                last = fraction
            }
            Spacer(Modifier.weight((1f - last).coerceAtLeast(MIN_TICK_GAP)))
        }
    }

    /** A row of panel buttons; the open panel's button is underlined. */
    @Composable
    private fun ButtonRow(vararg buttons: Pair<String, PlayerPanel>) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 1f.gridUnitsAsDp()), horizontalArrangement = Arrangement.SpaceBetween) {
            buttons.forEach { (label, which) -> PlayerTextButton(label, underline = panel == which) { togglePanel(which) } }
        }
    }

    @Composable
    private fun BottomRow() {
        Row(Modifier.fillMaxWidth().padding(horizontal = 1f.gridUnitsAsDp()), horizontalArrangement = Arrangement.SpaceBetween) {
            PlayerTextButton(Aspect.label(aspect)) { changeAspect(Aspect.next(aspect)) }
            PlayerTextButton(SleepTimer.buttonText(sleepChoice, sleepEndsAt, nowMs), underline = panel == PlayerPanel.SLEEP) {
                togglePanel(PlayerPanel.SLEEP)
            }
            PlayerTextButton("Lock") {
                locked = true
                panel = PlayerPanel.NONE
                lockHintShown = true
                lastTouchMs = System.currentTimeMillis()
            }
            if (FeatureFlags.AUDIO_ONLY) {
                PlayerTextButton("Audio only") { enterAudioOnly(positionNow(), player.isPlaying.value) }
            }
        }
    }

    /** "Up next" with a 10-second countdown; Cancel stays on this one. */
    @Composable
    private fun NextUpOverlay() {
        val started = nextUpStartedAt ?: return
        val next = remember(id) { neighbours().second } ?: return
        Column(
            Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.85f)).padding(2f.gridUnitsAsDp()),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            LightText(text = "Up next", variant = LightTextVariant.Detail, lighten = true)
            OneLine(titleText(next), LightTextVariant.Subheading)
            Spacer(Modifier.height(0.5f.gridUnitsAsDp()))
            LightText(text = "Starts in ${NextUpCountdown.secondsLeft(started, nowMs)} s", variant = LightTextVariant.Copy)
            Spacer(Modifier.height(1.5f.gridUnitsAsDp()))
            Row(horizontalArrangement = Arrangement.spacedBy(2f.gridUnitsAsDp())) {
                PlayerTextButton("Play now", underline = true) { playNext() }
                PlayerTextButton("Cancel", underline = true) {
                    nextUpStartedAt = null
                    poke()
                }
            }
        }
    }

    @Composable
    private fun IconButton(icon: LightIconConfiguration, size: Float = 2f, onClick: () -> Unit) {
        Box(
            Modifier.size((size + 1.5f).gridUnitsAsDp()).lightClickable(onClick = {
                onClick()
                poke()
            }),
            contentAlignment = Alignment.Center,
        ) { LightIcon(icon, size = size) }
    }

    /** Saves every 10 s while playing, at once when it pauses; at the end marks it watched. */
    @Composable
    private fun AutoSave(isPlaying: Boolean, ended: Boolean) {
        LaunchedEffect(isPlaying) {
            if (!isPlaying) {
                save()
                controlsShown = true
                return@LaunchedEffect
            }
            while (true) {
                delay(Resume.SAVE_EVERY_MS)
                save()
            }
        }
        LaunchedEffect(ended, id) {
            if (ended) onPartEnded()
        }
    }

    /** The end of a part: the next part starts by itself; after the last one the title is done. */
    private fun onPartEnded() {
        val next = Parts.next(partIndex, parts.size) ?: return onEnded()
        openPart(next, 0L, play = true)
    }

    private fun onEnded() {
        save()
        val finished = id
        WatchLibrary.inBackground { playback.markWatched(finished, System.currentTimeMillis()) }
        val wantsNext = NextUpCountdown.shouldOffer(neighbours().second != null, sleepChoice)
        if (sleepChoice == SleepTimer.END_OF_TITLE) setSleep(null)
        if (wantsNext) nextUpStartedAt = System.currentTimeMillis()
    }

    /**
     * Opens [id] at its saved place (in Audio only if asked): the part that place is in, at the
     * right second inside it. Anything wrong shows "Can't play this file" with the reason.
     */
    private fun openCurrent(startInAudio: Boolean = false) {
        val found = videoFile()
        val title = found?.let { Parts.of(it.parts, it.file.name) }.orEmpty()
        val missing = found?.let { f -> title.firstOrNull { !File(f.file.parentFile, it.file).isFile } }
        if (found == null || missing != null) {
            val file = found?.let { f -> missing?.let { File(f.file.parentFile, it.file) } ?: f.file }
            showCantPlay(PlayErrors.FILE_MISSING, file, "The video file is not on the phone.")
            return
        }
        videoDir = found.file.parentFile
        parts = title
        chapters = Chapters.clean(videoInfo()?.chapters.orEmpty(), videoInfo()?.durationSec)
        val saved = playback.position(id)
        val known = Parts.totalMs(title).takeIf { it > 0 } ?: ((found.runtimeMin ?: 0) * 60_000L)
        val start = if (playback.isWatched(id)) 0L else Resume.startPosition(saved?.positionMs ?: 0, known)
        player.setSpeed(Speed.snap(saved?.speed ?: firstPlaySpeed()))
        val (index, inside) = Parts.toPart(title, start)
        if (!openPart(index, inside, play = !startInAudio)) return
        loadSidecars(File(found.file.parentFile, Parts.wholeFileName(found.file.name)))
        if (startInAudio) enterAudioOnly(start, autoPlay = true, speed = Speed.snap(saved?.speed ?: firstPlaySpeed()))
    }

    /** Gives the picture player part [index] at [insideMs]. False (and "Can't play") when it can't. */
    private fun openPart(index: Int, insideMs: Long, play: Boolean): Boolean {
        val file = File(videoDir ?: return false, parts.getOrNull(index)?.file ?: return false)
        if (!file.isFile) {
            showCantPlay(PlayErrors.FILE_MISSING, file, "Part ${index + 1} of ${parts.size} is not on the phone.")
            return false
        }
        partIndex = index
        fileBytes = file.length()
        try {
            player.setSource(file, insideMs)
            player.selectSubtitleTrack(null)
            if (play) player.play()
        } catch (e: Exception) {
            showCantPlay(PlayErrors.reason(null, e.toString(), true), file, e.toString())
            return false
        }
        return true
    }

    /** Seeks the picture to [wholeMs] on the whole video's time, opening another part if needed. */
    private fun seekPicture(wholeMs: Long) {
        val (index, inside) = Parts.toPart(parts, wholeMs.coerceAtLeast(0L))
        if (index == partIndex) player.seekTo(inside) else openPart(index, inside, play = player.isPlaying.value)
    }

    /** The whole video's length: from the parts list, else the player's (one file). */
    internal fun wholeDuration(partDurationMs: Long): Long =
        if (parts.size > 1) Parts.totalMs(parts) else partDurationMs

    /** "Can't play this file." with [reason], and an entry in the error log. */
    private fun showCantPlay(reason: String, file: File?, detail: String) {
        cantPlayReason = reason
        cantPlay = true
        val forId = id
        val title = titleText()
        WatchLibrary.inBackground { PlayerErrorLog.add(forId, reason, title, file, detail) }
    }

    /** The short reason for the player's [error]. */
    private fun reasonFor(error: LightVideoError): String {
        val file = currentFile()
        val sent = parts.getOrNull(partIndex)?.let { videoPartBytes(partIndex) }
        return PlayErrors.reason(error.message, error.detail, file?.isFile == true, file?.length() ?: 0L, sent)
    }

    /** Writes the player's [error] to the log once. */
    private fun logPlayerError(error: LightVideoError) {
        if (loggedError == error) return
        loggedError = error
        val reason = reasonFor(error)
        val file = currentFile()
        val forId = id
        val title = titleText() + (Parts.label(partIndex, parts.size)?.let { " ($it)" } ?: "")
        WatchLibrary.inBackground { PlayerErrorLog.add(forId, reason, title, file, error.detail) }
    }

    private fun currentFile(): File? = parts.getOrNull(partIndex)?.let { p -> videoDir?.let { File(it, p.file) } }

    /** The size the PC sent part [index] at (from the json), or null when not known. */
    private fun videoPartBytes(index: Int): Long? {
        val library = WatchLibrary.state.value.library
        val listed = library.movie(id)?.movie?.parts ?: library.episode(id)?.second?.episode?.parts ?: library.video(id)?.second?.info?.parts
        if (!listed.isNullOrEmpty()) return listed.sortedBy { it.startSec }.getOrNull(index)?.bytes
        return library.movie(id)?.movie?.bytes ?: library.video(id)?.second?.info?.bytes
    }

    private fun isYouTube() = WatchLibrary.state.value.library.video(id) != null

    /**
     * Switches to Audio only at [startMs]: the picture player pauses and the sound player takes
     * over at the same second and speed. If it can't start, the picture stays (paused).
     */
    internal fun enterAudioOnly(startMs: Long, autoPlay: Boolean, speed: Float = player.speed.value) {
        if (!FeatureFlags.AUDIO_ONLY || sound != null || cantPlay) return
        val dir = videoDir ?: return
        save()
        player.pause()
        nextUpStartedAt = null
        panel = PlayerPanel.NONE
        locked = false
        val (index, inside) = Parts.toPart(parts, startMs)
        val files = parts.map { File(dir, it.file) }
        val opened = runCatching {
            AudioOnlySound(sealedActivity, files, titleText(), index, inside, speed, autoPlay, onLost = { leaveAudioOnly(resumePicture = false) })
        }.getOrNull() ?: return
        audioEndHandled = false
        sound = opened
        audioTicker = audioScope.launch { tickAudio(opened) }
    }

    /**
     * Back to the picture at the second the sound reached, at the same speed (playing again if
     * [resumePicture] and the sound was playing). Does nothing outside Audio only.
     */
    internal fun leaveAudioOnly(resumePicture: Boolean) {
        val current = sound ?: return
        val part = current.currentPart()
        val inside = AudioOnly.handoffPosition(current.currentMs(), current.durationMs.value)
        val wasPlaying = current.isPlaying.value
        save()
        audioTicker?.cancel()
        audioTicker = null
        sound = null
        current.stop()
        player.setSpeed(current.speed.value)
        if (part == partIndex) player.seekTo(inside) else openPart(part, inside, play = false)
        if (resumePicture && wasPlaying) player.play()
        poke()
    }

    /** Once a second in Audio only: the clock, the sleep timer, saving, and the end of the file. */
    private suspend fun tickAudio(current: AudioOnlySound) {
        var lastSave = System.currentTimeMillis()
        var wasPlaying = false
        while (true) {
            delay(CLOCK_TICK_MS)
            nowMs = System.currentTimeMillis()
            if (SleepTimer.isDue(sleepEndsAt, nowMs)) sleepNow()
            val playing = current.isPlaying.value
            if ((playing && Resume.dueForSave(lastSave, nowMs)) || (wasPlaying && !playing)) {
                save()
                lastSave = nowMs
            }
            wasPlaying = playing
            val lastPart = current.currentPart() >= current.partCount - 1
            val atEnd = current.ready.value && lastPart && AudioOnly.isAtEnd(current.positionMs.value, current.durationMs.value, playing)
            if (atEnd && !audioEndHandled) onAudioEnded()
            audioEndHandled = atEnd
        }
    }

    /** The sound reached the end: marked watched, and "Sleep: end" is done. Play starts it again. */
    private fun onAudioEnded() {
        save()
        val finished = id
        WatchLibrary.inBackground { playback.markWatched(finished, System.currentTimeMillis()) }
        if (sleepChoice == SleepTimer.END_OF_TITLE) setSleep(null)
    }

    private fun videoInfo() = WatchLibrary.state.value.library.video(id)?.second?.info

    /** A YouTube video's first-play speed is its channel's setting; everything else starts at 1x. */
    private fun firstPlaySpeed(): Float {
        val channel = WatchLibrary.state.value.library.video(id)?.first ?: return 1f
        return settings.settings.value.channelSpeed(channel.channel.id)
    }

    /** Next (+1) or previous (-1) chapter. */
    private fun jumpChapter(direction: Int) {
        val target = Chapters.jumpTarget(chapters, positionNow(), direction) ?: return
        seekPicture(PlayerMath.skip(0, target, durationNow()))
        save()
    }

    /** Reads the .srt files next to the video, off the main thread. A broken one is skipped. */
    private fun loadSidecars(video: File) {
        sidecars.value = emptyList()
        val forId = id
        WatchLibrary.inBackground {
            val names = video.parentFile?.list()?.toList().orEmpty()
            val tracks = Subtitles.findSidecars(video.name, names).mapNotNull { side ->
                val cues = runCatching { Subtitles.parseSrt(File(video.parentFile, side.fileName).readText()) }.getOrNull()
                cues?.takeIf { it.isNotEmpty() }?.let { SidecarTrack(Subtitles.languageName(side.language) ?: "Subtitles", it) }
            }
            if (forId == id) sidecars.value = tracks
        }
    }

    /** Switches to another title in the same player: saves this one, resets per-title choices. */
    internal fun playId(nextId: String) {
        save()
        nextUpStartedAt = null
        partIndex = 0
        subtitleChoice = SubtitleChoice.Off
        subtitleOffsetMs = 0L
        panel = PlayerPanel.NONE
        id = nextId
        openCurrent()
        poke()
    }

    private fun playNext() {
        nextUpStartedAt = null
        neighbours().second?.let(::playId)
    }

    private fun restart() {
        nextUpStartedAt = null
        if (partIndex == 0) player.seekTo(0) else openPart(0, 0L, play = false)
        player.play()
    }

    internal fun togglePlay() {
        val current = sound
        when {
            current == null -> if (player.isPlaying.value) saveAndPause() else player.play()
            current.isPlaying.value -> saveAndPause()
            current.currentPart() >= current.partCount - 1 && AudioOnly.isAtEnd(current.positionMs.value, current.durationMs.value, isPlaying = false) -> {
                seekActive(0L)
                sound?.play()
            }
            else -> current.play()
        }
    }

    private fun playActive() {
        val current = sound
        if (current != null) current.play() else player.play()
    }

    /** Where it is now on the whole video's time (either player). */
    internal fun positionNow(): Long {
        val current = sound ?: return partStartMs + player.positionMs.value
        return Parts.toWhole(parts, current.currentPart(), current.currentMs())
    }

    /** The whole video's length (0 while not known). */
    internal fun durationNow(): Long = wholeDuration(sound?.durationMs?.value ?: player.durationMs.value)

    /**
     * Seeks whichever player is playing to [ms] on the whole video's time, then saves. In Audio
     * only, a place in another part starts the sound again in that part (the screen is on).
     */
    internal fun seekActive(ms: Long) {
        val current = sound
        if (current == null) {
            seekPicture(ms)
        } else {
            val (index, inside) = Parts.toPart(parts, ms.coerceAtLeast(0L))
            if (index == current.currentPart()) current.seekTo(inside) else restartSoundAt(current, ms)
        }
        save()
    }

    /** Audio only, to another part: a new sound player at [wholeMs], same speed, playing if it was. */
    private fun restartSoundAt(current: AudioOnlySound, wholeMs: Long) {
        val playing = current.isPlaying.value
        val speed = current.speed.value
        audioTicker?.cancel()
        audioTicker = null
        sound = null
        current.stop()
        val dir = videoDir ?: return
        val (index, inside) = Parts.toPart(parts, wholeMs)
        val opened = runCatching {
            AudioOnlySound(sealedActivity, parts.map { File(dir, it.file) }, titleText(), index, inside, speed, playing, onLost = { leaveAudioOnly(resumePicture = false) })
        }.getOrNull() ?: return
        audioEndHandled = false
        sound = opened
        audioTicker = audioScope.launch { tickAudio(opened) }
    }

    internal fun togglePanel(which: PlayerPanel) {
        panel = if (panel == which) PlayerPanel.NONE else which
    }

    internal fun skipBy(direction: Int) {
        val seconds = PlayerMath.skipSeconds(settings.settings.value.skipSeconds)
        seekActive(PlayerMath.skip(positionNow(), direction * seconds * 1000L, durationNow()))
    }

    private fun skipAhead() {
        seekActive(PlayerMath.skip(positionNow(), PlayerMath.SKIP_AHEAD_MS, durationNow()))
    }

    internal fun changeSpeed(speed: Float) {
        val current = sound
        if (current != null) current.setSpeed(speed) else player.setSpeed(Speed.snap(speed))
        save()
    }

    internal fun setSleep(choice: Int?) {
        sleepChoice = choice
        sleepEndsAt = SleepTimer.endsAt(choice, System.currentTimeMillis())
    }

    private fun sleepNow() {
        setSleep(null)
        saveAndPause()
        controlsShown = true
    }

    private fun changeAspect(mode: AspectMode) {
        aspect = mode
        pinch = 1f
        saveAspect()
    }

    private fun orientation() = PlayerMath.orientationName(turns)

    private fun loadAspect() {
        val s = settings.settings.value
        aspect = Aspect.fromName(s.aspects[orientation()])
        pinch = Aspect.clampPinch(s.pinches[orientation()] ?: 1f)
    }

    private fun saveAspect() {
        val key = orientation()
        val mode = aspect.name
        val zoom = pinch
        WatchLibrary.inBackground { settings.update { it.copy(aspects = it.aspects + (key to mode), pinches = it.pinches + (key to zoom)) } }
    }

    private fun rotate() {
        turns = (turns + 1) % 2
        val name = PlayerMath.orientationName(turns)
        loadAspect()
        WatchLibrary.inBackground { settings.update { it.copy(lastOrientation = name) } }
    }

    /** Any touch keeps the controls up for another 3 s. */
    internal fun poke() {
        controlsShown = true
        lastTouchMs = System.currentTimeMillis()
    }

    private fun saveAndPause() {
        save()
        val current = sound
        if (current != null) current.pause() else player.pause()
    }

    /** Saves position and speed of whichever player is playing, once it knows how long the file is. */
    private fun save() {
        if (!started || cantPlay) return
        val forId = id
        val current = sound
        if (current != null && !current.ready.value) return
        val position = positionNow()
        val duration = durationNow()
        if (duration <= 0) return
        val speed = Speed.snap(current?.speed?.value ?: player.speed.value)
        val part = if (parts.size > 1) Parts.indexAt(parts, position) + 1 else null
        WatchLibrary.inBackground { playback.savePosition(forId, position, duration, speed, System.currentTimeMillis(), part) }
    }

    /** What the json says about the title's video: its (first) file, its parts, its runtime. */
    private class TitleVideo(val file: File, val parts: List<com.jordan.watch.logic.VideoPart>, val runtimeMin: Int?)

    /** The video file, its parts and the json runtime (for the 5 s rewind on reopen), or null. */
    private fun videoFile(): TitleVideo? {
        val library = WatchLibrary.state.value.library
        library.movie(id)?.let { return TitleVideo(File(WatchPaths.root, "${it.folder}/${it.video}"), it.movie.parts, it.movie.runtimeMin) }
        library.episode(id)?.let { (_, e) -> return TitleVideo(File(WatchPaths.root, "${e.folder}/${e.video}"), e.episode.parts, e.episode.runtimeMin) }
        library.video(id)?.let { (_, v) -> return TitleVideo(File(WatchPaths.root, "${v.folder}/${v.file}"), v.info.parts, v.info.durationMin) }
        return null
    }

    /**
     * The previous and next title (ids, or null). In a collection they follow the chosen order
     * (Release or Story) and may cross between films and seasons; otherwise the next episode of the show.
     */
    private fun neighbours(): Pair<String?, String?> {
        val library = Browse.visible(WatchLibrary.state.value.library, WatchLibrary.repositories.removals.ids.value)
        if (CollectionOrders.isInCollection(library, id)) {
            val order = settings.settings.value.chosenCollectionOrder
            return CollectionOrders.step(library, id, order, -1) to CollectionOrders.step(library, id, order, +1)
        }
        library.movie(id)?.let { entry ->
            val all = library.movies.map { it.movie }
            return NextUp.previousMovie(entry.movie, all)?.id to NextUp.nextMovie(entry.movie, all)?.id
        }
        library.episode(id)?.let { (show, entry) ->
            val all = show.episodes.map { it.episode }
            return NextUp.previousEpisode(entry.episode, all)?.id to NextUp.nextEpisode(entry.episode, all)?.id
        }
        return null to null
    }

    internal fun titleText(forId: String = id): String {
        val library = WatchLibrary.state.value.library
        library.movie(forId)?.let { return it.movie.title }
        library.episode(forId)?.let { (show, e) -> return "${show.show.title} · S${e.episode.season} E${e.episode.episode} · ${e.episode.title}" }
        library.video(forId)?.let { (channel, v) -> return "${channel.channel.title} · ${v.info.title}" }
        return ""
    }

    private companion object {
        const val SEEK_SETTLE_MS = 300L
        const val CLOCK_TICK_MS = 1_000L
        const val PINCH_SAVE_DELAY_MS = 600L
        const val MIN_TICK_GAP = 0.0001f
    }
}

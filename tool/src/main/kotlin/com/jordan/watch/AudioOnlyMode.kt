package com.jordan.watch

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import com.jordan.watch.logic.AudioOnly
import com.jordan.watch.logic.Parts
import com.jordan.watch.logic.PlayerMath
import com.jordan.watch.logic.SleepTimer
import com.jordan.watch.logic.Speed
import com.jordan.watch.ui.OneLine
import com.jordan.watch.ui.StepperRow
import com.thelightphone.sdk.SealedLightActivity
import com.thelightphone.sdk.audio.DefaultLightAudio
import com.thelightphone.sdk.audio.LightAudioItem
import com.thelightphone.sdk.audio.LightAudioPlayback
import com.thelightphone.sdk.audio.LightAudioPlayerAvailability
import com.thelightphone.sdk.audio.LightAudioSource
import com.thelightphone.sdk.audio.LightAudioUsage
import com.thelightphone.sdk.audio.LightMediaMetadata
import com.thelightphone.sdk.ui.LightIcon
import com.thelightphone.sdk.ui.LightIconConfiguration
import com.thelightphone.sdk.ui.LightIcons
import com.thelightphone.sdk.ui.LightText
import com.thelightphone.sdk.ui.LightTextVariant
import com.thelightphone.sdk.ui.LightTheme
import com.thelightphone.sdk.ui.LightThemeColors
import com.thelightphone.sdk.ui.LightTouchableProgressBar
import com.thelightphone.sdk.ui.gridUnitsAsDp
import com.thelightphone.sdk.ui.lightClickable
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File

/**
 * Audio only: one title's sound through the SDK's background ("detached") audio player. It
 * decodes only the sound and keeps playing with the screen off. [files] are the title's parts
 * in order (one file for most titles); they play as one queue, so the sound goes on into the
 * next part by itself. It opens part [startIndex] at [startMs] (inside that part) once the
 * part's length is known (seeking earlier would land at 0). [onLost] runs if the player can't
 * open the file or the background service goes away, so the screen can go back to the
 * picture. [stop] ends it for good.
 */
class AudioOnlySound(
    sealedActivity: SealedLightActivity,
    files: List<File>,
    title: String,
    startIndex: Int,
    private val startMs: Long,
    startSpeed: Float,
    autoPlay: Boolean,
    private val onLost: () -> Unit,
) {
    private val player = DefaultLightAudio(sealedActivity).newPlayer(LightAudioUsage.Music, LightAudioPlayback.Detached)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val _ready = MutableStateFlow(false)
    private var stopped = false

    /** Where the sound is inside the part now playing, and that part's length. */
    val positionMs: StateFlow<Long> = player.positionMs
    val durationMs: StateFlow<Long> = player.durationMs
    val isPlaying: StateFlow<Boolean> = player.isPlaying
    /** Which part is playing (0 = the first). */
    val partIndex: StateFlow<Int> = player.currentMediaItemIndex
    val partCount: Int = files.size
    /** True once the file is open at the right second. */
    val ready: StateFlow<Boolean> = _ready
    val speed = MutableStateFlow(Speed.snap(startSpeed))

    init {
        val items = files.map { LightAudioItem(LightAudioSource.FileSource(it), LightMediaMetadata(title = title)) }
        player.setMediaQueue(items, startIndex.coerceIn(0, items.size - 1))
        player.speed = speed.value
        scope.launch {
            val length = withTimeoutOrNull(AudioOnly.OPEN_TIMEOUT_MS) { player.durationMs.first { it > 0 } }
            if (length == null) return@launch lose()
            player.seekTo(AudioOnly.handoffPosition(startMs, length))
            if (autoPlay) player.play()
            _ready.value = true
        }
        scope.launch {
            player.availability.first { it == LightAudioPlayerAvailability.Released }
            lose()
        }
        scope.launch {
            player.error.first { it != null }
            lose()
        }
    }

    /** Where the sound is now, inside its part (the start point until the file is open). */
    fun currentMs(): Long = if (_ready.value) positionMs.value else startMs

    /** The part playing now (the start part until the file is open). */
    fun currentPart(): Int = if (_ready.value) partIndex.value.coerceAtLeast(0) else startPart

    private val startPart = startIndex.coerceIn(0, files.size - 1)

    fun play() = player.play()

    fun pause() = player.pause()

    fun seekTo(ms: Long) = player.seekTo(ms)

    fun setSpeed(value: Float) {
        speed.value = Speed.snap(value)
        player.speed = speed.value
    }

    /** Stops the sound and frees the background player. Safe to call twice. */
    fun stop() {
        if (stopped) return
        stopped = true
        scope.cancel()
        runCatching { player.stop() }
        player.release()
    }

    private fun lose() {
        if (stopped) return
        stop()
        onLost()
    }
}

/**
 * The dark Audio only page: title, time, seek bar, skip / play / skip, speed, sleep, and
 * "Show picture". The screen is allowed to turn off here (nothing keeps it on).
 */
@Composable
internal fun PlayerScreen.AudioOnlyPage(sound: AudioOnlySound) {
    val ready by sound.ready.collectAsState()
    val playing by sound.isPlaying.collectAsState()
    val position by sound.positionMs.collectAsState()
    val partDuration by sound.durationMs.collectAsState()
    val part by sound.partIndex.collectAsState()
    val speed by sound.speed.collectAsState()
    // On the whole video's time when it is in parts
    val shownMs = Parts.toWhole(parts, if (ready) part.coerceAtLeast(0) else sound.currentPart(), if (ready) position else sound.currentMs())
    val duration = wholeDuration(partDuration)
    val title = remember(id) { titleText() }
    LightTheme(colors = LightThemeColors.Dark) {
        Column(Modifier.fillMaxSize().background(Color.Black).padding(horizontal = 1f.gridUnitsAsDp())) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(3.5f.gridUnitsAsDp()).lightClickable(onClick = { goBack() }), contentAlignment = Alignment.Center) {
                    LightIcon(LightIcons.BACK, size = 2f)
                }
                LightText(text = "Audio only", variant = LightTextVariant.Detail, lighten = true)
            }
            Spacer(Modifier.weight(1f))
            OneLine(title, LightTextVariant.Subheading)
            Spacer(Modifier.height(0.5f.gridUnitsAsDp()))
            LightText(text = if (ready) AudioOnly.timeLine(shownMs, duration) else "Opening...", variant = LightTextVariant.Copy)
            Parts.label(Parts.indexAt(parts, shownMs), parts.size)?.let { LightText(text = it, variant = LightTextVariant.Fine, lighten = true) }
            Spacer(Modifier.height(1f.gridUnitsAsDp()))
            LightTouchableProgressBar(
                colors = LightThemeColors.Dark,
                progress = if (duration > 0) shownMs.toFloat() / duration else 0f,
                onValueChange = { if (ready) seekActive(PlayerMath.fractionToMs(it, duration)) },
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(1.5f.gridUnitsAsDp()))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                AudioIcon(LightIcons.SKIP_BACKWARD_FIFTEEN, 3f) { skipBy(-1) }
                Spacer(Modifier.size(2f.gridUnitsAsDp()))
                AudioIcon(if (playing) LightIcons.PAUSE else LightIcons.PLAY, 4f) { togglePlay() }
                Spacer(Modifier.size(2f.gridUnitsAsDp()))
                AudioIcon(LightIcons.SKIP_FORWARD_FIFTEEN, 3f) { skipBy(1) }
            }
            LightText(
                text = "${PlayerMath.skipSeconds(settings.settings.collectAsState().value.skipSeconds)} s back / forward",
                variant = LightTextVariant.Fine,
                lighten = true,
                modifier = Modifier.align(Alignment.CenterHorizontally),
            )
            Spacer(Modifier.height(1f.gridUnitsAsDp()))
            StepperRow(
                label = "Speed",
                value = Speed.label(speed),
                onPrevious = { changeSpeed(Speed.slower(speed)) },
                onNext = { changeSpeed(Speed.faster(speed)) },
            )
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                PlayerTextButton(SleepTimer.buttonText(sleepChoice, sleepEndsAt, nowMs)) { setSleep(AudioOnly.nextSleep(sleepChoice)) }
                PlayerTextButton("Show picture", underline = true) { leaveAudioOnly(resumePicture = true) }
            }
            Spacer(Modifier.weight(1f))
            LightText(
                text = "The sound keeps playing with the screen off. Press the power button to turn the screen off.",
                variant = LightTextVariant.Fine,
                lighten = true,
            )
            Spacer(Modifier.height(1f.gridUnitsAsDp()))
        }
    }
}

@Composable
private fun AudioIcon(icon: LightIconConfiguration, size: Float, onClick: () -> Unit) {
    Box(Modifier.size((size + 1.5f).gridUnitsAsDp()).lightClickable(onClick = onClick), contentAlignment = Alignment.Center) {
        LightIcon(icon, size = size)
    }
}

package lt.vakaris.ten

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Plays 10 FM in the background with a media notification and lock-screen controls.
 * Nothing is downloaded while it is stopped: "stop" clears the stream completely.
 */
@androidx.annotation.OptIn(UnstableApi::class)
class RadioService : MediaSessionService() {
    private var session: MediaSession? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var meta: Job? = null

    override fun onCreate() {
        super.onCreate()
        // small buffer: a live stream does not need minutes of audio downloaded in advance
        val load = DefaultLoadControl.Builder().setBufferDurationsMs(4000, 15000, 1500, 2500).build()
        val player = ExoPlayer.Builder(this)
            .setLoadControl(load)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
            .setHandleAudioBecomingNoisy(true) // headphones out → pause
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
        player.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) { if (isPlaying) watchTitle() }
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_IDLE || state == Player.STATE_ENDED) { meta?.cancel(); DataMeter.tick(this@RadioService) }
            }
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                // a pause on a live stream = stop, so nothing keeps downloading
                // (play again from the notification re-connects to the live stream)
                if (!playWhenReady && player.playbackState != Player.STATE_IDLE) player.stop()
            }
        })
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        session = MediaSession.Builder(this, player).setSessionActivity(open).build()
    }

    /** Shows the song now on air in the notification (a tiny JSON every 20 s, only while playing). */
    private fun watchTitle() {
        meta?.cancel()
        meta = scope.launch {
            while (isActive) {
                val p = session?.player ?: break
                if (!p.isPlaying) break
                Net.getJson(Ten.RADIO_NOW)?.let { j ->
                    val now = RadioNow.from(j)
                    val item = p.currentMediaItem ?: return@let
                    val m = item.mediaMetadata
                    if (m.title?.toString() != now.headline || m.artist?.toString() != now.subline) {
                        p.replaceMediaItem(0, item.buildUpon().setMediaMetadata(
                            m.buildUpon().setTitle(now.headline).setArtist(now.subline).build()).build())
                    }
                }
                DataMeter.tick(this@RadioService)
                delay(20_000)
            }
        }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        val p = session?.player
        if (p == null || !p.playWhenReady || p.mediaItemCount == 0) stopSelf()
    }

    override fun onDestroy() {
        scope.cancel()
        session?.run { player.release(); release() }
        session = null
        super.onDestroy()
    }

    companion object {
        fun radioItem(): MediaItem = MediaItem.Builder()
            .setUri(Ten.RADIO_STREAM + "?" + System.currentTimeMillis()) // fresh: always starts at "now"
            .setMediaId("10fm")
            .setMediaMetadata(MediaMetadata.Builder().setTitle("10 FM").setArtist(Tr.t("Tiesiogiai", "Live", "Прямой эфир")).setStation("10 FM").build())
            .build()
    }
}

/** What is on 10 FM right now, from /api/now. */
data class RadioNow(
    val onAir: Boolean, val kind: String, val title: String, val artist: String,
    val listeners: Int, val upNext: String, val songKey: String, val up: Int, val down: Int,
) {
    val headline: String get() = when (kind) {
        "news" -> Tr.t("Žinios", "News", "Новости")
        "live" -> Tr.t("Tiesioginis eteris", "Live on air", "Прямой эфир")
        "dj" -> Tr.t("Kalba vedėjas", "The host is speaking", "Говорит ведущий")
        "id" -> Tr.t("Jūs klausotės 10 FM", "You are listening to 10 FM", "Вы слушаете 10 FM")
        else -> title.ifBlank { "10 FM" }
    }
    val subline: String get() = if (kind == "song" && artist.isNotBlank()) artist else "10 FM"

    companion object {
        fun from(j: org.json.JSONObject): RadioNow {
            val now = j.optJSONObject("now")
            val next = j.optJSONObject("upNext")
            val votes = j.optJSONObject("votes")
            val live = j.optBoolean("live")
            val title = now?.optString("title").orEmpty()
            val artist = now?.optString("artist").orEmpty()
            val nt = next?.optString("title").orEmpty()
            val na = next?.optString("artist").orEmpty()
            return RadioNow(
                onAir = j.optBoolean("onAir", true),
                kind = if (live) "live" else now?.optString("type").orEmpty(),
                title = title, artist = artist,
                listeners = j.optInt("listeners"),
                upNext = if (nt.isBlank()) "" else if (na.isBlank()) nt else "$na – $nt",
                songKey = "$artist|$title",
                up = votes?.optInt("up") ?: 0, down = votes?.optInt("down") ?: 0,
            )
        }
    }
}

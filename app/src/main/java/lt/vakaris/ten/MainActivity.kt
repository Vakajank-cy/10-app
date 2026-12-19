package lt.vakaris.ten

import android.Manifest
import android.annotation.SuppressLint
import android.content.ComponentName
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.View
import android.view.ViewGroup
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.EditText
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.activity.OnBackPressedCallback
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.isVisible
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.media3.ui.PlayerView
import com.google.android.material.bottomnavigation.BottomNavigationView
import com.google.android.material.button.MaterialButton
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.materialswitch.MaterialSwitch
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.MoreExecutors
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

class MainActivity : AppCompatActivity() {
    private enum class Tab { RADIO, TV, PC }

    private var tab = Tab.RADIO
    private var controllerFuture: ListenableFuture<MediaController>? = null
    private val controller get() = controllerFuture?.takeIf { it.isDone }?.get()
    private var tv: ExoPlayer? = null
    private var fullscreen = false
    private var pcLoaded = false
    private var radio: RadioNow? = null

    private lateinit var title: TextView
    private lateinit var dataChip: TextView
    private lateinit var fmPlay: ImageButton
    private lateinit var tvPlayer: PlayerView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        title = findViewById(R.id.title)
        dataChip = findViewById(R.id.dataChip)
        fmPlay = findViewById(R.id.fmPlay)
        tvPlayer = findViewById(R.id.tvPlayer)

        findViewById<BottomNavigationView>(R.id.nav).setOnItemSelectedListener {
            show(when (it.itemId) { R.id.nav_tv -> Tab.TV; R.id.nav_pc -> Tab.PC; else -> Tab.RADIO }); true
        }
        findViewById<View>(R.id.settings).setOnClickListener { settingsDialog() }
        dataChip.setOnClickListener { settingsDialog() }

        // 10 FM
        fmPlay.setOnClickListener { toggleRadio() }
        findViewById<View>(R.id.fmUp).setOnClickListener { vote(true) }
        findViewById<View>(R.id.fmDown).setOnClickListener { vote(false) }
        findViewById<View>(R.id.fmRequest).setOnClickListener { requestDialog() }

        // 10 TV
        findViewById<View>(R.id.tvPlay).setOnClickListener { askAndPlayTv() }
        findViewById<View>(R.id.tvStop).setOnClickListener { stopTv() }
        findViewById<View>(R.id.tvFull).setOnClickListener { setFullscreen(!fullscreen) }
        tvPlayer.setOnClickListener { if (tv != null) setFullscreen(!fullscreen) }

        // Control Center
        setupWeb()
        findViewById<View>(R.id.pcRetry).setOnClickListener { loadPc() }

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                val web = findViewById<WebView>(R.id.pcWeb)
                when {
                    fullscreen -> setFullscreen(false)
                    tab == Tab.PC && web.canGoBack() -> web.goBack()
                    tab != Tab.RADIO -> findViewById<BottomNavigationView>(R.id.nav).selectedItemId = R.id.nav_radio
                    else -> { isEnabled = false; onBackPressedDispatcher.onBackPressed() }
                }
            }
        })

        // Light refresh loop: only while the app is on screen, and only for the open tab.
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (true) {
                    when (tab) {
                        Tab.RADIO -> refreshRadio()
                        Tab.TV -> refreshTv()
                        Tab.PC -> {}
                    }
                    dataChip.text = DataMeter.pretty(DataMeter.tick(this@MainActivity)) + Tr.t(" šį mėn.", " this month", " в этом мес.")
                    val slow = Prefs.saver(this@MainActivity) && Net.isMetered(this@MainActivity)
                    delay(if (slow) 30_000 else 15_000)
                }
            }
        }
        show(Tab.RADIO)
    }

    override fun onStart() {
        super.onStart()
        val token = SessionToken(this, ComponentName(this, RadioService::class.java))
        controllerFuture = MediaController.Builder(this, token).buildAsync().also { f ->
            f.addListener({
                val c = controller ?: return@addListener
                c.addListener(object : Player.Listener {
                    override fun onEvents(player: Player, events: Player.Events) = updateRadioButton()
                })
                updateRadioButton()
            }, MoreExecutors.directExecutor())
        }
    }

    override fun onStop() {
        // TV only plays while you look at it: leaving the app stops it (and its ~1 GB/h).
        if (!isChangingConfigurations) stopTv()
        controllerFuture?.let { MediaController.releaseFuture(it) }
        controllerFuture = null
        DataMeter.tick(this)
        super.onStop()
    }

    // ---------------- tabs ----------------

    private fun show(t: Tab) {
        if (tab == Tab.TV && t != Tab.TV) stopTv()
        tab = t
        findViewById<View>(R.id.pageRadio).isVisible = t == Tab.RADIO
        findViewById<View>(R.id.pageTv).isVisible = t == Tab.TV
        findViewById<View>(R.id.pagePc).isVisible = t == Tab.PC
        val (name, color) = when (t) {
            Tab.RADIO -> "10 FM" to R.color.fm
            Tab.TV -> "10 TV" to R.color.tv
            Tab.PC -> Tr.t("Kompiuteris", "Computer", "Компьютер") to R.color.pc
        }
        title.text = name
        title.setTextColor(ContextCompat.getColor(this, if (t == Tab.RADIO) R.color.text else color))
        when (t) {
            Tab.RADIO -> lifecycleScope.launch { refreshRadio() }
            Tab.TV -> lifecycleScope.launch { refreshTv() }
            Tab.PC -> if (!pcLoaded) loadPc()
        }
    }

    // ---------------- 10 FM ----------------

    private fun radioActive(): Boolean {
        val c = controller ?: return false
        return c.playWhenReady && c.playbackState != Player.STATE_IDLE && c.playbackState != Player.STATE_ENDED
    }

    private fun toggleRadio() {
        val c = controller ?: run { toast(Tr.t("Palauk sekundę…", "Wait a second…", "Подожди секунду…")); return }
        if (radioActive()) { c.pause(); return }
        if (!Net.online(this)) { toast(Tr.t("Nėra interneto", "No internet", "Нет интернета")); return }
        stopTv()
        askNotificationPermission()
        c.setMediaItem(RadioService.radioItem())
        c.prepare()
        c.play()
    }

    private fun updateRadioButton() {
        val c = controller
        val active = radioActive()
        val buffering = c?.playbackState == Player.STATE_BUFFERING
        fmPlay.setImageResource(if (active) R.drawable.ic_stop else R.drawable.ic_play)
        fmPlay.contentDescription = if (active) Tr.t("Sustabdyti", "Pause", "Пауза") else Tr.t("Groti", "Play", "Играть")
        fmPlay.alpha = if (buffering) 0.7f else 1f
        if (c?.playerError != null && !active) toast(Tr.t("10 FM dabar nepasiekiamas", "10 FM cannot be reached right now", "10 FM сейчас недоступно"))
    }

    private suspend fun refreshRadio() {
        val j = Net.getJson(Ten.RADIO_NOW)
        val live = findViewById<TextView>(R.id.fmLive)
        if (j == null) {
            findViewById<TextView>(R.id.fmTitle).text = "10 FM"
            findViewById<TextView>(R.id.fmArtist).text = Tr.t("Nepavyko prisijungti", "Could not connect", "Не удалось подключиться")
            findViewById<TextView>(R.id.fmInfo).text = Tr.t("Radijas veikia tavo kompiuteryje. Jei jis išjungtas arba užmigęs, 10 FM negros.", "The radio runs on your computer. If it is off or asleep, 10 FM will not play.", "Радио работает на твоём компьютере. Если он выключен или спит, 10 FM не будет играть.")
            findViewById<TextView>(R.id.fmNext).text = ""
            live.text = Tr.t("● NEPASIEKIAMAS", "● UNREACHABLE", "● НЕДОСТУПНО")
            return
        }
        val r = RadioNow.from(j); radio = r
        findViewById<TextView>(R.id.fmTitle).text = r.headline
        findViewById<TextView>(R.id.fmArtist).text = r.subline
        live.text = if (!r.onAir) Tr.t("● NE ETERYJE", "● OFF AIR", "● НЕ В ЭФИРЕ") else if (r.kind == "live") Tr.t("● TIESIOGIAI", "● LIVE", "● ПРЯМОЙ ЭФИР") else Tr.t("● ETERYJE", "● ON AIR", "● В ЭФИРЕ")
        findViewById<TextView>(R.id.fmInfo).text = buildString {
            append(Tr.t("Klausosi: ${r.listeners}", "Listening: ${r.listeners}", "Слушают: ${r.listeners}"))
            if (r.kind == "song") append("   ·   👍 ${r.up}   👎 ${r.down}")
        }
        findViewById<TextView>(R.id.fmNext).text = if (r.upNext.isBlank()) "" else "Toliau: ${r.upNext}"
        val canVote = r.kind == "song" && r.songKey != Prefs.sp(this).getString("voted", "")
        findViewById<MaterialButton>(R.id.fmUp).isEnabled = canVote
        findViewById<MaterialButton>(R.id.fmDown).isEnabled = canVote
    }

    private fun vote(up: Boolean) {
        val r = radio ?: return
        if (r.kind != "song") return
        Prefs.sp(this).edit().putString("voted", r.songKey).apply()
        lifecycleScope.launch {
            val code = Net.postJson("${Ten.BASE}/api/vote", JSONObject().put("up", up))
            toast(if (code in 200..299) (if (up) Tr.t("Ačiū! 👍", "Thanks! 👍", "Спасибо! 👍") else Tr.t("Užskaityta 👎", "Counted 👎", "Учтено 👎")) else Tr.t("Nepavyko išsiųsti", "Could not send", "Не удалось отправить"))
            refreshRadio()
        }
    }

    private fun requestDialog() {
        val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(22), dp(8), dp(22), 0) }
        fun field(hint: String, multi: Boolean = false) = EditText(this).apply {
            this.hint = hint
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or (if (multi) InputType.TYPE_TEXT_FLAG_MULTI_LINE else 0)
            box.addView(this)
        }
        val name = field(Tr.t("Tavo vardas", "Your name", "Твоё имя"))
        name.setText(Prefs.sp(this).getString("name", ""))
        val song = field(Tr.t("Daina (atlikėjas – pavadinimas)", "Song (artist – title)", "Песня (исполнитель – название)"))
        val text = field(Tr.t("Žinutė, linkėjimas (nebūtina)", "Message or greeting (optional)", "Сообщение, привет (необязательно)"), true)
        MaterialAlertDialogBuilder(this)
            .setTitle(Tr.t("Parašyk 10 FM", "Write to 10 FM", "Напиши 10 FM"))
            .setView(box)
            .setNegativeButton(Tr.t("Atšaukti", "Cancel", "Отмена"), null)
            .setPositiveButton(Tr.t("Siųsti", "Send", "Отправить")) { _, _ ->
                Prefs.sp(this).edit().putString("name", name.text.toString().trim()).apply()
                lifecycleScope.launch {
                    val code = Net.postJson("${Ten.BASE}/api/request", JSONObject()
                        .put("name", name.text.toString().trim())
                        .put("song", song.text.toString().trim())
                        .put("text", text.text.toString().trim()))
                    toast(when (code) {
                        in 200..299 -> Tr.t("Išsiųsta! Klausyk 10 FM 📻", "Sent! Listen to 10 FM 📻", "Отправлено! Слушай 10 FM 📻")
                        429 -> Tr.t("Per daug žinučių, pabandyk vėliau", "Too many messages, try later", "Слишком много сообщений, попробуй позже")
                        -1 -> Tr.t("Nėra ryšio su radiju", "No connection to the radio", "Нет связи с радио")
                        else -> Tr.t("Nepavyko išsiųsti ($code)", "Could not send ($code)", "Не удалось отправить ($code)")
                    })
                }
            }.show()
    }

    private fun askNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !Prefs.sp(this).getBoolean("askedNotif", false)) {
            Prefs.sp(this).edit().putBoolean("askedNotif", true).apply()
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }

    // ---------------- 10 TV ----------------

    private fun askAndPlayTv() {
        if (!Net.online(this)) { toast(Tr.t("Nėra interneto", "No internet", "Нет интернета")); return }
        if (Prefs.saver(this) && Net.isMetered(this)) {
            MaterialAlertDialogBuilder(this)
                .setTitle(Tr.t("Žiūrėti per mobilųjį internetą?", "Watch on mobile data?", "Смотреть через мобильный интернет?"))
                .setMessage(Tr.t("10 TV sunaudoja apie 1 GB per valandą (~17 MB per minutę). Per Wi-Fi tai nemokama.\n\nJei nori tik pasiklausyti, 10 FM sunaudoja apie 60 MB per valandą: 17 kartų mažiau.", "10 TV uses about 1 GB per hour (~17 MB a minute). On Wi-Fi it is free.\n\nIf you only want to listen, 10 FM uses about 60 MB per hour: 17 times less.", "10 TV расходует около 1 ГБ в час (~17 МБ в минуту). Через Wi-Fi это бесплатно.\n\nЕсли хочешь только слушать, 10 FM расходует около 60 МБ в час: в 17 раз меньше."))
                .setNegativeButton(Tr.t("Ne", "No", "Нет"), null)
                .setNeutralButton(Tr.t("Klausyti 10 FM", "Listen to 10 FM", "Слушать 10 FM")) { _, _ ->
                    findViewById<BottomNavigationView>(R.id.nav).selectedItemId = R.id.nav_radio
                    if (!radioActive()) toggleRadio()
                }
                .setPositiveButton(Tr.t("Žiūrėti", "Watch", "Смотреть")) { _, _ -> playTv() }
                .show()
        } else playTv()
    }

    private fun playTv() {
        stopTv()
        if (radioActive()) controller?.pause() // never both at once
        val p = ExoPlayer.Builder(this).build()
        p.setMediaItem(MediaItem.Builder().setUri(Uri.parse(Ten.TV_STREAM)).setMimeType(MimeTypes.APPLICATION_M3U8).build())
        p.addListener(object : Player.Listener {
            override fun onPlayerError(error: PlaybackException) {
                stopTv()
                findViewById<TextView>(R.id.tvHint).text = "10 TV dabar netransliuoja.\nPabandyk vėliau."
            }
        })
        p.playWhenReady = true
        p.prepare()
        tv = p
        tvPlayer.player = p
        tvPlayer.keepScreenOn = true
        findViewById<View>(R.id.tvCover).isVisible = false
        findViewById<View>(R.id.tvFull).isVisible = true
        findViewById<View>(R.id.tvStop).isVisible = true
    }

    private fun stopTv() {
        val p = tv ?: return
        tv = null
        tvPlayer.player = null
        tvPlayer.keepScreenOn = false
        p.release()
        DataMeter.tick(this)
        if (fullscreen) setFullscreen(false)
        findViewById<View>(R.id.tvCover).isVisible = true
        findViewById<View>(R.id.tvFull).isVisible = false
        findViewById<View>(R.id.tvStop).isVisible = false
        findViewById<TextView>(R.id.tvHint).text = Tr.t("Paspausk, kad žiūrėtum 10 TV\n~1 GB per valandą", "Tap to watch 10 TV\n~1 GB per hour", "Нажми, чтобы смотреть 10 TV\n~1 ГБ в час")
    }

    private suspend fun refreshTv() {
        val j = Net.getJson(Ten.TV_STATUS)
        val now = findViewById<TextView>(R.id.tvNow)
        val state = findViewById<TextView>(R.id.tvState)
        val br = findViewById<TextView>(R.id.tvBreaking)
        if (j == null) {
            now.text = "10 TV"
            state.text = Tr.t("Nepavyko prisijungti: TV veikia tavo kompiuteryje", "Could not connect: the TV runs on your computer", "Не удалось подключиться: ТВ работает на твоём компьютере")
            br.isVisible = false
            return
        }
        val on = j.optBoolean("broadcasting")
        val np = j.optString("now_playing").ifBlank { j.optString("video") }
        now.text = np.ifBlank { j.optString("station_name", "10 TV") }
        state.text = if (on) Tr.t("● Tiesiogiai   ·   žiūri ${j.optInt("viewers")}", "● Live   ·   watching: ${j.optInt("viewers")}", "● Прямой эфир   ·   смотрят: ${j.optInt("viewers")}") else Tr.t("Šiuo metu netransliuoja", "Not broadcasting right now", "Сейчас нет трансляции")
        val b = j.optString("breaking")
        br.isVisible = b.isNotBlank(); br.text = Tr.t("SKUBIAI: $b", "BREAKING: $b", "СРОЧНО: $b")
        val epg = j.optJSONArray("epg")
        findViewById<TextView>(R.id.tvEpg).text = if (epg == null || epg.length() == 0) "—" else
            (0 until epg.length()).joinToString("\n") { i -> epg.getJSONObject(i).let { "${it.optString("start")}   ${it.optString("title")}" } }
    }

    private fun setFullscreen(on: Boolean) {
        fullscreen = on
        findViewById<View>(R.id.topBar).isVisible = !on
        findViewById<View>(R.id.nav).isVisible = !on
        findViewById<View>(R.id.tvDetails).isVisible = !on
        findViewById<LinearLayout>(R.id.tvColumn).setPadding(if (on) 0 else dp(16), if (on) 0 else dp(16), if (on) 0 else dp(16), if (on) 0 else dp(16))
        findViewById<ScrollView>(R.id.pageTv).isFillViewport = true
        val box = findViewById<View>(R.id.tvBox)
        box.layoutParams = box.layoutParams.apply { height = if (on) resources.displayMetrics.heightPixels else tvHeight() }
        requestedOrientation = if (on) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        val ctl = WindowCompat.getInsetsController(window, window.decorView)
        if (on) {
            ctl.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            ctl.hide(WindowInsetsCompat.Type.systemBars())
        } else ctl.show(WindowInsetsCompat.Type.systemBars())
        box.post { box.layoutParams = box.layoutParams.apply { height = if (fullscreen) ViewGroup.LayoutParams.MATCH_PARENT else tvHeight() }; box.requestLayout() }
    }

    private fun tvHeight() = ((resources.displayMetrics.widthPixels - dp(32)) * 9 / 16)

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        if (!fullscreen) findViewById<View>(R.id.tvBox).let { it.layoutParams = it.layoutParams.apply { height = tvHeight() } }
    }

    override fun onResume() {
        super.onResume()
        findViewById<View>(R.id.tvBox).let { it.layoutParams = it.layoutParams.apply { height = if (fullscreen) ViewGroup.LayoutParams.MATCH_PARENT else tvHeight() } }
    }

    // ---------------- Control Center ----------------

    @SuppressLint("SetJavaScriptEnabled")
    private fun setupWeb() {
        val web = findViewById<WebView>(R.id.pcWeb)
        web.setBackgroundColor(Color.parseColor("#0B0B12"))
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        android.webkit.CookieManager.getInstance().setAcceptCookie(true)
        web.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView, url: String) {
                if (pcLoaded) { view.visibility = View.VISIBLE; findViewById<View>(R.id.pcMsg).isVisible = false }
            }
            override fun onReceivedError(view: WebView, req: WebResourceRequest, err: WebResourceError) {
                if (!req.isForMainFrame) return
                pcLoaded = false
                view.visibility = View.INVISIBLE
                findViewById<View>(R.id.pcMsg).isVisible = true
                findViewById<View>(R.id.pcRetry).isVisible = true
                findViewById<TextView>(R.id.pcMsgText).text =
                    Tr.t("Nepavyko prisijungti prie Control Center.\n\nĮjunk Tailscale telefone arba prisijunk prie namų Wi-Fi. Kompiuteris turi būti įjungtas.\n\nAdresą gali pakeisti nustatymuose ⚙", "Could not connect to Control Center.\n\nTurn on Tailscale on the phone or join the home Wi-Fi. The computer must be on.\n\nYou can change the address in settings ⚙", "Не удалось подключиться к Control Center.\n\nВключи Tailscale на телефоне или подключись к домашнему Wi-Fi. Компьютер должен быть включён.\n\nАдрес можно изменить в настройках ⚙")
            }
        }
    }

    private fun loadPc() {
        pcLoaded = true
        findViewById<View>(R.id.pcMsg).isVisible = true
        findViewById<View>(R.id.pcRetry).isVisible = false
        findViewById<TextView>(R.id.pcMsgText).text = Tr.t("Jungiamasi prie Control Center…", "Connecting to Control Center…", "Подключение к Control Center…")
        findViewById<WebView>(R.id.pcWeb).loadUrl(Prefs.pcUrl(this))
    }

    // ---------------- settings ----------------

    private fun settingsDialog() {
        val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(22), dp(8), dp(22), 0) }
        val saver = MaterialSwitch(this).apply {
            text = Tr.t("Taupyti internetą", "Save mobile data", "Экономить трафик")
            isChecked = Prefs.saver(this@MainActivity)
            box.addView(this)
        }
        box.addView(TextView(this).apply {
            text = Tr.t("Per mobilųjį internetą: klausia prieš paleidžiant TV ir rečiau atnaujina informaciją.", "On mobile data: asks before starting TV and refreshes info less often.", "Через мобильный интернет: спрашивает перед запуском ТВ и реже обновляет информацию.")
            setTextColor(ContextCompat.getColor(this@MainActivity, R.color.muted)); textSize = 13f
        })
        box.addView(TextView(this).apply {
            text = Tr.t("\nControl Center adresas", "\nControl Center address", "\nАдрес Control Center"); textSize = 14f
        })
        val pc = EditText(this).apply {
            setText(Prefs.pcUrl(this@MainActivity))
            inputType = InputType.TYPE_TEXT_VARIATION_URI
            box.addView(this)
        }
        box.addView(TextView(this).apply {
            text = Tr.t("\nŠį mėnesį programėlė sunaudojo: ${DataMeter.pretty(DataMeter.tick(this@MainActivity))}\n\n10 FM: apie 60 MB per valandą\n10 TV: apie 1 GB per valandą", "\nData used by the app this month: ${DataMeter.pretty(DataMeter.tick(this@MainActivity))}\n\n10 FM: about 60 MB per hour\n10 TV: about 1 GB per hour", "\nЗа этот месяц приложение израсходовало: ${DataMeter.pretty(DataMeter.tick(this@MainActivity))}\n\n10 FM: около 60 МБ в час\n10 TV: около 1 ГБ в час")
            setTextColor(ContextCompat.getColor(this@MainActivity, R.color.muted)); textSize = 13f
        })
        MaterialAlertDialogBuilder(this)
            .setTitle(Tr.t("Nustatymai", "Settings", "Настройки"))
            .setView(box)
            .setNegativeButton(Tr.t("Atšaukti", "Cancel", "Отмена"), null)
            .setPositiveButton(Tr.t("Išsaugoti", "Save", "Сохранить")) { _, _ ->
                var url = pc.text.toString().trim().ifBlank { Ten.PC_DEFAULT }
                if (!url.startsWith("http")) url = "http://$url"
                val changed = url != Prefs.pcUrl(this)
                Prefs.sp(this).edit().putBoolean("saver", saver.isChecked).putString("pc", url).apply()
                if (changed) { pcLoaded = false; if (tab == Tab.PC) loadPc() }
            }.show()
    }

    private fun toast(s: String) = Toast.makeText(this, s, Toast.LENGTH_SHORT).show()
    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
}

package dev.vayulink.vayu

import android.app.*
import android.appwidget.*
import android.content.*
import android.net.*
import android.os.*
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.RemoteViews
import java.util.concurrent.atomic.AtomicBoolean

// Only an immutable PendingIntent or our own tile can enter this activity.
// Exported launcher intents cannot request a connection.
class QuickActivity : Activity() {
    companion object {
        val requested = AtomicBoolean()
        fun intent(ctx: Context) = Intent(ctx, QuickActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        fun pending(ctx: Context): PendingIntent = PendingIntent.getActivity(
            ctx, 52, intent(ctx), PendingIntent.FLAG_IMMUTABLE
        )
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (state == null) {
            requested.set(true)
            startActivity(Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        }
        finish()
    }
}

class QuickTile : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply {
            state = if (Tunnel.session != null) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
            updateTile()
        }
    }

    @Suppress("DEPRECATION")
    override fun onClick() {
        super.onClick()
        fun open() {
            if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(QuickActivity.pending(this))
            else startActivityAndCollapse(QuickActivity.intent(this))
        }
        if (isLocked) unlockAndRun { open() } else open()
    }
}

class QuickWidget : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, manager: AppWidgetManager, ids: IntArray) = render(ctx)
    companion object {
        fun render(ctx: Context) {
            val manager = AppWidgetManager.getInstance(ctx)
            val host = ComponentName(ctx, QuickWidget::class.java)
            if (manager.getAppWidgetIds(host).isEmpty()) return
            val fa = ctx.resources.configuration.locales[0].language == "fa"
            val label = if (Tunnel.session == null) {
                if (fa) "اتصال" else "Connect"
            } else if (fa) "قطع اتصال" else "Disconnect"
            val views = RemoteViews(ctx.packageName, R.layout.quick)
            views.setTextViewText(R.id.toggle, "Vayu  ·  " + label)
            views.setOnClickPendingIntent(R.id.toggle, QuickActivity.pending(ctx))
            manager.updateAppWidget(host, views)
        }
    }
}

internal fun Context.refreshControls() {
    runCatching { QuickWidget.render(this) }
    runCatching { TileService.requestListeningState(this, ComponentName(this, QuickTile::class.java)) }
}

// UID counters avoid running an additional Flutter engine or polling a socket
// while the UI is hidden. Rates include control traffic and are approximate.
internal class LiveRate(private val service: Service, private val id: Int) {
    private val handler = Handler(Looper.getMainLooper())
    private var rx = 0L
    private var tx = 0L
    private var at = 0L
    private val uid = android.os.Process.myUid()
    private val sample = object : Runnable {
        override fun run() {
            if (Tunnel.session == null) return
            val time = SystemClock.elapsedRealtime()
            val received = TrafficStats.getUidRxBytes(uid)
            val sent = TrafficStats.getUidTxBytes(uid)
            if (at > 0 && received >= rx && sent >= tx && time > at) {
                fun rate(bytes: Long) = (bytes * 1000 / (time - at) / 1024).toString() + " KB/s"
                val speed = "↓ " + rate(received - rx) + "    ↑ " + rate(sent - tx)
                runCatching {
                    val nm = service.getSystemService(NotificationManager::class.java)
                    val current = nm.activeNotifications.firstOrNull { it.id == id }?.notification
                    if (current != null) {
                        val builder = Notification.Builder.recoverBuilder(service, current)
                        nm.notify(id, builder.setSubText(speed).setOnlyAlertOnce(true).build())
                    }
                }
            }
            rx = received
            tx = sent
            at = time
            handler.postDelayed(this, 5000)
        }
    }
    fun start() {
        service.refreshControls()
        handler.post(sample)
    }
    fun stop() {
        handler.removeCallbacks(sample)
        service.refreshControls()
    }
}

@Suppress("DEPRECATION")
internal fun Context.networkKind(): String? {
    val cm = getSystemService(ConnectivityManager::class.java)
    val caps = cm.allNetworks.mapNotNull { cm.getNetworkCapabilities(it) }
        .filter { it.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                  it.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) }
    for ((transport, name) in listOf(
        NetworkCapabilities.TRANSPORT_WIFI to "wifi",
        NetworkCapabilities.TRANSPORT_ETHERNET to "wired",
        NetworkCapabilities.TRANSPORT_CELLULAR to "mobile"
    )) if (caps.any { it.hasTransport(transport) }) return name
    return null
}

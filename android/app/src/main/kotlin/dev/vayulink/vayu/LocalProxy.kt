package dev.vayulink.vayu

import android.app.*
import android.content.Intent
import android.os.IBinder
import libXray.LibXray
import org.json.JSONObject

// This service deliberately has no VpnService binding, routing or VPN consent.
class LocalProxy : Service() {
    private val rate by lazy { LiveRate(this, 41) }
    companion object {
        @Volatile var active: LocalProxy? = null
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun showNotification() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(
                "local_proxy",
                "Vayu Proxy",
                NotificationManager.IMPORTANCE_LOW,
            )
        )
        val open =
            PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE,
            )
        val stop =
            PendingIntent.getService(
                this,
                2,
                Intent(this, LocalProxy::class.java).setAction("disconnect"),
                PendingIntent.FLAG_IMMUTABLE,
            )
        startForeground(
            41,
            Notification.Builder(this, "local_proxy")
                .setSmallIcon(R.drawable.vmark)
                .setContentTitle("Vayu Proxy")
                .setContentText("SOCKS5 + HTTP · 127.0.0.1:10808")
                .setOngoing(true)
                .setContentIntent(open)
                .addAction(Notification.Action.Builder(null, "Disconnect", stop).build())
                .build(),
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        if (intent?.action == "disconnect") {
            Tunnel.queue.execute { shutdown() }
            return START_NOT_STICKY
        }
        val arg = Tunnel.pending
        val reply = Tunnel.callback
        if (arg == null || JSONObject(arg).optString("mode") != "proxy") {
            if (active == null) stopSelf()
            return START_NOT_STICKY
        }
        Tunnel.pending = null
        Tunnel.callback = null
        showNotification()
        Tunnel.queue.execute {
            try {
                check(Tunnel.active == null && active == null)
                val req = JSONObject(arg)
                val cfg = req.getJSONObject("config")
                prepareGeoAssets(cfg)
                val listeners = cfg.getJSONArray("inbounds")
                val primary = listeners.getJSONObject(0)
                require(primary.getString("protocol") == "socks" && primary.getInt("port") == 10808)
                for (i in 0 until listeners.length()) {
                    require(listeners.getJSONObject(i).getString("listen") == "127.0.0.1")
                }
                active = this
                val command =
                    JSONObject()
                        .put("apiVersion", 3)
                        .put("method", "runXray")
                        .put("payload", JSONObject().put("xrayJson", cfg.toString()))
                val response = LibXray.invoke(command.toString())
                if (JSONObject(response).getBoolean("success")) {
                    Tunnel.session = req.getJSONObject("session").toString()
                    rate.start()
                } else shutdown()
                reply?.invoke(response)
            } catch (_: Exception) {
                shutdown()
                reply?.invoke("""{"success":false}""")
            }
        }
        return START_NOT_STICKY
    }

    fun shutdown() {
        if (active === this) {
            Tunnel.session = null
            rate.stop()
            runCatching { LibXray.invoke("""{"apiVersion":3,"method":"stopXray","payload":{}}""") }
            active = null
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (active === this) Tunnel.queue.execute { if (active === this) shutdown() }
        super.onDestroy()
    }
}

package dev.vayulink.vayu

import android.app.*
import android.content.Intent
import android.net.VpnService
import android.os.ParcelFileDescriptor
import java.util.concurrent.Executors
import libXray.DialerController
import libXray.LibXray
import org.json.JSONObject

class Tunnel : VpnService() {
    private val rate by lazy { LiveRate(this, 40) }
    companion object {
        val queue = Executors.newSingleThreadExecutor()
        @Volatile var pending: String? = null
        @Volatile var callback: ((String) -> Unit)? = null
        @Volatile var active: Tunnel? = null
        @Volatile var session: String? = null
        private val controller = DialerController { fd -> active?.protect(fd.toInt()) ?: true }
        private var registered = false
    }

    private var tun: ParcelFileDescriptor? = null

    private fun notifyRunning() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel("tunnel", "Vayu VPN", NotificationManager.IMPORTANCE_LOW)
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
                1,
                Intent(this, Tunnel::class.java).setAction("disconnect"),
                PendingIntent.FLAG_IMMUTABLE,
            )
        val n =
            Notification.Builder(this, "tunnel")
                .setSmallIcon(R.drawable.vmark)
                .setContentTitle("Vayu VPN")
                .setOngoing(true)
                .setContentIntent(open)
                .addAction(Notification.Action.Builder(null, "Disconnect", stop).build())
                .build()
        startForeground(40, n)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
        if (intent?.action == "disconnect") {
            queue.execute { shutdown() }
            return START_NOT_STICKY
        }
        val arg = pending
        val reply = callback
        if (arg != null && JSONObject(arg).optString("mode") != "tun") {
            if (active == null) stopSelf()
            return START_NOT_STICKY
        }
        pending = null
        callback = null
        if (arg == null) {
            if (active == null) stopSelf()
            return START_NOT_STICKY
        }
        notifyRunning()
        queue.execute {
            active = this
            try {
                val req = JSONObject(arg)
                check(LocalProxy.active == null)
                val dns = req.getString("resolver")
                val cfg = req.getJSONObject("config")
                val builder =
                    Builder()
                        .setSession("Vayu")
                        .setMtu(1500)
                        .addAddress("10.77.0.2", 32)
                        .addAddress("fd77:ab::2", 128)
                        .addRoute("0.0.0.0", 0)
                        .addRoute("::", 0)
                        .addDnsServer(dns)
                val excluded = req.optJSONArray("excluded")
                val included = req.optJSONArray("included")
                if (included != null) {
                    check((excluded?.length() ?: 0) == 0)
                    var installed = 0
                    for (i in 0 until included.length()) {
                        try {
                            builder.addAllowedApplication(included.getString(i))
                            installed++
                        } catch (_: android.content.pm.PackageManager.NameNotFoundException) {
                            /* uninstalled */
                        }
                    }
                    check(installed > 0) // An empty allow list captures every app.
                } else if (excluded != null)
                    for (i in 0 until excluded.length()) {
                        try {
                            builder.addDisallowedApplication(excluded.getString(i))
                        } catch (_: android.content.pm.PackageManager.NameNotFoundException) {
                            /* uninstalled */
                        }
                    }
                val device = builder.establish() ?: error("No interface")
                tun = device
                if (!registered) {
                    LibXray.registerDialerController(controller)
                    LibXray.registerListenerController(controller)
                    registered = true
                }
                LibXray.setDNS(controller, "$dns:53")
                cfg.put("env", JSONObject().put("xray.tun.fd", device.fd.toString()))
                prepareGeoAssets(cfg)
                val payload = JSONObject().put("xrayJson", cfg.toString())
                val command =
                    JSONObject()
                        .put("apiVersion", 3)
                        .put("method", "runXray")
                        .put("payload", payload)
                val response = LibXray.invoke(command.toString())
                if (JSONObject(response).getBoolean("success")) {
                    session = req.getJSONObject("session").toString()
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
            session = null
            rate.stop()
            runCatching { LibXray.invoke("""{"apiVersion":3,"method":"stopXray","payload":{}}""") }
            runCatching { LibXray.resetDNS() }
            runCatching { tun?.close() }
            tun = null
            active = null
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onRevoke() {
        queue.execute { shutdown() }
    }

    override fun onDestroy() {
        if (active === this) queue.execute { if (active === this) shutdown() }
        super.onDestroy()
    }
}

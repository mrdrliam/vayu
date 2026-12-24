package dev.vayulink.vayu

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.*
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.*
import javax.crypto.spec.GCMParameterSpec
import libXray.LibXray
import org.json.JSONObject

internal class Vault(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "vayu.enc"))

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val name = "vayu.local.1"
        (ks.getKey(name, null) as? SecretKey)?.let {
            return it
        }
        check(!file.baseFile.exists())
        val gen = KeyGenerator.getInstance("AES", "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                    name,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                .setBlockModes("GCM")
                .setEncryptionPaddings("NoPadding")
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    fun save(text: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val out = file.startWrite()
        try {
            out.write(cipher.iv)
            out.write(cipher.doFinal(text.toByteArray()))
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
            throw e
        }
    }

    fun read(): String {
        if (!file.baseFile.exists()) return ""
        val bytes = file.readFully()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
        return String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8)
    }
}

class MainActivity : FlutterActivity() {
    private var bridge: MethodChannel? = null
    private val listener = object : ConnectivityManager.NetworkCallback() {
        private fun changed() = runOnUiThread { bridge?.invokeMethod("networkChanged", null) }
        override fun onAvailable(network: Network) = changed()
        override fun onLost(network: Network) = changed()
    }
    override fun onResume() {
        super.onResume()
        if (QuickActivity.requested.get()) bridge?.invokeMethod("quick", null)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        bridge?.let { RefreshJob.detach(it) }
        runCatching { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(listener) }
        bridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private var imageResult: MethodChannel.Result? = null
    private var request: Pair<String, MethodChannel.Result>? = null

    private fun launch() {
        val (arg, result) = request ?: return
        request = null
        try {
            Tunnel.pending = arg
            Tunnel.callback = { resp -> runOnUiThread { result.success(resp) } }
            val service =
                if (JSONObject(arg).getString("mode") == "proxy") LocalProxy::class.java
                else Tunnel::class.java
            startForegroundService(Intent(this, service))
        } catch (_: Exception) {
            Tunnel.pending = null
            Tunnel.callback = null
            result.error("service", null, null)
        }
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val vault = Vault(this)
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "vayu/native")
        bridge = channel
        RefreshJob.attach(channel)
        refreshControls()
        runCatching {
            getSystemService(ConnectivityManager::class.java).registerNetworkCallback(
                NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN).build(), listener
            )
        }
        channel.setMethodCallHandler {
            call,
            result ->
            val arg = call.arguments as? String ?: ""
            when (call.method) {
                "takeQuick" -> result.success(QuickActivity.requested.getAndSet(false))
                "network" -> result.success(networkKind())
                "notifications" -> {
                    if (android.os.Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                        requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 740)
                    } else {
                        startActivity(Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName))
                    }
                    result.success(null)
                }
                "updateDir" -> result.success(updates.path)
                "install" -> result.success(runCatching { installRelease(arg) }.getOrDefault("invalid"))
                "start" -> {
                    if (
                        request != null ||
                            Tunnel.pending != null ||
                            Tunnel.active != null ||
                            LocalProxy.active != null
                    ) {
                        result.error("busy", null, null)
                        return@setMethodCallHandler
                    }
                    val mode = runCatching { JSONObject(arg).getString("mode") }.getOrNull()
                    if (mode != "tun" && mode != "proxy") {
                        result.error("mode", null, null)
                        return@setMethodCallHandler
                    }
                    request = arg to result
                    val consent = if (mode == "tun") VpnService.prepare(this) else null
                    if (consent == null) launch() else startActivityForResult(consent, 700)
                }
                "pick" -> {
                    if (imageResult != null) {
                        result.error("busy", null, null)
                        return@setMethodCallHandler
                    }
                    imageResult = result
                    try {
                        startActivityForResult(
                            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "image/*"
                            },
                            701,
                        )
                    } catch (_: Exception) {
                        imageResult = null
                        result.error("pick", null, null)
                    }
                }
                "private" -> {
                    if (arg == "on") window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
                "session" -> result.success(Tunnel.session)
                "scheduleRefresh" -> {
                    val minutes = (call.arguments as? Number)?.toInt() ?: 0
                    try {
                        RefreshJob.schedule(this, minutes)
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("schedule", null, null)
                    }
                }
                else ->
                    Tunnel.queue.execute {
                        try {
                            val response =
                                when (call.method) {
                                    "apps" ->
                                        packageManager
                                            .queryIntentActivities(
                                                Intent(Intent.ACTION_MAIN)
                                                    .addCategory(Intent.CATEGORY_LAUNCHER),
                                                0,
                                            )
                                            .filter { it.activityInfo.packageName != packageName }
                                            .distinctBy { it.activityInfo.packageName }
                                            .map {
                                                mapOf(
                                                    "id" to it.activityInfo.packageName,
                                                    "name" to
                                                        it.loadLabel(packageManager).toString(),
                                                )
                                            }
                                            .sortedBy { it["name"]?.lowercase() }
                                    "load" -> vault.read()
                                    "save" -> {
                                        vault.save(arg)
                                        ""
                                    }
                                    "invoke" -> LibXray.invoke(arg)
                                    "stop" -> {
                                        Tunnel.active?.shutdown()
                                        LocalProxy.active?.shutdown()
                                        """{"success":true,"data":{}}"""
                                    }
                                    else -> ""
                                }
                            runOnUiThread { result.success(response) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("native", null, null) }
                        }
                    }
            }
        }
    }

    override fun onActivityResult(code: Int, status: Int, data: Intent?) {
        super.onActivityResult(code, status, data)
        if (code == 700) {
            if (status == Activity.RESULT_OK) launch()
            else {
                request?.second?.error("permission", null, null)
                request = null
            }
        }
        if (code == 701) {
            val reply = imageResult ?: return
            imageResult = null
            val uri = data?.data
            if (status != Activity.RESULT_OK || uri == null) {
                reply.success(null)
                return
            }
            Tunnel.queue.execute {
                try {
                    val bytes =
                        contentResolver.openInputStream(uri)!!.use { input ->
                            val out = java.io.ByteArrayOutputStream()
                            val b = ByteArray(8192)
                            while (true) {
                                val n = input.read(b)
                                if (n < 0) break
                                require(out.size() + n <= 10000000)
                                out.write(b, 0, n)
                            }
                            out.toByteArray()
                        }
                    runOnUiThread { reply.success(bytes) }
                } catch (_: Exception) {
                    runOnUiThread { reply.error("pick", null, null) }
                }
            }
        }
    }
}

package dev.vayulink.vayu

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import libXray.LibXray
import org.json.JSONObject

/**
 * One network-constrained system job. Reuse an existing Flutter engine if
 * possible. A cold job has no Activity and owns its engine only for one pass.
 * Engine changes happen on the main thread. The vault and core are serialized
 * on Tunnel.queue, including handoff to an Activity opened during a check.
 */
class RefreshJob : JobService() {
    companion object {
        const val JOB_ID = 5091
        private var ui: MethodChannel? = null
        private var running: RefreshJob? = null

        fun schedule(context: Context, minutes: Int) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            val previous = scheduler.getPendingJob(JOB_ID)
            if (minutes <= 0) {
                if (previous != null) scheduler.cancel(JOB_ID)
                return
            }
            val period = maxOf(15, minutes) * 60_000L
            if (previous?.intervalMillis == period) return
            val task = JobInfo.Builder(JOB_ID, ComponentName(context, RefreshJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setRequiresBatteryNotLow(true)
                .setPersisted(true)
                .setPeriodic(period)
                .build()
            check(scheduler.schedule(task) == JobScheduler.RESULT_SUCCESS)
        }

        fun attach(channel: MethodChannel) {
            running?.finish(notifySystem = true, cancel = true)
            ui = channel
        }

        fun detach(channel: MethodChannel) {
            if (ui === channel) {
                running?.finish(notifySystem = true, cancel = true)
                ui = null
            }
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var params: JobParameters? = null
    private var engine: FlutterEngine? = null
    private var live: MethodChannel? = null
    @Volatile private var closed = true
    // Access only on Tunnel.queue. Never stop an existing VPN or proxy.
    private var ownsProbe = false
    private val deadline = Runnable { finish(notifySystem = true, cancel = true) }

    override fun onStartJob(parameters: JobParameters): Boolean {
        if (running != null || Tunnel.pending != null || Tunnel.callback != null) return false
        running = this
        params = parameters
        closed = false
        main.postDelayed(deadline, 80_000L)
        val current = ui
        if (current != null) {
            live = current
            current.invokeMethod("refreshDue", null, object : MethodChannel.Result {
                override fun success(result: Any?) = finish(true)
                override fun error(code: String, message: String?, details: Any?) = finish(true)
                override fun notImplemented() = finish(true)
            })
        } else {
            // Load Flutter asynchronously so a cold job never blocks on SDK I/O.
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationCompleteAsync(applicationContext, null, main) {
                if (closed || params !== parameters) return@ensureInitializationCompleteAsync
                runCatching { startWorker(loader.findAppBundlePath()) }
                    .onFailure { finish(true, cancel = true) }
            }
        }
        return true
    }

    private fun startWorker(bundle: String) {
        val worker = FlutterEngine(applicationContext)
        engine = worker
        val vault = Vault(applicationContext)
        val channel = MethodChannel(worker.dartExecutor.binaryMessenger, "vayu/native")
        channel.setMethodCallHandler { call, result ->
            if (call.method == "finished") {
                result.success(null)
                main.post { if (engine === worker) finish(true) }
                return@setMethodCallHandler
            }
            val arg = call.arguments as? String ?: ""
            Tunnel.queue.execute {
                if (closed) return@execute
                val response = runCatching {
                    when (call.method) {
                        "load" -> vault.read()
                        "session" -> Tunnel.session
                        "save" -> {
                            vault.save(arg)
                            ""
                        }
                        "network" -> networkKind()
                        "invoke" -> handleCore(arg)
                        else -> error("Unsupported job request")
                    }
                }
                main.post {
                    if (engine === worker && !closed) {
                        response.fold({ result.success(it) }, { result.error("job", null, null) })
                    }
                }
            }
        }
        worker.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(bundle, "refreshSubscriptions")
        )
    }

    private fun handleCore(request: String): String {
        val method = JSONObject(request).getString("method")
        when (method) {
            "runXray" -> check(!ownsProbe && Tunnel.active == null && LocalProxy.active == null &&
                Tunnel.pending == null && Tunnel.session == null)
            "stopXray" -> check(ownsProbe)
            "convertShareLinksToXrayJson", "testXray", "getFreePorts", "getXrayState" -> Unit
            else -> error("Unsupported core operation")
        }
        val response = LibXray.invoke(request)
        if (method == "runXray") ownsProbe = JSONObject(response).optBoolean("success")
        if (method == "stopXray") ownsProbe = false
        return response
    }

    private fun finish(notifySystem: Boolean, cancel: Boolean = false) {
        val job = params ?: return
        params = null
        closed = true
        running = null
        main.removeCallbacks(deadline)
        if (cancel) live?.invokeMethod("cancelRefresh", null)
        live = null
        engine?.let {
            engine = null
            it.destroy()
            Tunnel.queue.execute {
                if (ownsProbe) {
                    runCatching {
                        LibXray.invoke("""{"apiVersion":3,"method":"stopXray","payload":{}}""")
                    }
                    ownsProbe = false
                }
            }
        }
        if (notifySystem) jobFinished(job, false)
    }

    override fun onStopJob(parameters: JobParameters): Boolean {
        finish(notifySystem = false, cancel = true)
        return false
    }

    override fun onDestroy() {
        finish(notifySystem = false, cancel = true)
        super.onDestroy()
    }
}

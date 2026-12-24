package dev.vayulink.vayu

import android.content.Context
import java.io.File
import org.json.JSONObject

// Xray opens the .dat files by path. APK assets are not filesystem paths.
// Both services prepare these small snapshots on the serialized worker queue.
internal fun Context.prepareGeoAssets(config: JSONObject) {
    val outputs = config.getJSONArray("outbounds")
    if ((0 until outputs.length()).none { outputs.getJSONObject(it).optString("tag") == "direct-ir" }) return
    val dir = File(noBackupFilesDir, "geo")
    check(dir.isDirectory || dir.mkdirs())
    for (name in listOf("geoip.dat", "geosite.dat")) {
        val file = File(dir, name)
        assets.open("flutter_assets/assets/geo/$name").use { input ->
            file.outputStream().use { output -> input.copyTo(output) }
        }
    }
    val env = config.optJSONObject("env") ?: JSONObject()
    config.put("env", env.put("xray.location.asset", dir.absolutePath))
}

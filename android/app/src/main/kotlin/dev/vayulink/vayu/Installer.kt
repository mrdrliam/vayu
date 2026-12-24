package dev.vayulink.vayu

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File

internal val Activity.updates: File get() = File(cacheDir, "updates").apply { mkdirs() }

@Suppress("DEPRECATION")
internal fun Activity.installRelease(path: String): String {
    val apk = File(path).canonicalFile
    require(apk.parentFile == updates.canonicalFile && apk.extension == "apk")
    val installed = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
    val incoming = packageManager.getPackageArchiveInfo(apk.path, PackageManager.GET_SIGNATURES)
        ?: return "invalid"
    if (incoming.packageName != packageName || incoming.versionCode <= installed.versionCode) return "invalid"
    if (installed.signatures.isNullOrEmpty() ||
        !installed.signatures.contentEquals(incoming.signatures)) return "certificate"
    if (!packageManager.canRequestPackageInstalls()) {
        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + packageName)))
        return "permission"
    }
    val uri = FileProvider.getUriForFile(this, packageName + ".updates", apk)
    startActivity(Intent(Intent.ACTION_VIEW)
        .setDataAndType(uri, "application/vnd.android.package-archive")
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
    return "opened"
}

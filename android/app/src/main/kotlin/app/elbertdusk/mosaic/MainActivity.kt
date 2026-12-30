package app.elbertdusk.mosaic

import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.security.MessageDigest

class MainActivity : AudioServiceActivity() {
    private var channel: MethodChannel? = null
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.elbertdusk.mosaic/setup")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "identity" -> {
                    val identity = runCatching { signingIdentity() }.getOrNull()
                    result.success(identity)
                }
                "chooseAndroidConfig" -> {
                    if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) == 0) {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                    if (pending != null) {
                        result.error("busy", "Picker is open", null)
                        return@setMethodCallHandler
                    }
                    pending = result
                    try {
                        val pick = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                            type = "*/*"
                        }
                        startActivityForResult(pick, CONFIG_REQUEST)
                    } catch (_: Exception) {
                        pending = null
                        result.error("picker", "Could not open local files", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun signingIdentity(): Map<String, Any> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                .signingInfo?.apkContentsSigners
        } else {
            packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES).signatures
        }
        val signer = requireNotNull(signatures?.singleOrNull())
        // Google identifies the installed app using its public signing certificate.
        val fingerprint = MessageDigest.getInstance("SHA-1").digest(signer.toByteArray())
            .joinToString(":") { "%02X".format(it.toInt() and 0xff) }
        val services = try {
            if (packageManager.getApplicationInfo("com.google.android.gms", 0).enabled)
                "enabled" else "disabled"
        } catch (_: PackageManager.NameNotFoundException) {
            "unavailable"
        }
        return mapOf("package" to packageName, "fingerprint" to fingerprint, "services" to services)
    }

    @Deprecated("Used with the Flutter activity result dispatcher")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != CONFIG_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val callback = pending ?: return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            pending = null
            callback.success(null)
            return
        }
        // Read only the user-selected document. Do not persist grants or file copies.
        Thread {
            val bytes = runCatching {
                contentResolver.openInputStream(uri)?.use { stream ->
                    val out = ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val n = stream.read(buffer)
                        if (n < 0) break
                        require(n > 0 && out.size() + n <= 1048576)
                        out.write(buffer, 0, n)
                    }
                    out.toByteArray()
                }
            }.getOrNull()
            runOnUiThread {
                if (pending === callback) {
                    pending = null
                    if (bytes == null) callback.error("read", "Could not read document", null)
                    else callback.success(bytes)
                }
            }
        }.start()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        pending?.success(null)
        pending = null
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    companion object {
        private const val CONFIG_REQUEST = 4162
    }
}

package app.melo.music

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.view.WindowManager
import androidx.core.content.FileProvider
import app.melo.music.host.BreezeEngine
import app.melo.music.host.HomeWidgets
import app.melo.music.host.HostBridge
import app.melo.music.host.PlaybackHub
import app.melo.music.host.QrScanActivity
import app.melo.music.host.Television
import app.melo.music.host.Updates
import com.google.zxing.integration.android.IntentIntegrator
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity(), HostBridge.Screen {
    private var pending: Pair<MethodCall, MethodChannel.Result>? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine = BreezeEngine.main(context)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        BreezeEngine.bridge?.screen = this
        television = Television.of(this)
        HomeWidgets.offer(this, !television)
        if (television) {
            PlaybackHub.listen(awake)
            keepAwake()
        }
        if (savedInstanceState == null) openLink(intent)
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); openLink(intent) }

    override fun onStart() { super.onStart(); Updates.visible = true }

    override fun onStop() { Updates.visible = false; super.onStop() }

    private var television = false
    private val awake = { keepAwake() }

    /** Keeps the TV on while music plays; paused or stopped, it may sleep as usual. */
    private fun keepAwake() {
        if (Television.keepsAwake(television, PlaybackHub.snapshot)) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onDestroy() {
        PlaybackHub.unlisten(awake)
        BreezeEngine.bridge?.let { if (it.screen === this) it.screen = null }
        finish { it.success(null) }
        super.onDestroy()
        // Finishing for good, not hidden or rebuilt: Back only hides Breeze, so this is a swipe in Recents.
        if (isFinishing) BreezeEngine.close(this)
        BreezeEngine.closeWhenReady()
    }

    private fun openLink(intent: Intent?) {
        // The "ready to install" notification was tapped. A damaged file is reported in Settings.
        if (intent?.action == Updates.INSTALL) Thread { runCatching { Updates.install(applicationContext) } }.start()
        if (intent?.action == Intent.ACTION_VIEW) intent.dataString?.let { BreezeEngine.bridge?.link(it) }
    }

    /** Android remembers this for the next launch. */
    override fun splash(theme: String) {
        if (Build.VERSION.SDK_INT < 31) return
        splashScreen.setSplashScreenTheme(when (theme) {
            "light" -> R.style.LaunchLight
            "oled" -> R.style.LaunchOled
            else -> R.style.LaunchTheme
        })
    }

    override fun moveToBack() { moveTaskToBack(true) }

    private fun finish(reply: (MethodChannel.Result) -> Unit) { pending?.second?.also { pending = null }?.let(reply) }

    @Suppress("DEPRECATION")
    override fun request(call: MethodCall, result: MethodChannel.Result) {
        finish { it.success(null) }
        pending = call to result
        try {
            when (call.method) {
                // A TV has no camera, and no use for a permission prompt over the music.
                "scanQr" if television -> finish { it.error("no_camera", "A TV has no camera.", null) }
                "requestNotifications" if television -> finish { it.success(false) }
                "scanQr" -> IntentIntegrator(this).setCaptureActivity(QrScanActivity::class.java)
                    .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE).setBeepEnabled(false).setOrientationLocked(false)
                    .setPrompt(app.melo.music.host.BreezeLocale.localized(this).getString(if (call.arguments == "pairing") R.string.scan_pairing else R.string.scan_together))
                    .initiateScan()
                "openDocument" -> startActivityForResult(
                    Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                        .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/*", "application/octet-stream")), OPEN,
                )
                "pickImage" -> startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"), IMAGE)
                "saveDocument" -> startActivityForResult(
                    Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(call.argument<String>("mime")).putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")), SAVE,
                )
                "shareText" -> {
                    startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, call.arguments as String), null))
                    finish { it.success(true) }
                }
                "shareImage" -> {
                    val picture = File(call.arguments as String)
                    require(picture.parentFile == File(cacheDir, "share"))
                    val uri = FileProvider.getUriForFile(this, "$packageName.files", picture)
                    val send = Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM, uri)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    send.clipData = android.content.ClipData.newRawUri(null, uri)
                    startActivity(Intent.createChooser(send, null))
                    finish { it.success(true) }
                }
                "requestNotifications" -> when {
                    Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED ->
                        finish { it.success(true) }
                    else -> requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFY)
                }
                "authenticate" -> {
                    val keyguard = getSystemService(KEYGUARD_SERVICE) as KeyguardManager
                    val confirm = if (keyguard.isDeviceSecure) keyguard.createConfirmDeviceCredentialIntent(getString(R.string.app_name), call.arguments as String) else null
                    if (confirm == null) finish { it.error("no_lock", "Set a screen lock first.", null) } else startActivityForResult(confirm, UNLOCK)
                }
            }
        } catch (failure: RuntimeException) {
            finish { it.error("failed", failure.message, null) }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFY) finish { it.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        val uri = data?.data
        when (requestCode) {
            IntentIntegrator.REQUEST_CODE -> IntentIntegrator.parseActivityResult(requestCode, resultCode, data)?.let { scan -> finish { it.success(scan.contents) } }
            UNLOCK -> finish { it.success(resultCode == Activity.RESULT_OK) }
            OPEN, IMAGE, SAVE -> if (resultCode != Activity.RESULT_OK || uri == null) finish { it.success(null) } else transfer(requestCode, uri)
        }
    }

    /** Copies between the picked document and app-private storage off the main thread. */
    private fun transfer(requestCode: Int, uri: Uri) {
        val call = pending?.first ?: return
        Thread {
            val value = runCatching {
                if (requestCode == SAVE) {
                    contentResolver.openOutputStream(uri, "wt")!!.use { it.write(call.argument<ByteArray>("bytes")!!) }
                    displayName(uri)
                } else {
                    val target = File(cacheDir, "picked/${if (requestCode == IMAGE) "image" else "document"}").apply { parentFile!!.mkdirs() }
                    contentResolver.openInputStream(uri)!!.use { input ->
                        target.outputStream().use { output ->
                            val buffer = ByteArray(1 shl 16)
                            var total = 0L
                            while (true) {
                                val n = input.read(buffer)
                                if (n < 0) break
                                total += n
                                check(total <= 50L shl 20) { "That file is too large." }
                                output.write(buffer, 0, n)
                            }
                        }
                    }
                    target.path
                }
            }
            runOnUiThread { finish { r -> value.fold(r::success) { r.error("failed", it.message, null) } } }
        }.start()
    }

    private fun displayName(uri: Uri): String = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
        ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Breeze"

    private companion object { const val OPEN = 41; const val IMAGE = 42; const val SAVE = 43; const val UNLOCK = 44; const val NOTIFY = 45 }
}

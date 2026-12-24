package com.dattreo.ventreo_mobile

import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "com.dattreo.ventreo_mobile/whatsapp_pdf"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "sendPdfToWhatsApp") {
                    val filePath = call.argument<String>("filePath")
                    val phone = call.argument<String>("phone")
                    val caption = call.argument<String>("caption") ?: ""
                    if (filePath.isNullOrBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(sharePdfToWhatsApp(filePath, phone, caption))
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun sharePdfToWhatsApp(filePath: String, phone: String?, caption: String): Boolean {
        val file = File(filePath)
        if (!file.exists()) return false

        val targetPkg = when {
            isInstalled("com.whatsapp.w4b") -> "com.whatsapp.w4b"
            isInstalled("com.whatsapp") -> "com.whatsapp"
            else -> return false
        }

        return try {
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.receiptprovider",
                file
            )
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "application/pdf"
                putExtra(Intent.EXTRA_STREAM, uri)
                if (caption.isNotBlank()) {
                    putExtra(Intent.EXTRA_TEXT, caption)
                }
                if (!phone.isNullOrBlank()) {
                    putExtra("jid", "$phone@s.whatsapp.net")
                }
                setPackage(targetPkg)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun isInstalled(pkg: String): Boolean {
        return try {
            packageManager.getPackageInfo(pkg, 0)
            true
        } catch (_: Exception) {
            false
        }
    }
}

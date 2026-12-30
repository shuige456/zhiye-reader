package com.example.reader_app

import android.app.WallpaperManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "reader_app/system"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openExternalUrl" -> {
                        val raw = call.argument<String>("url")
                        val uri = if (raw == null) null else Uri.parse(raw)
                        if (
                            uri == null ||
                            invalidExternalUri(uri) ||
                            uri.userInfo != null
                        ) {
                            result.success(false)
                        } else {
                            try {
                                val intent = Intent(Intent.ACTION_VIEW, uri)
                                    .addCategory(Intent.CATEGORY_BROWSABLE)
                                startActivity(intent)
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "getSystemAccentColor" -> {
                        var argb: Int? = null
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                                val colors = WallpaperManager.getInstance(this)
                                    .getWallpaperColors(WallpaperManager.FLAG_SYSTEM)
                                val color = colors?.primaryColor ?: colors?.secondaryColor
                                argb = color?.toArgb()
                            }
                        } catch (_: Exception) {
                            argb = null
                        }
                        result.success(argb)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun invalidExternalUri(uri: Uri): Boolean {
        return uri.scheme != "https" || uri.host.isNullOrBlank()
    }
}

package com.memoisle.memoisle

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * FlutterFragmentActivity：生物识别（BiometricPrompt）需要 FragmentActivity 承载对话框。
 *
 * 另提供 "memoisle/privacy" 通道：
 *  - setSecure：开关 FLAG_SECURE（禁止截屏/录屏，最近任务中显示空白）；
 *  - copySensitive：复制时标记为敏感内容（Android 13+ 剪贴板预览会隐藏内容）；
 *  - clearClipboard：若剪贴板仍是我们复制的内容则清空。
 */
class MainActivity : FlutterFragmentActivity() {
    private val channelName = "memoisle/privacy"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "setSecure" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(true)
                }
                "copySensitive" -> {
                    val text = call.argument<String>("text") ?: ""
                    val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    val clip = ClipData.newPlainText("MemoIsle", text)
                    clip.description.extras = PersistableBundle().apply {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                        } else {
                            putBoolean("android.content.extra.IS_SENSITIVE", true)
                        }
                    }
                    clipboard.setPrimaryClip(clip)
                    result.success(true)
                }
                "clearClipboard" -> {
                    val expected = call.argument<String>("ifEquals")
                    val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    val current = try {
                        clipboard.primaryClip?.getItemAt(0)?.coerceToText(this)?.toString()
                    } catch (e: Exception) {
                        null
                    }
                    // Android 10+ 在后台读不到剪贴板（current 为 null）；此时仍清空，
                    // 因为距离我们复制密码不过几十秒，大概率仍是那份密码。
                    if (expected == null || current == null || current == expected) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            clipboard.clearPrimaryClip()
                        } else {
                            clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                        }
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}

package dev.purin.purin_mobile

import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageInfo
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateFileProvider : FileProvider()

internal class AndroidUpdates(private val activity: MainActivity) {
    @Suppress("DEPRECATION")
    private fun installed(): PackageInfo = activity.packageManager.getPackageInfo(activity.packageName, 0)

    // Flutter dispatches this channel on a background task queue so reading the APK
    // manifest does not block the activity's UI thread.
    @Suppress("DEPRECATION")
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "installedVersion" -> {
                    val info = installed()
                    result.success(mapOf(
                        "version" to checkNotNull(info.versionName),
                        "build" to PackageInfoCompat.getLongVersionCode(info),
                    ))
                }
                "installApk" -> {
                    val apk = cachedUpdateApk(activity.cacheDir, call.argument<String>("path"))
                    val expected = when (val build = call.argument<Any>("build")) {
                        is Int -> build.toLong()
                        is Long -> build
                        else -> throw IllegalArgumentException("更新版本号无效")
                    }
                    val archive = activity.packageManager.getPackageArchiveInfo(apk.path, 0)
                    require(archive != null && archive.packageName == activity.packageName) { "安装包与当前应用不匹配" }
                    val actual = PackageInfoCompat.getLongVersionCode(archive)
                    require(actual == expected && actual > PackageInfoCompat.getLongVersionCode(installed())) {
                        "安装包版本与更新信息不匹配，或应用已更新"
                    }
                    openInstaller(apk, result)
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("android_update", error.message, null)
        }
    }

    private fun openInstaller(apk: File, result: MethodChannel.Result) {
        activity.runOnUiThread {
            try {
                check(!activity.isFinishing && !activity.isDestroyed) { "请重新打开应用后重试" }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !activity.packageManager.canRequestPackageInstalls()) {
                    activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + activity.packageName)))
                    result.success("permission")
                } else {
                    val uri = FileProvider.getUriForFile(activity, activity.packageName + ".updates", apk)
                    activity.startActivity(Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                    result.success("opened")
                }
            } catch (_: ActivityNotFoundException) {
                result.error("android_update", "手机上没有可处理此操作的系统应用", null)
            } catch (error: Exception) {
                result.error("android_update", error.message, null)
            }
        }
    }
}

internal fun cachedUpdateApk(cacheDir: File, path: String?): File {
    val expected = File(cacheDir.canonicalFile, "updates/Purin-android.apk")
    require(path != null && File(path).isAbsolute && File(path).canonicalFile == expected && expected.isFile) {
        "更新安装包不存在或位置无效"
    }
    return expected
}

package com.jisuzhang.ledger

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.text.TextUtils

/**
 * 无障碍服务与悬浮窗权限的状态查询 / 跳转。
 *
 * 【为什么权限只能"查"不能"求"】这两个权限都不走运行时申请弹窗：
 * 无障碍要用户在系统列表里自己拨开关，悬浮窗要独立的授权页。
 * 应用能做的只有"把用户送到那一页"，回来之后再查一次。
 */
object PermissionStatusHelper {

    /** 系统设置里无障碍开关是否已经为本服务打开。 */
    fun isAccessibilityEnabled(context: Context): Boolean {
        val expected = ComponentName(context, PaymentAccessibilityService::class.java)
        val raw = try {
            Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
            )
        } catch (t: Throwable) {
            null
        } ?: return false
        val splitter = TextUtils.SimpleStringSplitter(':')
        splitter.setString(raw)
        while (splitter.hasNext()) {
            val name = splitter.next()
            if (ComponentName.unflattenFromString(name) == expected) return true
        }
        return false
    }

    /** 服务进程是否真的连上了。开关打开但服务被系统杀掉时为 false。 */
    fun isServiceConnected(): Boolean = PaymentAccessibilityService.connected

    /** 悬浮窗（SYSTEM_ALERT_WINDOW）是否已授权。 */
    fun canDrawOverlay(context: Context): Boolean = try {
        Settings.canDrawOverlays(context)
    } catch (t: Throwable) {
        false
    }

    /** 跳系统「无障碍」列表页。 */
    fun openAccessibilitySettings(context: Context): Boolean = startSafely(
        context,
        Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS),
        Intent(Settings.ACTION_SETTINGS),
    )

    /** 跳本应用的悬浮窗授权页。 */
    fun openOverlaySettings(context: Context): Boolean = startSafely(
        context,
        Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:" + context.packageName),
        ),
        Intent(Settings.ACTION_SETTINGS),
    )

    private fun startSafely(context: Context, primary: Intent, fallback: Intent): Boolean {
        primary.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(primary)
            return true
        } catch (t: Throwable) {
            // 个别 ROM 把该页裁掉了：退到总设置页，至少不是"点了没反应"。
        }
        fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(fallback)
            true
        } catch (t: Throwable) {
            false
        }
    }

    /** 一次性抓一份状态给 Dart。 */
    fun snapshot(context: Context): Map<String, Any> = mapOf(
        "supported" to true,
        "serviceEnabled" to isAccessibilityEnabled(context),
        "serviceConnected" to isServiceConnected(),
        "overlayGranted" to canDrawOverlay(context),
        "captureEnabled" to AutoCapturePrefs.isEnabled(context),
    )
}

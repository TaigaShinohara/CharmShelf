package com.tsmusic.privateshelf

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import com.google.android.play.agesignals.AgeSignalsAccessRequest
import com.google.android.play.agesignals.AgeSignalsManagerFactory
import com.google.android.play.agesignals.AgeSignalsRequest
import com.google.android.play.agesignals.AgeSignalsResult
import com.google.android.play.agesignals.ApplicableAgeFeaturesRequest
import com.google.android.play.agesignals.model.AgeSignalsStatus
import com.google.android.play.agesignals.model.ApplicableAgeFeature
import com.google.android.play.agesignals.model.SignificantChangeStatus
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class StoreAgeChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "com.tsmusic.privateshelf/store_age")
    private val manager by lazy { AgeSignalsManagerFactory.create(activity.applicationContext) }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "check" -> check(result)
                "openStore" -> result.success(openPlayStore())
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
    }

    private fun check(result: MethodChannel.Result) {
        if (!isInstalledByPlay()) {
            result.success("notApplicable")
            return
        }

        manager.getApplicableAgeFeatures(ApplicableAgeFeaturesRequest.builder().build())
            .addOnFailureListener { result.success("checkFailed") }
            .addOnCanceledListener { result.success("checkFailed") }
            .addOnSuccessListener { applicable ->
                if (ApplicableAgeFeature.MANDATORY_SHARING in applicable.features()) {
                    requestAccess(result)
                } else {
                    result.success("notApplicable")
                }
            }
    }

    private fun requestAccess(result: MethodChannel.Result) {
        val request = AgeSignalsAccessRequest.builder().setActivity(activity).build()
        manager.requestAgeSignalsAccess(request)
            .addOnFailureListener { result.success("checkFailed") }
            .addOnCanceledListener { result.success("checkFailed") }
            .addOnSuccessListener { access ->
                when (access.ageSignalsStatus()) {
                    AgeSignalsStatus.SHARED -> readSignals(result)
                    AgeSignalsStatus.NOT_SHARED,
                    AgeSignalsStatus.VERIFICATION_REQUIRED -> result.success("verificationRequired")
                    else -> result.success("checkFailed")
                }
            }
    }

    private fun readSignals(result: MethodChannel.Result) {
        manager.checkAgeSignals(AgeSignalsRequest.builder().build())
            .addOnFailureListener { result.success("checkFailed") }
            .addOnCanceledListener { result.success("checkFailed") }
            .addOnSuccessListener { signals ->
                // Never send the age range or the store installation ID to Flutter.
                result.success(storeAgeStatus(signals))
            }
    }

    @Suppress("DEPRECATION")
    private fun isInstalledByPlay(): Boolean {
        val packageManager = activity.packageManager
        val packageName = activity.packageName
        val installer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            packageManager.getInstallSourceInfo(packageName).installingPackageName
        } else {
            packageManager.getInstallerPackageName(packageName)
        }
        return installer == "com.android.vending"
    }

    private fun openPlayStore(): Boolean {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=${activity.packageName}"))
            .setPackage("com.android.vending")
        return try {
            activity.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }
}


// Play handles parental approval at install time. These statuses describe
// additional decisions about significant changes.
internal fun storeAgeStatus(signals: AgeSignalsResult): String =
    when (signals.significantChangeStatus()) {
        SignificantChangeStatus.PENDING -> "approvalRequired"
        SignificantChangeStatus.DECLINED -> "approvalDenied"
        SignificantChangeStatus.APPROVED, null -> {
            val lower = signals.ageLower()
            val upper = signals.ageUpper()
            if (lower != null && lower >= 0 && (upper == null || upper >= lower)) {
                "allowed"
            } else {
                "verificationRequired"
            }
        }
        else -> "checkFailed"
    }

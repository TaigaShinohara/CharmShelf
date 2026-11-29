package com.tsmusic.privateshelf

import com.google.android.play.agesignals.AgeSignalsResult
import com.google.android.play.agesignals.model.SignificantChangeStatus
import org.junit.Assert.assertEquals
import org.junit.Test

class StoreAgeChannelTest {
    @Test
    fun readsSupervisedChildAndAdultRangesWithoutExportingThem() {
        assertEquals("allowed", storeAgeStatus(signal(0, 12)))
        assertEquals("allowed", storeAgeStatus(signal(18, null)))
    }

    @Test
    fun approvalPendingAndDeclinedTakePrecedenceOverSharedAge() {
        assertEquals("approvalRequired", storeAgeStatus(signal(0, 12, SignificantChangeStatus.PENDING)))
        assertEquals("approvalDenied", storeAgeStatus(signal(0, 12, SignificantChangeStatus.DECLINED)))
        assertEquals("allowed", storeAgeStatus(signal(0, 12, SignificantChangeStatus.APPROVED)))
    }

    @Test
    fun missingOrInvalidAgeRangeIsNotTreatedAsApproved() {
        assertEquals("verificationRequired", storeAgeStatus(signal(null, null)))
        assertEquals("verificationRequired", storeAgeStatus(signal(13, 12)))
        assertEquals("checkFailed", storeAgeStatus(signal(0, 12, SignificantChangeStatus.UNSPECIFIED)))
    }

    private fun signal(lower: Int?, upper: Int?, change: Int? = null) =
        AgeSignalsResult.builder()
            .setAgeLower(lower)
            .setAgeUpper(upper)
            .setSignificantChangeStatus(change)
            .build()
}

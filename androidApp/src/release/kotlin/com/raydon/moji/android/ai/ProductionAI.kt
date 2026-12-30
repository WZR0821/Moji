@file:Suppress("UNUSED_PARAMETER")

package com.raydon.moji.android.ai

import com.raydon.moji.core.PlanSnapshot
import java.time.ZoneId
import java.time.ZonedDateTime

// Release uses the device clock, persistent preferences and network transport.
// This alias keeps the shared call sites identical without linking the debug provider.
internal typealias AIQAFixture = ProductionAI

internal object ProductionAI {
    const val isActive = false
    const val scenario = ""
    const val letterShiftDays = 0
    val clock: ZonedDateTime? get() = null
    val page: String? get() = null
    val transport: AITransport get() = AIHttpTransport
    fun store(): AISettingsStore? = null
    fun activate(mode: String?, delaySeconds: Double?, page: String?, scenario: String?) = Unit
    fun shifted(snapshot: PlanSnapshot, days: Int, zone: ZoneId): PlanSnapshot = snapshot
}

internal fun AIWeeklyLetterState.seedArchiveForQA(now: ZonedDateTime) = Unit

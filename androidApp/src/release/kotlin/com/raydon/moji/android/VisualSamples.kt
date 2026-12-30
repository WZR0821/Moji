@file:Suppress("UNUSED_PARAMETER")

package com.raydon.moji.android

// Shared screens refer to these hooks in debug-only branches. No sample data,
// file loading or database writes are linked into the release implementation.
internal fun MojiViewModel.qaShiftRunningFocus(seconds: Int) = Unit
internal fun MojiViewModel.qaSeedTodayJots() = Unit
internal val MojiViewModel.qaOriginalMemoId: String get() = ""
internal fun MojiViewModel.seedVisualQa(route: String = "") = Unit

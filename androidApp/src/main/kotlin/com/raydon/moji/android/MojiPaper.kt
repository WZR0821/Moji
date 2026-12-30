package com.raydon.moji.android

import android.app.UiModeManager
import android.content.Context
import android.database.ContentObserver
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

internal data class PaperSettings(val contrast: Boolean, val solid: Boolean)

internal val LocalPaperSettings = compositionLocalOf { PaperSettings(contrast = false, solid = true) }
private val LocalPaperBase = compositionLocalOf<PaperBackdrop?> { null }

private fun Context.readPaperSettings(): PaperSettings = runCatching {
    val high = Settings.Secure.getInt(contentResolver, "high_text_contrast_enabled", 0) != 0 ||
        (Build.VERSION.SDK_INT >= 34 && (getSystemService(UiModeManager::class.java)?.contrast ?: 0f) > 0f)
    val opaque = high || Build.VERSION.SDK_INT < 31 ||
        Settings.Secure.getInt(contentResolver, "accessibility_reduce_transparency", 0) != 0 ||
        Settings.Global.getInt(contentResolver, "disable_window_blurs", 0) != 0
    PaperSettings(high, opaque)
}.getOrDefault(PaperSettings(contrast = true, solid = true))

@Composable
private fun paperSettings(): PaperSettings {
    val context = LocalContext.current
    var state by remember(context) { mutableStateOf(context.readPaperSettings()) }
    DisposableEffect(context) {
        val resolver = context.contentResolver
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) { state = context.readPaperSettings() }
        }
        listOf(
            Settings.Secure.getUriFor("high_text_contrast_enabled"),
            Settings.Secure.getUriFor("accessibility_reduce_transparency"),
            Settings.Secure.getUriFor("contrast_level"),
            Settings.Global.getUriFor("disable_window_blurs"),
        ).forEach { resolver.registerContentObserver(it, false, observer) }
        state = context.readPaperSettings()
        onDispose { resolver.unregisterContentObserver(observer) }
    }
    return state
}

// Each control samples an earlier layer only. Never draw a layer into itself
// or blur its foreground (especially the timer digits and keyboard labels).
internal class PaperBackdrop(val layer: GraphicsLayer) {
    var origin by mutableStateOf(Offset.Zero)
}

@Composable
internal fun rememberPaperBackdrop(enabled: Boolean = true): PaperBackdrop? {
    if (!enabled || LocalPaperSettings.current.solid) return null
    val layer = rememberGraphicsLayer()
    return remember(layer) { PaperBackdrop(layer) }
}

internal fun Modifier.recordPaper(source: PaperBackdrop?): Modifier {
    if (source == null) return this
    return onGloballyPositioned { source.origin = it.positionInRoot() }.drawWithContent {
        source.layer.record { this@drawWithContent.drawContent() }
        drawLayer(source.layer)
    }
}

@Composable
internal fun MojiPaperRoot(content: @Composable BoxScope.() -> Unit) {
    val settings = paperSettings()
    if (BuildConfig.DEBUG && (LocalContext.current as? android.app.Activity)
            ?.intent?.getBooleanExtra("moji_qa_seed", false) == true) {
        val density = androidx.compose.ui.platform.LocalDensity.current
        val motion = LocalMojiMotion.current
        LaunchedEffect(settings, density, motion) {
            android.util.Log.i("MojiPaperQA", "$settings motion=$motion fontScale=${density.fontScale} density=${density.density}")
        }
    }
    CompositionLocalProvider(LocalPaperSettings provides settings) {
        // In-flow actions have plain paper behind them. The bar and overlays
        // instead reference the scrolling page/list via their own source.
        val base = rememberPaperBackdrop()
        Box(Modifier.fillMaxSize()) {
            Box(Modifier.matchParentSize().recordPaper(base).background(MaterialTheme.colorScheme.background))
            CompositionLocalProvider(LocalPaperBase provides base) { content() }
        }
    }
}

@Composable
internal fun MojiPaperControl(
    modifier: Modifier = Modifier,
    source: PaperBackdrop? = LocalPaperBase.current,
    radius: Dp = 25.dp,
    content: @Composable BoxScope.() -> Unit,
) {
    val settings = LocalPaperSettings.current
    val shape = RoundedCornerShape(radius)
    val paper = MaterialTheme.colorScheme.surface
    val edge = MaterialTheme.colorScheme.onSurface.copy(alpha = if (settings.contrast) .70f else .18f)
    val blur = source != null && !settings.solid
    Box(modifier.clip(shape).border(1.dp, edge, shape)) {
        if (source != null && blur) {
            var origin by remember { mutableStateOf(Offset.Zero) }
            Box(Modifier.matchParentSize().onGloballyPositioned { origin = it.positionInRoot() }
                .blur(14.dp).drawBehind {
                    translate(source.origin.x - origin.x, source.origin.y - origin.y) { drawLayer(source.layer) }
                })
        }
        Box(Modifier.matchParentSize().background(paper.copy(alpha = if (blur) .86f else 1f)))
        content()
    }
}

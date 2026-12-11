package de.klug.mail42

import android.widget.FrameLayout
import android.widget.LinearLayout
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.viewinterop.AndroidView
import de.klug.mail42.core.WidgetSummary

/** Nur für Bildschirmfotos: alle Widgets so, wie sie auf dem Startbildschirm erscheinen (Ansicht „widgets“). */
@Composable
fun WidgetPreviewScreen() {
    var summary by remember { mutableStateOf<WidgetSummary?>(null) }
    LaunchedEffect(Unit) { summary = Core.call { it.widgetSummary() }.getOrNull() }
    Box(
        Modifier.fillMaxSize().background(
            Brush.verticalGradient(listOf(Color(0xFF1B2A4A), Color(0xFF3C4F6E), Color(0xFF7A6A5A))),
        ),
    ) {
        val s = summary ?: return@Box
        AndroidView(
            modifier = Modifier.fillMaxWidth().statusBarsPadding(),
            factory = { ctx ->
                val d = ctx.resources.displayMetrics.density
                fun px(dp: Int) = (dp * d).toInt()
                val col = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL; setPadding(px(14), px(12), px(14), 0) }
                fun add(v: android.view.View, w: Int, h: Int, right: android.view.View? = null) {
                    val row = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
                    row.addView(v, LinearLayout.LayoutParams(if (right == null) LinearLayout.LayoutParams.MATCH_PARENT else 0, px(h), if (right == null) 0f else w.toFloat()))
                    if (right != null) row.addView(right, LinearLayout.LayoutParams(0, px(h), 1f).apply { marginStart = px(12) })
                    col.addView(row, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, px(h)).apply { bottomMargin = px(12) })
                }
                val host = FrameLayout(ctx)
                fun apply(rv: android.widget.RemoteViews) = rv.apply(ctx, host)
                add(apply(Widgets.inbox(ctx, s, 3)), 1, 270)
                add(apply(Widgets.count(ctx, s)), 1, 160, apply(Widgets.bigThought(ctx, wide = false)))
                add(apply(Widgets.agenda(ctx, s, 4)), 1, 290)
                add(apply(Widgets.bigThought(ctx)), 1, 70)
                col
            },
        )
    }
}

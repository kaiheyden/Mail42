package de.klug.browse42

import android.annotation.SuppressLint
import android.content.Context
import android.view.MotionEvent
import android.webkit.WebView
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import kotlin.math.abs

fun Modifier.pointerDrag(move: (Float) -> Unit, end: () -> Unit) = pointerInput(Unit) { detectVerticalDragGestures(onDragEnd = end, onDragCancel = end) { _, d -> move(d) } }

/** Wischen auf der Adressleiste: seitlich zum Nachbar-Tab, nach oben zur Tab-Übersicht. */
fun Modifier.barSwipe(side: (Int) -> Unit, up: () -> Unit) = pointerInput(Unit) {
    var x = 0f; var y = 0f
    detectDragGestures(onDragStart = { x = 0f; y = 0f }, onDragEnd = { val far = 48.dp.toPx(); if (abs(x) > abs(y) && abs(x) > far) side(if (x < 0) 1 else -1) else if (y < -far) up() }) { change, d -> change.consume(); x += d.x; y += d.y }
}
private val Int.dp get() = androidx.compose.ui.unit.Dp(toFloat())

/** WebView, die meldet, wenn am oberen Rand der Seite weitergezogen wird (Ziehen zum Neuladen). */
@SuppressLint("ViewConstructor")
class PageView(context: Context, private val pull: (Float) -> Unit, private val release: (Float) -> Unit) : WebView(context) {
    private var y = 0f; private var from = Float.NaN; private var startedAtTop = false; private var many = false
    /** Chromium meldet hier nur, was die Seite selbst nicht verbraucht hat. Eigene Scrollbereiche in Seiten lösen also nichts aus. */
    override fun onOverScrolled(scrollX: Int, scrollY: Int, clampedX: Boolean, clampedY: Boolean) {
        super.onOverScrolled(scrollX, scrollY, clampedX, clampedY)
        if (clampedY && scrollY <= 0 && startedAtTop && !many && from.isNaN()) from = y
    }
    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { y = e.y; from = Float.NaN; startedAtTop = scrollY == 0; many = false }
            MotionEvent.ACTION_POINTER_DOWN -> { many = true; from = Float.NaN; pull(0f) }
            MotionEvent.ACTION_MOVE -> { y = e.y; if (!from.isNaN()) pull((y - from).coerceAtLeast(0f)) }
            MotionEvent.ACTION_UP -> if (!from.isNaN()) { release((y - from).coerceAtLeast(0f)); from = Float.NaN }
            MotionEvent.ACTION_CANCEL -> { from = Float.NaN; pull(0f) }
        }
        return super.onTouchEvent(e)
    }
}

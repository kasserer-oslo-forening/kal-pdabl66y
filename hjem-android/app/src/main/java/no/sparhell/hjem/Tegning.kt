package no.sparhell.hjem

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp

fun farge(hex: String): Color = try {
    Color(android.graphics.Color.parseColor(if (hex.startsWith("#")) hex else "#$hex"))
} catch (e: Exception) {
    Color(0xFFFF2D55)
}

/** Tegner strekene i en tegning (samme beregning som iPhone-appen og nettsiden). */
fun DrawScope.tegnStreker(streker: List<Strek>, eink: Boolean) {
    val w = size.width
    val h = size.height
    for (s in streker) {
        if (s.p.isEmpty()) continue
        val pts = s.p.map { Offset((it[0] * w).toFloat(), (it[1] * h).toFloat()) }
        val path = Path()
        path.moveTo(pts[0].x, pts[0].y)
        if (pts.size == 1) path.lineTo(pts[0].x + 0.1f, pts[0].y)
        for (i in 1 until pts.size - 1) {
            val mx = (pts[i].x + pts[i + 1].x) / 2
            val my = (pts[i].y + pts[i + 1].y) / 2
            path.quadraticBezierTo(pts[i].x, pts[i].y, mx, my)
        }
        if (pts.size > 1) path.lineTo(pts.last().x, pts.last().y)
        val snitt = s.p.sumOf { it[2] } / s.p.size
        val bredde = (s.w * (0.6 + snitt) * 1.6 * w / 1000).toFloat()
        drawPath(path, if (eink) Color.Black else farge(s.c), style = Stroke(width = bredde, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
fun TegningVisning(t: Tegning, eink: Boolean, modifier: Modifier = Modifier) {
    Canvas(
        modifier
            .fillMaxWidth()
            .aspectRatio((t.w / maxOf(t.h, 0.1)).toFloat())
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
    ) { tegnStreker(t.strokes, eink) }
}

/** Tegneflate med finger eller penn (trykkfølsom med penn). */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun Tegneflate(streker: SnapshotStateList<Strek>, valgtFarge: () -> String, eink: Boolean, modifier: Modifier = Modifier) {
    val tikk = androidx.compose.runtime.remember { androidx.compose.runtime.mutableIntStateOf(0) }
    Canvas(
        modifier
            .fillMaxWidth()
            .aspectRatio(4f / 3f)
            .clip(RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .pointerInput(Unit) {
                fun pt(c: PointerInputChange) = doubleArrayOf(
                    (c.position.x / size.width).toDouble().coerceIn(0.0, 1.0),
                    (c.position.y / size.height).toDouble().coerceIn(0.0, 1.0),
                    if (c.type == PointerType.Stylus) c.pressure.toDouble().coerceIn(0.1, 1.0) else 0.5,
                )
                awaitEachGesture {
                    val ned = awaitFirstDown()
                    ned.consume()
                    val punkter = mutableStateListOf(pt(ned))
                    streker.add(Strek(valgtFarge(), 6.0, punkter))
                    while (true) {
                        val ev = awaitPointerEvent()
                        val c = ev.changes.firstOrNull { it.id == ned.id } ?: break
                        if (!c.pressed) break
                        c.historical.forEach { hp ->
                            punkter.add(doubleArrayOf(
                                (hp.position.x / size.width).toDouble().coerceIn(0.0, 1.0),
                                (hp.position.y / size.height).toDouble().coerceIn(0.0, 1.0),
                                punkter.last()[2],
                            ))
                        }
                        punkter.add(pt(c))
                        c.consume()
                        tikk.intValue++
                    }
                }
            }
    ) {
        tikk.intValue
        tegnStreker(streker.toList(), eink)
    }
}


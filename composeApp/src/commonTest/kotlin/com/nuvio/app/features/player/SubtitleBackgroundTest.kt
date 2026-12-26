package com.nuvio.app.features.player

import androidx.compose.ui.graphics.Color
import kotlin.test.Test
import kotlin.test.assertEquals

class SubtitleBackgroundTest {
    @Test
    fun aTransparentBackgroundBecomesVisibleWhenAColorIsChosen() {
        val style = SubtitleStyleState().withBackground(Color.Blue)
        assertEquals(Color.Blue, style.backgroundColor.copy(alpha = 1f))
        assertEquals(0.65f, style.backgroundColor.alpha, 0.01f)
    }

    @Test
    fun aVisibleBackgroundKeepsItsOpacity() {
        val style = SubtitleStyleState(backgroundColor = Color.Black.copy(alpha = 0.2f)).withBackground(Color.Red)
        assertEquals(0.2f, style.backgroundColor.alpha, 0.01f)
    }
}

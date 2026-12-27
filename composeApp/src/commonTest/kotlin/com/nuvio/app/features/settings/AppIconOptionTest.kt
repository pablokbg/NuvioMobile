package com.nuvio.app.features.settings

import com.nuvio.app.core.ui.AppTheme
import kotlin.test.Test
import kotlin.test.assertEquals
import nuvio.composeapp.generated.resources.Res
import nuvio.composeapp.generated.resources.app_logo_wordmark_gold

class AppIconOptionTest {
    @Test
    fun primaryIconUsesPlatformDefault() {
        assertEquals(null, AppIconOption.ORIGINAL.platformName)
        assertEquals(AppIconOption.ORIGINAL, AppIconOption.fromPlatformName(null))
    }

    @Test
    fun alternateIconNamesRoundTrip() {
        AppIconOption.entries.drop(1).forEach { icon ->
            assertEquals(icon, AppIconOption.fromPlatformName(icon.platformName))
        }
    }

    @Test
    fun catalogueIsSplitIntoColorsAndThemes() {
        val icons = AppIconOption.entries.groupBy(AppIconOption::category)
        assertEquals(7, icons[AppIconCategory.COLORS]?.size)
        assertEquals(5, icons[AppIconCategory.THEMED]?.size)
        assertEquals(AppIconOption.entries.size, AppIconOption.entries.distinctBy(AppIconOption::key).size)
    }

    @Test
    fun unknownIconFallsBackToOriginal() {
        assertEquals(AppIconOption.ORIGINAL, AppIconOption.fromPlatformName("UnknownIcon"))
    }

    @Test
    fun goldThemeUsesGoldWordmark() {
        assertEquals(
            Res.drawable.app_logo_wordmark_gold,
            AppTheme.GOLD.wordmarkResource(AppIconOption.COPPER),
        )
    }
}

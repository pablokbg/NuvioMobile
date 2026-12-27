package com.nuvio.app.features.settings

import com.nuvio.app.core.ui.AppTheme
import nuvio.composeapp.generated.resources.*
import org.jetbrains.compose.resources.DrawableResource
import org.jetbrains.compose.resources.StringResource

internal val AppIconOption.labelResource: StringResource
    get() = when (this) {
        AppIconOption.ORIGINAL -> Res.string.settings_appearance_app_icon_original
        AppIconOption.GOLD -> Res.string.settings_appearance_app_icon_gold
        AppIconOption.ARCTIC_BLUE -> Res.string.settings_appearance_app_icon_arctic_blue
        AppIconOption.EMERALD -> Res.string.settings_appearance_app_icon_emerald
        AppIconOption.ROSE_GOLD -> Res.string.settings_appearance_app_icon_rose_gold
        AppIconOption.COPPER -> Res.string.settings_appearance_app_icon_copper
        AppIconOption.GRAPHITE -> Res.string.settings_appearance_app_icon_graphite
        AppIconOption.BATMAN -> Res.string.settings_appearance_app_icon_batman
        AppIconOption.SUPERMAN -> Res.string.settings_appearance_app_icon_superman
        AppIconOption.HULK -> Res.string.settings_appearance_app_icon_hulk
        AppIconOption.DUNE -> Res.string.settings_appearance_app_icon_dune
        AppIconOption.HARRY_POTTER -> Res.string.settings_appearance_app_icon_harry_potter
        AppIconOption.STAR_WARS -> Res.string.settings_appearance_app_icon_star_wars
        AppIconOption.LORD_OF_THE_RINGS -> Res.string.settings_appearance_app_icon_lord_of_the_rings
    }

internal val AppIconCategory.labelResource: StringResource
    get() = when (this) {
        AppIconCategory.COLORS -> Res.string.settings_appearance_app_icon_section_colors
        AppIconCategory.THEMED -> Res.string.settings_appearance_app_icon_section_themed
    }

internal val AppIconOption.previewResource: DrawableResource
    get() = when (this) {
        AppIconOption.ORIGINAL -> Res.drawable.app_icon_original
        AppIconOption.GOLD -> Res.drawable.app_icon_gold
        AppIconOption.ARCTIC_BLUE -> Res.drawable.app_icon_arctic_blue
        AppIconOption.EMERALD -> Res.drawable.app_icon_emerald
        AppIconOption.ROSE_GOLD -> Res.drawable.app_icon_rose_gold
        AppIconOption.COPPER -> Res.drawable.app_icon_copper
        AppIconOption.GRAPHITE -> Res.drawable.app_icon_graphite
        AppIconOption.BATMAN -> Res.drawable.app_icon_batman
        AppIconOption.SUPERMAN -> Res.drawable.app_icon_superman
        AppIconOption.HULK -> Res.drawable.app_icon_hulk
        AppIconOption.DUNE -> Res.drawable.app_icon_dune
        AppIconOption.HARRY_POTTER -> Res.drawable.app_icon_harry_potter
        AppIconOption.STAR_WARS -> Res.drawable.app_icon_star_wars
        AppIconOption.LORD_OF_THE_RINGS -> Res.drawable.app_icon_lord_of_the_rings
    }

internal val AppIconOption.wordmarkResource: DrawableResource
    get() = when (this) {
        AppIconOption.ORIGINAL,
        AppIconOption.BATMAN,
        AppIconOption.SUPERMAN,
        AppIconOption.HULK,
        AppIconOption.DUNE,
        AppIconOption.HARRY_POTTER,
        AppIconOption.STAR_WARS,
        AppIconOption.LORD_OF_THE_RINGS,
        -> Res.drawable.app_logo_wordmark_original
        AppIconOption.GOLD -> Res.drawable.app_logo_wordmark_gold
        AppIconOption.ARCTIC_BLUE -> Res.drawable.app_logo_wordmark_arctic_blue
        AppIconOption.EMERALD -> Res.drawable.app_logo_wordmark_emerald
        AppIconOption.ROSE_GOLD -> Res.drawable.app_logo_wordmark_rose_gold
        AppIconOption.COPPER -> Res.drawable.app_logo_wordmark_copper
        AppIconOption.GRAPHITE -> Res.drawable.app_logo_wordmark_graphite
    }

internal fun AppTheme.wordmarkResource(fallback: AppIconOption): DrawableResource =
    when (this) {
        AppTheme.GOLD -> AppIconOption.GOLD.wordmarkResource
        AppTheme.JADE -> AppIconOption.EMERALD.wordmarkResource
        AppTheme.ROSE_GOLD -> AppIconOption.ROSE_GOLD.wordmarkResource
        AppTheme.ARCTIC_BLUE -> AppIconOption.ARCTIC_BLUE.wordmarkResource
        AppTheme.GRAPHITE -> AppIconOption.GRAPHITE.wordmarkResource
        else -> fallback.wordmarkResource
    }

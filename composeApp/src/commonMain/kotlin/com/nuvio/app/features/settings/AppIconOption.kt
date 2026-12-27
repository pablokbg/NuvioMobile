package com.nuvio.app.features.settings

import com.nuvio.app.features.membership.CosmeticEntitlement

internal enum class AppIconCategory {
    COLORS,
    THEMED,
}

internal enum class AppIconOption(
    val key: String,
    val platformName: String?,
    val entitlement: CosmeticEntitlement? = null,
    val category: AppIconCategory = AppIconCategory.COLORS,
) {
    ORIGINAL(
        key = "original",
        platformName = null,
    ),
    GOLD(
        key = "gold",
        platformName = "AppIconGold",
        entitlement = CosmeticEntitlement.GOLD_THEME,
    ),
    ARCTIC_BLUE(
        key = "arctic_blue",
        platformName = "AppIconArcticBlue",
    ),
    EMERALD(
        key = "emerald",
        platformName = "AppIconEmerald",
    ),
    ROSE_GOLD(
        key = "rose_gold",
        platformName = "AppIconRoseGold",
    ),
    COPPER(
        key = "copper",
        platformName = "AppIconCopper",
    ),
    GRAPHITE(
        key = "graphite",
        platformName = "AppIconGraphite",
    ),
    BATMAN(
        key = "batman",
        platformName = "AppIconBatman",
        category = AppIconCategory.THEMED,
    ),
    SUPERMAN(
        key = "superman",
        platformName = "AppIconSuperman",
        category = AppIconCategory.THEMED,
    ),
    HULK(
        key = "hulk",
        platformName = "AppIconHulk",
        category = AppIconCategory.THEMED,
    ),
    DUNE(
        key = "dune",
        platformName = "AppIconDune",
        category = AppIconCategory.THEMED,
    ),
    HARRY_POTTER(
        key = "harry_potter",
        platformName = "AppIconHarryPotter",
        category = AppIconCategory.THEMED,
    ),
    STAR_WARS(
        key = "star_wars",
        platformName = "AppIconStarWars",
        category = AppIconCategory.THEMED,
    ),
    LORD_OF_THE_RINGS(
        key = "lord_of_the_rings",
        platformName = "AppIconLordOfTheRings",
        category = AppIconCategory.THEMED,
    ),
    ;

    companion object {
        fun fromPlatformName(name: String?): AppIconOption =
            entries.firstOrNull { it.platformName == name } ?: ORIGINAL
    }
}

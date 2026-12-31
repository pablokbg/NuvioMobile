package com.nuvio.app.features.player.cast

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CastDeviceTest {
    private val devices = listOf(
        CastDevice(id = "a", name = "Bedroom", address = "10.0.0.2"),
        CastDevice(id = "b", name = "Living room", address = "10.0.0.3"),
        CastDevice(id = "c", name = "System"),
    )

    @Test
    fun findsTheSameReceiverByItsAddress() {
        assertEquals("b", devices.atAddress("10.0.0.3")?.id)
    }

    @Test
    fun findsNothingForAnUnknownAddress() {
        assertNull(devices.atAddress("10.0.0.4"))
        assertNull(devices.atAddress(null))
        assertNull(devices.atAddress(""))
    }
}

package com.moakiee.mimori

import org.junit.Assert.assertTrue
import org.junit.Test

class SubtitleCharsetsTest {
    @Test
    fun legacySamples() {
        fun check(text: String, vararg bytes: Int) {
            val raw = "[00:01]".toByteArray() + bytes.map { it.toByte() }.toByteArray()
            assertTrue("[00:01]$text" in SubtitleCharsets.decode(raw).values)
        }
        check("あ", 0x82, 0xa0)
        check("①", 0x87, 0x40)
        check("中", 0xd6, 0xd0)
        check("😀", 0x94, 0x39, 0xfc, 0x36)
        assertTrue(SubtitleCharsets.decode(byteArrayOf(0x81.toByte())).isEmpty())
    }
}

package com.moakiee.mimori

import java.nio.ByteBuffer
import java.nio.charset.Charset

internal object SubtitleCharsets {
    fun decode(bytes: ByteArray): Map<String, String> {
        val candidates = linkedMapOf<String, String>()
        for (name in listOf("windows-31j", "Shift_JIS", "GB18030", "GBK")) {
            val text = runCatching {
                Charset.forName(name).newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
            }.getOrNull()
            if (text != null && text !in candidates.values) candidates[name] = text
        }
        return candidates
    }
}

package org.zelo

import org.junit.Assert.assertTrue
import org.junit.Test

class PreviewContrastTest {
    @Test
    fun explicitPreviewForegroundsMeetWcagMinimumAgainstRenderedSurfaces() {
        assertTrue(contrast(0x171717, 0xE0E0E0) >= 4.5)
        assertTrue(contrast(0xFFFFFF, 0x971B1B) >= 4.5)
        assertTrue(contrast(0x171717, 0xFAFAFA) >= 4.5)
        assertTrue(contrast(0x595959, 0xFAFAFA) >= 4.5)
    }

    private fun contrast(foreground: Int, background: Int): Double {
        val first = luminance(foreground)
        val second = luminance(background)
        return (maxOf(first, second) + 0.05) / (minOf(first, second) + 0.05)
    }

    private fun luminance(rgb: Int): Double {
        fun channel(value: Int): Double {
            val normalized = value / 255.0
            return if (normalized <= 0.04045) normalized / 12.92
            else Math.pow((normalized + 0.055) / 1.055, 2.4)
        }
        val red = channel((rgb shr 16) and 0xFF)
        val green = channel((rgb shr 8) and 0xFF)
        val blue = channel(rgb and 0xFF)
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
}

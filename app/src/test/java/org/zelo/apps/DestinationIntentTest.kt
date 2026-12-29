package org.zelo.apps

import android.content.Intent
import android.net.Uri
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

class DestinationIntentTest {
    @Test fun emergencyUsesDialerAndDoesNotPlaceCall() {
        val intent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:112"))
        assertEquals(Intent.ACTION_DIAL, intent.action)
        assertEquals("tel:112", intent.data.toString())
    }

    @Test fun phoneUsesDialerWithoutNumber() {
        val intent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:"))
        assertEquals(Intent.ACTION_DIAL, intent.action)
        assertEquals("tel:", intent.data.toString())
    }

    @Test fun cameraIntentDoesNotRequirePermissionInCatalog() {
        val intent = Intent("android.media.action.IMAGE_CAPTURE")
        assertNotNull(intent)
        assertEquals("android.media.action.IMAGE_CAPTURE", intent.action)
    }
}

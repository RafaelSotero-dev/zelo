package org.zelo.apps

import android.content.Intent
import android.content.pm.ResolveInfo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AppCatalogTest {
    private fun catalog(handlers: List<ResolveInfo>): AppCatalog =
        AppCatalog(HandlerResolver { handlers }) { }

    @Test fun missingAppIsUnavailableAndCannotLaunch() {
        val catalog = catalog(emptyList())
        val entry = catalog.resolve(Destination.CAMERA)
        assertFalse(entry.available)
        assertNull(entry.intent)
        assertFalse(catalog.open(Destination.CAMERA))
    }

    @Test fun multipleHandlersProduceAndroidChooser() {
        val entry = catalog(listOf(ResolveInfo(), ResolveInfo())).resolve(Destination.GALLERY)
        assertTrue(entry.available)
        assertTrue(entry.hasMultipleHandlers)
        assertEquals(Intent.ACTION_CHOOSER, entry.intent?.action)
        assertEquals(Intent.ACTION_GET_CONTENT, entry.intent?.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)?.action)
    }

    @Test fun cameraIsResolvedWithoutRequestingCameraPermission() {
        val entry = catalog(listOf(ResolveInfo())).resolve(Destination.CAMERA)
        assertTrue(entry.available)
        assertEquals("android.media.action.IMAGE_CAPTURE", entry.intent?.action)
        assertFalse(entry.intent?.hasExtra("android.permission.CAMERA") ?: false)
    }

    @Test fun emergencyUsesDialNotCall() {
        val entry = catalog(listOf(ResolveInfo())).resolve(Destination.EMERGENCY)
        assertEquals(Intent.ACTION_DIAL, entry.intent?.action)
        assertFalse(entry.intent?.action == Intent.ACTION_CALL)
    }

    @Test fun defaultResolverQueriesPlatformPackageManager() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val entry = AppCatalog(context).resolve(Destination.PHONE)
        // Device images may have no matching dialer. Whichever result, resolver returns a coherent state.
        assertEquals(entry.intent != null, entry.available)
    }

    @Test fun realCameraHandlerIsVisibleWithoutZeloCameraPermission() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val entry = AppCatalog(context).resolve(Destination.CAMERA)
        assumeTrue("BLOCKED: AVD has no installed camera handler", entry.available)
        assertEquals("android.media.action.IMAGE_CAPTURE", entry.intent?.action)
        @Suppress("DEPRECATION")
        val requested = context.packageManager.getPackageInfo(context.packageName, 0).requestedPermissions.orEmpty()
        assertFalse("Zelo must not request CAMERA", requested.contains("android.permission.CAMERA"))
        assertTrue("Zelo must not hold CAMERA permission",
            context.checkSelfPermission("android.permission.CAMERA") != android.content.pm.PackageManager.PERMISSION_GRANTED)
    }

    @Test fun platformMultipleGalleryHandlersUseChooserWhenAvailable() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val raw = Intent(Intent.ACTION_GET_CONTENT).apply { type = "image/*" }
        val count = context.packageManager.queryIntentActivities(raw, 0).size
        assumeTrue("BLOCKED: AVD exposes $count gallery handler(s), not multiple", count > 1)
        val entry = AppCatalog(context).resolve(Destination.GALLERY)
        assertTrue(entry.hasMultipleHandlers)
        assertEquals(Intent.ACTION_CHOOSER, entry.intent?.action)
    }
}

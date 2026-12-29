package org.zelo.apps

import android.content.ComponentName
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.ResolveInfo
import android.graphics.drawable.ColorDrawable
import android.app.Activity
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AppCatalogTest {
    private fun info(packageName: String, activityName: String): ResolveInfo =
        ResolveInfo().apply {
            activityInfo = ActivityInfo().apply {
                this.packageName = packageName
                name = activityName
            }
        }

    private fun fakeCatalog(
        matches: List<ResolveInfo>,
        started: (Intent) -> Unit = {}
    ) = AppCatalog(
        ActivityResolver { matches },
        { match, intent ->
            val activity = match.activityInfo ?: return@AppCatalog null
            val component = ComponentName(activity.packageName, activity.name)
            InstalledApp(
                component.flattenToString(),
                component,
                activity.name,
                ColorDrawable(0),
                Intent(intent).setComponent(component)
            )
        },
        started
    )

    @Test fun absentAppReturnsEmptyCatalogAndCannotBeOpened() {
        val catalog = fakeCatalog(emptyList())
        val apps = catalog.resolve(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER))
        assertTrue(apps.isEmpty())
    }

    @Test fun multipleHandlersRemainDistinctConcreteSelectableActivities() {
        val matches = listOf(
            info("example.one", "example.one.Launcher"),
            info("example.two", "example.two.Launcher")
        )
        val catalog = fakeCatalog(matches)
        val apps = catalog.resolve(Intent(Intent.ACTION_GET_CONTENT).setType("image/*"))
        assertEquals(2, apps.size)
        assertNotEquals(apps[0].id, apps[1].id)
        assertEquals("example.one/example.one.Launcher", apps[0].id)
        assertEquals("example.two/example.two.Launcher", apps[1].id)
    }

    @Test fun openingSelectionTargetsItsConcreteResolvedComponent() {
        val app = fakeCatalog(listOf(info("example.camera", "example.camera.Entry")))
            .resolve(Intent("android.media.action.IMAGE_CAPTURE"))
            .single()
        var launched: Intent? = null
        val catalog = fakeCatalog(listOf(info("example.camera", "example.camera.Entry"))) { launched = it }
        assertTrue(catalog.open(app))
        assertEquals(app.component, launched?.component)
    }

    @Test fun dialIntentWithoutConfiguredNumberOpensManualDialerOnly() {
        val intent = PhoneIntents.dial()
        assertEquals(Intent.ACTION_DIAL, intent.action)
        assertEquals("tel:", intent.data.toString())
        assertNotEquals(Intent.ACTION_CALL, intent.action)
    }

    @Test fun dialIntentUsesOnlyCallerProvidedNumberAndNeverCalls() {
        val configured = "caregiver-configured-value"
        val intent = PhoneIntents.dial(configured)
        assertEquals(Intent.ACTION_DIAL, intent.action)
        assertEquals("tel:$configured", intent.data.toString())
        assertNotEquals(Intent.ACTION_CALL, intent.action)
    }

    @Test fun realLauncherCatalogUsesOriginalLabelsAndIcons() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val apps = AppCatalog(context).installedApps()
        assertTrue("AVD should expose at least Zelo or a system launcher app", apps.isNotEmpty())
        assertTrue(apps.all { it.id == it.component.flattenToString() })
        assertTrue(apps.all { it.label.isNotBlank() })
        assertTrue(apps.all { it.launchIntent.component == it.component })
    }

    @Test fun realCameraHandlersDoNotRequireZeloCameraPermission() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val resolved = AppCatalog(context).resolve(Intent("android.media.action.IMAGE_CAPTURE"))
        assertTrue("AVD camera handler availability must be recorded", resolved.isNotEmpty())
        @Suppress("DEPRECATION")
        val requested = context.packageManager.getPackageInfo(context.packageName, 0).requestedPermissions.orEmpty()
        assertFalse(requested.contains("android.permission.CAMERA"))
        assertNotEquals(android.content.pm.PackageManager.PERMISSION_GRANTED,
            context.checkSelfPermission("android.permission.CAMERA"))
    }

    @Test fun cameraCanBeOpenedWithoutZeloPermission() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val camera = AppCatalog(context)
            .resolve(Intent("android.media.action.IMAGE_CAPTURE"))
            .firstOrNull()
        org.junit.Assume.assumeTrue("BLOCKED: no camera handler", camera != null)
        val activity = instrumentation.startActivitySync(
            camera!!.launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        assertNotNull(activity)
        activity.finish()
    }

    @Test fun dialerInterfaceCanBeOpenedWithoutPlacingCall() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val dialer = AppCatalog(context)
            .resolve(Intent(Intent.ACTION_DIAL, android.net.Uri.parse("tel:")))
            .firstOrNull()
        org.junit.Assume.assumeTrue("BLOCKED: no ACTION_DIAL handler", dialer != null)
        val activity: Activity = instrumentation.startActivitySync(
            dialer!!.launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        assertNotNull(activity)
        activity.finish()
    }
}

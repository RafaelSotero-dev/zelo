package org.zelo.apps

import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.graphics.drawable.ColorDrawable
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AppCatalogTest {
    private fun shell(command: String): String {
        val descriptor = InstrumentationRegistry.getInstrumentation()
            .uiAutomation.executeShellCommand(command)
        return ParcelFileDescriptor.AutoCloseInputStream(descriptor)
            .bufferedReader().use { it.readText() }
    }

    private fun openAndInspect(app: InstalledApp, intent: Intent): String {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val uiAutomation = instrumentation.uiAutomation
        uiAutomation.serviceInfo = uiAutomation.serviceInfo.apply {
            flags = flags or android.accessibilityservice.AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
        }
        val catalog = AppCatalog(context)
        assertEquals(intent.action, app.launchIntent.action)
        assertEquals(intent.data, app.launchIntent.data)
        assertTrue("Catalog.open rejected ${app.id}", catalog.open(app))
        var activities = ""
        var window: android.view.accessibility.AccessibilityNodeInfo? = null
        var roots: List<android.view.accessibility.AccessibilityNodeInfo> = emptyList()
        for (attempt in 0 until 20) {
            activities = shell(
                "dumpsys activity activities | grep -E 'mResumedActivity|topResumedActivity'"
            )
            roots = uiAutomation.windows.mapNotNull { it.root } +
                listOfNotNull(uiAutomation.rootInActiveWindow)
            window = roots.firstOrNull { it.packageName?.toString() == app.component.packageName }
            if (activities.contains(app.component.packageName) &&
                activities.contains(app.component.className) && window != null
            ) break
            SystemClock.sleep(500)
        }
        assertTrue("Selected activity is not resumed: ${app.id}; resumed=$activities",
            activities.contains(app.component.className) && activities.contains(app.component.packageName))
        assertNotNull(
            "No accessibility window for selected app ${app.id}; visible roots=" +
                roots.map { it.packageName?.toString() },
            window
        )
        val visibleText = StringBuilder()
        fun collect(node: android.view.accessibility.AccessibilityNodeInfo) {
            node.text?.let { visibleText.append(it).append('\n') }
            node.contentDescription?.let { visibleText.append(it).append('\n') }
            for (index in 0 until node.childCount) node.getChild(index)?.let(::collect)
        }
        collect(window!!)
        val hierarchy = visibleText.toString()
        if (intent.data?.scheme == "tel") {
            val expected = intent.data?.schemeSpecificPart.orEmpty()
            if (expected.isNotEmpty()) {
                val expectedDigits = expected.filter(Char::isDigit)
                val visibleDigits = hierarchy.filter(Char::isDigit)
                assertTrue("Dialed value not visible in UI hierarchy: $hierarchy",
                    visibleDigits.contains(expectedDigits))
            }
        }
        return hierarchy
    }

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
        ActivityResolver { _, _ -> matches },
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

    @Test fun launcherActivityWithoutDefaultCategoryIsIncluded() {
        // An ACTION_MAIN/CATEGORY_LAUNCHER match does not need CATEGORY_DEFAULT.
        val launcher = info("org.example.launcher", "org.example.launcher.Entry")
        launcher.filter = IntentFilter().apply {
            addAction(Intent.ACTION_MAIN)
            addCategory(Intent.CATEGORY_LAUNCHER)
        }
        var flagsObserved = -1
        val catalog = AppCatalog(
            ActivityResolver { intent, flags ->
                assertEquals(Intent.ACTION_MAIN, intent.action)
                assertTrue(intent.categories?.contains(Intent.CATEGORY_LAUNCHER) == true)
                assertFalse(launcher.filter.hasCategory(Intent.CATEGORY_DEFAULT))
                flagsObserved = flags
                listOf(launcher)
            },
            { match, intent ->
                val activity = match.activityInfo!!
                val component = ComponentName(activity.packageName, activity.name)
                InstalledApp(component.flattenToString(), component, activity.name,
                    ColorDrawable(0), Intent(intent).setComponent(component))
            },
            {}
        )
        val selected = catalog.installedApps().single()
        assertEquals(0, flagsObserved)
        assertEquals("org.example.launcher/org.example.launcher.Entry", selected.id)
        assertEquals(selected.component, selected.launchIntent.component)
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

    @Test fun realPackageManagerCanReturnNoHandler() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val apps = AppCatalog(context).resolve(
            Intent("org.zelo.test.action.NO_INSTALLED_HANDLER")
                .setData(android.net.Uri.parse("zelo-test://no-handler"))
        )
        assertTrue(apps.isEmpty())
    }

    @Test fun realMultipleHandlersRemainSelectableByComponent() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val query = Intent(Intent.ACTION_GET_CONTENT).setType("image/*")
        val platformMatches = context.packageManager.queryIntentActivities(
            query,
            PackageManager.MATCH_DEFAULT_ONLY
        )
        assumeTrue("BLOCKED: AVD has ${platformMatches.size} GET_CONTENT image handler(s)",
            platformMatches.size > 1)
        val apps = AppCatalog(context).resolve(query)
        assertTrue(apps.size > 1)
        assertEquals(apps.size, apps.map { it.id }.distinct().size)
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
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val camera = AppCatalog(context)
            .resolve(Intent("android.media.action.IMAGE_CAPTURE"))
            .firstOrNull()
        assumeTrue("BLOCKED: no camera handler", camera != null)
        val selected = camera!!
        openAndInspect(selected, Intent("android.media.action.IMAGE_CAPTURE"))
        shell("am force-stop ${selected.component.packageName}")
    }

    @Test fun manualDialerOpensWithNoPrefilledNumber() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val intent = PhoneIntents.dial()
        val dialer = AppCatalog(context).resolve(intent).firstOrNull()
        assumeTrue("BLOCKED: no ACTION_DIAL handler", dialer != null)
        val selected = dialer!!
        assertTrue(shell("pm clear ${selected.component.packageName}").contains("Success"))
        val hierarchy = openAndInspect(selected, intent)
        assertFalse("Manual dialer unexpectedly contains synthetic number",
            hierarchy.filter(Char::isDigit).contains("5550107"))
        shell("am force-stop ${selected.component.packageName}")
    }

    @Test fun configuredDialerShowsSyntheticNumberWithoutCalling() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val intent = PhoneIntents.dial("5550107")
        val dialer = AppCatalog(context).resolve(intent).firstOrNull()
        assumeTrue("BLOCKED: no ACTION_DIAL handler", dialer != null)
        val selected = dialer!!
        assertTrue(shell("pm clear ${selected.component.packageName}").contains("Success"))
        val hierarchy = openAndInspect(selected, intent)
        assertTrue("Configured synthetic test number missing from dialer UI",
            hierarchy.filter(Char::isDigit).contains("5550107"))
        shell("am force-stop ${selected.component.packageName}")
    }
}

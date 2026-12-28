package org.zelo

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.assertIsDisplayed
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import android.app.admin.DevicePolicyManager
import android.content.Intent
import android.view.KeyEvent
import androidx.test.platform.app.InstrumentationRegistry

@RunWith(AndroidJUnit4::class)
class PreviewLaunchTest {
    @get:Rule
    val composeRule = createAndroidComposeRule<MainActivity>()

    @Test
    fun previewShowsContentWithoutDeviceOwnerPrivilege() {
        composeRule.onNodeWithText("Telefone").assertIsDisplayed()
        composeRule.onNodeWithText("WhatsApp").assertIsDisplayed()
        composeRule.onNodeWithText("Emergência").assertIsDisplayed()
        composeRule.activity.getSystemService(DevicePolicyManager::class.java).also { manager ->
            assertFalse(manager.isDeviceOwnerApp(composeRule.activity.packageName))
        }
    }

    @Test
    fun returningFromSystemHomeReopensSamePreview() {
        composeRule.onNodeWithText("Telefone").assertIsDisplayed()
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.uiAutomation.injectInputEvent(
            KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_HOME), true
        )
        instrumentation.uiAutomation.injectInputEvent(
            KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_HOME), true
        )
        composeRule.waitUntil(5_000) {
            !composeRule.activity.lifecycle.currentState.isAtLeast(
                androidx.lifecycle.Lifecycle.State.STARTED
            )
        }
        val context = instrumentation.targetContext
        context.startActivity(
            context.packageManager.getLaunchIntentForPackage(context.packageName)!!
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        )
        composeRule.waitForIdle()
        composeRule.onNodeWithText("Telefone").assertIsDisplayed()
        composeRule.onNodeWithText("WhatsApp").assertIsDisplayed()
    }
}

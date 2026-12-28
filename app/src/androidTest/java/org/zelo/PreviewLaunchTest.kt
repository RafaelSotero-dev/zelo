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
}

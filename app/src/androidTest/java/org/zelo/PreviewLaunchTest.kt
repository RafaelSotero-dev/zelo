package org.zelo

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.compose.ui.semantics.SemanticsProperties
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import android.app.admin.DevicePolicyManager
import android.content.Intent
import android.view.KeyEvent
import androidx.test.platform.app.InstrumentationRegistry
import android.content.res.Configuration
import android.util.DisplayMetrics
import android.view.WindowManager

@RunWith(AndroidJUnit4::class)
class PreviewLaunchTest {
    @get:Rule
    val composeRule = createAndroidComposeRule<MainActivity>()

    @Test
    fun previewShowsContentWithoutDeviceOwnerPrivilege() {
        composeRule.onNodeWithContentDescription("Telefone. Ação indisponível nesta prévia.").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithText("WhatsApp").performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithContentDescription("Emergência: indisponível nesta prévia; nenhuma chamada será iniciada")
            .assertIsDisplayed()
        composeRule.activity.getSystemService(DevicePolicyManager::class.java).also { manager ->
            assertFalse(manager.isDeviceOwnerApp(composeRule.activity.packageName))
        }
    }

    @Test
    fun previewCanBeManuallyRelaunchedAfterSystemHome() {
        composeRule.onNodeWithContentDescription("Telefone. Ação indisponível nesta prévia.")
            .performScrollTo().assertIsDisplayed()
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
        composeRule.onNodeWithContentDescription("Telefone. Ação indisponível nesta prévia.")
            .performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithContentDescription("WhatsApp. Ação indisponível nesta prévia.")
            .performScrollTo().assertIsDisplayed()
    }

    @Test
    fun narrowViewportAndLargeFontKeepEmergencyAvailable() {
        composeRule.activityRule.scenario.onActivity { activity ->
            val configuration = Configuration(activity.resources.configuration).apply {
                fontScale = 2f
                screenWidthDp = 320
            }
            val metrics = activity.resources.displayMetrics
            metrics.widthPixels = (320 * metrics.density).toInt()
            metrics.densityDpi = (metrics.density * DisplayMetrics.DENSITY_DEFAULT).toInt()
            activity.resources.updateConfiguration(configuration, metrics)
            activity.window.setLayout(
                (320 * activity.resources.displayMetrics.density).toInt(),
                WindowManager.LayoutParams.MATCH_PARENT
            )
        }
        composeRule.waitForIdle()
        composeRule.onNodeWithContentDescription("Telefone. Ação indisponível nesta prévia.")
            .performScrollTo().assertIsDisplayed()
        composeRule.onNodeWithContentDescription("Emergência: indisponível nesta prévia; nenhuma chamada será iniciada")
            .assertIsDisplayed()
    }

    @Test
    fun narrowLargeFontPreviewKeepsAllActionsVisibleByScrollingAndDisabled() {
        setNarrowLargeFontConfiguration()
        assertEffectiveComposeFontScale(2f)
        val firstRow = rowActionTags("preview_row_0")
        assertTrue(
            "320dp/200% deve usar uma coluna; row0=$firstRow",
            firstRow.contains("preview_action_Telefone") &&
                !firstRow.contains("preview_action_WhatsApp")
        )
        assertTrue("320dp/200% deve empilhar ações",
            rowActionTags("preview_row_1").contains("preview_action_WhatsApp")
        )
        listOf("Telefone", "WhatsApp", "YouTube", "Câmera", "Galeria", "Mensagens").forEach { label ->
            composeRule.onNodeWithContentDescription("$label. Ação indisponível nesta prévia.")
                .performScrollTo().assertIsDisplayed().assertIsNotEnabled()
        }
        composeRule.onNodeWithContentDescription("Emergência: indisponível nesta prévia; nenhuma chamada será iniciada")
            .assertIsDisplayed().assertIsNotEnabled()
        composeRule.onNodeWithContentDescription(
            "Administração indisponível nesta prévia; requer integração de PIN"
        ).performScrollTo().assertIsDisplayed().assertIsNotEnabled()
        composeRule.onNodeWithText("Prévia demonstrativa: nomes e destinos fictícios; ícones originais não disponíveis.")
            .assertIsDisplayed()
    }

    @Test
    fun emergencyStaysVisibleWhileGridScrollsAt320DpAndEffective200Percent() {
        setNarrowLargeFontConfiguration()
        assertEffectiveComposeFontScale(2f)
        val emergency = composeRule.onNodeWithTag("preview_emergency")
        val emergencyTopBefore = emergency.fetchSemanticsNode().boundsInRoot.top
        val firstAction = composeRule.onNodeWithContentDescription(
            "Telefone. Ação indisponível nesta prévia."
        )
        val firstActionTopBefore = firstAction.fetchSemanticsNode().boundsInRoot.top
        emergency.assertIsDisplayed()
        composeRule.onNodeWithTag("preview_grid_scroll").performTouchInput { swipeUp() }
        emergency.assertIsDisplayed()
        val emergencyTopAfter = emergency.fetchSemanticsNode().boundsInRoot.top
        val firstActionTopAfter = firstAction.fetchSemanticsNode().boundsInRoot.top
        assertTrue(
            "gesto deve deslocar a grade; antes=$firstActionTopBefore depois=$firstActionTopAfter",
            firstActionTopAfter < firstActionTopBefore
        )
        assertTrue(
            "emergência deve permanecer fixa; antes=$emergencyTopBefore depois=$emergencyTopAfter",
            kotlin.math.abs(emergencyTopAfter - emergencyTopBefore) < 1f
        )
        emergency.assertIsDisplayed()
    }

    @Test
    fun gridAndAdministrationHaveNonOverlappingBoundsAt320DpAnd200Percent() {
        setNarrowLargeFontConfiguration()
        assertEffectiveComposeFontScale(2f)
        val phone = composeRule.onNodeWithContentDescription(
            "Telefone. Ação indisponível nesta prévia."
        ).fetchSemanticsNode().boundsInRoot
        val administration = composeRule.onNodeWithContentDescription(
            "Administração indisponível nesta prévia; requer integração de PIN"
        ).fetchSemanticsNode().boundsInRoot
        assertFalse(
            "administração não pode sobrepor a primeira ação: phone=$phone admin=$administration",
            phone.overlaps(administration)
        )
    }

    @Test
    fun standardWidthUsesTwoColumns() {
        composeRule.activityRule.scenario.onActivity { activity ->
            val configuration = Configuration(activity.resources.configuration).apply {
                fontScale = 1f
                screenWidthDp = 393
            }
            val metrics = activity.resources.displayMetrics
            metrics.widthPixels = (393 * metrics.density).toInt()
            metrics.densityDpi = (metrics.density * DisplayMetrics.DENSITY_DEFAULT).toInt()
            activity.resources.updateConfiguration(configuration, metrics)
            activity.window.setLayout(
                (393 * metrics.density).toInt(),
                WindowManager.LayoutParams.MATCH_PARENT
            )
        }
        composeRule.waitForIdle()
        val firstRow = rowActionTags("preview_row_0")
        assertTrue("largura padrão deve posicionar Telefone e WhatsApp na mesma linha: $firstRow",
            firstRow.containsAll(setOf("preview_action_Telefone", "preview_action_WhatsApp")))
        composeRule.onNodeWithContentDescription("Telefone. Ação indisponível nesta prévia.")
            .assertIsDisplayed().assertIsNotEnabled()
        composeRule.onNodeWithContentDescription("WhatsApp. Ação indisponível nesta prévia.")
            .assertIsDisplayed().assertIsNotEnabled()
    }

    private fun rowActionTags(rowTag: String): Set<String> =
        composeRule.onNodeWithTag(rowTag, useUnmergedTree = true)
            .fetchSemanticsNode().children.mapNotNull { child ->
                runCatching { child.config[SemanticsProperties.TestTag] }.getOrNull()
            }.toSet()

    private fun setNarrowLargeFontConfiguration() {
        composeRule.activityRule.scenario.onActivity { activity ->
            val configuration = Configuration(activity.resources.configuration).apply {
                fontScale = 2f
                screenWidthDp = 320
            }
            val metrics = activity.resources.displayMetrics
            metrics.widthPixels = (320 * metrics.density).toInt()
            metrics.densityDpi = (metrics.density * DisplayMetrics.DENSITY_DEFAULT).toInt()
            activity.resources.updateConfiguration(configuration, metrics)
            activity.window.setLayout(
                (320 * metrics.density).toInt(),
                WindowManager.LayoutParams.MATCH_PARENT
            )
        }
        composeRule.waitForIdle()
    }

    private fun assertEffectiveComposeFontScale(expected: Float) {
        val effective = composeRule.onNodeWithTag("preview_emergency")
            .fetchSemanticsNode().layoutInfo.density.fontScale
        assertTrue(
            "Compose fontScale deve ser $expected, escala efetiva=$effective",
            kotlin.math.abs(effective - expected) < 0.01f
        )
    }

    @Test
    fun clockShowsTimeAndAdvancesAtTheNextMinute() {
        val clock = composeRule.onNodeWithTag("preview_clock")
        val initial = clock.fetchSemanticsNode().config[SemanticsProperties.Text].single().text
        composeRule.waitUntil(65_000) {
            clock.fetchSemanticsNode().config[SemanticsProperties.Text].single().text != initial
        }
    }
}

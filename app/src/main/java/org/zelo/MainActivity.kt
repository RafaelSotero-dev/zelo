package org.zelo

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.Color
import org.zelo.profile.ContactReference
import org.zelo.profile.EmergencyCategory
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.delay

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { ZeloPreview() }
    }
}

data class HomeState(val title: String, val destinations: List<String>)

sealed interface HomeEvent {
    data class DestinationSelected(val destinationId: String) : HomeEvent
    data object EmergencySelected : HomeEvent
}

data class AppDestination(val id: String, val intent: android.content.Intent)
interface AppDestinations {
    fun resolve(destinationId: String): AppDestination?
    fun resume(destination: AppDestination)
}

class Profile(
    destinationIds: List<String>,
    val iconSizeDp: Int,
    emergencyContacts: List<ContactReference> = emptyList(),
    emergencyNumbers: Map<EmergencyCategory, String> = emptyMap()
) {
    val destinationIds: List<String> =
        java.util.Collections.unmodifiableList(ArrayList(destinationIds))
    val emergencyContacts: List<ContactReference> =
        java.util.Collections.unmodifiableList(ArrayList(emergencyContacts))
    val emergencyNumbers: Map<EmergencyCategory, String> =
        org.zelo.profile.EmergencyNumbers(emergencyNumbers).values

    init {
        require(this.destinationIds.all { it.isNotBlank() })
        require(this.destinationIds.distinct().size == this.destinationIds.size)
        require(iconSizeDp > 0)
        require(this.emergencyContacts.distinct().size == this.emergencyContacts.size)
    }

    override fun equals(other: Any?): Boolean =
        other is Profile && destinationIds == other.destinationIds && iconSizeDp == other.iconSizeDp &&
            emergencyContacts == other.emergencyContacts && emergencyNumbers == other.emergencyNumbers

    override fun hashCode(): Int =
        31 * (31 * (31 * destinationIds.hashCode() + iconSizeDp) + emergencyContacts.hashCode()) +
            emergencyNumbers.hashCode()

    override fun toString(): String =
        "Profile(destinationIds=$destinationIds, iconSizeDp=$iconSizeDp, emergencyContacts=${emergencyContacts.size}, emergencyNumbers=${emergencyNumbers.size})"
}

data class AdminSession(val startedAtElapsedRealtime: Long, val active: Boolean = true)

interface PolicyAdapter {
    fun isDeviceOwner(): Boolean
}

@Composable
private fun ZeloPreview() {
    var now by remember { mutableStateOf(LocalDateTime.now()) }
    LaunchedEffect(Unit) {
        while (true) {
            now = LocalDateTime.now()
            delay(1_000)
        }
    }
    MaterialTheme {
            Surface(color = Color(0xFFFAFAFA)) {
            Column(
                modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text(
                    now.format(DateTimeFormatter.ofPattern("HH:mm")),
                    fontSize = 40.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color(0xFF171717),
                    modifier = Modifier.testTag("preview_clock").semantics { heading() }
                )
                Text(
                    stringResource(R.string.preview_title),
                    fontSize = 22.sp,
                    color = Color(0xFF171717),
                    modifier = Modifier.semantics { heading() }
                )
                Text(
                    stringResource(R.string.preview_description),
                    fontSize = 16.sp,
                    color = Color(0xFF171717)
                )
                Text(
                    stringResource(R.string.preview_data_notice),
                    fontSize = 14.sp,
                    color = Color(0xFF171717)
                )
                Spacer(Modifier.height(12.dp))
                val iconAccessibility = stringResource(R.string.preview_icon_accessibility)
                val unavailableAction = stringResource(R.string.preview_action_unavailable)
                val labels = listOf(
                    R.string.phone, R.string.whatsapp, R.string.youtube,
                    R.string.camera, R.string.gallery, R.string.messages
                )
                val displayedLabels = labels.map { stringResource(it) }
                BoxWithConstraints(
                    modifier = Modifier.weight(1f, fill = true).fillMaxWidth()
                        .verticalScroll(rememberScrollState()).testTag("preview_grid_scroll")
                ) {
                    val configuration = androidx.compose.ui.platform.LocalConfiguration.current
                    val measuredWidth = minOf(maxWidth, configuration.screenWidthDp.dp)
                    val twoColumns = measuredWidth >= 280.dp && configuration.fontScale < 1.75f
                    val rows = if (twoColumns) displayedLabels.chunked(2) else displayedLabels.map(::listOf)
                    Column(modifier = Modifier.fillMaxWidth()) {
                        rows.forEachIndexed { rowIndex, row ->
                            Row(modifier = Modifier.fillMaxWidth().testTag("preview_row_$rowIndex")) {
                                row.forEach { label ->
                                    Button(
                                        onClick = {},
                                        enabled = false,
                                        colors = ButtonDefaults.buttonColors(
                                            disabledContainerColor = Color(0xFFE0E0E0),
                                            disabledContentColor = Color(0xFF171717)
                                        ),
                                        modifier = Modifier.weight(1f).padding(6.dp)
                                            .heightIn(min = 84.dp).testTag("preview_action_$label").semantics {
                                                contentDescription = "$label. $unavailableAction"
                                            }
                                    ) {
                                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                            Text(
                                                stringResource(R.string.preview_icon_placeholder),
                                                fontSize = 24.sp,
                                                color = Color(0xFF171717),
                                                modifier = Modifier.semantics {
                                                    contentDescription = iconAccessibility
                                                }
                                            )
                                            Text(
                                                label,
                                                fontSize = 20.sp,
                                                color = Color(0xFF171717)
                                            )
                                        }
                                    }
                                }
                                if (twoColumns && row.size == 1) Spacer(Modifier.weight(1f))
                            }
                            Spacer(Modifier.height(4.dp))
                        }
                        TextButtonAdminPlaceholder()
                    }
                }
                Spacer(Modifier.height(8.dp))
                val emergencyDescription = stringResource(R.string.emergency_preview_accessibility)
                Button(
                    onClick = {},
                    enabled = false,
                    colors = ButtonDefaults.buttonColors(
                        disabledContainerColor = Color(0xFF971B1B),
                        disabledContentColor = Color.White
                    ),
                    modifier = Modifier.fillMaxWidth().heightIn(min = 64.dp)
                        .testTag("preview_emergency").semantics {
                            contentDescription = emergencyDescription
                        }
                ) {
                    Text(
                        stringResource(R.string.emergency),
                        fontSize = 20.sp,
                        color = Color.White
                    )
                }
            }
        }
    }
}

@Composable
private fun TextButtonAdminPlaceholder() {
    val unavailableAccessibility = stringResource(R.string.administration_unavailable_accessibility)
    TextButton(
        onClick = {},
        enabled = false,
        colors = androidx.compose.material3.ButtonDefaults.textButtonColors(
            disabledContentColor = Color(0xFF595959)
        ),
        modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).semantics {
            contentDescription = unavailableAccessibility
        }
    ) {
        Text(stringResource(R.string.administration_unavailable), fontSize = 16.sp)
    }
}

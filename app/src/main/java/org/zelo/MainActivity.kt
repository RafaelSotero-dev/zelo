package org.zelo

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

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

data class Profile(val destinationIds: List<String>, val iconSizeDp: Int) {
    init {
        require(destinationIds.distinct().size == destinationIds.size)
        require(iconSizeDp > 0)
    }
}

data class AdminSession(val startedAtElapsedRealtime: Long, val active: Boolean = true)

interface PolicyAdapter {
    fun isDeviceOwner(): Boolean
}

@Composable
private fun ZeloPreview() {
    MaterialTheme {
        Surface(color = androidx.compose.ui.graphics.Color(0xFFFAFAFA)) {
            Column(
                modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text(
                    LocalDateTime.now().format(DateTimeFormatter.ofPattern("HH:mm")),
                    fontSize = 40.sp,
                    fontWeight = FontWeight.Bold,
                    color = androidx.compose.ui.graphics.Color(0xFF171717),
                    modifier = Modifier.semantics { heading() }
                )
                Text(
                    stringResource(R.string.preview_title),
                    fontSize = 22.sp,
                    color = androidx.compose.ui.graphics.Color(0xFF171717),
                    modifier = Modifier.semantics { heading() }
                )
                Text(
                    stringResource(R.string.preview_description),
                    fontSize = 16.sp,
                    color = androidx.compose.ui.graphics.Color(0xFF171717)
                )
                Spacer(Modifier.height(12.dp))
                val labels = listOf(
                    R.string.phone, R.string.whatsapp, R.string.youtube,
                    R.string.camera, R.string.gallery, R.string.messages
                )
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(minSize = 132.dp),
                    modifier = Modifier.weight(1f).fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    items(labels) { label ->
                        Button(
                            onClick = {},
                            modifier = Modifier.fillMaxWidth().heightIn(min = 84.dp)
                        ) {
                            Text(
                                stringResource(label),
                                fontSize = 20.sp,
                                color = androidx.compose.ui.graphics.Color(0xFF171717)
                            )
                        }
                    }
                }
                val emergencyDescription = stringResource(R.string.emergency_accessibility)
                Button(
                    onClick = {},
                    colors = ButtonDefaults.buttonColors(
                        containerColor = androidx.compose.ui.graphics.Color(0xFF971B1B)
                    ),
                    modifier = Modifier.fillMaxWidth().heightIn(min = 64.dp).semantics {
                        contentDescription = emergencyDescription
                    }
                ) {
                    Text(
                        stringResource(R.string.emergency),
                        fontSize = 20.sp,
                        color = androidx.compose.ui.graphics.Color.White
                    )
                }
            }
        }
    }
}

package org.zelo.apps

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri

/** Stable IDs used by the profile. Resolve installed handlers at launch time. */
enum class Destination(val id: String, val label: String) {
    PHONE("phone", "Telefone"),
    MESSAGES("messages", "Mensagens"),
    WHATSAPP("whatsapp", "WhatsApp"),
    YOUTUBE("youtube", "YouTube"),
    CAMERA("camera", "Câmera"),
    GALLERY("gallery", "Galeria"),
    EMERGENCY("emergency", "Emergência")
}

data class CatalogEntry(
    val destination: Destination,
    /** May be null when no installed app can handle this destination. */
    val intent: Intent?,
    val available: Boolean,
    /** True when selection among handlers is delegated to Android. */
    val hasMultipleHandlers: Boolean
)

/**
 * Creates safe intents for native installed apps. No package names are assumed;
 * chooser intents let Android resolve ambiguous handlers. ACTION_DIAL never places a call.
 */
internal fun interface HandlerResolver {
    fun handlers(intent: Intent): List<android.content.pm.ResolveInfo>
}

class AppCatalog internal constructor(
    private val resolver: HandlerResolver,
    private val starter: (Intent) -> Unit
) {
    constructor(context: Context) : this(HandlerResolver { intent ->
        context.packageManager.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
    }, { intent -> context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) })

    fun entries(): List<CatalogEntry> = Destination.entries.map { destination ->
        resolve(destination)
    }

    fun resolve(destination: Destination): CatalogEntry {
        val intent = intentFor(destination)
        // Do not request camera permission here: the selected camera handles its own permission.
        val handlers = query(intent)
        val available = handlers.isNotEmpty()
        val launchIntent = when {
            !available -> null
            handlers.size > 1 && destination !in setOf(Destination.PHONE, Destination.EMERGENCY) ->
                Intent.createChooser(intent, destination.label)
            else -> intent
        }
        return CatalogEntry(destination, launchIntent, available, handlers.size > 1)
    }

    private fun query(intent: Intent): List<android.content.pm.ResolveInfo> = try {
        resolver.handlers(intent)
    } catch (_: RuntimeException) {
        emptyList()
    }

    private fun intentFor(destination: Destination): Intent = when (destination) {
        Destination.PHONE -> Intent(Intent.ACTION_DIAL, Uri.parse("tel:"))
        Destination.EMERGENCY -> Intent(Intent.ACTION_DIAL, Uri.parse("tel:112"))
        Destination.MESSAGES -> Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:"))
        Destination.WHATSAPP -> Intent(Intent.ACTION_SEND).apply { type = "image/*" }
        Destination.YOUTUBE -> Intent(Intent.ACTION_VIEW, Uri.parse("https://www.youtube.com"))
        Destination.CAMERA -> Intent("android.media.action.IMAGE_CAPTURE")
        Destination.GALLERY -> Intent(Intent.ACTION_GET_CONTENT).apply { type = "image/*" }
    }

    /** Start only a successfully resolved destination; missing apps are harmless. */
    fun open(destination: Destination): Boolean {
        val entry = resolve(destination)
        val intent = entry.intent ?: return false
        return try {
            starter(intent)
            true
        } catch (_: RuntimeException) {
            false
        }
    }
}

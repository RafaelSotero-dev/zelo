package org.zelo.apps

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.graphics.drawable.Drawable
import android.net.Uri

/** Safe user-confirmed dialer launch; never initiates a call. */
object PhoneIntents {
    fun dial(configuredNumber: String? = null): Intent {
        val data = if (configuredNumber.isNullOrBlank()) {
            Uri.parse("tel:")
        } else {
            Uri.fromParts("tel", configuredNumber, null)
        }
        return Intent(Intent.ACTION_DIAL, data)
    }
}

/** A concrete installed activity, suitable for persistent profile selection. */
data class InstalledApp(
    val id: String,
    val component: ComponentName,
    val label: CharSequence,
    val icon: Drawable,
    val launchIntent: Intent
)

internal fun interface ActivityResolver {
    fun resolve(intent: Intent, flags: Int): List<ResolveInfo>
}

/**
 * Lists installed launcher activities and resolves feature intents to concrete activities.
 * Labels/icons are provided by Android from the installed activity, not guessed by package.
 */
class AppCatalog internal constructor(
    private val resolver: ActivityResolver,
    private val appFactory: (ResolveInfo, Intent) -> InstalledApp?,
    private val starter: (Intent) -> Unit
) {
    constructor(context: Context) : this(
        ActivityResolver { intent, flags ->
            context.packageManager.queryIntentActivities(intent, flags)
        },
        { info, intent -> createInstalledApp(context, info, intent) },
        { intent -> context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    )

    /** Real installed apps from the system launcher; no manufacturer/package assumptions. */
    fun installedApps(): List<InstalledApp> {
        val query = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return concreteActivities(query, 0)
    }

    /** Resolve any capability intent into concrete selectable activities. */
    fun resolve(intent: Intent): List<InstalledApp> =
        concreteActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)

    fun open(app: InstalledApp): Boolean = try {
        starter(app.launchIntent)
        true
    } catch (_: RuntimeException) {
        false
    }

    private fun concreteActivities(intent: Intent, flags: Int): List<InstalledApp> {
        val matches = try {
            resolver.resolve(intent, flags)
        } catch (_: RuntimeException) {
            emptyList()
        }
        return matches.mapNotNull { appFactory(it, intent) }.distinctBy { it.id }
    }

    companion object {
        private fun createInstalledApp(context: Context, info: ResolveInfo, intent: Intent): InstalledApp? {
            val activity = info.activityInfo ?: return null
            val component = ComponentName(activity.packageName, activity.name)
            val launchIntent = Intent(intent).setComponent(component)
            return try {
                InstalledApp(
                    id = component.flattenToString(),
                    component = component,
                    label = info.loadLabel(context.packageManager),
                    icon = info.loadIcon(context.packageManager),
                    launchIntent = launchIntent
                )
            } catch (_: RuntimeException) {
                null
            }
        }
    }
}

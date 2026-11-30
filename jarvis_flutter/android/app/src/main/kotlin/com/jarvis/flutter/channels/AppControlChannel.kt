package com.jarvis.flutter.channels

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.AlarmClock
import android.provider.ContactsContract
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.URLEncoder

/**
 * AppControlChannel — Native Android bridge for JARVIS app navigation,
 * phone calls, and device automation.
 *
 * Channel: com.jarvis.flutter/app_control
 */
class AppControlChannel(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.jarvis.flutter/app_control"
        private const val TAG = "JarvisAppControl"

        // Common app name to package aliases
        private val APP_ALIASES = mapOf(
            "youtube" to "com.google.android.youtube",
            "spotify" to "com.spotify.music",
            "whatsapp" to "com.whatsapp",
            "maps" to "com.google.android.apps.maps",
            "google maps" to "com.google.android.apps.maps",
            "chrome" to "com.android.chrome",
            "browser" to "com.android.chrome",
            "photos" to "com.google.android.apps.photos",
            "gallery" to "com.google.android.apps.photos",
            "gmail" to "com.google.android.gm",
            "mail" to "com.google.android.gm",
            "instagram" to "com.instagram.android",
            "telegram" to "org.telegram.messenger",
            "twitter" to "com.twitter.android",
            "x" to "com.twitter.android",
            "calculator" to "com.google.android.calculator",
            "clock" to "com.google.android.deskclock",
            "netflix" to "com.netflix.mediaclient",
            "swiggy" to "in.swiggy.android",
            "zomato" to "com.application.zomato",
            "uber" to "com.ubercab",
            "amazon" to "in.amazon.mShop.android.shopping"
        )

        fun register(messenger: BinaryMessenger, context: Context): AppControlChannel {
            val channel = MethodChannel(messenger, CHANNEL_NAME)
            val handler = AppControlChannel(context)
            channel.setMethodCallHandler(handler)
            return handler
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openApp" -> {
                val query = call.argument<String>("package")
                    ?: call.argument<String>("name")
                    ?: ""
                handleOpenApp(query, result)
            }

            "makeCall" -> {
                val target = call.argument<String>("target")
                    ?: call.argument<String>("number")
                    ?: ""
                handleMakeCall(target, result)
            }

            "searchContacts" -> {
                val query = call.argument<String>("query") ?: ""
                handleSearchContacts(query, result)
            }

            "navigate" -> {
                val destination = call.argument<String>("destination")
                    ?: call.argument<String>("query")
                    ?: ""
                handleNavigate(destination, result)
            }

            "openUrl" -> {
                val url = call.argument<String>("url") ?: ""
                try {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(intent)
                    result.success(mapOf("success" to true))
                } catch (e: Exception) {
                    result.error("OPEN_URL_ERROR", e.message, null)
                }
            }

            "setAlarm" -> {
                val hour = call.argument<Int>("hour") ?: 0
                val minute = call.argument<Int>("minute") ?: 0
                val message = call.argument<String>("message") ?: "JARVIS Alarm"
                try {
                    val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                        putExtra(AlarmClock.EXTRA_HOUR, hour)
                        putExtra(AlarmClock.EXTRA_MINUTES, minute)
                        putExtra(AlarmClock.EXTRA_MESSAGE, message)
                        putExtra(AlarmClock.EXTRA_SKIP_UI, false)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(intent)
                    result.success(mapOf("success" to true))
                } catch (e: Exception) {
                    result.error("ALARM_ERROR", e.message, null)
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun handleOpenApp(query: String, result: MethodChannel.Result) {
        val cleanQuery = query.trim().lowercase()
        if (cleanQuery.isEmpty()) {
            result.error("INVALID_ARGUMENT", "App name or package is required", null)
            return
        }

        // Special system intent triggers
        if (cleanQuery == "camera") {
            try {
                val intent = Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
                result.success(mapOf("success" to true, "app_name" to "Camera"))
                return
            } catch (_: Exception) {}
        }

        if (cleanQuery == "settings") {
            try {
                val intent = Intent(Settings.ACTION_SETTINGS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
                result.success(mapOf("success" to true, "app_name" to "Settings"))
                return
            } catch (_: Exception) {}
        }

        val pm = context.packageManager

        // 1. Check known aliases
        val aliasPkg = APP_ALIASES[cleanQuery]
        if (aliasPkg != null) {
            val intent = pm.getLaunchIntentForPackage(aliasPkg)
            if (intent != null) {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
                result.success(mapOf("success" to true, "package" to aliasPkg, "app_name" to cleanQuery))
                return
            }
        }

        // 2. Direct package match
        val directIntent = pm.getLaunchIntentForPackage(query.trim())
        if (directIntent != null) {
            directIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(directIntent)
            result.success(mapOf("success" to true, "package" to query.trim()))
            return
        }

        // 3. Scan installed applications by label
        try {
            val apps = pm.getInstalledApplications(PackageManager.GET_META_DATA)
            for (app in apps) {
                val label = pm.getApplicationLabel(app).toString().lowercase()
                if (label == cleanQuery || label.contains(cleanQuery)) {
                    val intent = pm.getLaunchIntentForPackage(app.packageName)
                    if (intent != null) {
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        context.startActivity(intent)
                        result.success(mapOf(
                            "success" to true,
                            "package" to app.packageName,
                            "app_name" to pm.getApplicationLabel(app).toString()
                        ))
                        return
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error searching installed applications: ${e.message}")
        }

        result.success(mapOf("success" to false, "error" to "Could not find app '$query' on device"))
    }

    private fun handleMakeCall(target: String, result: MethodChannel.Result) {
        val cleanTarget = target.trim()
        if (cleanTarget.isEmpty()) {
            // No target specified — open standard dialer
            val dialIntent = Intent(Intent.ACTION_DIAL).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(dialIntent)
            result.success(mapOf("success" to true, "action" to "opened_dialer"))
            return
        }

        // Check if target is a phone number (digits, plus, dashes, spaces)
        val isDigits = cleanTarget.replace(Regex("[+\\-\\s()]"), "").all { it.isDigit() }
        if (isDigits && cleanTarget.replace(Regex("[^0-9]"), "").length >= 3) {
            placeCallToNumber(cleanTarget, result)
            return
        }

        // Otherwise, target is a contact name (e.g. "Mom", "Dad", "Bruh")
        var resolvedNumber: String? = null
        var resolvedName: String? = null

        try {
            val uri = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
            val projection = arrayOf(
                ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                ContactsContract.CommonDataKinds.Phone.NUMBER
            )
            val selection = "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?"
            val selectionArgs = arrayOf("%$cleanTarget%")

            val cursor: Cursor? = context.contentResolver.query(uri, projection, selection, selectionArgs, null)
            cursor?.use {
                val nameIndex = it.getColumnIndex(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
                val numIndex = it.getColumnIndex(ContactsContract.CommonDataKinds.Phone.NUMBER)
                if (nameIndex != -1 && numIndex != -1) {
                    val cleanLow = cleanTarget.lowercase()
                    var fallbackName: String? = null
                    var fallbackNum: String? = null
                    while (it.moveToNext()) {
                        val name = it.getString(nameIndex) ?: continue
                        val num = it.getString(numIndex) ?: continue
                        if (name.trim().lowercase() == cleanLow) {
                            resolvedName = name
                            resolvedNumber = num
                            break
                        }
                        if (fallbackNum == null) {
                            fallbackName = name
                            fallbackNum = num
                        }
                    }
                    if (resolvedNumber == null && fallbackNum != null) {
                        resolvedName = fallbackName
                        resolvedNumber = fallbackNum
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Contacts query failed: ${e.message}")
        }

        if (!resolvedNumber.isNullOrBlank()) {
            placeCallToNumber(resolvedNumber!!, result, resolvedName)
        } else {
            // Contact not found — open dialer with query
            val dialIntent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$cleanTarget")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(dialIntent)
            result.success(mapOf(
                "success" to true,
                "action" to "opened_dialer",
                "target" to cleanTarget,
                "message" to "Contact '$cleanTarget' not found. Opening dialer."
            ))
        }
    }

    private fun handleSearchContacts(query: String, result: MethodChannel.Result) {
        val matches = mutableListOf<Map<String, String>>()
        try {
            val uri = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
            val projection = arrayOf(
                ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                ContactsContract.CommonDataKinds.Phone.NUMBER
            )
            val clean = query.trim()
            val selection = if (clean.isNotEmpty()) {
                "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?"
            } else {
                null
            }
            val selectionArgs = if (clean.isNotEmpty()) arrayOf("%$clean%") else null
            val cursor = context.contentResolver.query(
                uri,
                projection,
                selection,
                selectionArgs,
                "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} ASC"
            )
            val seen = mutableSetOf<String>()
            cursor?.use {
                val nameIdx = it.getColumnIndex(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
                val numIdx = it.getColumnIndex(ContactsContract.CommonDataKinds.Phone.NUMBER)
                while (it.moveToNext() && matches.size < 25) {
                    val name = it.getString(nameIdx) ?: continue
                    val num = it.getString(numIdx) ?: continue
                    val key = "${name.lowercase()}|$num"
                    if (seen.add(key)) {
                        matches.add(mapOf("name" to name, "number" to num))
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "searchContacts error: ${e.message}")
        }
        result.success(matches)
    }

    private fun placeCallToNumber(phoneNumber: String, result: MethodChannel.Result, contactName: String? = null) {
        val cleanNumber = phoneNumber.replace(Regex("[^0-9+]"), "")
        val uri = Uri.parse("tel:$cleanNumber")

        // Try direct call (ACTION_CALL) if permission is present, else ACTION_DIAL
        val callIntent = Intent(Intent.ACTION_CALL, uri).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val dialIntent = Intent(Intent.ACTION_DIAL, uri).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

        try {
            if (context.checkSelfPermission(android.Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED) {
                context.startActivity(callIntent)
                result.success(mapOf(
                    "success" to true,
                    "action" to "calling",
                    "number" to cleanNumber,
                    "name" to (contactName ?: cleanNumber)
                ))
            } else {
                context.startActivity(dialIntent)
                result.success(mapOf(
                    "success" to true,
                    "action" to "dialing",
                    "number" to cleanNumber,
                    "name" to (contactName ?: cleanNumber)
                ))
            }
        } catch (e: Exception) {
            // Fallback to dialer
            try {
                context.startActivity(dialIntent)
                result.success(mapOf("success" to true, "action" to "dialing", "number" to cleanNumber))
            } catch (err: Exception) {
                result.error("CALL_ERROR", err.message, null)
            }
        }
    }

    private fun handleNavigate(destination: String, result: MethodChannel.Result) {
        val cleanDest = destination.trim()
        if (cleanDest.isEmpty()) {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            result.success(mapOf("success" to true, "action" to "opened_maps"))
            return
        }

        val encoded = URLEncoder.encode(cleanDest, "UTF-8")
        val navUri = Uri.parse("google.navigation:q=$encoded")
        val navIntent = Intent(Intent.ACTION_VIEW, navUri).apply {
            setPackage("com.google.android.apps.maps")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

        try {
            context.startActivity(navIntent)
            result.success(mapOf("success" to true, "action" to "navigating", "destination" to cleanDest))
        } catch (_: Exception) {
            // Fallback to browser or generic geo intent
            try {
                val fallbackUri = Uri.parse("https://www.google.com/maps/dir/?api=1&destination=$encoded")
                val fallbackIntent = Intent(Intent.ACTION_VIEW, fallbackUri).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(fallbackIntent)
                result.success(mapOf("success" to true, "action" to "navigating_web", "destination" to cleanDest))
            } catch (e: Exception) {
                result.error("NAVIGATION_ERROR", e.message, null)
            }
        }
    }
}

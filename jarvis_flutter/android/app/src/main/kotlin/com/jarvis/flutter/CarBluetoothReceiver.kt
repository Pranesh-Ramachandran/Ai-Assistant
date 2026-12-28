package com.jarvis.flutter

import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build

/**
 * Zero-battery BroadcastReceiver for Auto Driving Mode & Parking Memory.
 * - Turns Hands-Free ON when your car Bluetooth connects.
 * - Turns Hands-Free OFF and saves your GPS parking pin when it disconnects.
 */
class CarBluetoothReceiver : BroadcastReceiver() {

    companion object {
        private const val PREFS = "astra_prefs"
        private const val KEY_HANDS_FREE = "hands_free"
        private const val KEY_CAR_BT_NAME = "car_bt_name"
        private const val KEY_PARK_LAT = "parked_lat"
        private const val KEY_PARK_LON = "parked_lon"
        private const val KEY_PARK_TIME = "parked_time"

        private val DEFAULT_CAR_KEYWORDS = listOf(
            "car", "auto", "maruti", "hyundai", "tata", "honda", "mahindra",
            "kia", "toyota", "ford", "suzuki", "skoda", "volkswagen", "mg",
            "bt-car", "multimedia", "handfree", "handsfree", "sync", "uconnect", "carplay"
        )

        fun getParkedLocation(context: Context): Triple<Double, Double, Long>? {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val lat = prefs.getString(KEY_PARK_LAT, null)?.toDoubleOrNull() ?: return null
            val lon = prefs.getString(KEY_PARK_LON, null)?.toDoubleOrNull() ?: return null
            val ts = prefs.getLong(KEY_PARK_TIME, 0L)
            return Triple(lat, lon, ts)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != BluetoothDevice.ACTION_ACL_CONNECTED &&
            action != BluetoothDevice.ACTION_ACL_DISCONNECTED
        ) return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            context.checkSelfPermission(android.Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }

        val device: BluetoothDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
        }
        val devName = try { device?.name?.lowercase().orEmpty() } catch (_: Exception) { "" }
        if (devName.isEmpty() || !isCarDevice(context, devName)) return

        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (action == BluetoothDevice.ACTION_ACL_CONNECTED) {
            prefs.edit().putBoolean(KEY_HANDS_FREE, true).apply()
            WakeWordService.instance?.updateWakeListeningState()
            WakeWordService.instance?.announceHandsFree("Car Bluetooth connected. Hands-free mode on, sir.")
        } else {
            prefs.edit().putBoolean(KEY_HANDS_FREE, false).apply()
            saveParkingLocation(context)
            WakeWordService.instance?.announceHandsFree("Hands-free off. I saved your parking location, sir.")
            WakeWordService.instance?.updateWakeListeningState()
        }
    }

    private fun isCarDevice(context: Context, lowerName: String): Boolean {
        val custom = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_CAR_BT_NAME, null)?.trim()?.lowercase().orEmpty()
        if (custom.isNotEmpty() && lowerName.contains(custom)) return true
        return DEFAULT_CAR_KEYWORDS.any { lowerName.contains(it) }
    }

    private fun saveParkingLocation(context: Context) {
        val hasFine = context.checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val hasCoarse = context.checkSelfPermission(android.Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!hasFine && !hasCoarse) return
        try {
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
            val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)
            var best: Location? = null
            for (p in providers) {
                try {
                    val loc = lm.getLastKnownLocation(p) ?: continue
                    if (best == null || loc.time > best.time) best = loc
                } catch (_: Exception) {}
            }
            if (best != null) {
                context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                    .putString(KEY_PARK_LAT, best.latitude.toString())
                    .putString(KEY_PARK_LON, best.longitude.toString())
                    .putLong(KEY_PARK_TIME, System.currentTimeMillis())
                    .apply()
            }
        } catch (_: Exception) {}
    }
}

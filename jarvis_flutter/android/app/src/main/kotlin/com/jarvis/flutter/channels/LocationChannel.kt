package com.jarvis.flutter.channels

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * On-device Android Location / GPS channel for JARVIS.
 * Provides real-time latitude, longitude, and accuracy to the JARVIS neural brain.
 *
 * Flutter channel: com.jarvis.flutter/location
 */
object LocationChannel {
    private const val TAG = "JarvisLocation"
    private const val CHANNEL = "com.jarvis.flutter/location"

    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger, context: Context) {
        val channel = MethodChannel(messenger, CHANNEL)

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getLocation" -> {
                    getLocation(context) { locMap ->
                        result.success(locMap)
                    }
                }

                "hasPermission" -> {
                    val hasFine = ContextCompat.checkSelfPermission(
                        context,
                        Manifest.permission.ACCESS_FINE_LOCATION
                    ) == PackageManager.PERMISSION_GRANTED
                    val hasCoarse = ContextCompat.checkSelfPermission(
                        context,
                        Manifest.permission.ACCESS_COARSE_LOCATION
                    ) == PackageManager.PERMISSION_GRANTED
                    result.success(mapOf("hasPermission" to (hasFine || hasCoarse)))
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun getLocation(context: Context, callback: (Map<String, Any?>) -> Unit) {
        val hasFine = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val hasCoarse = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.ACCESS_COARSE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED

        if (!hasFine && !hasCoarse) {
            callback(mapOf("success" to false, "error" to "Location permission not granted"))
            return
        }

        try {
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            if (lm == null) {
                callback(mapOf("success" to false, "error" to "LocationManager unavailable"))
                return
            }

            var bestLocation: Location? = null

            // Check GPS provider
            if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                val loc = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)
                if (loc != null) bestLocation = loc
            }

            // Check Network provider
            if (bestLocation == null && lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                val loc = lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
                if (loc != null) bestLocation = loc
            }

            // Check Passive provider
            if (bestLocation == null) {
                bestLocation = lm.getLastKnownLocation(LocationManager.PASSIVE_PROVIDER)
            }

            if (bestLocation != null) {
                callback(mapOf(
                    "success" to true,
                    "latitude" to bestLocation.latitude,
                    "longitude" to bestLocation.longitude,
                    "accuracy" to bestLocation.accuracy.toDouble(),
                    "provider" to bestLocation.provider,
                    "timestamp" to bestLocation.time
                ))
            } else {
                // Request a fresh single update
                val provider = if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                    LocationManager.NETWORK_PROVIDER
                } else if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                    LocationManager.GPS_PROVIDER
                } else null

                if (provider != null) {
                    val listener = object : LocationListener {
                        override fun onLocationChanged(loc: Location) {
                            try {
                                lm.removeUpdates(this)
                            } catch (_: Exception) {}
                            mainHandler.post {
                                callback(mapOf(
                                    "success" to true,
                                    "latitude" to loc.latitude,
                                    "longitude" to loc.longitude,
                                    "accuracy" to loc.accuracy.toDouble(),
                                    "provider" to loc.provider,
                                    "timestamp" to loc.time
                                ))
                            }
                        }
                        override fun onStatusChanged(p: String?, s: Int, b: Bundle?) {}
                        override fun onProviderEnabled(p: String) {}
                        override fun onProviderDisabled(p: String) {}
                    }
                    lm.requestSingleUpdate(provider, listener, Looper.getMainLooper())
                } else {
                    callback(mapOf("success" to false, "error" to "No location provider available"))
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "getLocation error: ${e.message}")
            callback(mapOf("success" to false, "error" to (e.message ?: "Unknown error")))
        }
    }
}

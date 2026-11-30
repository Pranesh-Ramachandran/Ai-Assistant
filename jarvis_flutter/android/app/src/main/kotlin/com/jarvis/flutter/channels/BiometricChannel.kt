package com.jarvis.flutter.channels

import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class BiometricChannel {
    companion object {
        private const val CHANNEL = "com.jarvis.flutter/biometric"

        fun register(messenger: BinaryMessenger, activity: FragmentActivity) {
            val channel = MethodChannel(messenger, CHANNEL)
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "canAuthenticate" -> {
                        try {
                            val biometricManager = BiometricManager.from(activity)
                            val can = biometricManager.canAuthenticate(
                                BiometricManager.Authenticators.BIOMETRIC_STRONG or
                                BiometricManager.Authenticators.DEVICE_CREDENTIAL
                            )
                            result.success(can == BiometricManager.BIOMETRIC_SUCCESS)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "authenticate" -> {
                        val title = call.argument<String>("title") ?: "JARVIS Security Authentication"
                        val subtitle = call.argument<String>("subtitle") ?: "Confirm biometric to authorize action"
                        val description = call.argument<String>("description") ?: "Scan your fingerprint or face"

                        val executor = ContextCompat.getMainExecutor(activity)
                        var handled = false

                        val callback = object : BiometricPrompt.AuthenticationCallback() {
                            override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                                super.onAuthenticationSucceeded(authResult)
                                if (!handled) {
                                    handled = true
                                    result.success(true)
                                }
                            }

                            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                                super.onAuthenticationError(errorCode, errString)
                                if (!handled) {
                                    handled = true
                                    result.success(false)
                                }
                            }

                            override fun onAuthenticationFailed() {
                                super.onAuthenticationFailed()
                                // System handles retry UI
                            }
                        }

                        val prompt = BiometricPrompt(activity, executor, callback)

                        val promptInfo = BiometricPrompt.PromptInfo.Builder()
                            .setTitle(title)
                            .setSubtitle(subtitle)
                            .setDescription(description)
                            .setAllowedAuthenticators(
                                BiometricManager.Authenticators.BIOMETRIC_STRONG or
                                BiometricManager.Authenticators.DEVICE_CREDENTIAL
                            )
                            .build()

                        try {
                            prompt.authenticate(promptInfo)
                        } catch (e: Exception) {
                            result.error("BIOMETRIC_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }
}

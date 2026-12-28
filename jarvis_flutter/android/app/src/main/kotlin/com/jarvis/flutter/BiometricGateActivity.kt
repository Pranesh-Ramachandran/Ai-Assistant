package com.jarvis.flutter

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.biometric.BiometricManager.Authenticators
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity

/** Invisible screen that only shows the fingerprint prompt. */
class BiometricGateActivity : FragmentActivity() {
    companion object {
        private var callback: ((Boolean) -> Unit)? = null
        fun request(c: Context, onResult: (Boolean) -> Unit) {
            callback = onResult
            c.startActivity(Intent(c, BiometricGateActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val prompt = BiometricPrompt(
            this,
            ContextCompat.getMainExecutor(this),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) = done(true)
                override fun onAuthenticationError(code: Int, msg: CharSequence) = done(false)
            }
        )
        prompt.authenticate(
            BiometricPrompt.PromptInfo.Builder()
                .setTitle("Confirm it's you")
                .setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG)
                .setNegativeButtonText("Cancel")
                .build()
        )
    }

    private fun done(ok: Boolean) {
        val cb = callback
        callback = null
        finish()
        cb?.invoke(ok)
    }
}

package com.uncastle.signin

import android.util.Log
import androidx.credentials.ClearCredentialStateRequest
import androidx.credentials.CredentialManager
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot

/**
 * Android's own "Sign in with Google" sheet for Uncastle.
 *
 * signIn(webClientId, nonce) answers once with sign_in_finished(ok, value):
 * value is the Google ID token, or "cancelled", "no_account" or "error".
 * The token is only handed to the game, which sends it to the accounts
 * service; it is never logged or stored here.
 */
class UncastleSignIn(godot: Godot) : GodotPlugin(godot) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    override fun getPluginName() = "UncastleSignIn"

    override fun getPluginSignals() = setOf(
        SignalInfo("sign_in_finished", Boolean::class.javaObjectType, String::class.java)
    )

    @UsedByGodot
    fun signIn(webClientId: String, nonce: String) {
        val act = activity
        if (act == null || webClientId.isEmpty()) {
            finish(false, "error")
            return
        }
        scope.launch {
            try {
                val option = GetSignInWithGoogleOption.Builder(webClientId)
                    .setNonce(nonce)
                    .build()
                val request = GetCredentialRequest.Builder()
                    .addCredentialOption(option)
                    .build()
                val credential = CredentialManager.create(act).getCredential(act, request).credential
                if (credential is CustomCredential &&
                    credential.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL
                ) {
                    finish(true, GoogleIdTokenCredential.createFrom(credential.data).idToken)
                } else {
                    finish(false, "error")
                }
            } catch (e: GetCredentialCancellationException) {
                finish(false, "cancelled")
            } catch (e: NoCredentialException) {
                finish(false, "no_account")
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Google sign-in failed: ${e.javaClass.simpleName}")
                finish(false, "error")
            }
        }
    }

    /** Forgets the account picked in the sheet, so the next sign-in asks again. */
    @UsedByGodot
    fun signOut() {
        val act = activity ?: return
        scope.launch {
            try {
                CredentialManager.create(act).clearCredentialState(ClearCredentialStateRequest())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Clearing the sign-in choice failed: ${e.javaClass.simpleName}")
            }
        }
    }

    override fun onMainDestroy() {
        scope.cancel()
        super.onMainDestroy()
    }

    private fun finish(ok: Boolean, value: String) {
        runOnRenderThread { emitSignal("sign_in_finished", ok, value) }
    }

    private companion object {
        const val TAG = "UncastleSignIn"
    }
}

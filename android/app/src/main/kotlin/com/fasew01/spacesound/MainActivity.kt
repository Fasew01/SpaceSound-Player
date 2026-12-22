package com.fasew01.spacesound

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var transitionWakeLock: PowerManager.WakeLock? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Android 13+ hides the media notification unless the runtime
        // POST_NOTIFICATIONS permission is granted. Ask once on launch so the
        // player controls are visible in the shade and on the lock screen.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7301)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Short partial wake lock for automatic track transitions. Doze can
        // suspend the Dart isolate between the end of one stream and the
        // start of the next; this keeps URL resolution and MediaItem update
        // awake without keeping the screen on.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "spacesound/transition_wake_lock",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "acquire" -> {
                    acquireTransitionWakeLock()
                    result.success(null)
                }
                "release" -> {
                    releaseTransitionWakeLock()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun acquireTransitionWakeLock() {
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        val lock = transitionWakeLock ?: power.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "SpaceSound:trackTransition",
        ).also {
            it.setReferenceCounted(false)
            transitionWakeLock = it
        }
        // Safety timeout: a crash must not leave the CPU awake forever.
        lock.acquire(30_000L)
    }

    private fun releaseTransitionWakeLock() {
        val lock = transitionWakeLock ?: return
        if (lock.isHeld) lock.release()
    }

    override fun onDestroy() {
        releaseTransitionWakeLock()
        transitionWakeLock = null
        super.onDestroy()
    }
}

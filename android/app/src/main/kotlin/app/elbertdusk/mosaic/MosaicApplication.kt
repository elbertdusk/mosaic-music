package app.elbertdusk.mosaic

import android.app.Application
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import org.json.JSONObject

class MosaicApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // A notification may start the process before a Flutter engine exists.
        // Public templates lack this asset. Native resource builds take priority.
        runCatching {
            if (FirebaseApp.getApps(this).any { it.name == FirebaseApp.DEFAULT_APP_NAME }) return
            val settings = assets.open("flutter_assets/mosaic.firebase.json")
                .bufferedReader().use { JSONObject(it.readText()) }
            require(settings.getString("projectId") == "subtle-sublime-519102-r7")
            val sender = settings.getString("messagingSenderId")
            val appId = settings.getString("appId")
            require(appId.startsWith("1:$sender:android:"))
            val options = FirebaseOptions.Builder()
                .setApiKey(settings.getString("apiKey"))
                .setApplicationId(appId)
                .setGcmSenderId(sender)
                .setProjectId(settings.getString("projectId"))
                .build()
            FirebaseApp.initializeApp(this, options)
        }
    }
}

package br.mitha.mitha

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        criarCanalDeAlertas()
    }

    // Canal "alertas" com importância alta: a notificação aparece no topo da tela
    // (heads-up) e na barra de status. O servidor envia os pushes para este canal.
    private fun criarCanalDeAlertas() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val canal = NotificationChannel("alertas", "Alertas da irrigação", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "ESP32 sem sinal, irrigação sem efeito, leitura estranha e outros avisos do MITHA"
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(canal)
    }
}

package com.hagio.hagio_audio_player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity

// audio_service 는 FlutterActivity 대신 AudioServiceActivity 를 상속해야
// 백그라운드 재생 중에도 Flutter 엔진이 유지되고 알림창 컨트롤이 동작합니다.
class MainActivity : AudioServiceActivity() {

    companion object {
        // lib/main.dart 의 androidNotificationChannelId 와 반드시 같아야 함
        const val PLAYBACK_CHANNEL_ID = "com.hagio.hagio_audio_player.channel.playback"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        createPlaybackChannel()
        super.onCreate(savedInstanceState)
    }

    /**
     * audio_service 는 재생 알림 채널을 '중요도 낮음(무음 알림)'으로 만든다.
     * 무음 알림은 기본 설정에서 잠금화면에 숨겨지므로, Now Bar 를 끈 상태에서는
     * 잠금화면 가운데에 재생 컨트롤이 나오지 않는다.
     * → audio_service 보다 먼저 같은 id 의 채널을 '중요도 기본 + 소리/진동 없음'으로 만들어 둔다.
     *   (같은 id 의 채널이 이미 있으면 audio_service 는 새로 만들지 않고 이 채널을 쓴다)
     */
    private fun createPlaybackChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(PLAYBACK_CHANNEL_ID) != null) return

        val channel = NotificationChannel(
            PLAYBACK_CHANNEL_ID,
            "hagio 재생 컨트롤",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "잠금화면과 알림창의 재생/일시정지, 이전/다음 곡 컨트롤"
            setSound(null, null)          // 알림음 없음
            enableVibration(false)        // 진동 없음
            enableLights(false)
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
    }
}

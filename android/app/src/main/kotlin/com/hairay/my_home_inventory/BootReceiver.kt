package com.hairay.my_home_inventory

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant

/**
 * 開機完成後重建每日提醒排程（PRD v1.3「每日彙整到期推播＋重開機排程恢復」）。
 *
 * Android 的 AlarmManager 排程不跨裝置重開機保留。本接收器在收到
 * BOOT_COMPLETED 時建立一個不帶 UI 的背景 FlutterEngine，執行 Dart
 * entrypoint `bootReschedulerMain`（以 library URI 精確指定其所屬
 * library，見 `lib/features/reminders/data/boot_rescheduler.dart`），
 * 由 Dart 讀取提醒設定與庫存資料後重新排定每日通知。重排完成後
 * Dart 透過 [kBootReschedulerChannel] 呼叫 `endExecution`，本接收器
 * 才銷毀引擎並結束 `goAsync()` 的 broadcast 生命週期。
 *
 * 執行順序與回收保障：
 *
 * * MethodChannel handler 必須在 `executeDartEntrypoint` **之前**註冊：
 *   Dart 側完成重排（或失敗上報）後會立即呼叫 `endExecution`，若引擎
 *   已啟動而 handler 尚未註冊，該訊息會以 MissingPluginException 落空，
 *   引擎與 broadcast 生命週期將只能靠逾時回收。
 * * 另附 [kWatchdogTimeoutMs] 看門狗：`goAsync()` 的系統逾時約 10 秒，
 *   看門狗以 8 秒觸發（預留約 2 秒餘裕），在 Dart 崩潰或卡死、無法
 *   呼叫 `endExecution` 時主動銷毀引擎並結束 broadcast，避免裝置開機
 *   流程被掛住；正常結束路徑會先取消看門狗。
 *
 * 注意：
 * * flutter_boot_receiver 套件（1.3.0）使用了 Flutter v1 embedding 的
 *   已移除 API（ShimPluginRegistry／PluginRegistrantCallback／
 *   FlutterNativeView），與 Flutter 3.50.4 不相容、無法編譯，故自行實作。
 * * 背景引擎不會經 FlutterActivity 自動註冊外掛，必須手動呼叫
 *   [GeneratedPluginRegistrant.registerWith]，否則 Dart 側的
 *   shared_preferences／path_provider／通知外掛等 platform channel
 *   全部失效（MissingPluginException）。
 * * iOS 的日曆式重複通知由系統持久保存，不需開機接收器。
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) {
            return
        }
        // goAsync()：建立引擎與執行 Dart 超出 onReceive 的同步時間上限，
        // 取得約 10 秒的執行寬限；Dart 完成重排（或失敗上報）後呼叫
        // endExecution 才 finish()；若 Dart 側未回報，由下方 8 秒看門狗
        // 兜底（先於系統 10 秒逾時，避免系統層級的 broadcast 逾時警告）。
        val pendingResult = goAsync()
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(context)
        loader.ensureInitializationComplete(context, null)
        // 先建引擎（尚未執行 Dart）→ 註冊回呼與看門狗 → 手動註冊外掛 →
        // 最後才啟動 entrypoint：確保 Dart 發出的任何 platform channel
        // 訊息（含完成回報 endExecution）都有已註冊的 handler。
        val engine: FlutterEngine = FlutterEngine(context)
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, kBootReschedulerChannel)
        // engine 已建、尚未執行 Dart。finished 保證收尾路徑只執行一次
        // （重複 finish() 的 PendingResult 會拋出 IllegalStateException）；
        // 看門狗（watchdog）與 Dart 端 endExecution 共用同一組收尾步驟。
        var finished = false
        val mainHandler = Handler(Looper.getMainLooper())
        val watchdog = Runnable {
            // 看門狗兜底：Dart 崩潰或卡死、未呼叫 endExecution 時，主動
            // 銷毀引擎並結束 broadcast。
            if (finished) {
                return@Runnable
            }
            finished = true
            channel.setMethodCallHandler(null)
            engine.destroy()
            pendingResult.finish()
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                kBootReschedulerFinishMethod -> {
                    result.success(null)
                    if (finished) {
                        return@setMethodCallHandler
                    }
                    finished = true
                    // 正常結束路徑：先取消看門狗再收尾。
                    mainHandler.removeCallbacks(watchdog)
                    channel.setMethodCallHandler(null)
                    engine.destroy()
                    pendingResult.finish()
                }
                else -> result.notImplemented()
            }
        }
        mainHandler.postDelayed(watchdog, kWatchdogTimeoutMs)
        GeneratedPluginRegistrant.registerWith(engine)
        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(
                loader.findAppBundlePath(),
                kBootReschedulerLibrary,
                kBootReschedulerEntrypoint,
            ),
        )
    }

    companion object {
        /** Dart entrypoint 函式名（與 boot_rescheduler.dart 對應）。 */
        const val kBootReschedulerEntrypoint = "bootReschedulerMain"

        /** entrypoint 所屬 library 的 package URI（3 參數 DartEntrypoint 精確解析）。 */
        const val kBootReschedulerLibrary =
            "package:my_home_inventory/features/reminders/data/boot_rescheduler.dart"

        /** Dart → Android 回報「重排完成、可銷毀引擎」的 method channel。 */
        const val kBootReschedulerChannel = "my_home_inventory/boot_rescheduler"

        /** [kBootReschedulerChannel] 上「結束執行」的方法名。 */
        const val kBootReschedulerFinishMethod = "endExecution"

        /** 看門狗逾時（毫秒）：`goAsync()` 系統逾時約 10 秒，8 秒觸發預留餘裕。 */
        const val kWatchdogTimeoutMs = 8_000L
    }
}

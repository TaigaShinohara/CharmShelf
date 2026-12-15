# ここには、依存やFlutter SDKが持たない規則だけを置く。
# io.flutter.**は一括でkeepしない。embeddingはJNIから呼ぶ箇所を@Keepで指定し、プラグインは
# GeneratedPluginRegistrantからの参照とFlutter SDKのflutter_proguard_rules.proで残る。
# 各規則が実在するクラスに当たることと、名前で参照するクラスの残存は、
# CIがscripts/maintenance/check_r8_output.pyで確かめる。

# Audio (just_audio / audio_service)
-keep class com.ryanheise.just_audio.** { *; }
-keep class com.ryanheise.audioservice.** { *; }

# Secure Storage & Encryption
-keep class com.it_nomads.fluttersecurestorage.** { *; }

# Local Notifications
-keep class com.dexterous.flutterlocalnotifications.** { *; }

# Google Play Core & In-App Review
-keep class com.google.android.play.core.** { *; }
-dontwarn com.google.android.play.core.**

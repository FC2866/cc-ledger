# ============================================================ R8 / ProGuard 保留规则
#
# 这个项目是纯 Dart 逻辑，理论上 Java 侧没有业务代码 —— 但插件层不是。
# R8 在 release 下会做三件危险的事：删掉「没人直接调用」的类、改名字、
# 把反射用的字符串和成员名对不上。下面每一段都对应一个真实会炸的场景。
#
# 验证方式：flutter build apk --release 之后装到真机跑一遍
# 「新建账户 → 记一笔 → 导出备份 → 恢复备份」，任何一步崩就是规则漏了。

# ------------------------------------------------------------ 通用：保留行号
# 崩溃栈没有行号等于没有栈。这条不省。
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# 注解与泛型签名：sqflite / webdav_client 的反射入口依赖它们。
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod

# ------------------------------------------------------------ sqflite / SQLite
# sqflite 通过 MethodChannel 回调到 Java 侧，方法名是字符串。
-keep class com.tekartik.sqflite.** { *; }
-keep interface com.tekartik.sqflite.** { *; }
-dontwarn com.tekartik.sqflite.**

# Android 平台自带的 SQLite API 入口。
-keep class android.database.** { *; }
-keep class android.database.sqlite.** { *; }

# ------------------------------------------------------------ Flutter 引擎
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.embedding.** { *; }
-dontwarn io.flutter.embedding.**

# 插件注册表：GeneratedPluginRegistrant 是运行时按类名找的。
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }

# ------------------------------------------------------------ 安全存储
# flutter_secure_storage 走 Keystore，类名被改会导致密钥读不出来 ——
# 表现是「用户升级后所有云端凭据消失」，且没有任何报错。
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class androidx.security.crypto.** { *; }
-dontwarn androidx.security.crypto.**

# ------------------------------------------------------------ 密码学
# pointycastle 的算法实现是按注册表名查找的，encrypt 包再包一层。
# 这两个包任何一处被裁剪，备份文件就再也解不开 —— 用户的数据是真的丢。
-keep class org.pointycastle.** { *; }
-keep class com.pointycastle.** { *; }
-dontwarn org.pointycastle.**
-dontwarn com.pointycastle.**

# Bouncy Castle（pointycastle 的 Java 侧同源实现，部分路径会引用）
-keep class org.bouncycastle.** { *; }
-dontwarn org.bouncycastle.**

# JDK 加密扩展：AES / PBKDF2 / HMAC 的 provider 是反射加载的。
-keep class javax.crypto.** { *; }
-keep class java.security.** { *; }
-dontwarn javax.crypto.**

# ------------------------------------------------------------ WebDAV
# webdav_client 解析 XML 时按字段名反射赋值。
-keep class com.kacperduras.** { *; }
-keep class io.github.** { *; }
-dontwarn okhttp3.**
-dontwarn okio.**

# ------------------------------------------------------------ 本项目
# 本 App 的业务代码全在 Dart，AOT 编译后是快照，R8 碰不到。
# 但包名本身要留着：崩溃上报、应用市场校验都会读它。
-keep class com.jisuzhang.ledger.** { *; }

# ------------------------------------------------------------ 全局兜底
# 枚举的 values() / valueOf() 被 R8 改写后，Dart 侧按名字反查会拿到 null。
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# Parcelable / Serializable：跨进程传递的对象。
-keepclassmembers class * implements android.os.Parcelable {
    public static final android.os.Parcelable$Creator *;
}
-keepclassmembers class * implements java.io.Serializable {
    static final long serialVersionUID;
    private static final java.io.ObjectStreamField[] serialPersistentFields;
    !static !transient <fields>;
    private void writeObject(java.io.ObjectOutputStream);
    private void readObject(java.io.ObjectInputStream);
    java.lang.Object writeReplace();
    java.lang.Object readResolve();
}

# 原生方法不能改名，JNI 是按名字绑定的。
-keepclasseswithmembernames class * {
    native <methods>;
}

# 反射用到的 setter/getter 别动。
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

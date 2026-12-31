[← Snag](../README.md)

# Android

## Installation

Minimum supported Android: **API 24 (Android 7.0)**.

```groovy
// Use debugImplementation to automatically exclude Snag from release builds
debugImplementation 'io.github.thanhcuong1990:snag:2.9.0'
```

> [!TIP]
> Using `debugImplementation` is the recommended way to ensure Snag is not included in your production APK.

For detailed instructions on how to publish this package yourself, see [android/publishing.md](../android/publishing.md).

## Usage

Snag is **zero-config** on Android. Just add the dependency and it will automatically:

1. Initialize itself on app startup.
2. Intercept and debug **OkHttp** requests (including those from **React Native**).
3. Capture **Logcat** logs.

> [!IMPORTANT]
> Snag only initializes itself if it detects that the app is debuggable or running in an emulator.

> [!NOTE]
> On Android 17+, apps need local network access to reach the viewer. Snag declares
> `ACCESS_LOCAL_NETWORK` and asks for it once when the first activity resumes; it connects within a
> few seconds of the user allowing it.

## Custom OkHttp Client

If you use a custom `OkHttpClient` (or want to use it with Retrofit/Apollo), you can manually add the Snag interceptor:

```kotlin
val builder = OkHttpClient.Builder()
Snag.addInterceptor(builder) // Safe to call multiple times
```

Use this instead of `builder.addInterceptor(SnagInterceptor.getInstance())`, so Snag can also show which function of your app sent each request and [where its time went](features.md#request-timing). If you set your own `eventListener` or `eventListenerFactory`, set it before this call. With OkHttp 5.0 to 5.2 and a listener of your own there is no timing: use OkHttp 5.3 or later.

## Enable/Configure via Manifest (e.g. for Staging)

By default, Snag only runs in debug builds or simulators, and security is enabled. To force-enable it or disable transport security, add this to your `AndroidManifest.xml`:

```xml
<!-- Force enable Snag -->
<meta-data
    android:name="com.snag.ENABLED"
    android:value="true" />

<!-- Disable Smart Security -->
<meta-data
    android:name="com.snag.SECURITY_ENABLED"
    android:value="false" />
```

Snag for Mac can answer this app's requests with mock responses, and slow, fail or replay them. To refuse all of it:

```xml
<meta-data
    android:name="com.snag.MOCKS_ENABLED"
    android:value="false" />
```

While you record a Flow Story, Snag for Mac asks the app for pictures of its own windows. To refuse:

```xml
<meta-data
    android:name="com.snag.SCREENSHOTS_ENABLED"
    android:value="false" />
```

## Manual Initialization (Optional)

If you want to customize other configuration options:

```kotlin
import com.snag.Snag
import com.snag.core.SnagConfiguration

val config = SnagConfiguration(
    projectName = "Custom Project Name",
    enableLogs = true,
    isSecurityEnabled = true
)
Snag.start(context, config)
```

## Logging

Snag automatically captures `Logcat` output and displays it in the desktop viewer.

- **Automatic Capture**: Intercepts standard Android logs (`Log.v`, `Log.d`, etc.).
- **Manual Logging**: Send custom logs using `Snag.log("message")`.

To disable automatic log capture:

```kotlin
// In your initialization logic
val config = SnagConfiguration.getDefault(context).copy(enableLogs = false)
Snag.start(context, config)
```

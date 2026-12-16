@tool
extends EditorExportPlugin
## Packs the UnchessSignIn Android plugin (android_plugin/unchess_signin) into
## Android exports, with the libraries it needs from Maven. Needs the Gradle
## build (export preset: gradle_build/use_gradle_build).

## Latest stable on 2026-12-16; keep in step with android_plugin/unchess_signin/build.gradle.
const DEPENDENCIES := [
	"androidx.credentials:credentials:1.6.0",
	"androidx.credentials:credentials-play-services-auth:1.6.0",
	"com.google.android.libraries.identity.googleid:googleid:1.2.1",
	"org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2",
]


func _get_name() -> String:
	return "UnchessSignIn"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
	return PackedStringArray(["unchess_signin/bin/unchess_signin-release.aar"])


func _get_android_dependencies(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
	return PackedStringArray(DEPENDENCIES)

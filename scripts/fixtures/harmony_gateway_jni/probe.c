// SPDX-License-Identifier: GPL-3.0-only
#include <jni.h>

JNIEXPORT jstring JNICALL Java_com_github_catvod_spider_HarmonyProbe_abi(JNIEnv *env, jclass type) {
    (void)type;
#if defined(__aarch64__)
    return (*env)->NewStringUTF(env, "arm64-v8a");
#elif defined(__arm__)
    return (*env)->NewStringUTF(env, "armeabi-v7a");
#else
#error Unsupported Android test ABI
#endif
}

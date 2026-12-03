// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
#include <jni.h>
#include <stdio.h>

#if defined(__aarch64__)
#define FIXTURE_ABI "arm64-v8a"
#elif defined(__arm__)
#define FIXTURE_ABI "armeabi-v7a"
#elif defined(__x86_64__)
#define FIXTURE_ABI "x86_64"
#else
#error Unsupported fixture architecture
#endif

JNIEXPORT jstring JNICALL
Java_com_github_catvod_spider_MarcoJniFixture_clipPath(JNIEnv *env, jclass type, jint episode, jboolean alternate) {
    (void)type;
    if (episode < 1 || episode > 5) return NULL;
    char path[96];
    snprintf(path, sizeof(path), "episode-%d.mp4?abi=%s&line=%c", (int)episode, FIXTURE_ABI, alternate ? 'B' : 'A');
    return (*env)->NewStringUTF(env, path);
}

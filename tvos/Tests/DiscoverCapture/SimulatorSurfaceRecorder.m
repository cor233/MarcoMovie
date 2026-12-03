// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Host-side Xcode simulator test utility. Read the native display through the
// CoreSimulator service, then encode only captured frames at their acquisition times.
// The display-port selectors follow FBSimulatorControl's FBFramebuffer implementation.

#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <math.h>
#import <objc/message.h>
#import <signal.h>
#import <string.h>
#import <time.h>
#import <unistd.h>

static volatile sig_atomic_t recording = 1;
static void stop(int sig) {
    (void)sig;
    recording = 0;
}
static double monotonicSeconds(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

static id objectProperty(id object, NSString *name) {
    @try {
        SEL key = NSSelectorFromString(name);
        if ([object respondsToSelector:key])
            return ((id (*)(id, SEL))objc_msgSend)(object, key);
    } @catch (NSException *exception) {
        fprintf(stderr, "%s: %s\n", name.UTF8String, exception.reason.UTF8String);
    }
    return nil;
}

static id simulatorWithUDID(id context, NSString *udid) {
    NSError *error = nil;
    id set = ((id (*)(id, SEL, NSError **))objc_msgSend)(
        context, NSSelectorFromString(@"defaultDeviceSetWithError:"), &error);
    for (id device in objectProperty(set, @"availableDevices")) {
        NSString *identifier = [objectProperty(device, @"UDID") UUIDString];
        if (identifier && [identifier caseInsensitiveCompare:udid] == NSOrderedSame)
            return device;
    }
    NSLog(@"No simulator with UDID %@ (%@)", udid, error);
    return nil;
}

static IOSurfaceRef currentSurface(id descriptor) {
    id s = objectProperty(descriptor, @"framebufferSurface")
               ?: objectProperty(descriptor, @"ioSurface");
    if (s == nil || CFGetTypeID((__bridge CFTypeRef)s) != IOSurfaceGetTypeID())
        return NULL;
    return (IOSurfaceRef)CFBridgingRetain(s);
}

static id portWithSurface(id device, size_t wantWidth, size_t wantHeight) {
    for (id port in objectProperty(objectProperty(device, @"io"), @"ioPorts")) {
        id descriptor = objectProperty(port, @"descriptor");
        IOSurfaceRef s = currentSurface(descriptor);
        if (!s)
            continue;
        size_t width = IOSurfaceGetWidth(s), height = IOSurfaceGetHeight(s);
        OSType fmt = IOSurfaceGetPixelFormat(s);
        NSLog(@"IOSurface on %@: %zux%zu format 0x%08x", descriptor, width, height,
              (unsigned int)fmt);
        CFRelease(s);
        // tvOS exposes an external display, which often has displayClass != 0.
        if (width == wantWidth && height == wantHeight && fmt == kCVPixelFormatType_32BGRA)
            return descriptor;
    }
    return nil;
}

static BOOL copySurface(IOSurfaceRef s, CVPixelBufferRef dest, size_t w, size_t h) {
    if (!s || IOSurfaceGetWidth(s) != w || IOSurfaceGetHeight(s) != h ||
        IOSurfaceGetPixelFormat(s) != kCVPixelFormatType_32BGRA ||
        IOSurfaceGetBytesPerRow(s) < w * 4 ||
        IOSurfaceGetAllocSize(s) < IOSurfaceGetBytesPerRow(s) * h)
        return NO;
    if (IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess)
        return NO;
    if (CVPixelBufferLockBaseAddress(dest, 0) != kCVReturnSuccess) {
        IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
        return NO;
    }
    const uint8_t *src = IOSurfaceGetBaseAddress(s);
    uint8_t *dst = CVPixelBufferGetBaseAddress(dest);
    size_t a = IOSurfaceGetBytesPerRow(s), b = CVPixelBufferGetBytesPerRow(dest);
    BOOL ok = src && dst && b >= w * 4;
    if (ok) {
        if (a == b && a == w * 4)
            memcpy(dst, src, w * 4 * h);
        else
            for (size_t y = 0; y < h; y++)
                memcpy(dst + y * b, src + y * a, w * 4);
    }
    CVPixelBufferUnlockBaseAddress(dest, 0);
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
    return ok;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 6) {
            fprintf(stderr, "usage: simulator-capture UDID output.mp4 width height fps\n");
            return 2;
        }
        size_t w = strtoul(argv[3], NULL, 10), h = strtoul(argv[4], NULL, 10);
        int fps = atoi(argv[5]);
        if (!w || !h || fps < 1 || fps > 60)
            return 2;
        NSString *dev = NSProcessInfo.processInfo.environment[@"DEVELOPER_DIR"];
        if (!dev.length) {
            NSLog(@"Set DEVELOPER_DIR to the runner's Xcode Contents/Developer path.");
            return 2;
        }
        NSArray *frameworks = @[
            @"/Library/Developer/PrivateFrameworks/CoreSimulator.framework",
            [dev stringByAppendingPathComponent:
                     @"Library/PrivateFrameworks/CoreSimulator.framework"],
            [dev stringByAppendingPathComponent:
                     @"Library/PrivateFrameworks/SimulatorKit.framework"]
        ];
        for (NSString *path in frameworks)
            if ([[NSFileManager defaultManager] fileExistsAtPath:path])
                [[NSBundle bundleWithPath:path] load];
        Class c = NSClassFromString(@"SimServiceContext");
        SEL selector = NSSelectorFromString(@"sharedServiceContextForDeveloperDir:error:");
        if (!c || ![c respondsToSelector:selector]) {
            NSLog(@"No matching CoreSimulator service API");
            return 3;
        }
        NSError *err = nil;
        id context =
            ((id (*)(id, SEL, NSString *, NSError **))objc_msgSend)(c, selector, dev, &err);
        if (!context) {
            NSLog(@"Cannot open CoreSimulator service: %@", err);
            return 3;
        }
        id device = simulatorWithUDID(context, @(argv[1]));
        if (!device)
            return 3;
        id descriptor = portWithSurface(device, w, h);
        if (!descriptor) {
            NSLog(@"No native BGRA display of requested size");
            return 4;
        }
        NSString *path = @(argv[2]);
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
            NSLog(@"Refusing to overwrite %@", path);
            return 2;
        }
        AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:path]
                                                         fileType:AVFileTypeMPEG4
                                                            error:&err];
        if (!writer) {
            NSLog(@"Cannot create writer: %@", err);
            return 5;
        }
        NSDictionary *settings = @{
            AVVideoCodecKey : AVVideoCodecTypeH264,
            AVVideoWidthKey : @(w),
            AVVideoHeightKey : @(h),
            AVVideoCompressionPropertiesKey : @{
                AVVideoAverageBitRateKey : @(w * h * 5),
                AVVideoExpectedSourceFrameRateKey : @(fps),
                AVVideoMaxKeyFrameIntervalKey : @(fps),
                AVVideoAllowFrameReorderingKey : @NO
            }
        };
        AVAssetWriterInput *input =
            [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                               outputSettings:settings];
        input.expectsMediaDataInRealTime = YES;
        AVAssetWriterInputPixelBufferAdaptor *pixels = [AVAssetWriterInputPixelBufferAdaptor
            assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
                                       sourcePixelBufferAttributes:@{
                                           (id)kCVPixelBufferPixelFormatTypeKey :
                                               @(kCVPixelFormatType_32BGRA),
                                           (id)kCVPixelBufferWidthKey : @(w),
                                           (id)kCVPixelBufferHeightKey : @(h),
                                           (id)kCVPixelBufferIOSurfacePropertiesKey : @{}
                                       }];
        if (![writer canAddInput:input])
            return 5;
        [writer addInput:input];
        if (![writer startWriting]) {
            NSLog(@"%@", writer.error);
            return 5;
        }
        [writer startSessionAtSourceTime:kCMTimeZero];
        signal(SIGINT, stop);
        signal(SIGTERM, stop);
        double start = monotonicSeconds(), next = start;
        NSMutableArray<NSNumber *> *times = [NSMutableArray array];
        unsigned skipped = 0;
        while (recording && monotonicSeconds() - start < 180)
            @autoreleasepool {
                double wait = next - monotonicSeconds();
                if (wait > 0)
                    usleep((useconds_t)(wait * 1e6));
                double t = monotonicSeconds();
                next = fmax(next + 1.0 / fps, t);
                if (!input.readyForMoreMediaData) {
                    if (writer.status == AVAssetWriterStatusFailed)
                        break;
                    skipped++;
                    continue;
                }
                // Re-fetch the current IOSurface so display buffer rotation cannot pin a stale
                // frame.
                IOSurfaceRef s = currentSurface(descriptor);
                if (!s) {
                    skipped++;
                    continue;
                }
                CVPixelBufferRef p = NULL;
                BOOL ok = pixels.pixelBufferPool &&
                          CVPixelBufferPoolCreatePixelBuffer(NULL, pixels.pixelBufferPool, &p) ==
                              kCVReturnSuccess;
                if (ok)
                    ok = copySurface(s, p, w, h);
                CFRelease(s);
                if (ok)
                    ok = [pixels appendPixelBuffer:p
                              withPresentationTime:CMTimeMakeWithSeconds(t - start, 60000)];
                if (p)
                    CVPixelBufferRelease(p);
                if (ok) {
                    [times addObject:@(t - start)];
                    if (times.count == 1) {
                        fprintf(stderr, "FIRST_FRAME %.6f\n", t - start);
                        fflush(stderr);
                    }
                } else {
                    skipped++;
                    if (writer.status == AVAssetWriterStatusFailed)
                        break;
                }
            }
        [input markAsFinished];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [writer finishWritingWithCompletionHandler:^{
          dispatch_semaphore_signal(done);
        }];
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_SEC)) !=
                0 ||
            writer.status != AVAssetWriterStatusCompleted || times.count < 2) {
            NSLog(@"Incomplete recording %@", writer.error);
            return 6;
        }
        NSDictionary *proof = @{
            @"width" : @(w),
            @"height" : @(h),
            @"fpsRequested" : @(fps),
            @"skipped" : @(skipped),
            @"startMonotonicSeconds" : @(start),
            @"acquisitionSeconds" : times,
            @"method" : @"CoreSimulator IOSurface BGRA framebuffer + AVAssetWriter"
        };
        NSData *metadata = [NSJSONSerialization dataWithJSONObject:proof options:0 error:&err];
        if (!metadata || ![metadata writeToFile:[path stringByAppendingString:@".json"]
                                        options:NSDataWritingAtomic
                                          error:&err]) {
            NSLog(@"Cannot write capture timing metadata: %@", err);
            return 6;
        }
        return 0;
    }
}

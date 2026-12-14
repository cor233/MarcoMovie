// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Crash-Proof Objective-C Runtime Bridge for iOS 27.1+ iPhone Duo Foldable APIs

#import "MMFoldableDisplayBridge.h"
#import <TargetConditionals.h>
#import <math.h>
#import <string.h>

@implementation MMFoldableReservedRegionInfo

- (instancetype)initWithKindCode:(MMFoldableReservedRegionKindCode)kindCode
                           frame:(CGRect)frame
                          active:(BOOL)active
                  identifierText:(nullable NSString *)identifierText {
    self = [super init];
    if (self) {
        _kindCode = kindCode;
        _frame = frame;
        _active = active;
        _identifierText = [identifierText copy];
    }
    return self;
}

@end

#if TARGET_OS_IOS

#import <UIKit/UIKit.h>

@protocol MMRuntimeUIHingeInteraction <NSObject>
- (nullable instancetype)initWithUpdateHandler:(void (^)(id _Nullable interaction, id _Nullable update))updateHandler;
@end

@protocol MMRuntimeUIViewReservedRegionKindClass <NSObject>
- (nullable id)divisionRegionKind;
- (nullable id)occlusionRegionKind;
@end

@protocol MMRuntimeUIViewReservedRegions <NSObject>
- (nullable NSArray *)reservedRegionsOfKind:(id)kind;
- (nullable NSArray *)reservedRegionsOfKind:(id)kind options:(NSUInteger)options;
@end

@protocol MMRuntimeUIViewReservedRegion <NSObject>
@property (nonatomic, readonly) CGRect frame;
@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, readonly, nullable) id identifier;
@end

@protocol MMRuntimeVerticalBarEdge <NSObject>
@property (nonatomic, readonly) NSInteger verticalBarEdge;
@end

static BOOL MMIsIntegerEncodingChar(char c) {
    return c == 'q' || c == 'Q' || c == 'l' || c == 'L' || c == 'i' || c == 'I';
}

static BOOL MMIsBoolEncodingChar(char c) {
    return c == 'B' || c == 'c';
}

static BOOL MMIsObjectEncoding(const char * _Nullable encoding) {
    return encoding != NULL && encoding[0] == '@';
}

static BOOL MMIsRectEncoding(const char * _Nullable encoding) {
    return encoding != NULL
        && (strcmp(encoding, @encode(CGRect)) == 0 || strncmp(encoding, "{CGRect=", 8) == 0);
}

static BOOL MMIsValidPositiveFiniteRect(CGRect rect) {
    return isfinite(rect.origin.x)
        && isfinite(rect.origin.y)
        && isfinite(rect.size.width)
        && isfinite(rect.size.height)
        && rect.size.width > 0.0
        && rect.size.height > 0.0;
}

static void MMAppendActiveRegionsForKind(
    UIView *view,
    id _Nullable kindObj,
    MMFoldableReservedRegionKindCode kindCode,
    NSMutableArray<MMFoldableReservedRegionInfo *> *output
) {
    if (!view || !kindObj) {
        return;
    }

    NSArray *rawRegions = nil;
    SEL oneArgSel = NSSelectorFromString(@"reservedRegionsOfKind:");
    SEL twoArgSel = NSSelectorFromString(@"reservedRegionsOfKind:options:");

    if ([view respondsToSelector:oneArgSel]) {
        NSMethodSignature *sig = [view methodSignatureForSelector:oneArgSel];
        if (sig != nil
            && sig.numberOfArguments == 3
            && MMIsObjectEncoding(sig.methodReturnType)
            && MMIsObjectEncoding([sig getArgumentTypeAtIndex:2])) {
            rawRegions = [(id<MMRuntimeUIViewReservedRegions>)view reservedRegionsOfKind:kindObj];
        }
    } else if ([view respondsToSelector:twoArgSel]) {
        NSMethodSignature *sig = [view methodSignatureForSelector:twoArgSel];
        if (sig != nil && sig.numberOfArguments == 4) {
            const char *arg3 = [sig getArgumentTypeAtIndex:3];
            if (MMIsObjectEncoding(sig.methodReturnType)
                && MMIsObjectEncoding([sig getArgumentTypeAtIndex:2])
                && arg3 != NULL
                && MMIsIntegerEncodingChar(arg3[0])) {
                // options = 0 (`UIViewReservedRegionQueryOptionsNone`) returns active regions only.
                rawRegions = [(id<MMRuntimeUIViewReservedRegions>)view reservedRegionsOfKind:kindObj options:0];
            }
        }
    }

    if (![rawRegions isKindOfClass:[NSArray class]] || rawRegions.count == 0) {
        return;
    }

    SEL frameSel = @selector(frame);
    SEL isActiveSel = @selector(isActive);
    SEL identifierSel = @selector(identifier);

    for (id regionObj in rawRegions) {
        if (!regionObj) {
            continue;
        }

        // Verify active status whenever exposed (inactive division folds on flat Duo MUST be ignored).
        BOOL isActive = YES;
        if ([regionObj respondsToSelector:isActiveSel]) {
            NSMethodSignature *activeSig = [regionObj methodSignatureForSelector:isActiveSel];
            if (activeSig != nil
                && activeSig.numberOfArguments == 2
                && activeSig.methodReturnType != NULL
                && MMIsBoolEncodingChar(activeSig.methodReturnType[0])) {
                isActive = [(id<MMRuntimeUIViewReservedRegion>)regionObj isActive];
            }
        }
        if (!isActive) {
            continue;
        }

        if (![regionObj respondsToSelector:frameSel]) {
            continue;
        }
        NSMethodSignature *frameSig = [regionObj methodSignatureForSelector:frameSel];
        if (frameSig == nil
            || frameSig.numberOfArguments != 2
            || !MMIsRectEncoding(frameSig.methodReturnType)) {
            continue;
        }

        CGRect rect = [(id<MMRuntimeUIViewReservedRegion>)regionObj frame];
        if (!MMIsValidPositiveFiniteRect(rect)) {
            continue;
        }

        NSString *identText = nil;
        if ([regionObj respondsToSelector:identifierSel]) {
            NSMethodSignature *identSig = [regionObj methodSignatureForSelector:identifierSel];
            if (identSig != nil
                && identSig.numberOfArguments == 2
                && MMIsObjectEncoding(identSig.methodReturnType)) {
                id identObj = [(id<MMRuntimeUIViewReservedRegion>)regionObj identifier];
                if (identObj != nil) {
                    identText = [identObj description];
                }
            }
        }

        MMFoldableReservedRegionInfo *info = [[MMFoldableReservedRegionInfo alloc]
            initWithKindCode:kindCode
                       frame:rect
                      active:isActive
              identifierText:identText];
        if (info != nil) {
            [output addObject:info];
        }
    }
}

NSArray<MMFoldableReservedRegionInfo *> *MMFoldableQueryActiveReservedRegions(id _Nullable viewObj) {
    @try {
        if (!viewObj || ![viewObj isKindOfClass:[UIView class]]) {
            return @[];
        }
        UIView *view = (UIView *)viewObj;

        Class kindClass = NSClassFromString(@"UIViewReservedRegionKind");
        if (kindClass == Nil) {
            return @[];
        }

        NSMutableArray<MMFoldableReservedRegionInfo *> *results = [NSMutableArray array];

        id<MMRuntimeUIViewReservedRegionKindClass> kindClassObj =
            (id<MMRuntimeUIViewReservedRegionKindClass>)(id)kindClass;

        SEL divSel = NSSelectorFromString(@"divisionRegionKind");
        if ([kindClass respondsToSelector:divSel]) {
            NSMethodSignature *sig = [kindClass methodSignatureForSelector:divSel];
            if (sig != nil && sig.numberOfArguments == 2 && MMIsObjectEncoding(sig.methodReturnType)) {
                id divisionKind = [kindClassObj divisionRegionKind];
                MMAppendActiveRegionsForKind(view, divisionKind, MMFoldableReservedRegionKindCodeDivision, results);
            }
        }

        SEL occSel = NSSelectorFromString(@"occlusionRegionKind");
        if ([kindClass respondsToSelector:occSel]) {
            NSMethodSignature *sig = [kindClass methodSignatureForSelector:occSel];
            if (sig != nil && sig.numberOfArguments == 2 && MMIsObjectEncoding(sig.methodReturnType)) {
                id occlusionKind = [kindClassObj occlusionRegionKind];
                MMAppendActiveRegionsForKind(view, occlusionKind, MMFoldableReservedRegionKindCodeOcclusion, results);
            }
        }

        return [results copy];
    } @catch (NSException *exception) {
        (void)exception;
        return @[];
    }
}

NSInteger MMFoldableQueryVerticalBarEdge(id _Nullable traitCollectionObj, id _Nullable windowSceneObj) {
    @try {
        SEL edgeSel = NSSelectorFromString(@"verticalBarEdge");
        NSArray *targets = @[];
        if (traitCollectionObj != nil && windowSceneObj != nil) {
            targets = @[traitCollectionObj, windowSceneObj];
        } else if (traitCollectionObj != nil) {
            targets = @[traitCollectionObj];
        } else if (windowSceneObj != nil) {
            targets = @[windowSceneObj];
        }

        for (id target in targets) {
            if (![target respondsToSelector:edgeSel]) {
                continue;
            }
            NSMethodSignature *sig = [target methodSignatureForSelector:edgeSel];
            if (sig == nil
                || sig.numberOfArguments != 2
                || sig.methodReturnType == NULL
                || !MMIsIntegerEncodingChar(sig.methodReturnType[0])) {
                continue;
            }
            return [(id<MMRuntimeVerticalBarEdge>)target verticalBarEdge];
        }
        return -1;
    } @catch (NSException *exception) {
        (void)exception;
        return -1;
    }
}

id _Nullable MMFoldableAttachHingeInteraction(id _Nullable viewObj, void (^onChange)(void)) {
    @try {
        if (!viewObj || ![viewObj isKindOfClass:[UIView class]] || onChange == nil) {
            return nil;
        }
        UIView *view = (UIView *)viewObj;

        // Apple iOS 27.1+ `UIHingeInteraction`: `init` and `new` are NS_UNAVAILABLE!
        // Its SOLE valid initializer is `- (instancetype)initWithUpdateHandler:(void (^)(UIHingeInteraction *, UIHingeInteractionUpdate *))updateHandler;`.
        Class interactionClass = NSClassFromString(@"UIHingeInteraction");
        if (interactionClass == Nil) {
            return nil;
        }

        SEL initSel = NSSelectorFromString(@"initWithUpdateHandler:");
        if (![interactionClass instancesRespondToSelector:initSel]) {
            return nil;
        }
        NSMethodSignature *initSig = [interactionClass instanceMethodSignatureForSelector:initSel];
        if (initSig == nil
            || initSig.numberOfArguments != 3
            || !MMIsObjectEncoding(initSig.methodReturnType)
            || !MMIsObjectEncoding([initSig getArgumentTypeAtIndex:2])) {
            return nil;
        }

        void (^copiedCallback)(void) = [onChange copy];
        void (^handlerBlock)(id _Nullable interaction, id _Nullable update) = ^(id _Nullable interaction, id _Nullable update) {
            (void)interaction;
            (void)update;
            if (copiedCallback != nil) {
                copiedCallback();
            }
        };

        // Single chained ARC expression so Clang matches `alloc` (+1) -> `initWithUpdateHandler:` (ns_consumed -> +1)
        // with zero over-release, zero leak, and full arm64/arm64e PAC safety.
        id interaction = [(id<MMRuntimeUIHingeInteraction>)[interactionClass alloc]
            initWithUpdateHandler:handlerBlock];
        if (interaction == nil || ![interaction conformsToProtocol:@protocol(UIInteraction)]) {
            return nil;
        }

        [view addInteraction:(id<UIInteraction>)interaction];
        return interaction;
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

#else

NSArray<MMFoldableReservedRegionInfo *> *MMFoldableQueryActiveReservedRegions(id _Nullable viewObj) {
    (void)viewObj;
    return @[];
}

NSInteger MMFoldableQueryVerticalBarEdge(id _Nullable traitCollectionObj, id _Nullable windowSceneObj) {
    (void)traitCollectionObj;
    (void)windowSceneObj;
    return -1;
}

id _Nullable MMFoldableAttachHingeInteraction(id _Nullable viewObj, void (^onChange)(void)) {
    (void)viewObj;
    (void)onChange;
    return nil;
}

#endif

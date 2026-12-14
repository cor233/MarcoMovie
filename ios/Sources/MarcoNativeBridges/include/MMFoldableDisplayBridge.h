// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Crash-Proof Objective-C Runtime Bridge for iOS 27.1+ iPhone Duo Foldable APIs

#ifndef MM_FOLDABLE_DISPLAY_BRIDGE_H
#define MM_FOLDABLE_DISPLAY_BRIDGE_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MMFoldableReservedRegionKindCode) {
    MMFoldableReservedRegionKindCodeOcclusion = 0,
    MMFoldableReservedRegionKindCodeDivision = 1,
};

@interface MMFoldableReservedRegionInfo : NSObject

@property (nonatomic, readonly) MMFoldableReservedRegionKindCode kindCode;
@property (nonatomic, readonly) CGRect frame;
@property (nonatomic, readonly) BOOL active;
@property (nonatomic, readonly, copy, nullable) NSString *identifierText;

- (instancetype)initWithKindCode:(MMFoldableReservedRegionKindCode)kindCode
                           frame:(CGRect)frame
                          active:(BOOL)active
                  identifierText:(nullable NSString *)identifierText NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@end

/// Safely queries active iOS 27.1+ `UIView.reservedRegionsOfKind:` (`divisionRegionKind` & `occlusionRegionKind`)
/// using Clang ARC `@protocol` dispatch + `NSMethodSignature` validation inside Objective-C `@try/@catch`.
/// Returns an empty array on iOS 14-26 or any unsupported OS, and never throws or crashes.
FOUNDATION_EXPORT NSArray<MMFoldableReservedRegionInfo *> *MMFoldableQueryActiveReservedRegions(
    id _Nullable viewObj
);

/// Safely queries iOS 27.1+ `UITraitCollection.verticalBarEdge` (or `UIWindowScene` fallback) inside `@try/@catch`.
/// Returns: -1 = unavailable, 0 = UIVerticalBarEdgeUnspecified, 1 = UIVerticalBarEdgeLeading, 2 = UIVerticalBarEdgeTrailing.
FOUNDATION_EXPORT NSInteger MMFoldableQueryVerticalBarEdge(
    id _Nullable traitCollectionObj,
    id _Nullable windowSceneObj
);

/// Safely instantiates iOS 27.1+ `UIHingeInteraction` strictly via its sole valid initializer `initWithUpdateHandler:`
/// (never calling unavailable `init` or `new`!), attaches it via `addInteraction:`, and invokes `onChange` on hinge updates.
/// Wrapped completely in `@try/@catch`; returns the attached interaction or `nil` if unavailable.
FOUNDATION_EXPORT id _Nullable MMFoldableAttachHingeInteraction(
    id _Nullable viewObj,
    void (^onChange)(void)
);

NS_ASSUME_NONNULL_END

#endif /* MM_FOLDABLE_DISPLAY_BRIDGE_H */

// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Single-Instance 60Hz Gyroscope Micro-Parallax Driver for CinemaDepthTitleView

import CoreMotion
import UIKit

/// Drives smooth, low-power stereoscopic micro-parallax from `CMDeviceMotion` for floating cinema titles.
///
/// Design invariants:
/// - Owns a single `CMMotionManager` (`60Hz`) serviced on a dedicated serial `OperationQueue`.
/// - Applies a low-pass filter (`alpha = 0.12`) with an adaptive resting baseline (`baselineAlpha = 0.015`)
///   so any holding posture gently recenters without drift.
/// - Starts sensor updates ONLY when at least one observer is registered, device motion is available,
///   Reduce Motion is disabled, and the app is foreground-active.
/// - Immediately stops sensor updates when the last observer unregisters, the app resigns active /
///   enters background, or Reduce Motion turns ON (resetting all observers to `.zero`).
/// - Suppresses sub-pixel jitter (`< 0.08pt`) off the main thread so the GPU remains completely idle
///   when the device rests flat on a table.
@MainActor
public final class DeviceTiltParallaxDriver {
    public static let shared = DeviceTiltParallaxDriver()

    /// Filtered stereoscopic tilt offset for Plane 2 title and its inverse optical cast shadow.
    public struct TiltOffset: Equatable, Sendable {
        public let titleOffset: CGPoint
        public let shadowOffset: CGPoint

        public static let zero = TiltOffset(titleOffset: .zero, shadowOffset: .zero)

        public init(titleOffset: CGPoint, shadowOffset: CGPoint) {
            self.titleOffset = titleOffset
            self.shadowOffset = shadowOffset
        }
    }

    // MARK: - Off-Main Sensor & Filter Engine

    private final class MotionSensorEngine: @unchecked Sendable {
        private static let updateIntervalSeconds: TimeInterval = 1.0 / 60.0
        private static let lowPassAlpha: Double = 0.12
        private static let baselineAlpha: Double = 0.015
        private static let radiansToPointsGain: Double = 18.0
        private static let maxTitleOffsetPt: Double = 5.5
        private static let maxShadowOffsetPt: Double = 3.5
        private static let shadowToTitleRatio: Double = maxShadowOffsetPt / maxTitleOffsetPt
        private static let jitterDeadbandPt: Double = 0.08

        private let lock = NSLock()
        private let motionManager: CMMotionManager = {
            let manager = CMMotionManager()
            manager.deviceMotionUpdateInterval = updateIntervalSeconds
            return manager
        }()
        private let motionQueue: OperationQueue = {
            let queue = OperationQueue()
            queue.name = "com.pilipala.marcomovie.ios.device-tilt"
            queue.maxConcurrentOperationCount = 1
            queue.qualityOfService = .userInteractive
            return queue
        }()

        private var isRunning: Bool = false
        private var activeGeneration: UInt64 = 0
        private var hasBaseline: Bool = false
        private var baselineRoll: Double = 0
        private var baselinePitch: Double = 0
        private var filteredTitleX: Double = 0
        private var filteredTitleY: Double = 0
        private var lastDispatchedTitleX: Double = 0
        private var lastDispatchedTitleY: Double = 0
        private var lastDispatchedShadowX: Double = 0
        private var lastDispatchedShadowY: Double = 0

        var isDeviceMotionAvailable: Bool {
            motionManager.isDeviceMotionAvailable
        }

        func start(
            generation: UInt64,
            onSample: @escaping @Sendable (UInt64, TiltOffset) -> Void
        ) -> Bool {
            guard motionManager.isDeviceMotionAvailable else {
                return false
            }

            lock.lock()
            if isRunning && activeGeneration == generation {
                lock.unlock()
                return true
            }
            isRunning = true
            activeGeneration = generation
            resetFilterLocked()
            lock.unlock()

            motionManager.deviceMotionUpdateInterval = Self.updateIntervalSeconds
            motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
                guard let self = self, error == nil, let motion = motion else {
                    return
                }
                if let nextOffset = self.processAttitudeSample(
                    roll: motion.attitude.roll,
                    pitch: motion.attitude.pitch,
                    expectedGeneration: generation
                ) {
                    onSample(generation, nextOffset)
                }
            }
            return true
        }

        func stop() {
            lock.lock()
            let wasRunning = isRunning
            isRunning = false
            activeGeneration &+= 1
            resetFilterLocked()
            lock.unlock()

            if wasRunning || motionManager.isDeviceMotionActive {
                motionManager.stopDeviceMotionUpdates()
            }
        }

        private func resetFilterLocked() {
            hasBaseline = false
            baselineRoll = 0
            baselinePitch = 0
            filteredTitleX = 0
            filteredTitleY = 0
            lastDispatchedTitleX = 0
            lastDispatchedTitleY = 0
            lastDispatchedShadowX = 0
            lastDispatchedShadowY = 0
        }

        private func processAttitudeSample(
            roll: Double,
            pitch: Double,
            expectedGeneration: UInt64
        ) -> TiltOffset? {
            guard roll.isFinite, pitch.isFinite else { return nil }

            lock.lock()
            defer { lock.unlock() }

            guard isRunning, activeGeneration == expectedGeneration else {
                return nil
            }

            if !hasBaseline {
                baselineRoll = roll
                baselinePitch = pitch
                hasBaseline = true
                return nil
            }

            let rollDelta = Self.shortestAngleDelta(current: roll, baseline: baselineRoll)
            let pitchDelta = pitch - baselinePitch

            baselineRoll = Self.wrapAngle(baselineRoll + rollDelta * Self.baselineAlpha)
            baselinePitch += pitchDelta * Self.baselineAlpha

            let rawTitleX = Self.clamp(
                -rollDelta * Self.radiansToPointsGain,
                minValue: -Self.maxTitleOffsetPt,
                maxValue: Self.maxTitleOffsetPt
            )
            let rawTitleY = Self.clamp(
                -pitchDelta * Self.radiansToPointsGain,
                minValue: -Self.maxTitleOffsetPt,
                maxValue: Self.maxTitleOffsetPt
            )

            filteredTitleX += (rawTitleX - filteredTitleX) * Self.lowPassAlpha
            filteredTitleY += (rawTitleY - filteredTitleY) * Self.lowPassAlpha

            var nextTitleX = Self.clamp(
                filteredTitleX,
                minValue: -Self.maxTitleOffsetPt,
                maxValue: Self.maxTitleOffsetPt
            )
            var nextTitleY = Self.clamp(
                filteredTitleY,
                minValue: -Self.maxTitleOffsetPt,
                maxValue: Self.maxTitleOffsetPt
            )

            // Snap near-zero resting drift cleanly back to exact zero once, then stay silent.
            if abs(nextTitleX) < Self.jitterDeadbandPt && abs(nextTitleY) < Self.jitterDeadbandPt {
                nextTitleX = 0
                nextTitleY = 0
            }

            let nextShadowX = Self.clamp(
                -nextTitleX * Self.shadowToTitleRatio,
                minValue: -Self.maxShadowOffsetPt,
                maxValue: Self.maxShadowOffsetPt
            )
            let nextShadowY = Self.clamp(
                -nextTitleY * Self.shadowToTitleRatio,
                minValue: -Self.maxShadowOffsetPt,
                maxValue: Self.maxShadowOffsetPt
            )

            let titleDelta = max(
                abs(nextTitleX - lastDispatchedTitleX),
                abs(nextTitleY - lastDispatchedTitleY)
            )
            let shadowDelta = max(
                abs(nextShadowX - lastDispatchedShadowX),
                abs(nextShadowY - lastDispatchedShadowY)
            )
            let isSettlingToZero = (nextTitleX == 0 && nextTitleY == 0)
                && (lastDispatchedTitleX != 0 || lastDispatchedTitleY != 0)

            guard isSettlingToZero || titleDelta >= Self.jitterDeadbandPt || shadowDelta >= Self.jitterDeadbandPt else {
                return nil
            }

            lastDispatchedTitleX = nextTitleX
            lastDispatchedTitleY = nextTitleY
            lastDispatchedShadowX = nextShadowX
            lastDispatchedShadowY = nextShadowY

            return TiltOffset(
                titleOffset: CGPoint(x: nextTitleX, y: nextTitleY),
                shadowOffset: CGPoint(x: nextShadowX, y: nextShadowY)
            )
        }

        private static func shortestAngleDelta(current: Double, baseline: Double) -> Double {
            let diff = current - baseline
            return atan2(sin(diff), cos(diff))
        }

        private static func wrapAngle(_ angle: Double) -> Double {
            atan2(sin(angle), cos(angle))
        }

        private static func clamp(_ value: Double, minValue: Double, maxValue: Double) -> Double {
            min(max(value, minValue), maxValue)
        }
    }

    // MARK: - MainActor State

    private let sensorEngine = MotionSensorEngine()
    private var observers: [String: @MainActor (TiltOffset) -> Void] = [:]
    private var isAppActive: Bool
    private var isTracking: Bool = false
    private var activeGeneration: UInt64 = 0
    private var lifecycleTokens: [NSObjectProtocol] = []

    private init() {
        self.isAppActive = (UIApplication.shared.applicationState == .active)
        installLifecycleObservers()
    }

    // MARK: - Public Observer Registration

    public func register(
        id: String,
        handler: @escaping @MainActor (TiltOffset) -> Void
    ) {
        let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { return }

        observers[trimmedId] = handler
        if UIAccessibility.isReduceMotionEnabled {
            handler(.zero)
            stopUpdatesIfRunning()
            return
        }
        syncMotionUpdatesState()
    }

    public func unregister(id: String) {
        let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { return }

        observers.removeValue(forKey: trimmedId)
        if observers.isEmpty {
            stopUpdatesIfRunning()
        }
    }

    // MARK: - Lifecycle & Sensor State Machine

    private func installLifecycleObservers() {
        let center = NotificationCenter.default
        let engineRef = sensorEngine

        let resignToken = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            engineRef.stop()
            MainActor.assumeIsolated {
                self?.handleAppDidBecomeInactive()
            }
        }

        let backgroundToken = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            engineRef.stop()
            MainActor.assumeIsolated {
                self?.handleAppDidBecomeInactive()
            }
        }

        let activeToken = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAppDidBecomeActive()
            }
        }

        let reduceMotionToken = center.addObserver(
            forName: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleReduceMotionDidChange()
            }
        }

        lifecycleTokens = [resignToken, backgroundToken, activeToken, reduceMotionToken]
    }

    private func handleAppDidBecomeInactive() {
        isAppActive = false
        stopUpdatesIfRunning()
    }

    private func handleAppDidBecomeActive() {
        isAppActive = true
        syncMotionUpdatesState()
    }

    private func handleReduceMotionDidChange() {
        if UIAccessibility.isReduceMotionEnabled {
            stopUpdatesIfRunning()
            dispatchToAllObservers(.zero)
        } else {
            syncMotionUpdatesState()
        }
    }

    private func syncMotionUpdatesState() {
        let shouldRun = !observers.isEmpty
            && isAppActive
            && !UIAccessibility.isReduceMotionEnabled
            && sensorEngine.isDeviceMotionAvailable

        if shouldRun {
            startUpdatesIfNeeded()
        } else {
            stopUpdatesIfRunning()
        }
    }

    private func startUpdatesIfNeeded() {
        guard !isTracking else { return }
        activeGeneration &+= 1
        let expectedGeneration = activeGeneration

        let started = sensorEngine.start(generation: expectedGeneration) { [weak self] sampleGen, offset in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.deliverSample(offset, generation: sampleGen)
                }
            }
        }
        isTracking = started
    }

    private func stopUpdatesIfRunning() {
        activeGeneration &+= 1
        isTracking = false
        sensorEngine.stop()
    }

    private func deliverSample(_ offset: TiltOffset, generation: UInt64) {
        guard isTracking,
              generation == activeGeneration,
              isAppActive,
              !UIAccessibility.isReduceMotionEnabled,
              !observers.isEmpty
        else {
            return
        }
        dispatchToAllObservers(offset)
    }

    private func dispatchToAllObservers(_ offset: TiltOffset) {
        let snapshot = Array(observers.values)
        for handler in snapshot {
            handler(offset)
        }
    }
}

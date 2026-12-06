// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MousePlus",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "MousePlus",
            path: "MousePlus",
            sources: [
                "Models/ActionType.swift",
                "Models/AppHUDProfile.swift",
                "Models/AppHUDResolver.swift",
                "Models/Configuration.swift",
                "Models/HIDDeviceSnapshot.swift",
                "Models/HUDColor.swift",
                "Models/HUDCustomization.swift",
                "Models/HUDInvocation.swift",
                "Models/HUDMotionConfiguration.swift",
                "Models/IconSource.swift",
                "Models/KeystrokePayload.swift",
                "Models/RingMenuItem.swift",
                "Models/SnapZone.swift",
                "Utilities/HUDColorResolver.swift",
                "Utilities/HUDMotionPolicy.swift",
                "Utilities/HUDTriggerRouting.swift",
                "Utilities/RadialGeometry.swift",
                "Services/InputTapRegistry.swift",
                "Services/KeyboardTriggerMonitor.swift",
                "Services/KeystrokeCaptureRecorder.swift",
                "Services/MouseButtonTriggerMonitor.swift",
                "Services/RuntimeArmingGate.swift",
                "Services/RuntimeSafetyCoordinator.swift",
                "Services/RuntimeTrustMonitor.swift",
                "Services/ThreeFingerTapClassifier.swift",
                "Services/TrackpadSystemSettings.swift",
                "Services/TriggerRecorderService.swift",
                "Services/TriggerService.swift",
            ]
        ),
        .testTarget(
            name: "MousePlusTests",
            dependencies: ["MousePlus"],
            path: "MousePlusTests",
            sources: [
                "ActionTypeCodingTests.swift",
                "HUDColorResolverTests.swift",
                "HUDCustomizationCodingTests.swift",
                "HUDMotionPolicyTests.swift",
                "InputTapRegistryTests.swift",
                "KeyboardTriggerMonitorTests.swift",
                "KeystrokeCaptureRecorderTests.swift",
                "KeystrokePayloadCodingTests.swift",
                "MouseButtonTriggerMonitorTests.swift",
                "RadialGeometryTests.swift",
                "RuntimeArmingGateTests.swift",
                "RuntimeSafetyCoordinatorTests.swift",
                "RuntimeTrustMonitorTests.swift",
                "ThreeFingerTapClassifierTests.swift",
                "TrackpadSystemSettingsTests.swift",
                "TriggerRecorderServiceTests.swift",
                "TriggerServiceTests.swift",
                "TriggersConfigTrackpadCodingTests.swift",
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)

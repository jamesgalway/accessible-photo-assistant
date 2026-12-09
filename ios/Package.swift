// swift-tools-version: 5.9
import PackageDescription
let package = Package(name:"FamilyPhotoCore", products:[.library(name:"FamilyPhotoCore",targets:["FamilyPhotoCore"])],
    targets:[.target(name:"FamilyPhotoCore",path:"FamilyPhotoAssistant",sources:["CaptureLedger.swift","GuidancePolicy.swift","CapturePacing.swift","CaptureObservationWindow.swift","CaptureFiles.swift","AlbumPromptGate.swift","FamilyProfile.swift","PhotoDescriptionCache.swift"]),
             .testTarget(name:"FamilyPhotoCoreTests",dependencies:["FamilyPhotoCore"],path:"CoreTests")])

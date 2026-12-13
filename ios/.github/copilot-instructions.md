# Copilot Custom Instructions

- The deployment target is iOS 16.0 (project.yml, Config/Shared.xcconfig and KumoneIOSPackage/Package.swift). Guard newer APIs and provide working iOS 16 fallbacks. Match Swift settings in the target; a package tools version is not a deployment target. Use SwiftUI and Swift Concurrency.
- This is an iOS project NOT a pure Swift Package or macOS project. It utlises a local Swift Package which is wrapped in an Xcode project. This makes it easier for agents to work on the project.
- Use the Model-View (MV) pattern with native SwiftUI state management (`@State`, `@Observable`, `@Environment`, `@Binding`). Do not use ViewModels or MVVM.
- All concurrency must use Swift Concurrency (async/await, actors, @MainActor). Do not use GCD or completion handlers.
- iOS features belong in KumoneIOSPackage/Sources/KumoneIOSFeature. Keep app-shell integration in KumoneIOS and shared logic in its owning module.
- Use the Swift Testing framework (`@Test`, `#expect`, `#require`) for all tests. Place tests in the package's `Tests/` directory.
- Use /Users/y/toolchains for local development. Build checks, tests that compile, installation and packaging require the applicable authorization. XcodeBuildMCP examples apply only if available, authorized and compatible with this toolchain. Paths, schemes and device IDs below are examples, not defaults.
- For data persistence, use SwiftData (never CoreData), though only use for complex scenarios, prefer simpler options first e.g. UserDefaults.
- Always provide accessibility labels and identifiers for UI elements.
- Never log sensitive information or use insecure network calls.
- See [iOS task routing](../.cursor/rules/general-rules.mdc) for topic-specific references.

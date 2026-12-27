@testable import AppBundle
import Testing

struct KnownBundleIdTest {
    @Test func testRegularAppsAreRecognizedByBundleId() {
        assertEquals(KnownBundleId.new(bundleId: "com.apple.finder", execName: "Finder"), .finder)
        assertEquals(KnownBundleId.new(bundleId: "com.example.unknown", execName: "unknown"), nil)
    }

    @Test func testWineIsRecognizedByLoaderName() {
        for name in ["wine", "wine64", "wine-preloader", "wine64-preloader", "wineloader"] {
            assertEquals(KnownBundleId.new(bundleId: nil, execName: name), .wine)
        }
    }

    @Test func testWineIsOnlyForAppsWithoutBundleId() {
        assertEquals(KnownBundleId.new(bundleId: "com.example.unknown", execName: "wine"), nil)
        assertEquals(KnownBundleId.new(bundleId: nil, execName: "emacs"), nil)
        assertEquals(KnownBundleId.new(bundleId: nil, execName: nil), nil)
    }
}

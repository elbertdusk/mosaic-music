import Foundation
import Testing

struct RunnerTests {
  @Test func developmentIdentityAndConsent() {
    let config = Bundle.main.infoDictionary
    #expect(Bundle.main.bundleIdentifier == "app.elbertdusk.mosaic")
    #expect(config?["FlutterDeepLinkingEnabled"] as? Bool == false)
    #expect(config?["FirebaseMessagingAutoInitEnabled"] as? Bool == false)
    let urls = config?["CFBundleURLTypes"] as? [[String: Any]]
    let schemes = urls?.first?["CFBundleURLSchemes"] as? [String]
    #expect(schemes == ["app.elbertdusk.mosaic"])
  }
}

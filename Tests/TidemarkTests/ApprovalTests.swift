import Foundation
import Testing
@testable import TidemarkCore

/// The guided sheets for permissions given in System Settings, and the colours of status text.
struct ApprovalTests {
    /// Each sheet says what to do in numbered steps, opens the exact pane, and says it closes by itself.
    @Test(arguments: Approval.allCases)
    func everySheetGuides(_ approval: Approval) {
        #expect(approval.steps.count >= 3)
        #expect(approval.steps.first?.contains(approval.button) == true)
        #expect(approval.steps.last?.contains("closes by itself") == true)
        #expect(approval.pane(identifier: "io.github.tbgihu.tidemark").scheme == "x-apple.systempreferences")
        for text in approval.steps + [approval.title, approval.button, approval.waiting] {
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2013}") && !text.contains("\u{00B7}"))
        }
    }

    /// Only the login items list needs the app added by hand, so only its sheet offers the icon to drag there.
    @Test func theLoginItemSheetOffersTheAppToDrag() {
        #expect(Approval.loginItem.dragsApp)
        #expect(Approval.loginItem.steps.contains { $0.contains("drag the Tidemark icon") })
        #expect(!Approval.notifications.dragsApp)
        #expect(Approval.notifications.pane(identifier: "io.github.tbgihu.tidemark").absoluteString
                == "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=io.github.tbgihu.tidemark")
        #expect(Approval.pollInterval <= 2)
    }

    /// Orange and red status text reads at WCAG AA (4.5:1) on every background of its appearance, where the system
    /// orange on white would not.
    @Test(arguments: StatusText.allCases)
    func statusTextMeetsAA(_ text: StatusText) {
        for background in StatusText.backgrounds.light {
            #expect(text.light.contrast(with: background) >= StatusText.minimum)
        }
        for background in StatusText.backgrounds.dark {
            #expect(text.dark.contrast(with: background) >= StatusText.minimum)
        }
    }

    @Test func contrastIsWCAGs() {
        #expect(abs(RGB(0x000000).contrast(with: RGB(0xFFFFFF)) - 21) < 0.001)
        #expect(RGB(0x777777).contrast(with: RGB(0x777777)) == 1)
        #expect(RGB(0xFF9500).contrast(with: RGB(0xFFFFFF)) < StatusText.minimum)     // why the system orange isn't used
    }

    /// Settings says where updates come from.
    @Test func updatesSayWhereFrom() {
        #expect(UpdateOrigin.clone("/Users/someone/src/tidemark").summary(home: "/Users/someone")
                == "Updates from signed commits of ~/src/tidemark")
        #expect(UpdateOrigin.releases.summary() == "Updates from signed releases on GitHub")
        #expect(UpdateOrigin.clone("/x").stage == "update-source")
        #expect(UpdateOrigin.releases.stage == "update-release")
    }
}

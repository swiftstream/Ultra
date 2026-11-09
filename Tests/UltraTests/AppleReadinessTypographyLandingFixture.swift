import Foundation
import Ultra

@MainActor
final class AppleReadinessTypographyLandingFixture {
    let root: UView
    let backdrop: UView
    let content: UView
    let title: UText
    let eyebrow: UText
    let body: UText

    let horizontalInset: CGFloat
    let verticalInset: CGFloat
    let bodyGap: CGFloat

    init() {
        let horizontalInset: CGFloat = 24 !! .macOS(48) !! .iOS(28)
        let verticalInset: CGFloat = 28 !! .macOS(44) !! .iOS(32)
        let bodyGap: CGFloat = 18 !! .macOS(24) !! .iOS(20)

        self.horizontalInset = horizontalInset
        self.verticalInset = verticalInset
        self.bodyGap = bodyGap

        let title = UText("Ultra")
            .font(.largeTitle)
            .color(0xF7FAFC)

        let eyebrow = UText("PREVIEW")
            .font(.headline)
            .color(0x8DB7FF)
            .alpha(0.86)

        let body = UText("Compose native Apple interfaces from portable declarations: layered backgrounds, semantic typography, adaptive spacing, and exact first-baseline alignment, all without a platform branch in ordinary source.")
            .font(.body)
            .multiline()
            .color(0xD9E4F0)
            .alpha(0.92)

        let backdrop = UView()
            .background(0x315B8A)
            .alpha(0.24)

        let content = UView()

        let root = UView()
            .body {
                backdrop
                content
            }
            .background(0x0B1020)

        content.body {
            title
            eyebrow
            body
        }

        backdrop.edgesToSuperview()
        content.edgesToSuperview(h: horizontalInset, v: verticalInset)
        title
            .topToSuperview()
            .leadingToSuperview()
        eyebrow
            .leading(to: title, 12)
            .trailingToSuperview()
            .firstBaseline(to: title)
        body
            .top(to: title, bodyGap)
            .leadingToSuperview()
            .trailingToSuperview()

        self.root = root
        self.backdrop = backdrop
        self.content = content
        self.title = title
        self.eyebrow = eyebrow
        self.body = body
    }
}

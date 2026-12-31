import Foundation
import Testing
@testable import Blablabla

/// The history picker's keyboard navigation and search.
@MainActor
struct PickerTests {
    let model: PickerModel = {
        let model = PickerModel()
        model.entries = [
            History.Entry(date: Date(timeIntervalSince1970: 3), text: "On déploie Grafana", app: "Notes"),
            History.Entry(date: Date(timeIntervalSince1970: 2), text: "Je fais une pull request", app: "Slack"),
            History.Entry(date: Date(timeIntervalSince1970: 1), text: "Réunion demain", app: "Mail"),
        ]
        model.selection = model.entries.first?.id
        return model
    }()

    @Test func arrowsMoveWithinTheList() {
        model.move(-1)
        #expect(model.selected?.text == "On déploie Grafana")
        model.move(1)
        model.move(1)
        model.move(1)
        #expect(model.selected?.text == "Réunion demain")
    }

    @Test func spacePreviewsTheSelectionWithoutChangingIt() {
        let first = model.selected
        #expect(model.canPreviewWithSpace)
        model.togglePreview()
        #expect(model.previewing)
        #expect(model.selected == first)
        model.move(1)
        #expect(model.selected?.app == "Slack")
        model.togglePreview()
        #expect(!model.previewing)
        #expect(model.selected?.app == "Slack")
    }

    @Test func spacesStillWorkInSearch() {
        model.query = "pull"
        #expect(!model.canPreviewWithSpace)
        model.query = "pull request"
        model.togglePreview()
        #expect(model.previewing)
        #expect(model.selected?.app == "Slack")
        #expect(model.canPreviewWithSpace)
    }

    @Test func noPreviewWhileClearingOrWithoutAMatch() {
        model.confirmingClear = true
        model.togglePreview()
        #expect(!model.previewing)
        model.confirmingClear = false
        model.query = "no match"
        model.togglePreview()
        #expect(!model.previewing)
    }

    @Test func searchSelectsTheFirstMatch() {
        model.query = "slack"
        #expect(model.results.map(\.text) == ["Je fais une pull request"])
        #expect(model.selected?.text == "Je fais une pull request")
        model.query = "nothing like it"
        #expect(model.selected == nil)
    }
}

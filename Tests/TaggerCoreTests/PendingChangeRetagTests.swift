import Foundation
import Testing
@testable import TaggerCore

private let file = URL(fileURLWithPath: "/tmp/x.mp3")
private let original = TrackTags(title: "Old", artist: "A")

private func proposal(_ found: TrackTags, _ fields: Set<TagField>, _ platform: PlatformID) -> TagProposal {
    TagProposal(file: file, found: found, fields: fields, platform: platform)
}

@Suite struct PendingChangeRetagTests {
    @Test func oldProposalFieldsNotInNewProposalAreDropped() {
        let a = PendingChange(original: original, proposal: proposal(TrackTags(title: "A1", label: "LabelA", genre: "GenreA"),
                                                                     [.title, .label, .genre], .beatport))
        let b = proposal(TrackTags(title: "B1", bpm: "128"), [.title, .bpm], .juno)
        let out = PendingChange.rebuild(old: a, userEdited: [], original: original, proposal: b)
        #expect(out?.fields == [.title, .bpm])
        #expect(out?.values.title == "B1")
        #expect(out?.values.label == nil)
        #expect(out?.values.genre == nil)
        #expect(out?.platform == .juno)
    }

    @Test func userTypedTitleSurvivesOverNewProposal() {
        var old = PendingChange(original: original, proposal: proposal(TrackTags(title: "A1", label: "LabelA"), [.title, .label], .beatport))
        old.setText(.title, "Typed")
        let b = proposal(TrackTags(title: "B1", bpm: "128"), [.title, .bpm], .juno)
        let out = PendingChange.rebuild(old: old, userEdited: [.title], original: original, proposal: b)
        #expect(out?.values.title == "Typed")
        #expect(out?.values.label == nil)
        #expect(out?.fields == [.title, .bpm])
    }

    @Test func untickedUserEditIsDroppedAndNewValueIncluded() {
        var old = PendingChange(original: original)
        old.setText(.title, "Typed")
        old.exclude(.title)
        let b = proposal(TrackTags(title: "B1"), [.title], .juno)
        let out = PendingChange.rebuild(old: old, userEdited: [.title], original: original, proposal: b)
        #expect(out?.values.title == "B1")
        #expect(out?.fields == [.title])
    }

    @Test func userCoverSurvives() {
        var old = PendingChange(original: original)
        old.setCover(Data([1, 2, 3]))
        let b = proposal(TrackTags(title: "B1", cover: Data([9])), [.title, .cover], .juno)
        let out = PendingChange.rebuild(old: old, userEdited: [.cover], original: original, proposal: b)
        #expect(out?.values.cover == Data([1, 2, 3]))
        #expect(out?.values.title == "B1")
        #expect(out?.fields == [.title, .cover])
    }

    @Test func noProposalKeepsOnlyUserEdits() {
        var old = PendingChange(original: original, proposal: proposal(TrackTags(title: "A1", label: "LabelA"), [.title, .label], .beatport))
        old.setText(.title, "Typed")
        let out = PendingChange.rebuild(old: old, userEdited: [.title], original: original, proposal: nil)
        #expect(out?.fields == [.title])
        #expect(out?.values.title == "Typed")
        #expect(out?.values.label == nil)
    }

    @Test func noProposalAndNoUserEditsIsNil() {
        let old = PendingChange(original: original, proposal: proposal(TrackTags(title: "A1"), [.title], .beatport))
        #expect(PendingChange.rebuild(old: old, userEdited: [], original: original, proposal: nil) == nil)
        #expect(PendingChange.rebuild(old: nil, userEdited: [], original: original, proposal: nil) == nil)
    }
}

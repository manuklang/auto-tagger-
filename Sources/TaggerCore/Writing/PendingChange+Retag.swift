import Foundation

extension PendingChange {
    /// The pending change after a row is tagged again: the new proposal (if any) is the base; of the old
    /// change only the fields the user set by hand (`userEdited`) are re-applied on top, so values from an
    /// earlier match never mix with the new one. Returns `nil` when nothing is left to write.
    public static func rebuild(old: PendingChange?, userEdited: Set<TagField>, original: TrackTags,
                               proposal: TagProposal?) -> PendingChange? {
        var out = proposal.map { PendingChange(original: original, proposal: $0) } ?? PendingChange(original: original)
        if let old {
            for field in TagField.allCases where userEdited.contains(field) && old.fields.contains(field) {
                if field == .cover { out.setCover(old.values.cover) } else { out.setText(field, old.values[text: field]) }
            }
        }
        if proposal == nil && out.isEmpty { return nil }
        return out
    }
}

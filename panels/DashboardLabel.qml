import "../core"

// Small card heading as a poster kicker with an optional trailing hint and
// chevron. Now a thin wrapper over the shared SectionHeader primitive.
SectionHeader {
    id: root
    property string text: ""
    property string trailing: ""
    property color trailingColor: Theme.surfaceVariantText
}
